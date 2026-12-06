//! What the bot says and how often (M7): formatting of untrusted alert text,
//! dedupe by fingerprint, "resolved" notices, and the storm guard.
//!
//! Alert text comes from outside (request paths, log lines, issue titles)
//! and may be hostile. A notice is plain text only: control and
//! bidirectional-override characters are dropped, whitespace is collapsed,
//! and the whole message is cut to [`MAX_CHARS`] characters. The SDK sends
//! it as a VAP1 v1 `text` payload, which carries no formatting entities,
//! mentions or link preview, so no client renders markup or fetches a link
//! from it.

use std::collections::{BTreeMap, BTreeSet, VecDeque};

use serde::{Deserialize, Serialize};

/// Longest message the bot sends, in characters.
pub const MAX_CHARS: usize = 1000;
/// The storm window.
pub const WINDOW_SECONDS: u64 = 600;
/// One-shot IDs remembered (comments, issues, pull requests).
const MAX_SEEN: usize = 5000;
/// Lasting notices tracked as firing; more are only counted, so the sealed
/// state stays small whatever the sources send.
const MAX_FIRING: usize = 1000;

/// A lasting notice that is firing, kept short for its resolved notice.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
struct Firing {
    severity: Severity,
    service: String,
    summary: String,
    link: String,
    /// Whether its firing message went out (not held back by the guard):
    /// only then is a resolved notice sent.
    announced: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Serialize, Deserialize)]
pub enum Severity {
    Critical,
    Warning,
    Info,
}

impl Severity {
    pub fn parse(raw: &str) -> Self {
        match raw.to_ascii_lowercase().as_str() {
            "critical" | "crit" | "error" | "page" | "high" | "down" => Self::Critical,
            "warning" | "warn" | "medium" => Self::Warning,
            _ => Self::Info,
        }
    }

    fn label(self) -> &'static str {
        match self {
            Self::Critical => "CRITICAL",
            Self::Warning => "WARNING",
            Self::Info => "INFO",
        }
    }
}

/// One thing a source reports.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Notice {
    /// Stable identity: `<source>:<id>`, e.g. `grafana:abc123`.
    pub fingerprint: String,
    pub severity: Severity,
    pub service: String,
    pub summary: String,
    pub link: String,
    /// A condition that holds until it resolves (an alert, a down check),
    /// rather than a one-shot event (a comment, a pull request).
    pub lasting: bool,
}

/// Removes control and bidi-override characters, collapses whitespace runs
/// to one space and trims. Newlines are dropped too: one line per field.
pub fn clean(raw: &str) -> String {
    let mut out = String::with_capacity(raw.len().min(MAX_CHARS * 4));
    let mut space = false;
    for c in raw.chars() {
        // Invisible format characters (Unicode Cf) that can reorder or hide
        // text: bidi marks and overrides, zero-width and invisible
        // operators, interlinear annotations, tags, soft hyphen.
        let bidi = matches!(
            c,
            '\u{00ad}'
                | '\u{061c}'
                | '\u{180e}'
                | '\u{200b}'..='\u{200f}'
                | '\u{202a}'..='\u{202e}'
                | '\u{2060}'..='\u{2064}'
                | '\u{2066}'..='\u{206f}'
                | '\u{feff}'
                | '\u{fff9}'..='\u{fffb}'
                | '\u{e0000}'..='\u{e007f}'
        );
        if c.is_whitespace() {
            space = true;
            continue;
        }
        if c.is_control() || bidi {
            continue;
        }
        if space && !out.is_empty() {
            out.push(' ');
        }
        space = false;
        out.push(c);
    }
    out
}

/// Cuts `text` to at most `max` characters, marking a cut with "…".
pub fn truncate(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_owned();
    }
    let mut out: String = text.chars().take(max.saturating_sub(1)).collect();
    out.push('…');
    out
}

/// Only `https://` links are shown, cleaned and cut; anything else is
/// dropped.
fn clean_link(raw: &str) -> String {
    let link = clean(raw);
    if link.starts_with("https://") && !link.contains(' ') {
        truncate(&link, 300)
    } else {
        String::new()
    }
}

/// Severity first, then the service, then one line of what happened, then a
/// link. `resolved` writes the short resolved form.
pub fn format(notice: &Notice, resolved: bool) -> String {
    let service = truncate(&clean(&notice.service), 80);
    let service = if service.is_empty() {
        String::from("-")
    } else {
        service
    };
    let summary = clean(&notice.summary);
    let link = clean_link(&notice.link);
    let head = if resolved {
        format!("[RESOLVED] {service}: ")
    } else {
        format!("[{}] {service}: ", notice.severity.label())
    };
    let tail = if link.is_empty() {
        String::new()
    } else {
        format!("\n{link}")
    };
    let room = MAX_CHARS.saturating_sub(head.chars().count() + tail.chars().count());
    truncate(
        &format!("{head}{}{tail}", truncate(&summary, room.max(1))),
        MAX_CHARS,
    )
}

/// The bot's sealed memory between cycles.
#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct GuardState {
    /// Lasting notices sent as firing and not yet resolved, by fingerprint,
    /// with what is needed to write the resolved notice.
    firing: BTreeMap<String, Firing>,
    /// One-shot fingerprints already handled, oldest first.
    seen: VecDeque<String>,
    seen_set: BTreeSet<String>,
    /// Send times (Unix seconds) inside the current window.
    sent_at: VecDeque<u64>,
    /// Notices held back by the storm guard since the last summary.
    suppressed: BTreeMap<Severity, u32>,
    /// Sources that have been read at least once (a first read of comments
    /// only sets the baseline).
    pub baselined: BTreeSet<String>,
}

/// What a cycle decided to send, in order.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Outgoing {
    pub text: String,
    pub fingerprint: Option<String>,
}

impl GuardState {
    pub fn from_bytes(bytes: &[u8]) -> Self {
        if bytes.is_empty() {
            return Self::default();
        }
        serde_json::from_slice(bytes).unwrap_or_default()
    }

    pub fn to_bytes(&self) -> Vec<u8> {
        serde_json::to_vec(self).unwrap_or_default()
    }

    pub fn firing_count(&self) -> usize {
        self.firing.len()
    }

    fn seen(&self, fingerprint: &str) -> bool {
        self.seen_set.contains(fingerprint)
    }

    fn remember(&mut self, fingerprint: &str) {
        if self.seen_set.insert(fingerprint.to_owned()) {
            self.seen.push_back(fingerprint.to_owned());
        }
        while self.seen.len() > MAX_SEEN {
            if let Some(old) = self.seen.pop_front() {
                self.seen_set.remove(&old);
            }
        }
    }

    /// Records one-shot fingerprints as handled without sending them (the
    /// first read of a source).
    pub fn baseline(&mut self, source: &str, notices: &[Notice]) {
        for notice in notices {
            self.remember(&notice.fingerprint);
        }
        self.baselined.insert(source.to_owned());
    }

    /// Plans this cycle's messages. `current` is every notice the sources
    /// report now; `complete` lists the source prefixes read successfully
    /// this cycle (a lasting notice resolves only when its source was read
    /// and no longer reports it). At most `max_per_window` messages go out
    /// per [`WINDOW_SECONDS`]; the rest are counted and summed up in one
    /// summary when the window has room again.
    pub fn plan(
        &mut self,
        current: &[Notice],
        complete: &[&str],
        now: u64,
        max_per_window: usize,
    ) -> Vec<Outgoing> {
        let mut candidates: Vec<(Severity, Outgoing)> = Vec::new();
        let mut reported = BTreeSet::new();
        let mut over_cap: Vec<Severity> = Vec::new();
        for notice in current {
            reported.insert(notice.fingerprint.clone());
            if notice.lasting {
                if self.firing.contains_key(&notice.fingerprint) {
                    continue;
                }
                if self.firing.len() >= MAX_FIRING {
                    over_cap.push(notice.severity);
                    continue;
                }
                self.firing.insert(
                    notice.fingerprint.clone(),
                    Firing {
                        severity: notice.severity,
                        service: truncate(&clean(&notice.service), 80),
                        summary: truncate(&clean(&notice.summary), MAX_CHARS),
                        link: clean_link(&notice.link),
                        announced: true,
                    },
                );
            } else {
                if self.seen(&notice.fingerprint) {
                    continue;
                }
                self.remember(&notice.fingerprint);
            }
            candidates.push((
                notice.severity,
                Outgoing {
                    text: format(notice, false),
                    fingerprint: Some(notice.fingerprint.clone()),
                },
            ));
        }
        let resolved: Vec<String> = self
            .firing
            .keys()
            .filter(|fp| !reported.contains(*fp))
            .filter(|fp| {
                complete
                    .iter()
                    .any(|source| fp.starts_with(&format!("{source}:")))
            })
            .cloned()
            .collect();
        for fingerprint in resolved {
            if let Some(firing) = self.firing.remove(&fingerprint) {
                // A notice the guard held back was never announced, so its
                // end is not either (the summary counted it).
                if !firing.announced {
                    continue;
                }
                let notice = Notice {
                    fingerprint: fingerprint.clone(),
                    severity: firing.severity,
                    service: firing.service,
                    summary: firing.summary,
                    link: firing.link,
                    lasting: true,
                };
                candidates.push((
                    Severity::Info,
                    Outgoing {
                        text: format(&notice, true),
                        fingerprint: Some(fingerprint),
                    },
                ));
            }
        }
        // Most severe first, so a storm never hides a critical alert behind
        // informational noise.
        candidates.sort_by_key(|(severity, _)| *severity);

        while self
            .sent_at
            .front()
            .is_some_and(|t| now.saturating_sub(*t) >= WINDOW_SECONDS)
        {
            self.sent_at.pop_front();
        }
        for severity in over_cap {
            *self.suppressed.entry(severity).or_default() += 1;
        }
        let mut out = Vec::new();
        let mut room = max_per_window.saturating_sub(self.sent_at.len());
        // A pending summary goes first once there is room for it; then no
        // second summary this cycle (what overflows now waits for the next).
        let mut summarized = false;
        if !self.suppressed.is_empty() && room > 0 {
            out.push(self.summary());
            self.suppressed.clear();
            room -= 1;
            summarized = true;
        }
        // If everything fits, send it all. Otherwise send what fits but one,
        // hold back the rest, and use the last slot for one summary.
        if candidates.len() <= room {
            out.extend(candidates.into_iter().map(|(_, outgoing)| outgoing));
        } else {
            let summary_slot = room > 0 && !summarized;
            let sendable = if summary_slot { room - 1 } else { room };
            for (index, (severity, outgoing)) in candidates.into_iter().enumerate() {
                if index < sendable {
                    out.push(outgoing);
                } else {
                    *self.suppressed.entry(severity).or_default() += 1;
                    if let Some(firing) = outgoing
                        .fingerprint
                        .as_ref()
                        .and_then(|fp| self.firing.get_mut(fp))
                    {
                        firing.announced = false;
                    }
                }
            }
            if summary_slot {
                out.push(self.summary());
                self.suppressed.clear();
            }
        }
        for _ in &out {
            self.sent_at.push_back(now);
        }
        out
    }

    fn summary(&self) -> Outgoing {
        let parts: Vec<String> = self
            .suppressed
            .iter()
            .map(|(severity, count)| format!("{count} {}", severity.label().to_ascii_lowercase()))
            .collect();
        let total: u32 = self.suppressed.values().sum();
        Outgoing {
            text: format!(
                "[SUMMARY] Storm guard: {total} more notice(s) held back in the last 10 minutes ({}). Check the dashboards.",
                parts.join(", ")
            ),
            fingerprint: None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn alert(id: usize, severity: Severity) -> Notice {
        Notice {
            fingerprint: format!("grafana:{id}"),
            severity,
            service: "api".into(),
            summary: format!("alert {id}"),
            link: format!("https://grafana.example/alert/{id}"),
            lasting: true,
        }
    }

    #[test]
    fn untrusted_text_is_cleaned_and_cut() {
        let notice = Notice {
            fingerprint: "x:1".into(),
            severity: Severity::Critical,
            service: "web\u{202e}gnp.exe".into(),
            summary: format!("GET /a\r\n\tb\u{0}c **bold** <b>x</b> {}", "y".repeat(5000)),
            link: "javascript:alert(1)".into(),
            lasting: false,
        };
        let text = format(&notice, false);
        assert!(text.starts_with("[CRITICAL] webgnp.exe: GET /a bc **bold** <b>x</b> y"));
        assert!(text.chars().count() <= MAX_CHARS);
        assert!(!text.contains('\u{202e}') && !text.contains('\u{0}') && !text.contains('\r'));
        assert!(!text.contains("javascript:"));
        assert!(text.ends_with('…'));
    }

    #[test]
    fn format_puts_severity_service_line_link() {
        let text = format(&alert(1, Severity::Warning), false);
        assert_eq!(
            text,
            "[WARNING] api: alert 1\nhttps://grafana.example/alert/1"
        );
        assert_eq!(
            format(&alert(1, Severity::Warning), true),
            "[RESOLVED] api: alert 1\nhttps://grafana.example/alert/1"
        );
    }

    #[test]
    fn dedupe_and_resolve() {
        let mut state = GuardState::default();
        let a = alert(1, Severity::Critical);
        assert_eq!(
            state
                .plan(std::slice::from_ref(&a), &["grafana"], 0, 10)
                .len(),
            1
        );
        // Still firing: nothing new.
        assert!(state
            .plan(std::slice::from_ref(&a), &["grafana"], 10, 10)
            .is_empty());
        // Source unreadable this cycle: not resolved.
        assert!(state.plan(&[], &[], 20, 10).is_empty());
        let out = state.plan(&[], &["grafana"], 30, 10);
        assert_eq!(out.len(), 1);
        assert!(out[0].text.starts_with("[RESOLVED]"));
        assert!(state.plan(&[], &["grafana"], 40, 10).is_empty());
    }

    #[test]
    fn one_shot_notices_go_once() {
        let mut state = GuardState::default();
        let mut c = alert(7, Severity::Info);
        c.fingerprint = "github-comment:7".into();
        c.lasting = false;
        assert_eq!(
            state
                .plan(std::slice::from_ref(&c), &["github-comment"], 0, 10)
                .len(),
            1
        );
        assert!(state
            .plan(std::slice::from_ref(&c), &["github-comment"], 1, 10)
            .is_empty());
        let mut fresh = GuardState::default();
        fresh.baseline("github-comment", std::slice::from_ref(&c));
        assert!(fresh.plan(&[c], &["github-comment"], 0, 10).is_empty());
    }

    #[test]
    fn storm_of_fifty_is_at_most_n_plus_summary() {
        let mut state = GuardState::default();
        let mut storm: Vec<Notice> = (0..49).map(|i| alert(i, Severity::Warning)).collect();
        storm.push(alert(99, Severity::Critical));
        let out = state.plan(&storm, &["grafana"], 0, 10);
        assert!(out.len() <= 10, "{}", out.len());
        // The critical one is never held back behind warnings.
        assert!(out[0].text.starts_with("[CRITICAL]"));
        let summaries: Vec<_> = out
            .iter()
            .filter(|o| o.text.starts_with("[SUMMARY]"))
            .collect();
        assert_eq!(summaries.len(), 1);
        assert!(
            summaries[0].text.contains("41 more"),
            "{}",
            summaries[0].text
        );
        // The same storm again inside the window: nothing.
        assert!(state.plan(&storm, &["grafana"], 60, 10).is_empty());
        // New alerts inside a full window are only counted...
        let more: Vec<Notice> = (100..105).map(|i| alert(i, Severity::Warning)).collect();
        let mut all = storm.clone();
        all.extend(more.iter().cloned());
        assert!(state.plan(&all, &["grafana"], 120, 10).is_empty());
        // ...and summed up once the window has room.
        let out = state.plan(&all, &["grafana"], 700, 10);
        assert_eq!(out.len(), 1);
        assert!(out[0].text.contains("5 more"), "{}", out[0].text);
    }

    #[test]
    fn held_back_alerts_get_no_resolved_notice() {
        let mut state = GuardState::default();
        let storm: Vec<Notice> = (0..20).map(|i| alert(i, Severity::Warning)).collect();
        let out = state.plan(&storm, &["grafana"], 0, 5);
        assert_eq!(out.len(), 5);
        // All resolve after the window: only the 4 announced get a notice.
        let out = state.plan(&[], &["grafana"], 700, 100);
        let resolved = out
            .iter()
            .filter(|o| o.text.starts_with("[RESOLVED]"))
            .count();
        assert_eq!(resolved, 4, "{out:?}");
        assert_eq!(
            out.iter()
                .filter(|o| o.text.starts_with("[SUMMARY]"))
                .count(),
            0
        );
    }

    #[test]
    fn one_summary_per_cycle() {
        let mut state = GuardState::default();
        let storm: Vec<Notice> = (0..20).map(|i| alert(i, Severity::Warning)).collect();
        state.plan(&storm, &["grafana"], 0, 3);
        let more: Vec<Notice> = (100..120).map(|i| alert(i, Severity::Warning)).collect();
        let mut all = storm.clone();
        all.extend(more);
        let out = state.plan(&all, &["grafana"], 700, 3);
        assert_eq!(
            out.iter()
                .filter(|o| o.text.starts_with("[SUMMARY]"))
                .count(),
            1,
            "{out:?}"
        );
        assert!(out.len() <= 3);
    }

    #[test]
    fn state_stays_bounded_under_huge_alerts() {
        let mut state = GuardState::default();
        let huge: Vec<Notice> = (0..2000)
            .map(|i| Notice {
                summary: "x".repeat(100_000),
                service: "s".repeat(10_000),
                link: format!("https://example.org/{}", "y".repeat(10_000)),
                ..alert(i, Severity::Warning)
            })
            .collect();
        state.plan(&huge, &["grafana"], 0, 10);
        let bytes = state.to_bytes();
        assert!(bytes.len() < 4 * 1024 * 1024, "{}", bytes.len());
        assert_eq!(state.firing_count(), MAX_FIRING);
    }

    #[test]
    fn invisible_format_characters_are_removed() {
        let raw = "a\u{061c}b\u{2061}c\u{fffa}d\u{e0041}e\u{00ad}f";
        assert_eq!(clean(raw), "abcdef");
    }

    #[test]
    fn state_round_trips() {
        let mut state = GuardState::default();
        state.plan(&[alert(1, Severity::Critical)], &["grafana"], 0, 10);
        let back = GuardState::from_bytes(&state.to_bytes());
        assert_eq!(back, state);
        assert_eq!(GuardState::from_bytes(b""), GuardState::default());
    }
}
