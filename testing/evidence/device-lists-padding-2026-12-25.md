# Device-list checks, message padding, key-package limit (2026-12-25)

Checked on Linux (Go 1.27.5, Rust 1.94.0, Flutter 3.44.0) with the native
crypto library built from the same tree. The first table names what each test
did with the earlier code in place; the second section says which of its tests
were run that way.

| Change | Test | With the earlier code |
|---|---|---|
| A late message counts only for the device that sent it | `mls.rs` `a_late_message_never_counts_as_a_device_added_again`, `a_late_message_is_judged_by_the_key_its_sender_had` | The late message was read |
| A list check answers with the stored pin | `device_list_freshness_test.dart`, group "an answer that arrives after a newer check" | 3 cases failed |
| Adds are judged again inside the native queue | `l1_native_gate_test.dart`, "an add that waited in the queue is checked again" | Both cases failed |
| A recovery version is kept until it is stored | `l1_app_state_lists_test.dart`, the typed-key recovery cases | 3 cases failed |
| Encrypted push bodies have one length | `unifiedpush_test.go` `TestEncryptedPushBodiesHaveOneLength` | 159 and 181 bytes, not 4,096 |
| All other accounts together take 40 key packages a day, and each keeps its share | `key_package_claim_limit_test.go` `TestKeyPackageClaimTotalLeavesEveryAccountItsShare` | 50 of 50 taken (first version of the test, before the share existed) |
| A queued message waits while another store opens the file | `encrypted_local_store_test.dart`, same name | The two overlapped |

- Padding: the app and the SDK read `testing/vectors/vap-padding-v1.json`. Both
  also still read the shorter padding that earlier builds sent.
- The sometimes failing test "concurrent stores do not lose outbox writes" did
  not fail in 60 runs of the earlier code here. The overlap was found by reading
  the code, and the test above shows it every time. That it caused the earlier
  failures is likely, not proven.
- Not run: phones, Windows and macOS.

## After the second review (2026-12-26)

An independent review of the first version (4105bc2a) asked for changes, and a
second look at those (79ae74ad) for a few more. The tests for them:

| Change | Test |
|---|---|
| A removal keeps the late messages of members who stay | `mls.rs` `a_removal_keeps_the_late_messages_of_members_who_stay` |
| A device that returns with its old key does not revive old messages | `mls.rs` `a_device_added_again_with_its_old_key_does_not_revive_old_messages` |
| A low key-package supply is shared out | `key_package_claim_limit_test.go` `TestALowKeyPackageSupplyIsSharedOut`, `key_package_exhaustion_test.go` `TestTargetedKeyPackageLowSupplyIsKeptForOthers` |
| The app publishes more when the server says the supply is low | `app_state_catch_up_followups_test.dart`, "a low key-package supply is topped up" |
| A removal does not wait for the random part of the fallback | `mls_reconcile_fallback_test.dart`, "a removal does not wait for the spread" |
| The claim limits are checked against each other | `limits_test.go` `TestKeyPackageClaimLimitRelations` |
| The refills after a low-supply hint are capped at 10 a day, across a restart | `app_state_catch_up_followups_test.dart`, "a server that always says low gets a capped supply" |
| Additions keep their waiting time when the removals go first | `mls_reconcile_fallback_test.dart`, "additions keep their first time when the removals go first" |

- The last two were also run on 79ae74ad and failed there.
- The three `mls.rs` tests about a device added again were also run with the
  signature-key check and the drop of its past epochs switched off, and failed.
- The others in this section were run on the new code only.
