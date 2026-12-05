# Evidence: phase-3 SDK slice and the alert bot (D139)

Date: 2026-12-05.

Branch: `sdk-m6-m3`, which builds on the M1 commit `bea4b828` (`sdk-alert-bot`).

Machine: a Linux cloud container (Go 1.26.11, Rust 1.91.0, Flutter 3.44.0).

## What ran and passed

| Check | Command | Result |
|---|---|---|
| SDK lock drift, tests (gate closed and open), clippy, rustfmt | `sh scripts/check-sdk.sh test` and `sh scripts/check-sdk.sh lint` | pass |
| M1 vectors, Rust | `cargo test -p veritra_sdk --test vectors` | pass (3) |
| M1 vectors, Dart | `flutter test test/sdk_vectors_test.dart` | pass (39) |
| M6 signer vector | `cargo test --lib service_auth` in `crypto/rust` | pass (4) |
| Crypto core | `cargo test` in `crypto/rust` (M1 commit) | pass (298 + 2 + 5) |
| Go server | `go test ./...` (M1 commit; the M6 agent's run on its branch, plus `-race` on the touched packages) | pass |
| M3 acceptance | `flutter test test/sdk_demo_e2e_test.dart` against a real server binary, Rust test client built with the gate open | pass |
| M7 bot e2e | `flutter test test/notify_bot_e2e_test.dart` (same setup) | pass, about 61 s |
| Service label | `flutter test test/chat_details_person_first_test.dart` | pass |
| Bot unit and gate tests | `cargo test -p veritra_notify` (gate closed and open) | pass |
| Licence notices | `sh scripts/license-check.sh` | pass |
| Static bot binary | `cargo build --release --target x86_64-unknown-linux-musl -p veritra_notify --features unreviewed-demo` | builds: a static-pie ELF of 7.9 MB |

What the bot e2e run shows, against the real server:

1. **Enrolment.** The bot enrols as a service account the owner made. The
   enrolment code is read from a file. The bot signs in by challenge.
2. **No DMs.** A DM with the bot is refused.
3. **Joining.** The owner creates "Server alerts" with the bot. The bot runs
   as one long-lived process and joins through its Welcome.
4. **Each source once.** It relays a recorded Grafana alert, a GitHub
   `alert` issue and a Healthchecks "down" check, once each, through
   several more cycles.
   - Each message puts the severity first, then the service, then the line.
   - The hostile right-to-left override and the NUL are stripped.
5. **Liveness.** The dead-man URL is pinged, and `/healthz` answers 200.
6. **Label.** The roster marks the bot as a service.
7. **Storm.** A storm of 50 alerts arrives as at most N = 8 messages in the
   window, the first cycle's included, with exactly one summary.
8. **Revocation.** After the owner revokes the bot's device, the running bot
   exits with code 3. A restart is refused, and no message sent after the
   revocation reaches the owner.
9. **Logs.** The bot's stdout and stderr hold no source token, enrolment
   code or message text.

## Independent review and the final tree

An independent review of the whole slice found no blockers and six
should-fix items. All six are fixed, or documented where the fix needs a
design:

| # | Finding | Fix |
|---|---|---|
| 1 | Rejoin after a pause did not work; the bot looked healthy | Fixed |
| 2 | A failed seal left the session usable | The session is now poisoned |
| 3 | Deleting an owner left its bots in groups | Fixed |
| 4 | Guard state could grow without limit | Bounded |
| 5 | Challenge eviction could lock the bot out | Fixed |
| 6 | A revoked bot stays on its L1 list | Documented as a G25 residual |

Its nits are fixed too, apart from the WAL timing residual, which is
documented.

On the final tree (merge `e58320f4` plus the error-code mapping):

| Check | Result |
|---|---|
| Both e2e tests (M3 and M7) | pass, about 2 minutes |
| `go test ./...`, `go vet`, `gofmt` | pass |
| `scripts/lint.sh` | pass |
| SDK checks | pass |
| Licence check | pass |
| Full Flutter suite | 3,990 pass, 16 skipped, 2 fail: the two goldens below |

The suite first had a third failure, the API contract test. It required a
client mapping for the 12 new M6 error codes; those mappings were added and
the test now passes.

## What did not pass here, and why

`.claude/hooks/check.sh` cannot pass in this cloud session, for two reasons.
Neither comes from this change, and I have not worked around either.

1. **`rm` wrapper.** `scripts/ios-crypto-build-record_test.py`
   (`test_release_refuses_without_python3`) symlinks whatever `rm` is first
   on `PATH` into a bin directory with nothing else on it. In this session
   that `rm` is the harness's wrapper script, which needs a real `rm` it can
   no longer find. The test then sees `rm: command not found`. It fails the
   same way on the unchanged script.
2. **Golden drift.** `test/goldens/screens_golden_test.dart` fails
   `chats_wide_light.png` and `chats_wide_dark.png` by 0.20% (2,052 px). It
   fails the same way on the M1 commit, whose app code and golden tests are
   identical to `main`, so this predates the change. A date shown in the
   chat list is the likely cause.

Because of (1), `scripts/test.sh` stops early. Its later steps were run one
by one instead:

- Go tests: pass.
- Crypto core tests: pass.
- SDK checks: pass.
- The Flutter suite: everything passes except the two goldens above.
- `scripts/lint.sh`: passes.

The Docker image build was not run, because this container has no Docker
daemon. The CI job `notify-image` builds it without pushing.

## Release gate

- `pm_crypto_available()` still returns `PM_CRYPTO_UNAVAILABLE`, tested in
  `veritra_sdk::tests::the_core_gate_stays_closed`.
- `mobile/lib/main.dart` and `scripts/release-readiness.sh` are unchanged.
- `Sdk::open` refuses without the `unreviewed-demo` feature, which is off by
  default in every crate.
- `veritra-notify` refuses to start without that build feature and without
  `VERITRA_NOTIFY_ACCEPT_UNREVIEWED=1` (`sdk/notify/tests/gate.rs`).
- No image is pushed, and no release or tag was made.
