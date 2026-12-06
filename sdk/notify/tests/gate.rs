//! The bot refuses to start outside its unreviewed mode (D139, D05/D20):
//! without the unreviewed-demo build gate it never runs; with it, it still
//! refuses unless VERITRA_NOTIFY_ACCEPT_UNREVIEWED=1 is set. Both refusals
//! happen before any configuration, state or network is touched.

use std::process::Command;

fn run(accept: Option<&str>) -> (i32, String) {
    let mut command = Command::new(env!("CARGO_BIN_EXE_veritra-notify"));
    command.arg("run").env_clear();
    if let Some(value) = accept {
        command.env("VERITRA_NOTIFY_ACCEPT_UNREVIEWED", value);
    }
    let output = command.output().unwrap();
    (
        output.status.code().unwrap_or(-1),
        String::from_utf8_lossy(&output.stderr).into_owned(),
    )
}

#[test]
fn refuses_outside_unreviewed_mode() {
    let (code, stderr) = run(None);
    assert_eq!(code, 3, "{stderr}");
    assert!(stderr.contains("refused"), "{stderr}");
    let (code, stderr) = run(Some("yes"));
    assert_eq!(code, 3, "{stderr}");
    if veritra_sdk::gate_open() {
        // The gate is open in this build: accepted explicitly, the bot goes
        // on to its configuration, which is missing here.
        let (code, stderr) = run(Some("1"));
        assert_eq!(code, 2, "{stderr}");
        assert!(stderr.contains("UNREVIEWED BUILD"), "{stderr}");
    } else {
        let (code, stderr) = run(Some("1"));
        assert_eq!(code, 3, "{stderr}");
        assert!(stderr.contains("no unreviewed-demo gate"), "{stderr}");
    }
}
