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

Later the same day:

| Change | Test | Without the change |
|---|---|---|
| A person who left and was added back before the removal was committed is removed, added and reads again | `rejoin_live_e2e_test.dart` "left and added again before the removal was committed", "removed and added again before..."; `mls_departed_leaf_test.go` | Live tests failed; server tests failed |
| A phone that was connected while removed rejoins, twice in a row | `rejoin_live_e2e_test.dart` "removed and added again while online, twice"; `app_state_catch_up_test.dart` | Live test failed; the catch-up tests failed |
| A revocation its coordinator does not commit opens to every device of the group | `mls_departed_leaf_test.go`, `mls_reconcile_fallback_test.dart` | Both failed |
| Members' apps read the list of an account whose device is revoked | `l1_app_state_lists_test.dart` | Failed: the list stayed at version 1 |
| The block list is read again after a failure | `mls_self_update_test.dart` | Failed |
| A window lost to retention, a release on removal from a community, who may read a bot's list | `mls_rejoin_window_test.go`, `mls_revocation_stale_test.go`, `service_account_retire_test.go` | All failed |
| A retirement of another list identity, the block list after sign-out | `l1_owner_key_test.dart`, `app_state_session_test.dart` | Both failed |

- Not run: phones, Windows and macOS.
