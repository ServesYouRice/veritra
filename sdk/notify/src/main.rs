//! `veritra-notify` (M7, D139): a one-way "server alerts" bot that sends the
//! owner end-to-end encrypted notices about their VPS through Veritra.
//!
//! **Unreviewed.** It runs only from a build with the `unreviewed-demo`
//! feature and only when `VERITRA_NOTIFY_ACCEPT_UNREVIEWED=1` is set; any
//! other start is refused before anything else happens. It is never
//! released before the independent review and release evidence exist
//! (D05/D20). Deploy contract: `docs/notify-bot.md`.
//!
//! ```text
//! veritra-notify enrol          enrol the service device (code from a file)
//! veritra-notify status         account, device, conversations, safety numbers
//! veritra-notify run [--once]   poll the sources and send notices
//! veritra-notify send           send one plain-text message read from stdin
//! veritra-notify owner-key      make the key that can retire a bot (offline)
//! veritra-notify retire <account id>
//!                               sign a bot's retirement (offline): its device
//!                               list on stdin, the request body on stdout
//! ```
//!
//! One way only: it never acts on incoming messages. It reads only what
//! sync requires (commits, Welcomes) and drops decrypted text unread.
//! Logs are JSON lines on stderr with event names, IDs and counts only.

mod guard;
mod sources;

use std::io::{Read as _, Write as _};
use std::net::{SocketAddr, TcpListener};
use std::path::PathBuf;
use std::process::ExitCode;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;
use std::time::{Duration, SystemTime, UNIX_EPOCH};

use guard::{GuardState, Notice};
use sources::Http;
use veritra_sdk::http::{Client, ServerUrl};
use veritra_sdk::owner::{self, OwnerKey};
use veritra_sdk::session::{Session, CONVERSATION_PAUSED};
use veritra_sdk::store::{StateKey, Store};
use veritra_sdk::SdkError;

/// Scopes the bot asks for: read what sync requires, send envelopes and
/// confirm revocations, publish its own key packages.
const SCOPES: [&str; 3] = ["sync", "messages:send", "conversations:join"];

/// Exit codes, so the pod's restart reason says what happened.
const EXIT_CONFIG: u8 = 2;
const EXIT_REFUSED: u8 = 3;
const EXIT_STATE: u8 = 4;
const EXIT_STOPPED: u8 = 5;

fn now() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

/// One JSON log line: an event name and numeric or ID fields. Never text,
/// tokens, bodies or addresses.
fn log(event: &str, fields: &[(&str, &dyn std::fmt::Display)]) {
    let mut line = format!("{{\"ts\":{},\"event\":\"{event}\"", now());
    for (key, value) in fields {
        let value = value.to_string();
        let safe: String = value
            .chars()
            .filter(|c| c.is_ascii_alphanumeric() || matches!(c, '_' | '-' | ':' | '.'))
            .take(80)
            .collect();
        line.push_str(&format!(",\"{key}\":\"{safe}\""));
    }
    line.push('}');
    eprintln!("{line}");
}

fn env(name: &str) -> Option<String> {
    std::env::var(name).ok().filter(|v| !v.trim().is_empty())
}

/// A secret read from a file, never from an argument or the environment.
fn secret_file(var: &str) -> Result<Option<String>, String> {
    let Some(path) = env(var) else {
        return Ok(None);
    };
    let raw = std::fs::read_to_string(&path).map_err(|_| format!("{var}: cannot read the file"))?;
    let value = raw.trim().to_owned();
    if value.is_empty() || value.contains(char::is_whitespace) {
        return Err(format!("{var}: the file must hold one value"));
    }
    Ok(Some(value))
}

struct Config {
    server: ServerUrl,
    state_dir: PathBuf,
    key_file: PathBuf,
    conversation: Option<String>,
    poll: Duration,
    max_per_window: usize,
    health_addr: Option<SocketAddr>,
    deadman: Option<String>,
    grafana: Option<(String, String)>,
    github: Option<GitHubConfig>,
    healthchecks: Option<(String, String)>,
}

struct GitHubConfig {
    api: String,
    repo: String,
    token: String,
    alert_label: String,
    health_issue: Option<u64>,
    oncall_author: String,
}

impl Config {
    fn load() -> Result<Self, String> {
        let required = |name: &str| env(name).ok_or_else(|| format!("{name} is not set"));
        let server =
            ServerUrl::parse(&required("VERITRA_NOTIFY_SERVER")?).map_err(|e| e.to_string())?;
        let number = |name: &str, default: u64, min: u64, max: u64| -> Result<u64, String> {
            match env(name) {
                None => Ok(default),
                Some(raw) => raw
                    .parse::<u64>()
                    .ok()
                    .filter(|v| (min..=max).contains(v))
                    .ok_or_else(|| format!("{name} must be {min} to {max}")),
            }
        };
        let health_addr = match env("VERITRA_NOTIFY_HEALTH_ADDR") {
            None => None,
            Some(raw) => {
                let addr: SocketAddr = raw
                    .parse()
                    .map_err(|_| "VERITRA_NOTIFY_HEALTH_ADDR must be ip:port".to_owned())?;
                // Bound to one address (the pod IP), never every interface.
                if addr.ip().is_unspecified() {
                    return Err(
                        "VERITRA_NOTIFY_HEALTH_ADDR must name the pod IP, not 0.0.0.0 or ::".into(),
                    );
                }
                Some(addr)
            }
        };
        let deadman = match secret_file("VERITRA_NOTIFY_DEADMAN_URL_FILE")? {
            Some(url) => Some(sources::checked_base(&url).map_err(str::to_owned)?),
            None => None,
        };
        let grafana = match (env("VERITRA_NOTIFY_GRAFANA_ALERTS_URL"), secret_file("VERITRA_NOTIFY_GRAFANA_TOKEN_FILE")?) {
            (Some(url), Some(token)) => Some((sources::checked_base(&url).map_err(str::to_owned)?, token)),
            (None, None) => None,
            _ => return Err("Grafana needs VERITRA_NOTIFY_GRAFANA_ALERTS_URL and VERITRA_NOTIFY_GRAFANA_TOKEN_FILE".into()),
        };
        let github = match (
            env("VERITRA_NOTIFY_GITHUB_REPO"),
            secret_file("VERITRA_NOTIFY_GITHUB_TOKEN_FILE")?,
        ) {
            (Some(repo), Some(token)) => {
                let valid = repo.split('/').count() == 2
                    && repo
                        .chars()
                        .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_' | '.' | '/'));
                if !valid {
                    return Err("VERITRA_NOTIFY_GITHUB_REPO must be owner/name".into());
                }
                let label =
                    env("VERITRA_NOTIFY_GITHUB_ALERT_LABEL").unwrap_or_else(|| "alert".into());
                if !label
                    .chars()
                    .all(|c| c.is_ascii_alphanumeric() || matches!(c, '-' | '_'))
                {
                    return Err(
                        "VERITRA_NOTIFY_GITHUB_ALERT_LABEL must be letters, digits, - or _".into(),
                    );
                }
                Some(GitHubConfig {
                    api: sources::checked_base(
                        &env("VERITRA_NOTIFY_GITHUB_API")
                            .unwrap_or_else(|| "https://api.github.com".into()),
                    )
                    .map_err(str::to_owned)?,
                    repo,
                    token,
                    alert_label: label,
                    health_issue: match env("VERITRA_NOTIFY_GITHUB_HEALTH_ISSUE") {
                        None => None,
                        Some(raw) => Some(raw.parse().map_err(|_| {
                            "VERITRA_NOTIFY_GITHUB_HEALTH_ISSUE must be a number".to_owned()
                        })?),
                    },
                    oncall_author: env("VERITRA_NOTIFY_GITHUB_ONCALL_AUTHOR")
                        .unwrap_or_else(|| "github-actions[bot]".into()),
                })
            }
            (None, None) => None,
            _ => {
                return Err(
                    "GitHub needs VERITRA_NOTIFY_GITHUB_REPO and VERITRA_NOTIFY_GITHUB_TOKEN_FILE"
                        .into(),
                )
            }
        };
        let healthchecks = match secret_file("VERITRA_NOTIFY_HEALTHCHECKS_KEY_FILE")? {
            Some(key) => Some((
                sources::checked_base(
                    &env("VERITRA_NOTIFY_HEALTHCHECKS_API")
                        .unwrap_or_else(|| "https://healthchecks.io".into()),
                )
                .map_err(str::to_owned)?,
                key,
            )),
            None => None,
        };
        Ok(Self {
            server,
            state_dir: PathBuf::from(required("VERITRA_NOTIFY_STATE_DIR")?),
            key_file: PathBuf::from(required("VERITRA_NOTIFY_STATE_KEY_FILE")?),
            conversation: env("VERITRA_NOTIFY_CONVERSATION"),
            poll: Duration::from_secs(number("VERITRA_NOTIFY_POLL_SECONDS", 60, 5, 3600)?),
            max_per_window: number("VERITRA_NOTIFY_MAX_PER_WINDOW", 10, 2, 100)? as usize,
            health_addr,
            deadman,
            grafana,
            github,
            healthchecks,
        })
    }

    fn store(&self) -> Result<Store, SdkError> {
        Store::open(&self.state_dir, StateKey::read_file(&self.key_file)?)
    }
}

fn main() -> ExitCode {
    // The gate first: an unreviewed build, explicitly accepted, or nothing.
    if !veritra_sdk::gate_open() {
        eprintln!("veritra-notify: refused: this build has no unreviewed-demo gate (D05/D20); it cannot run");
        return ExitCode::from(EXIT_REFUSED);
    }
    if env("VERITRA_NOTIFY_ACCEPT_UNREVIEWED").as_deref() != Some("1") {
        eprintln!("veritra-notify: refused: set VERITRA_NOTIFY_ACCEPT_UNREVIEWED=1 to run this unreviewed build");
        return ExitCode::from(EXIT_REFUSED);
    }
    eprintln!("{}", veritra_sdk::UNREVIEWED_NOTICE);
    let mut args = std::env::args().skip(1);
    let command = args.next().unwrap_or_default();
    let rest: Vec<String> = args.collect();
    // The owner's offline commands: no server, no state, no configuration.
    let offline = match command.as_str() {
        "owner-key" => Some(owner_key()),
        "retire" => Some(retire(rest.first().map(String::as_str))),
        _ => None,
    };
    if let Some(result) = offline {
        return match result {
            Ok(()) => ExitCode::SUCCESS,
            Err(message) => {
                eprintln!("veritra-notify: {command}: {message}");
                ExitCode::from(EXIT_CONFIG)
            }
        };
    }
    let config = match Config::load() {
        Ok(config) => config,
        Err(message) => {
            eprintln!("veritra-notify: config: {message}");
            return ExitCode::from(EXIT_CONFIG);
        }
    };
    let result = match command.as_str() {
        "enrol" => enrol(&config),
        "status" => status(&config),
        "send" => send(&config),
        "run" => run(&config, rest.iter().any(|a| a == "--once")),
        _ => {
            eprintln!("veritra-notify: usage: veritra-notify enrol|status|run [--once]|send|owner-key|retire <account id>");
            return ExitCode::from(EXIT_CONFIG);
        }
    };
    match result {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            log("fatal", &[("error", &error_kind(&error))]);
            ExitCode::from(match error {
                SdkError::Unauthorized | SdkError::Unavailable | SdkError::Rejected { .. } => {
                    EXIT_REFUSED
                }
                SdkError::StateRollback
                | SdkError::Locked
                | SdkError::Storage
                | SdkError::Crypto => EXIT_STATE,
                SdkError::SyncStopped | SdkError::RecoveryRequired => EXIT_STOPPED,
                _ => 1,
            })
        }
    }
}

fn error_kind(error: &SdkError) -> String {
    match error {
        SdkError::Rejected { status, code } => format!("rejected:{status}:{code}"),
        other => format!("{other:?}")
            .split(['(', ' ', '{'])
            .next()
            .unwrap_or("error")
            .to_owned(),
    }
}

/// Makes an owner key. Run it on the owner's own machine, not the bot's.
fn owner_key() -> Result<(), String> {
    let key = OwnerKey::generate();
    println!(
        "{}",
        serde_json::json!({ "owner_secret": key.secret_hex(), "owner_public": key.public_hex() })
    );
    Ok(())
}

/// Signs the retirement of `account`'s list, read as JSON from stdin, with
/// the owner secret, and prints the body for `POST .../retire`.
fn retire(account: Option<&str>) -> Result<(), String> {
    let account = account.ok_or("usage: veritra-notify retire <account id>")?;
    let secret = secret_file("VERITRA_NOTIFY_OWNER_SECRET_FILE")?
        .ok_or("VERITRA_NOTIFY_OWNER_SECRET_FILE is not set")?;
    let key = OwnerKey::from_secret_hex(&secret).map_err(|e| e.to_string())?;
    let mut raw = String::new();
    std::io::stdin()
        .take(32 * 1024 * 1024)
        .read_to_string(&mut raw)
        .map_err(|_| "stdin is not the server's device-list answer")?;
    let page: serde_json::Value =
        serde_json::from_str(&raw).map_err(|_| "stdin is not the server's device-list answer")?;
    let statement = key
        .retire(account, &page, now() * 1000)
        .map_err(|e| e.to_string())?;
    println!(
        "{}",
        serde_json::json!({ "device_list": veritra_sdk::owner::encode(&statement) })
    );
    Ok(())
}

fn enrol(config: &Config) -> Result<(), SdkError> {
    // Named in the bot's signed list for good, so it is asked for up front.
    let owner_key = owner::parse_public_hex(env("VERITRA_NOTIFY_OWNER_KEY").as_deref().ok_or(
        SdkError::InvalidArgument("VERITRA_NOTIFY_OWNER_KEY is not set (veritra-notify owner-key)"),
    )?)?;
    let code = secret_file("VERITRA_NOTIFY_ENROLLMENT_CODE_FILE")
        .map_err(|_| {
            SdkError::InvalidArgument("VERITRA_NOTIFY_ENROLLMENT_CODE_FILE cannot be read")
        })?
        .ok_or(SdkError::InvalidArgument(
            "VERITRA_NOTIFY_ENROLLMENT_CODE_FILE is not set",
        ))?;
    let session = Session::register_service(
        Client::new(config.server.clone()),
        config.store()?,
        &code,
        "veritra-notify",
        SCOPES.iter().map(|s| (*s).to_owned()).collect(),
        Some(owner_key),
    )?;
    log(
        "enrolled",
        &[
            ("account_id", &session.account_id()),
            ("device_id", &session.device_id()),
        ],
    );
    println!(
        "{}",
        serde_json::json!({ "account_id": session.account_id(), "device_id": session.device_id() })
    );
    Ok(())
}

/// Opens the session and signs in. A rate-limited or failed sign-in (a crash
/// loop, a server restart) is retried with the server's `Retry-After`, a few
/// times, before giving up; the state lock is held only while trying.
fn open(config: &Config) -> Result<Session, SdkError> {
    let mut attempt = 0;
    loop {
        match Session::resume(Client::new(config.server.clone()), config.store()?, None) {
            Err(error @ (SdkError::RateLimited { .. } | SdkError::Network { retryable: true }))
                if attempt < 6 =>
            {
                let wait = match error {
                    SdkError::RateLimited {
                        retry_after_seconds,
                    } => retry_after_seconds.min(120),
                    _ => 5 << attempt.min(4),
                };
                log(
                    "sign_in_retry",
                    &[("error", &error_kind(&error)), ("wait_seconds", &wait)],
                );
                std::thread::sleep(Duration::from_secs(wait));
                attempt += 1;
            }
            other => return other,
        }
    }
}

fn status(config: &Config) -> Result<(), SdkError> {
    let mut session = open(config)?;
    session.sync()?;
    let conversations: Vec<serde_json::Value> = session
        .joined_conversations()
        .into_iter()
        .map(|id| {
            let number = session.safety_number(&id).unwrap_or_default();
            serde_json::json!({ "conversation_id": id, "safety_number": number })
        })
        .collect();
    println!(
        "{}",
        serde_json::json!({
            "account_id": session.account_id(),
            "device_id": session.device_id(),
            "conversations": conversations,
        })
    );
    Ok(())
}

fn conversation(config: &Config, session: &Session) -> Option<String> {
    let joined = session.joined_conversations();
    match &config.conversation {
        Some(id) => joined.into_iter().find(|c| c == id),
        None if joined.len() == 1 => joined.into_iter().next(),
        None => None,
    }
}

fn send(config: &Config) -> Result<(), SdkError> {
    let mut raw = String::new();
    std::io::stdin()
        .take(64 * 1024)
        .read_to_string(&mut raw)
        .map_err(|_| SdkError::InvalidArgument("stdin is not UTF-8 text"))?;
    let text = guard::truncate(&guard::clean(&raw), guard::MAX_CHARS);
    if text.is_empty() {
        return Err(SdkError::InvalidArgument("nothing to send"));
    }
    let mut session = open(config)?;
    session.sync()?;
    let conv = conversation(config, &session).ok_or(SdkError::InvalidArgument(
        "no single conversation to send to",
    ))?;
    let action = session.send_text(&conv, &text)?;
    log(
        "sent",
        &[
            ("conversation_id", &conv),
            ("action_id", &action),
            ("pending", &session.outbox_len()),
        ],
    );
    Ok(())
}

fn serve_health(
    addr: SocketAddr,
    last_ok: Arc<AtomicU64>,
    stale_after: u64,
) -> Result<(), SdkError> {
    let listener = TcpListener::bind(addr)
        .map_err(|_| SdkError::InvalidArgument("cannot bind VERITRA_NOTIFY_HEALTH_ADDR"))?;
    std::thread::spawn(move || {
        for stream in listener.incoming().flatten() {
            let mut stream = stream;
            let _ = stream.set_read_timeout(Some(Duration::from_secs(2)));
            let mut request = [0u8; 1024];
            let n = stream.read(&mut request).unwrap_or(0);
            let line = String::from_utf8_lossy(&request[..n]);
            let healthy = now().saturating_sub(last_ok.load(Ordering::Relaxed)) <= stale_after;
            let response = if line.starts_with("GET /healthz ") {
                if healthy {
                    "HTTP/1.1 200 OK\r\nContent-Length: 3\r\nConnection: close\r\n\r\nok\n"
                } else {
                    "HTTP/1.1 503 Service Unavailable\r\nContent-Length: 6\r\nConnection: close\r\n\r\nstale\n"
                }
            } else {
                "HTTP/1.1 404 Not Found\r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
            };
            let _ = stream.write_all(response.as_bytes());
        }
    });
    Ok(())
}

fn run(config: &Config, once: bool) -> Result<(), SdkError> {
    let mut session = open(config)?;
    log(
        "started",
        &[
            ("account_id", &session.account_id()),
            ("device_id", &session.device_id()),
        ],
    );
    let last_ok = Arc::new(AtomicU64::new(now()));
    if let Some(addr) = config.health_addr {
        serve_health(addr, last_ok.clone(), config.poll.as_secs() * 3 + 60)?;
    }
    let http = Http::new();
    loop {
        match cycle(config, &mut session, &http) {
            Ok(healthy) => {
                if healthy {
                    last_ok.store(now(), Ordering::Relaxed);
                    if let Some(url) = &config.deadman {
                        if !http.ping(url) {
                            log("deadman_ping_failed", &[]);
                        }
                    }
                }
            }
            // A transient failure: try again next cycle; Healthchecks notices
            // if it keeps failing (no ping).
            // So does a full outbox: every cycle first delivers from it.
            Err(
                error @ (SdkError::Network { .. }
                | SdkError::RateLimited { .. }
                | SdkError::OutboxFull),
            ) => {
                log("cycle_failed", &[("error", &error_kind(&error))]);
            }
            // The next cycle finds the conversation paused and says so.
            Err(SdkError::Rejected { code, .. }) if code == CONVERSATION_PAUSED => {
                log("cycle_failed", &[("error", &code)]);
            }
            Err(error) => return Err(error),
        }
        if once {
            return Ok(());
        }
        std::thread::sleep(config.poll);
    }
}

/// One cycle. Ok(true) when everything due was delivered.
fn cycle(config: &Config, session: &mut Session, http: &Http) -> Result<bool, SdkError> {
    let report = session.sync()?;
    if report.events > 0 || report.paused_conversations > 0 {
        log(
            "synced",
            &[
                ("events", &report.events),
                ("welcomes", &report.welcomes),
                ("commits", &report.commits),
                ("ignored_texts", &report.texts_received),
                ("paused", &report.paused_conversations),
            ],
        );
    }
    let Some(conv) = conversation(config, session) else {
        // Not added yet (setup) is healthy. A conversation the bot was in
        // and lost (paused under I33, or the configured one gone) is not: it
        // cannot alert, so no dead-man ping and /healthz turns 503.
        let paused = session.paused_conversations().len();
        // Joined somewhere but not where it should post (several and none
        // configured, or not the configured one) is a lost state too.
        let lost = paused > 0 || !session.joined_conversations().is_empty();
        log(
            if lost {
                "cannot_alert"
            } else {
                "waiting_for_conversation"
            },
            &[
                ("joined", &session.joined_conversations().len()),
                ("paused", &paused),
            ],
        );
        return Ok(!lost && session.outbox_len() == 0);
    };
    let mut guard_state = GuardState::from_bytes(&session.host_data());
    let mut notices: Vec<Notice> = Vec::new();
    let mut complete: Vec<&str> = Vec::new();
    let mut failed: Vec<&str> = Vec::new();
    let mut take = |name: &'static str,
                    read: Option<Vec<Notice>>,
                    state: &mut GuardState,
                    baseline_first: bool| match read {
        Some(list) => {
            if baseline_first && !state.baselined.contains(name) {
                state.baseline(name, &list);
            } else {
                notices.extend(list);
            }
            complete.push(name);
        }
        None => failed.push(name),
    };
    if let Some((url, token)) = &config.grafana {
        take(
            "grafana",
            sources::grafana(http, url, token),
            &mut guard_state,
            false,
        );
    }
    if let Some(gh) = &config.github {
        let client = sources::GitHub {
            api: &gh.api,
            repo: &gh.repo,
            token: &gh.token,
            alert_label: &gh.alert_label,
            health_issue: gh.health_issue,
            oncall_author: &gh.oncall_author,
        };
        take(
            "github-issue",
            client.alert_issues(http),
            &mut guard_state,
            false,
        );
        take(
            "github-comment",
            client.health_comments(http),
            &mut guard_state,
            true,
        );
        take(
            "github-pr",
            client.oncall_pulls(http),
            &mut guard_state,
            false,
        );
    }
    if let Some((api, key)) = &config.healthchecks {
        take(
            "healthchecks",
            sources::healthchecks(http, api, key),
            &mut guard_state,
            false,
        );
    }
    let outgoing = guard_state.plan(&notices, &complete, now(), config.max_per_window);
    let bytes = guard_state.to_bytes();
    if outgoing.is_empty() {
        if bytes != session.host_data() {
            session.set_host_data(bytes)?;
        }
    } else {
        let texts: Vec<&str> = outgoing.iter().map(|o| o.text.as_str()).collect();
        // The guard state commits with the queued messages, or not at all
        // (then the same notices are planned again next cycle).
        session.send_texts_with(&conv, &texts, Some(bytes))?;
    }
    for source in &failed {
        log("source_failed", &[("source", source)]);
    }
    log(
        "cycle",
        &[
            ("notices", &notices.len()),
            ("queued", &outgoing.len()),
            ("pending", &session.outbox_len()),
            ("firing", &guard_state.firing_count()),
            ("failed_sources", &failed.len()),
        ],
    );
    // Healthy only when everything went out and every configured source was
    // read: a source that keeps failing (an expired token, say) must stop
    // the dead-man ping and age /healthz, or its alerts would be lost
    // silently.
    Ok(session.outbox_len() == 0 && failed.is_empty())
}
