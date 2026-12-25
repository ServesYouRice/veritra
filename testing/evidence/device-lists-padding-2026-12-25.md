# Device-list checks, message padding, key-package limit (2026-12-25)

Checked on Linux (Go 1.27.5, Rust 1.94.0, Flutter 3.44.0) with the native
crypto library built from the same tree. Each test below was also run with the
earlier code in place and failed there.

| Change | Test | With the earlier code |
|---|---|---|
| Past epochs end when a removal is merged | `mls.rs` `a_late_message_never_counts_as_a_device_added_again` | The late message was read |
| A list check answers with the stored pin | `device_list_freshness_test.dart`, group "an answer that arrives after a newer check" | 3 cases failed |
| Adds are judged again inside the native queue | `l1_native_gate_test.dart`, "an add that waited in the queue is checked again" | Both cases failed |
| A recovery version is kept until it is stored | `l1_app_state_lists_test.dart`, the typed-key recovery cases | 3 cases failed |
| Encrypted push bodies have one length | `unifiedpush_test.go` `TestEncryptedPushBodiesHaveOneLength` | 159 and 181 bytes, not 4,096 |
| All other accounts together take 40 key packages a day | `key_package_claim_limit_test.go` `TestDeviceKeyPackageClaimsAreCappedForAllAccountsTogether` | 50 of 50 taken |
| A queued message waits while another store opens the file | `encrypted_local_store_test.dart`, same name | The two overlapped |

- Padding: the app and the SDK read `testing/vectors/vap-padding-v1.json`. Both
  also still read the shorter padding that earlier builds sent.
- The sometimes failing test "concurrent stores do not lose outbox writes" did
  not fail in 60 runs of the earlier code here. The overlap was found by reading
  the code, and the test above shows it every time. That it caused the earlier
  failures is likely, not proven.
- Not run: phones, Windows, macOS, and a second review. These changes touch the
  MLS boundary, so they need one before they count as reviewed.
