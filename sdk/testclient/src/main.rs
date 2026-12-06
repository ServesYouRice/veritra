//! M3 acceptance client (docs/sdk.md §7): a person's device driven by
//! `mobile/test/sdk_demo_e2e_test.dart` against the demo server, to show the
//! Rust SDK and the Flutter demo client exchange messages. Test use only;
//! never built into a release.
//!
//! ```text
//! veritra-sdk-testclient <command> --server URL --state DIR --key FILE [options]
//!   register   --invite CODE --username NAME
//!   wait-joined --timeout SECONDS            prints the conversation id
//!   wait-text  --conversation ID --text TEXT --timeout SECONDS
//!   send       --conversation ID --text TEXT
//!   sync
//! ```
//!
//! The password comes from `VERITRA_TESTCLIENT_PASSWORD`, never an argument.
//! Output is one JSON line on stdout; errors go to stderr as a fixed message.

use std::collections::HashMap;
use std::path::PathBuf;
use std::process::ExitCode;
use std::time::{Duration, Instant};

use veritra_sdk::http::{Client, ServerUrl};
use veritra_sdk::session::Session;
use veritra_sdk::store::{StateKey, Store};
use veritra_sdk::SdkError;

fn main() -> ExitCode {
    eprintln!("{}", veritra_sdk::UNREVIEWED_NOTICE);
    match run() {
        Ok(line) => {
            println!("{line}");
            ExitCode::SUCCESS
        }
        Err(error) => {
            eprintln!("veritra-sdk-testclient: {error}");
            ExitCode::FAILURE
        }
    }
}

fn run() -> Result<String, SdkError> {
    let mut args = std::env::args().skip(1);
    let command = args
        .next()
        .ok_or(SdkError::InvalidArgument("missing command"))?;
    let mut options = HashMap::new();
    while let Some(flag) = args.next() {
        let name = flag
            .strip_prefix("--")
            .ok_or(SdkError::InvalidArgument("options are --name value"))?
            .to_owned();
        let value = args
            .next()
            .ok_or(SdkError::InvalidArgument("option without a value"))?;
        options.insert(name, value);
    }
    let get = |name: &str| {
        options
            .get(name)
            .cloned()
            .ok_or(SdkError::InvalidArgument("missing option"))
    };
    let server = ServerUrl::parse(&get("server")?)?;
    let state_dir = PathBuf::from(get("state")?);
    let key_path = PathBuf::from(get("key")?);
    if !key_path.exists() {
        // Test use only: a fresh random key for a fresh state directory.
        let mut key = [0u8; 32];
        veritra_sdk::payload::random_fill(&mut key);
        std::fs::write(&key_path, key).map_err(|_| SdkError::Storage)?;
    }
    let store = Store::open(&state_dir, StateKey::read_file(&key_path)?)?;
    let password = std::env::var("VERITRA_TESTCLIENT_PASSWORD").ok();
    let client = Client::new(server);
    let timeout = || -> Result<Duration, SdkError> {
        Ok(Duration::from_secs(get("timeout")?.parse().map_err(
            |_| SdkError::InvalidArgument("timeout must be seconds"),
        )?))
    };
    if command == "register" {
        let password = password.ok_or(SdkError::InvalidArgument(
            "VERITRA_TESTCLIENT_PASSWORD is not set",
        ))?;
        let session = Session::register_person(
            client,
            store,
            &get("invite")?,
            &get("username")?,
            &password,
            "SDK test client",
            true,
        )?;
        return Ok(format!(
            "{{\"account_id\":\"{}\",\"device_id\":\"{}\"}}",
            session.account_id(),
            session.device_id()
        ));
    }
    let mut session = Session::resume(client, store, password.as_deref())?;
    match command.as_str() {
        "sync" => {
            let report = session.sync()?;
            Ok(format!(
                "{{\"events\":{},\"texts\":{}}}",
                report.events, report.texts_received
            ))
        }
        "wait-joined" => {
            let deadline = Instant::now() + timeout()?;
            loop {
                session.sync()?;
                if let Some(id) = session.joined_conversations().into_iter().next() {
                    return Ok(serde_json::json!({ "conversation_id": id }).to_string());
                }
                if Instant::now() > deadline {
                    return Err(SdkError::Network { retryable: true });
                }
                std::thread::sleep(Duration::from_millis(300));
            }
        }
        "wait-text" => {
            let conversation = get("conversation")?;
            let text = get("text")?;
            let deadline = Instant::now() + timeout()?;
            loop {
                session.sync()?;
                if let Some(found) = session
                    .inbox()
                    .find(|m| m.conversation_id == conversation && m.text == text)
                {
                    return Ok(serde_json::json!({
                        "sender_account_id": found.sender_account_id,
                        "sender_device_id": found.sender_device_id,
                    })
                    .to_string());
                }
                if Instant::now() > deadline {
                    return Err(SdkError::Network { retryable: true });
                }
                std::thread::sleep(Duration::from_millis(300));
            }
        }
        "send" => {
            let conversation = get("conversation")?;
            session.sync()?;
            let action = session.send_text(&conversation, &get("text")?)?;
            if session.outbox_len() != 0 {
                return Err(SdkError::Network { retryable: true });
            }
            Ok(serde_json::json!({ "action_id": action }).to_string())
        }
        _ => Err(SdkError::InvalidArgument("unknown command")),
    }
}
