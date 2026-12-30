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

After the second review:

| Change | Test | Without the change |
|---|---|---|
| A message pruned after it was read does not take the retry of a paused chat away | `app_state_catch_up_test.dart` "a message pruned since it was applied...", "a pruned event below the failure..." | both fail |
| An error of one chat's stream does not stop the others | `app_state_catch_up_test.dart` "a replay the server answers with 500", "with 503" | both fail; with only the counting left out, the first fails |
| A paused chat shows Retry and Leave also while it waits to be added again | `chat_sync_paused_test.dart` "a pause comes before..." | fails |
| Two people who came back get in again while everyone else is away | `rejoin_live_e2e_test.dart` "two came back...", `mls_departed_leaf_test.go`, `app_state_removal_hold_test.dart` | all three fail |
| A message held for a removal goes out after the sender is added again | the same live test, `app_state_removal_hold_test.dart` | the two tests in the second file fail; the live test stops before this step |
| A device let back in looks for changes that are still open in the chat | `app_state_session_test.dart` "a Welcome has the changes still open...", the same live test | both fail |
| The revocation fallback stays closed to devices that cannot commit; a list is read after a background pass | `mls_departed_leaf_test.go`, `l1_app_state_lists_test.dart` | both fail |

After the third review (2026-12-29):

| Change | Test | Without the change |
|---|---|---|
| The replay starts after the last MLS event, not after a later message | `app_state_catch_up_test.dart` "a commit withheld below a message read since..." | fails |
| After pruning, the server names where its stream goes on and the app starts there | `app_state_catch_up_test.dart` "the replay goes on after the pruned event...", `scoped_sync_handlers_test.go` `TestScopedSyncConversationExpiryIsScoped` | the app test fails; the server test asks for the new field |

A live test that failed once in CI (2026-12-29): `l1_restore_live_e2e_test.dart`.
A trace showed that after the restore the owner's app signed in again, but
judged its own device list by an answer from before the restore, up to a
minute old, and then had no reason to look again. The fault is older than this
change: the test hid it, because the contact used to need about a minute to
see a removed device, and now often sees it at once.

| Change | Test | Without the change |
|---|---|---|
| Signing in, and typing the password, ask the server for the account's own list anew | `l1_own_list_history_test.dart` "signing in asks the server again...", "typing the password asks..." | both fail |
| The same for an account that removed a device before, by password, by passkey and at a device refresh, with a slow server too | the same file, "signing in sends what was lost with an earlier removal...", "so does..." | four of six fail (all three with a slow list read, and the refresh without one) |
| A send refused a moment before, or a failed read of the devices, does not hold a sign-in back; nothing is sent after a sign-out or for another account | the same file, "signing in sends again what was refused...", "a sign-in whose device read fails...", "nothing is sent once..." | the first fails; the second fails without the cache reset; the last two guard the new call |
| A check that fails after an older list was seen is repeated within seconds | `device_list_freshness_test.dart` "a failed check does not hold back..." | fails |
| No version is signed on a list the newest check did not confirm | `l1_own_list_history_test.dart` "nothing is signed on a list the server has not confirmed" (sign-in, password and refresh, five speeds), "nor on a read that something else overtook...", "a person's change is not signed..." | three of the fifteen fail, and both others |
| Those who read the own list at once share a read | the same file, "those who read the own list at the same time..." | with the sharing alone left out: 28 reads, not 12 |
| A slow server is waited for after a failed check | `device_list_freshness_test.dart` "a slow server is waited for..." | fails |
| Nothing is sent when the app signs out or changes account while the server answers | `l1_own_list_history_test.dart` "nothing is sent once..." (0 to 350 ms after the sign-in) | four of sixteen fail |

Removing a device, made more reliable after that (2026-12-29), all in
`l1_own_list_history_test.dart`:

| Change | Test | Without the change |
|---|---|---|
| A read of the list that failed, a background one too, is made once more before an error is shown | "a removal goes through after one failed read...", "and after a background read that stalled...", "and after a failed read once the server got back..." | all three fail |
| A removal goes through while list alerts arrive; the read for an alert follows the removal | "and with alerts one after the other" (five speeds), "the read for an alert waits..." | four of five fail, three of five with only the second read; the other fails too |
| The same with one alert, at each of eight stages and at each time the pin is read | "a removal goes through while a list alert arrives", "and whichever step it lands on" | pass as well: they guard the new waiting |
| A read that was only overtaken asks to try again | "a read overtaken each time asks to try again" | fails |
| Messages that arrive while a removal waits for the list are kept and do not wait for it (2 and 12 seconds) | "messages are kept while a removal waits..." | both fail; at 12 seconds a message is missing |
| A removal signs nothing once the app is signed out or on another account | "a removal signs nothing once..." | both fail |

A sender whose list takes longer than 10 seconds to read (2026-12-29, the
owner's decision), in `l1_slow_list_test.dart` unless another file is named:

| Change | Test | Without the change |
|---|---|---|
| Such a sender is judged by the stored list, as when the read fails: a text, a sealed text, an edit, a reaction, a list alert and a call signal, each with a sender that is listed, removed, listed with an open alert, not listed, or without a stored list | "a slow read ends like a failed one" (30 cases), "with the real wait of 10 seconds" | the listed, removed and unlisted cases fail; the other two guard what stays |
| An open alert still counts | the same 30 cases | with the alert check left out, all six with an open alert fail |
| The stored list is read after the wait | "a conflict found during the wait counts" | fails |
| The member and direct-chat checks still apply | "the member and direct-chat checks still apply" | guards what stays |
| Only the sender is judged this way: sending, role changes, removals and adds to a private channel still wait | "sending still waits for the list", `c4_held_commits_native_test.dart` "after the wait only the sender...", "a role change and a removal wait...", `c3_private_membership_native_test.dart` "an add to a private channel waits..." | each fails when that judgment falls back as well |
| An offer read after its call expired does not ring | `b5_call_controller_test.dart` "an offer read after the call expired..." | passes as well: it was so before |

- Not run: phones, Windows and macOS.
