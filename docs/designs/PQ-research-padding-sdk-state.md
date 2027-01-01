# PQ research: message-size padding and the SDK state cap

Status: research note for D146 (Opus, 2026-12-07). Two parts, each with
the recommendation first, then the evidence and a plan. Steps A1 to A3 of
part A are built since 2026-12-25; A4 is not. Steps B1 to B5 of part B are
built since 2026-12-31 (`sdk/core/src/store.rs`,
[evidence](../../testing/evidence/2026-12-31-sdk-per-group-state.md)), with
two differences: the core's root is the only index of the records, and their
file names are keyed hashes and their contents are sealed once more, so the
directory names no conversation. B6 is
open. "Today" below means
2026-12-07. **(unverified)** marks what could not be checked from this machine.

---

## Part A. Message-size padding (D146: "pad, not accept")

### Recommendation

Most of the padding already exists (L2-1, ABI 23; D60-D63). PQ changes
the numbers, not the design. Change two things, tidy two more, and say
plainly what padding cannot hide.

| Class | Today | Recommended | Where | Cost at PQ sizes |
|---|---|---|---|---|
| Application messages (text, reactions, receipts, edits, control payloads) | `VAP1` padded to 256-byte steps, inside a 256-padded MLS `PrivateMessage` | **One rule: at least 1,024 bytes, then Padmé, rounded up to 256.** No wire change: receivers already accept any 256-multiple up to 64 KiB | App (`app_payload.dart`) and SDK (`payload.rs`), the same rule and one shared vector | A typical message goes from 5,438 to 5,950 bytes on the wire (+9.4 %). Above 4 KiB at most +6 %. Worst case +20 % over unpadded, only for the smallest payloads |
| Commits | 256-byte steps (MLS `padding_size`) | **The L2 bucket rule (256-byte steps to 4 KiB, then powers of two to 8 MiB)**, set per commit through `padding_size` | Core (`stage_commit_with_record`), sender only, no ABI or wire change | +16 % to +79 % on commit bytes (table below). Commits are rare next to messages. Lowest priority |
| Welcomes, key packages | L2 buckets (power of two; key packages all 16 KiB) | **Keep** | Core | none new |
| Attachments | Signal's 1.05 buckets (manifest v2) | **Keep** | App | at most 5 % |
| K1 backups, K2 transfers | Own buckets | **Keep** | Core | none new |
| Sealed-sender posts | As application messages | **Same rule as application messages.** The 1 KiB floor also hides the per-sender count of franking designations (about 70 bytes per pinned owner) | App | as above |
| Device lists (L1), roster lists (D28), commit AAD | Plaintext the server reads by design | **Do not pad**: the server already knows the content | none | none |
| Push payloads | Web Push padded to 4 KiB by webpush-go; our own RFC 8291 path unpadded | **Pad the RFC 8291 path to the same fixed record**, so the two notification modes look the same to the push service | Server (`unifiedpush.go`) | none that matters |
| C7 `history_sync` | Exact size, on purpose | **Leave until C7 decides** (open conflict, `docs/crypto.md` "L2 padding") | none | none |

Not recommended:

- **Hiding signed control payloads among short texts.** Since D145 a C7
  history change (`VAP1` 6,656 bytes) and a C4 signed leave notice carry an
  ML-DSA-87 signature, so they are about 11.6 KB on the wire against
  5.4-6.0 KB for ordinary messages. Hiding them would need a floor near
  8 KiB, which roughly doubles every message (+50 % or more). Under the
  rule above they share sizes with long texts instead. They are rare, and
  the server learns of most of them from the commit that follows.
- **Powers of two for application messages.** Seven sizes in total, but up
  to +50 % at 20 KB payloads and +87 % in the worst case, for messages that
  are already hidden among long texts.

### What padding does not hide (stated limits)

- **Timing and counts.** When each message is sent, how many messages per
  conversation, bursts while someone types (D60 typing indicators are MLS
  messages: equal sizes, visible rhythm), when read receipts follow
  delivery, and when membership changes.
- **Message kind against the server.** Commits, Welcomes, key packages,
  sealed posts and ordinary messages use different routes, so the server
  knows the kind whatever the size. A network observer can tell commits
  (20 KB or more) from messages (about 6 KB) by size.
- **Roster.** The D28 bundle lists who was added and removed, and the
  Welcome shows how many recipients it has.
- **Attachment counts.** Attachment references travel beside the
  ciphertext (`docs/crypto.md` "Message size").
- **C7 channel count.** `history_sync` is P(N) + 4,687 + 5,308·N bytes.
- **The network path, while app TLS is classical** (D146: transport TLS is
  still open). Padding aimed at a network observer protects only while TLS
  holds. A harvest-now attacker who later breaks classical TLS sees what
  the server sees. Padding inside MLS (application messages, Welcomes, key
  packages) is the part that also protects against the server.
- **App against SDK.** If the SDK pads differently from the app, a bot's
  messages stand out by size. Both must change together.

### Evidence

**What is padded today.**

- `VAP1`: 8-byte header, next 256-byte multiple, random fill
  (`mobile/lib/crypto/app_payload.dart:13-14`, `:476-484`, `:489-505`).
  Receivers check only that the length is a multiple of 256, at least 256
  and at most 64 KiB, and that the inner length fits (`:516-519`; SDK
  `sdk/core/src/payload.rs:307-317`). A sender may pad further: the
  `paddedLength` path already does that for C7 (`app_payload.dart:486-497`).
- MLS: every group uses `padding_size(256)` and the pure-ciphertext wire
  format, so commits are `PrivateMessage`s too (`crypto/rust/src/mls.rs:68`,
  `:1550`; `docs/crypto.md:375-388`).
- L2 buckets for key packages and Welcomes: `crypto/rust/src/l2.rs:25-41`,
  rule and edge cases in `docs/crypto.md:390-438`, vector
  `testing/vectors/l2-padding-v1.json`.
- Attachments: Signal's `PaddingInputStream.getPaddedSize` buckets
  (`docs/crypto.md:3655-3700`).
- Push: two fixed generic payloads (`server/internal/push/push.go:263-277`).
  webpush-go v1.4.0 pads every payload to the 4,096-byte record
  (`webpush.go:182-185` in the module cache). Our own RFC 8291 encryption
  appends only the 0x02 delimiter (`server/internal/push/unifiedpush.go:248`).
  FCM and APNs read the payload in clear anyway, so padding there changes
  nothing.

**PQ sizes (measured on this branch).** An application message costs
4,924 to 4,927 bytes over its plaintext: one 4,627-byte ML-DSA-87
signature plus framing (`docs/crypto.md:1442-1443`,
`crypto/rust/tests/d145_pq_sizes.rs:205-230`). Because OpenMLS pads
`content || auth || tag` (`openmls-0.10.0-rc.1/src/framing/private_message.rs:365-371`)
and `VAP1` is already a 256-multiple, the wire size is `VAP1 + 4,926`
bytes. An empty franked text is 268 bytes of JSON (server ids are a
prefix plus 32 hex characters, `server/internal/domain/types.go:414-420`),
so every message is at least 512 bytes of `VAP1` today. Texts up to about
236 UTF-8 bytes stay at 512, up to about 492 at 768, up to about 748 at
1,024.

Schemes compared over every `VAP1` length up to 64 KiB (wire = `VAP1` +
4,926):

| Scheme | Distinct sizes | Worst overhead over unpadded | Typical (300-byte payload) vs today | 20 KB payload vs today |
|---|---|---|---|---|
| Today, 256-byte steps | 256 | 4.9 % | 0 | 0 |
| Floor 512, then Padmé | 79 | 10.0 % | 0 | +1.0 % |
| **Floor 1,024, then Padmé** | **77** | **20.4 %** | **+9.4 %** | **+1.0 %** |
| Floor 2,048, then Padmé | 73 | 41.1 % | +28.2 % | +1.0 % |
| Floor 1,024, then powers of two | 7 | 86.9 % | +9.4 % | +49.9 % |

The floor is what merges ordinary traffic (short and medium texts,
reactions, receipts, edits, profile keys, designations) into one size.
Before PQ a 1 KiB floor would have cost about 2x on a short message (312
bytes of framing). With the 4.9 KB signature floor it costs 9.4 %, which
is why it is worth doing now.

Commits under the L2 rule, from the D145 table (`docs/crypto.md:1432-1441`):

| Commit | Bytes now | L2 bucket | Extra |
|---|---|---|---|
| Update, 2 members | 20,287 | 32,768 | +62 % |
| Update, 10 | 36,671 | 65,536 | +79 % |
| Update, 100 | 190,015 | 262,144 | +38 % |
| Update, 256 | 450,879 | 524,288 | +16 % |
| Bulk add, 10 | 152,383 | 262,144 | +72 % |
| Bulk add, 100 | 1,627,199 | 2,097,152 | +29 % |

Padmé on commits would cost at most 6 % but hides almost nothing: an
update commit grows about 1.7 KB per leaf, and Padmé's step at 190 KB is
4 KB, about two leaves. Only power-of-two buckets hide group size (to
within 2x). The server already knows the roster, so this mostly protects
against network observers.

**Per-commit padding in OpenMLS.** `padding_size` is group configuration,
but `MlsGroup::set_configuration` changes it at run time
(`openmls-0.10.0-rc.1/src/group/mls_group/mod.rs:338-339`, sync under
`maybe_async`). With `padding_size = P` and `content + auth + tag ≤ P`,
the ciphertext is exactly `P` bytes. So: stage, measure the header, set
`P = bucket − header − length prefix`, stage again, then set 256 again.
`stage_commit_with_record` already stages twice for the Welcome pad
(`docs/crypto.md:417-430`). **(unverified: needs a spike; the extra stage
consumes one handshake generation, as the Welcome restage already does.)**
Receivers need nothing new: MLS padding is part of every `PrivateMessage`.
**(unverified: that OpenMLS refuses non-zero padding on receive; RFC 9420
requires zero padding.)**

**Established practice.**

- Padmé (Nikitin, Barman, Lueks, Underwood, Hubaux, Ford, PoPETs 2019(4)):
  leaks O(log log M) bits, like powers of two, with overhead of at most
  12 % that shrinks as sizes grow.
  <https://petsymposium.org/popets/2019/popets-2019-0056.php>,
  <https://arxiv.org/abs/1806.03160>. Rule: `E = ⌊log2 L⌋`,
  `S = ⌊log2 E⌋ + 1`, clear the low `E − S` bits rounding up.
- Signal message bodies: a 0x80 terminator, then a multiple of 160 bytes
  (TextSecure `PushTransportDetails`; seen here only through a third-party
  port that cites it, so **(unverified)** for today's Signal clients).
  <https://github.com/signalapp/TextSecure/blob/master/libtextsecure/src/main/java/org/whispersystems/textsecure/internal/push/PushTransportDetails.java>
- Signal attachments: `max(541, ⌊1.05^⌈log1.05 n⌉⌋)`, 14.2 buckets per
  doubling, about as fine as Padmé's 16 at these sizes. That is the reason
  to keep them.
- MLS: RFC 9420 gives `PrivateMessageContent` a zero-filled `padding`
  field and leaves the amount to the application (section 6.3.1, from
  memory: rfc-editor.org was not reachable from this session, so
  **(unverified)**). <https://www.rfc-editor.org/rfc/rfc9420.html>.
  OpenMLS exposes only a fixed multiple (`padding_size`). The mls-rs
  library has a step-function padding mode (search result only,
  **(unverified)**).

### Plan (each step one reviewable PR)

| # | Step | Done when | Route |
|---|---|---|---|
| A1 | **Application-message rule.** `vapPaddedLength(n) = max(1024, roundUp256(padme(8 + n)))`, capped at 64 KiB, in `app_payload.dart` (`_frame`, keep `framedLength` meaning "smallest legal") and `sdk/core/src/payload.rs` (`frame`). Vector `testing/vectors/vap-padding-v1.json` (edges 0, 1,016, 1,017, 4,096, 4,097, 8,192, 65,528), read by Dart and the SDK. Regenerate SDK VAP vectors whose sizes change. C7 `history_sync` keeps its exact `paddedLength` | Dart and SDK tests agree on the vector; an old-rule receiver test decodes a new-rule payload; `scripts/test`, `scripts/lint` | Opus review (wire-adjacent, two implementations) |
| A2 | **Push.** Pad the RFC 8291 record in `encryptRFC8291` to webpush-go's fixed length; a test that both modes give equal ciphertext lengths | Go test | Sonnet |
| A3 | **Docs.** `docs/crypto.md` "L2 padding" gains the new rule, the PQ numbers above and the limits list; `docs/security-review.md` gets the stated limits | Docs reviewed | Sonnet |
| A4 | **Commits (optional, last).** Per-commit `padding_size` to the L2 bucket in `stage_commit_with_record`; a Rust test that add, remove and update commits land on buckets at 2, 10 and 100 members and still process; `d145_pq_sizes.rs` numbers updated | Rust tests; live demo commit sizes are bucket values | Opus review (MLS staging) |

No ABI, migration or local schema change in A1-A3. A4 changes only
how the core stages commits.

---

## Part B. The SDK whole-state cap (32 MiB)

### Recommendation

**Do not raise the cap. Move the SDK to the per-group sealed records the
app already uses (D70 format 4), and add byte budgets to the SDK's own
state.** The core already has everything needed (`seal_changes`,
`RestoreLoader`, `migrate_v3`), so this is an SDK storage change, not a
crypto change.

The cap that bites first is **not** the 32 MiB total. It is format 3's
**4 MiB per stored value**: an SDK device that joins one group of **about
130 devices** can no longer save. Measured: 128 leaves seal; 132 leaves
are refused, because OpenMLS stores the whole ratchet tree as one JSON
value (4.27 MB at 132 leaves). D146 bounds groups by a per-account device
cap (default 10, `server/internal/config/limits.go:56`), not a leaf cap,
so 30 people with 4-5 devices each already get there. When a save fails,
the session poisons itself (`sdk/core/src/session.rs:593-605`). It then
restarts from before the Welcome, so it most likely fails the same way
again **(unverified: reasoning, not run)**.

Why format 4 rather than a bigger format 3:

- **Write cost.** Format 3 rewrites and fsyncs the whole state on every
  event (`sdk/core/src/store.rs:243-285`). At the 32 MiB cap that is 32 MB
  per received message; with a raised cap, more. Format 4 rewrites only
  the group that changed, plus a small root.
- **Limits.** Format 4 allows 64 MiB per value and 128 MiB per group, with
  no total (`crypto/rust/src/mls/records.rs:50-63`): about 2,000 leaves per
  group, and as many groups as the root holds (200,000 entries).
- **One format.** The app left format 3 for D70. Keeping it only for the
  SDK keeps a second, less tested sealing path (format 3 already refuses
  some state, `crypto/rust/src/mls/state.rs:36-39`).
- **Errors.** Format 4 reports an oversized group as
  `SealError::RecordLimit { kind, id }` with nothing sealed
  (`records.rs:107-114`), so the SDK can pause that one conversation (as
  under I33) instead of poisoning the whole session.

Leaving the cap as it is with a "measured margin" is not an option: the
margin is one group of about 130 devices.

### Evidence: sizes from the code's structures

Measured with a scratch copy of this branch's core plus a probe that
lists each stored value (OpenMLS 0.10.0-rc.1, suite 0x0906, groups built
as the app builds them, two self-updates so both kept past epochs are
full, release build). The creator and a joined member come out within
0.1 %. The totals match `d145_pq_sizes.rs` ("largest sealed group record",
`docs/crypto.md:1434-1441`).

| Leaves | Ratchet tree value | Message secrets value | Group total | Format 3 (SDK) |
|---|---|---|---|---|
| 2 | 70 KB | 68 KB | 174 KB | OK |
| 10 | 344 KB | 313 KB | 710 KB | OK |
| 50 | 1.63 MB | 1.53 MB | 3.22 MB | OK |
| 100 | 3.24 MB | 3.04 MB | 6.35 MB | OK |
| 128 | 4.13 MB | 3.89 MB | 8.09 MB | OK |
| 132 | **4.27 MB** | 4.02 MB | 8.37 MB | **refused** (value > 4 MiB) |
| 256 | 8.23 MB | 7.77 MB | 16.08 MB | refused |

Other state: the device signer is 19 KB, and each held key package is
57.5 KB (its private keys, stored as JSON). The SDK holds about 3-30 key
packages: at least 3 a week, at most 10 per batch, kept 14 days plus one
day of grace (`session.rs:42-47`, `:967-1001`;
`crypto/rust/src/mls/records.rs:70`). That is 0.2-1.7 MB.

So the SDK's sealed MLS state is about:

```text
19 KB + 57.5 KB × key packages + Σ over groups (48 KB + 63 KB × leaves)
```

Per leaf: tree 32.4 KB + message secrets 30.4 KB. A leaf is 2,592 + 1,568
+ 4,627 bytes of key and signature material, and OpenMLS keeps the leaves
of the two past epochs (`max_past_epochs(2)`, `crypto/rust/src/mls.rs:1556`).
Each byte is stored as a JSON number (`MemoryStorage` uses `serde_json`,
`crypto/rust/src/mls/storage.rs:22-27`), which is the measured 3.4x
inflation below.

Against the format 3 caps (`crypto/rust/src/mls/state.rs:24-26`,
`:211-228`):

- **Per value 4 MiB:** at most about 130 leaves in any one group.
- **Total 32 MiB:** about 500 leaves summed over all groups. For example,
  about 190 two-device DMs, 45 groups of 10, or 5 groups of 100.
- **Whole file 40 MiB** (`sdk/core/src/store.rs:49`), which also holds the
  SDK's JSON state. Three parts are capped by count, not bytes
  (`session.rs:48-49`, `:1326`):
  - outbox: 1,000 entries. Since D145 every entry is at least about 7 KB
    of base64 ciphertext (it was under 1 KB), about 7 MB in all; up to
    about 93 KB each for a full 64 KiB payload, about 93 MB in all.
  - inbox: 10,000 texts of up to 16,384 UTF-16 units each.
  - host data: up to 4 MiB, about 5.6 MB as base64.

  Each of them alone can push the file past 40 MiB, and that also poisons
  the session.

**How fast real accounts get there.** The alert bot (D139) in a few team
channels of 20-40 people with 2-4 devices each holds 2.5-10 MB: fine on
size, but every event writes all of it. A bot in one community channel of
about 130 devices stops. A person client (`keep_inbox`) in 50 small groups
uses about 15 MB of MLS state plus its inbox. Those are the shapes the
owner's per-account device cap allows.

**Optional later saving, measured: a compact value codec.** Storing JSON
byte arrays as raw bytes inside the sealed record shrinks state 3.4x for
groups (6.35 MB to 1.87 MB at 100 leaves) and 3.2x for key packages. It
helps the app as much as the SDK, including how much each message writes.
It changes how every record is sealed (a core format change, Opus
designs), so it is a separate item, not part of this fix.

### Plan (each step one reviewable PR)

| # | Step | Done when | Route |
|---|---|---|---|
| B1 | **Stop the poisoning (small, first).** On a failed save after a Welcome or commit, restore the previous state, pause that conversation (I33 style, reported in `SyncReport.paused_conversations`) and carry on; a test with a group over the per-value cap | SDK test: a 140-leaf Welcome pauses one conversation and the session keeps syncing others | Opus review |
| B2 | **Byte budgets for SDK state.** Outbox ≤ 8 MiB of ciphertext (refuse a send beyond, as `MAX_OUTBOX` does), inbox ≤ 8 MiB (drop the oldest), host data stays 4 MiB, so the SDK JSON stays ≤ 24 MiB | Tests at each budget | Sonnet |
| B3 | **Format 4 store.** `state.root` = `"VSDK" ‖ u8 2 ‖ u64 generation ‖ u32 len ‖ ChangeSet.root ‖ nonce ‖ AES-256-GCM(sdk_key, SDK JSON, aad = header ‖ SHA-256(root))`, where the SDK JSON gains an index of `(kind, id, generation)`. Records go in `records/<kind>-<hex id>.<generation>`. Write order: new record files (fsync each, then the directory), then `state.root` by rename (the commit point), then `state.counter`, then delete files the index no longer names. Load: the index drives `RestoreLoader::begin/add/finish`; a missing or stale file fails closed, as today. A `RecordLimit` pauses that conversation (B1) | Crash tests: kill between each write and reopen; rollback of one record file or of the root refused; `scripts/test`, `scripts/lint` | **Opus designs** the file protocol (atomicity, rollback), then review |
| B4 | **Migration.** An existing `state.sealed` (format 3) goes through `MlsDevice::migrate_v3` (`records.rs:606`), is written as format 4, and only then is `state.sealed` removed; the counter carries over | Test: a format 3 directory from this branch opens, migrates once, and reopens | Opus review |
| B5 | **Evidence.** A `crypto/rust/tests` size test for the formula above (2, 10, 100, 132 leaves; per-value maxima), numbers in `testing/evidence/` and `docs/sdk.md` question 4 closed | Test and evidence file | Sonnet |
| B6 | **Later, separate:** the compact value codec (3.4x), for app and SDK | Own design | Opus designs |

No crypto ABI change (the SDK links the core as Rust); no server change.
The SDK state format version goes 1 → 2.

---

## Owner questions

None blocking. Two choices are the owner's if they want them:

1. **The application-message floor** (1,024 bytes recommended; 512 costs
   nothing but merges less, 2,048 costs +28 %).
2. **Whether to pad commits at all** (A4). It costs 16-79 % more commit
   bytes and mainly hides group size from network observers, since the
   server knows the roster anyway.
