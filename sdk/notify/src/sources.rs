//! Alert sources (M7). Outbound polling only: the bot opens no port to the
//! internet. Each source is optional, read-only, and authenticated with a
//! token read from a file. Nothing here logs; a failed read is reported to
//! the caller as the source name only.

use std::io::Read as _;
use std::time::Duration;

use serde_json::Value;

use crate::guard::{Notice, Severity};

const MAX_BODY: u64 = 4 * 1024 * 1024;

/// Pages of daily-health comments read at most (100 each). A health issue
/// with more comments than this fails the source, so the dead-man ping stops
/// and the operator rotates the issue, rather than the bot silently never
/// reaching the newest comments.
const HEALTH_COMMENT_PAGES: u32 = 30;

/// An external base URL: https, or http to loopback (local tests and the
/// demo e2e run only).
pub fn checked_base(raw: &str) -> Result<String, &'static str> {
    let trimmed = raw.trim().trim_end_matches('/');
    let rest = trimmed
        .strip_prefix("https://")
        .or_else(|| {
            trimmed.strip_prefix("http://").filter(|r| {
                r.starts_with("127.0.0.1:")
                    || r.starts_with("localhost:")
                    || r.starts_with("[::1]:")
            })
        })
        .ok_or("source URLs must be https (http only to loopback)")?;
    if rest.is_empty() || rest.contains(['@', '?', '#', ' ']) {
        return Err("invalid source URL");
    }
    Ok(trimmed.to_owned())
}

pub struct Http {
    agent: ureq::Agent,
}

impl Http {
    pub fn new() -> Self {
        Self {
            agent: ureq::AgentBuilder::new()
                .timeout_connect(Duration::from_secs(10))
                .timeout(Duration::from_secs(30))
                .redirects(0)
                .user_agent("veritra-notify")
                .build(),
        }
    }

    /// GET a JSON document with the given headers. Any failure is `None`:
    /// the caller counts it, nothing is logged here.
    pub fn get_json(&self, url: &str, headers: &[(&str, &str)]) -> Option<Value> {
        let mut request = self.agent.get(url).set("Accept", "application/json");
        for (name, value) in headers {
            request = request.set(name, value);
        }
        let response = request.call().ok()?;
        let mut bytes = Vec::new();
        response
            .into_reader()
            .take(MAX_BODY + 1)
            .read_to_end(&mut bytes)
            .ok()?;
        if bytes.len() as u64 > MAX_BODY {
            return None;
        }
        serde_json::from_slice(&bytes).ok()
    }

    /// GET without a body to read (the dead-man ping).
    pub fn ping(&self, url: &str) -> bool {
        self.agent.get(url).call().is_ok()
    }
}

fn s<'a>(value: &'a Value, path: &[&str]) -> &'a str {
    let mut cur = value;
    for key in path {
        match cur.get(key) {
            Some(next) => cur = next,
            None => return "",
        }
    }
    cur.as_str().unwrap_or("")
}

/// Grafana Cloud alerts: an Alertmanager-compatible `GET .../api/v2/alerts`
/// with a read-only service-account token. Active alerts are firing; an
/// alert that disappears from the list has resolved.
pub fn grafana(http: &Http, alerts_url: &str, token: &str) -> Option<Vec<Notice>> {
    let url = format!("{alerts_url}?active=true&silenced=false&inhibited=false");
    let auth = format!("Bearer {token}");
    let list = http.get_json(&url, &[("Authorization", &auth)])?;
    let mut out = Vec::new();
    for alert in list.as_array()? {
        let fingerprint = s(alert, &["fingerprint"]);
        if fingerprint.is_empty() || s(alert, &["status", "state"]) == "suppressed" {
            continue;
        }
        let labels = &alert["labels"];
        let service = [
            s(labels, &["service"]),
            s(labels, &["job"]),
            s(labels, &["namespace"]),
        ]
        .into_iter()
        .find(|v| !v.is_empty())
        .unwrap_or("");
        let summary = [
            s(alert, &["annotations", "summary"]),
            s(alert, &["annotations", "description"]),
            s(labels, &["alertname"]),
        ]
        .into_iter()
        .find(|v| !v.is_empty())
        .unwrap_or("alert");
        out.push(Notice {
            fingerprint: format!("grafana:{fingerprint}"),
            severity: Severity::parse(s(labels, &["severity"])),
            service: service.to_owned(),
            summary: summary.to_owned(),
            link: s(alert, &["generatorURL"]).to_owned(),
            lasting: true,
        });
    }
    Some(out)
}

/// GitHub settings for the owner's Infra repository.
pub struct GitHub<'a> {
    pub api: &'a str,
    pub repo: &'a str,
    pub token: &'a str,
    pub alert_label: &'a str,
    pub health_issue: Option<u64>,
    pub oncall_author: &'a str,
}

impl GitHub<'_> {
    fn get(&self, http: &Http, path: &str) -> Option<Value> {
        let auth = format!("Bearer {}", self.token);
        http.get_json(
            &format!("{}/repos/{}{path}", self.api, self.repo),
            &[
                ("Authorization", &auth),
                ("Accept", "application/vnd.github+json"),
                ("X-GitHub-Api-Version", "2022-11-28"),
            ],
        )
    }

    /// Open issues labelled `alert`. They are lasting: closing one sends
    /// "resolved".
    pub fn alert_issues(&self, http: &Http) -> Option<Vec<Notice>> {
        let list = self.get(
            http,
            &format!("/issues?state=open&labels={}&per_page=50", self.alert_label),
        )?;
        Some(
            list.as_array()?
                .iter()
                .filter(|issue| issue.get("pull_request").is_none())
                .filter_map(|issue| {
                    let number = issue.get("number")?.as_u64()?;
                    let labels: Vec<&str> = issue["labels"]
                        .as_array()
                        .map(|l| l.iter().map(|x| s(x, &["name"])).collect())
                        .unwrap_or_default();
                    let severity = labels
                        .iter()
                        .find_map(|l| l.strip_prefix("severity:"))
                        .map(Severity::parse)
                        .unwrap_or(Severity::Warning);
                    let service = labels
                        .iter()
                        .find_map(|l| l.strip_prefix("service:"))
                        .unwrap_or("infra");
                    Some(Notice {
                        fingerprint: format!("github-issue:{number}"),
                        severity,
                        service: service.to_owned(),
                        summary: s(issue, &["title"]).to_owned(),
                        link: s(issue, &["html_url"]).to_owned(),
                        lasting: true,
                    })
                })
                .collect(),
        )
    }

    /// New comments on the pinned "Daily health" issue (one-shot).
    pub fn health_comments(&self, http: &Http) -> Option<Vec<Notice>> {
        let Some(number) = self.health_issue else {
            return Some(Vec::new());
        };
        // The endpoint lists oldest first, 100 to a page, so a health issue
        // older than 100 comments needs later pages to reach the newest. A
        // failed page fails the whole source, so the cycle is not healthy.
        let mut list = Vec::new();
        for page in 1..=HEALTH_COMMENT_PAGES {
            let batch = self.get(
                http,
                &format!("/issues/{number}/comments?per_page=100&page={page}"),
            )?;
            let batch = batch.as_array()?.clone();
            let short = batch.len() < 100;
            list.extend(batch);
            if short {
                break;
            }
            if page == HEALTH_COMMENT_PAGES {
                return None;
            }
        }
        Some(
            list.iter()
                .filter_map(|comment| {
                    let id = comment.get("id")?.as_u64()?;
                    let first_line = s(comment, &["body"])
                        .lines()
                        .find(|l| !l.trim().is_empty())
                        .unwrap_or("");
                    Some(Notice {
                        fingerprint: format!("github-comment:{id}"),
                        severity: Severity::Info,
                        service: "daily health".to_owned(),
                        summary: first_line.to_owned(),
                        link: s(comment, &["html_url"]).to_owned(),
                        lasting: false,
                    })
                })
                .collect(),
        )
    }

    /// Pull requests opened by the on-call workflow (one-shot).
    pub fn oncall_pulls(&self, http: &Http) -> Option<Vec<Notice>> {
        let list = self.get(http, "/pulls?state=open&per_page=50")?;
        Some(
            list.as_array()?
                .iter()
                .filter(|pr| s(pr, &["user", "login"]) == self.oncall_author)
                .filter_map(|pr| {
                    let number = pr.get("number")?.as_u64()?;
                    Some(Notice {
                        fingerprint: format!("github-pr:{number}"),
                        severity: Severity::Warning,
                        service: "on-call".to_owned(),
                        summary: format!("pull request: {}", s(pr, &["title"])),
                        link: s(pr, &["html_url"]).to_owned(),
                        lasting: false,
                    })
                })
                .collect(),
        )
    }
}

/// Healthchecks.io checks that are down, with a read-only API key. A check
/// that comes back up sends "resolved".
pub fn healthchecks(http: &Http, api: &str, key: &str) -> Option<Vec<Notice>> {
    let list = http.get_json(&format!("{api}/api/v3/checks/"), &[("X-Api-Key", key)])?;
    Some(
        list.get("checks")?
            .as_array()?
            .iter()
            .filter(|check| s(check, &["status"]) == "down")
            .map(|check| {
                let key = [
                    s(check, &["unique_key"]),
                    s(check, &["slug"]),
                    s(check, &["name"]),
                ]
                .into_iter()
                .find(|v| !v.is_empty())
                .unwrap_or("check");
                Notice {
                    fingerprint: format!("healthchecks:{key}"),
                    severity: Severity::Critical,
                    service: s(check, &["name"]).to_owned(),
                    summary: "check is down (no ping in time)".to_owned(),
                    link: String::new(),
                    lasting: true,
                }
            })
            .collect(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn base_urls() {
        assert!(checked_base("https://api.github.com").is_ok());
        assert!(checked_base("http://127.0.0.1:9000").is_ok());
        assert!(checked_base("http://example.com").is_err());
        assert!(checked_base("https://user@x").is_err());
    }

    /// Serves `/repos/o/r/issues/1/comments?...&page=N` from `total`
    /// comments, 100 to a page, and answers every request it gets.
    fn comment_server(total: u64) -> (String, std::thread::JoinHandle<u32>) {
        use std::io::{BufRead as _, BufReader, Write as _};
        let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        let handle = std::thread::spawn(move || {
            let mut served = 0;
            listener.set_nonblocking(false).unwrap();
            while let Ok((stream, _)) = listener.accept() {
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut line = String::new();
                reader.read_line(&mut line).unwrap();
                if line.starts_with("GET /stop") {
                    break;
                }
                loop {
                    let mut header = String::new();
                    reader.read_line(&mut header).unwrap();
                    if header.trim().is_empty() {
                        break;
                    }
                }
                let page: u64 = line
                    .split("page=")
                    .nth(2)
                    .and_then(|rest| rest.split(|c: char| !c.is_ascii_digit()).next())
                    .and_then(|n| n.parse().ok())
                    .unwrap();
                let first = (page - 1) * 100 + 1;
                let last = (page * 100).min(total);
                let body: Vec<String> = (first..=last)
                    .map(|id| format!(r#"{{"id":{id},"body":"line {id}","html_url":""}}"#))
                    .collect();
                let body = format!("[{}]", body.join(","));
                let mut stream = stream;
                write!(
                    stream,
                    "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                    body.len()
                )
                .unwrap();
                served += 1;
            }
            served
        });
        (base, handle)
    }

    fn read_comments(total: u64) -> (Option<Vec<Notice>>, u32) {
        let (base, server) = comment_server(total);
        let http = Http::new();
        let github = GitHub {
            api: &base,
            repo: "o/r",
            token: "t",
            alert_label: "alert",
            health_issue: Some(1),
            oncall_author: "bot",
        };
        let notices = github.health_comments(&http);
        let _ = http.ping(&format!("{base}/stop"));
        (notices, server.join().unwrap())
    }

    #[test]
    fn health_comments_reads_every_page() {
        let (notices, served) = read_comments(230);
        let notices = notices.unwrap();
        assert_eq!(served, 3);
        assert_eq!(notices.len(), 230);
        assert_eq!(notices.last().unwrap().fingerprint, "github-comment:230");
        // An exact multiple of 100 ends on an empty page.
        let (notices, served) = read_comments(200);
        assert_eq!((notices.unwrap().len(), served), (200, 3));
    }

    #[test]
    fn health_comments_past_the_cap_fail_the_source() {
        let total = u64::from(HEALTH_COMMENT_PAGES) * 100 + 1;
        let (notices, served) = read_comments(total);
        assert!(notices.is_none());
        assert_eq!(served, HEALTH_COMMENT_PAGES);
    }
}
