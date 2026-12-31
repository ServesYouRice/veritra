# SDK state: one record per group (2026-12-31)

Part B (B1 to B5) of
[`PQ-research-padding-sdk-state.md`](../../docs/designs/PQ-research-padding-sdk-state.md).
Checked on Linux (Rust 1.94.0).

## Sizes

`cargo test --locked --release --test sdk_state_sizes -- --include-ignored --nocapture`
in `crypto/rust`: a member that joined by Welcome and applied two updates, so
both past epochs are kept. "One file" is the old format, which stores no value
over 4 MiB.

| Devices | Sealed group record (bytes) | One file |
|---|---|---|
| 2 | 153,220 | sealed |
| 10 | 684,995 | sealed |
| 100 | 6,291,433 | sealed |
| 128 | 8,020,417 | sealed |
| 132 | 8,291,101 | **refused** |
| 256 | 15,956,433 | refused |

The records stay within 48 KB + 63 KB for each device, which the test holds
(with a tenth to spare). The core's limit for one group record is 128 MiB with
64 MiB for one value, unchanged.

## What the tests show

| Claim | Test (`sdk/core`) |
|---|---|
| A group of 140 devices is joined, stored and read after a restart; the old format refuses the same group | `a_group_of_140_devices_is_stored` |
| An invitation to a group of 140 devices that is over the store's limit pauses that conversation only; the ones before and after it join and decrypt, now and after a restart | `a_group_too_large_to_store_pauses_only_its_conversation` (the test sets the limit to 400 KB; the core's own is about 2,000 devices) |
| A commit that grows a stored group past the limit does the same | the same test |
| A refused Welcome or commit leaves nothing half done in the next save | `a_refused_commit_pauses_and_the_session_still_saves` |
| Stopped before any single write, the directory opens as the old state or the new one, whole | `a_crash_at_any_write_leaves_the_old_or_the_new_state` |
| `state.sealed` is moved once, survives a crash at any write of the move, and is refused if put back | `the_one_file_format_is_moved_once_and_then_refused` |
| One record rolled back, missing or swapped is refused | `an_older_missing_or_swapped_record_is_refused` |
| A step rewrites only the record that changed | `a_save_writes_only_the_records_that_changed` |
| Outbox and inbox keep to 8 MiB each as stored | `the_outbox_has_a_byte_budget`, `the_inbox_drops_the_oldest_beyond_its_byte_budget` |
