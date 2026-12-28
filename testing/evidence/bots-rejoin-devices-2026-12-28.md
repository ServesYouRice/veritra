# Bot retirement, rejoining a chat, key-package supply, live removals (2026-12-28)

Checked on Linux (Go 1.27.5, Rust 1.94.0, Flutter 3.44.0). The second column
says what the test did with the change taken out; "not run" means it was not
tried that way.

| Change | Test | Without the change |
|---|---|---|
| A retired bot list stays retired: over a pinned branch, reordered, repeated, after a restart | `crypto/rust/src/l1_owner_tests.rs`, `sdk/core` `owner` and `session` tests, `mobile/test/l1_owner_key_test.dart`, `server/internal/httpapi/service_account_retire_test.go` | Not run: the statement did not exist |
| Go, Rust and the app read the same retirement statement | `testing/vectors/l1-owner-key-v1.json` | Not run |
| A device added again is served the commits of its earlier membership, and no message of the time between | `server/internal/storage/mls_rejoin_window_test.go` | Only events after the second add were served |
| A phone that was offline while removed and added again reads and writes in the chat | `mobile/test/rejoin_live_e2e_test.dart` | Not run |
| A claim that leaves a device's supply low wakes that device | `key_package_exhaustion_test.go` `TestAClaimWakesADeviceWithALowSupply` | Failed: no frame |
| Account deletion, recovery and the sweep of unfinished device links announce the removals live | `revocation_pending_live_test.go` (two tests), `retention_drain_test.go` `TestRetentionSweepAnnouncesTheDevicesItRevokes` | All three failed |
| Leaving a chat holds no revocation open there, and releases nobody else's confirmation | `mls_revocation_stale_test.go`, the two "conversation" cases and `TestLeavingReleasesOnlyTheLeaversConfirmations` | All failed |
| A blocked sealed sender is not quoted after an offline start, nor announced before the block list is known | `chat_previews_test.dart` "a restart offline still hides a blocked sender", `desktop_shell_test.dart` "a sealed message stays quiet from a blocked sender..." | Both failed |

- Not run: phones, Windows and macOS.
