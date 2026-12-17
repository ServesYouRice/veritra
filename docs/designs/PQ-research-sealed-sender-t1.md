# PQ research: sealed sender T1 (epoch posting key from MLS)

**Status: design for package P9, 2026-12-07. No code yet.** Against
`crypto-pq` (PR #197) at `57a4c0dc`: crypto ABI 29, OpenMLS 0.10.0-rc.1,
suite 0x0906, server migration 0099, local schema 45. The owner chose T1
(D146); this note says how to build it. It needs the independent review
AGENTS.md asks for (protocol and credential area) before code lands, and the
crypto review (G25) before the sealed switch is turned on anywhere.

Marked **(unverified)**: claims not checked against code or a primary source
in this session. Hosts this session could not reach: `www.rfc-editor.org`,
`www.ietf.org`, `signal.org`, `blog.cloudflare.com`. RFC 9420 was read from
its source in `github.com/mlswg/mls-protocol` (`rfc9420.md`).

## 1. Recommendation

**Build T1, with eight changes to the sketch in PQ-non-MLS §5.** T1 is the
right call. It is the only option that needs no new primitive and no new
library, and it removes three dependencies (`voprf`, circl's `oprf`,
`go-ristretto`). It also removes two D123/D128 residuals: tagging an account
with its own key at first contact, and a removed member's leftover tokens.
Its security rests on the MLS key schedule, which suite 0x0906 already makes
post-quantum, plus HMAC-SHA256. Published systems that work this way:
Signal's one-to-one sealed sender also authorizes posts with a symmetric
secret that the server checks (§9). Signal's 2024 group send endorsements
solve a different problem, and they are classical.

Changes to the PQ-non-MLS §5 sketch:

1. **One writer per epoch key.** Only the accepted D28 commit bundle
   registers the key, in the same transaction that moves the epoch. The
   sketch's "any member may re-register" is dropped: the server cannot judge
   between two different values, and a second key in one epoch would let
   posts be told apart by key.
2. **Cut-off at the server's removal record, not only at the commit.** A
   sealed post is refused while the server's roster still lists a device the
   server wants removed: an account that left, a revoked or deleted device,
   or a pending revocation. This closes the window between "left" and "the
   removal commit landed". D68 already stops honest members from sending
   during that window, so they lose nothing. The removal commit then deletes
   every older key at once.
3. **The server checks the MLS header.** The post's `PrivateMessage` header
   must show this conversation's group id, the tagged epoch and content type
   `application`. Commits and proposals cannot go through the sealed route,
   the stored `mls_epoch` cannot steer the join filter, and copies made after
   a post expires work only while their epoch is still accepted (today's
   review low b gets smaller).
4. **A key check value (`kc`) for members.** The server returns `kc` with
   each commit and in the conversation status, so a member can tell when a
   committer registered a wrong key. It then sends identified at encrypt
   time instead of failing later.
5. **Grace for members who have not processed the latest commit yet.** The
   server accepts the current epoch, plus at most 2 earlier epochs for 10
   minutes after each was superseded, and never across a removal. This
   matches `max_past_epochs(2)` (`crypto/rust/src/mls.rs:1556`).
6. **No key for epoch 0.** At epoch 0 the creator is the only member, so
   nobody can send to anyone yet.
7. **Use the RFC 9420 exporter, not the draft "safe" exporter.** It is
   stable, it is what C7 and B6 use, and K_post goes to the server anyway, so
   forward secrecy of K_post buys nothing (§8.2).
8. **The tag also covers `frank_commit`.** The tag already binds the
   ciphertext, so it should bind the C6 commitment sent beside it too.

Rationing is per conversation (the owner accepted this), using three layers
and no account (§6). Under defaults, total capacity is today's: 200 posts per
member account per day, now pooled per conversation.

**Owner decisions (see §11):** (a) per-(address, conversation) rate counters
held in memory only, a new short-lived link between address and conversation
in server memory; (b) how the app shows sealed posts that cannot be
decrypted (anonymous junk); (c) optional, later: an admin switch per
conversation to turn sealed posting off. None of them blocks steps S1 to S3.

## 2. Construction

All integers are big-endian. `lp(x)` = `u16 len(x) || x`, with
`1 ≤ len ≤ 128` (the C7/B6 helper). `group_id` is the UTF-8 conversation id,
the same bytes as the MLS group id (`mobile/lib/crypto/native_crypto_service.dart:7403`).
`epoch` is the MLS epoch, which equals the server's
`conversation_mls_groups.epoch`: the server counts it from 0 at the creator
record and adds 1 per accepted commit, and that is the only place the epoch
changes (`server/internal/storage/mls_group_store.go:247,365`).

```text
K_post  = MLS-Exporter("veritra-l2-post-v1", lp(group_id) || u64 epoch, 32)
          RFC 9420 §8.5; suite 0x0906, so HKDF-SHA512 and SHA-512(context)

kc      = HMAC-SHA256(K_post, "veritra-l2-post-kc-v1" || lp(conversation_id) || u64 epoch)

tag_in  = "veritra-l2-post-mac-v1"
          || lp(conversation_id)
          || u64 epoch
          || lp(idempotency_key)            UTF-8 bytes, 22..128
          || SHA-256(ciphertext)            32 bytes; ciphertext = the MLSMessage bytes posted
          || u8 len(frank_commit) || frank_commit     len 0 or 32
tag     = HMAC-SHA256(K_post, tag_in)       32 bytes
```

- **Labels.** The exporter label is new and differs from `veritra-c7-rekey-v1`
  (`crypto/rust/src/c7.rs:11`) and `veritra-b6-media-v1`
  (`crypto/rust/src/b6.rs:16`). `DeriveSecret(exporter_secret, Label)`
  separates them, so K_post tells you nothing about the C7 history root,
  which is a confidentiality key. The two HMAC labels differ at byte 16,
  and neither is a prefix of the other.
- **Context.** This is the C7/B6 shape, `lp(group_id) || u64 epoch`. Group
  id and epoch are already bound through the group context in the key
  schedule; repeating them costs nothing and keeps one helper.
- **Where it runs.** K_post is derived only in Rust, through OpenMLS's
  `export_secret`: on the current epoch (`MlsGroup::export_secret`,
  `openmls-0.10.0-rc.1/src/group/mls_group/exporting.rs:116`) or on the
  device's own pending commit before it is merged
  (`StagedCommit::export_secret`, `.../staged_commit.rs:1224`, which C7
  already uses at `crypto/rust/src/mls.rs:851`). OpenMLS keeps the exporter
  secret only for the current epoch, so a device can compute K_post for its
  current epoch and its pending commit only. Tags are computed at encrypt
  time and stored with the outbox entry, so retries never need an old key.
- **Constant-time check.** The server compares tags with Go's `hmac.Equal`,
  which is `subtle.ConstantTimeCompare` (checked in the Go toolchain source,
  `crypto/hmac/hmac.go:59`). When no key matches, it runs the HMAC with a
  fixed dummy key, so an unknown conversation or epoch costs the same as a
  bad tag.
- **Sizes.** The post carries 8 + 32 bytes instead of today's 16 + 4 + 32 + 64.

## 3. Server

### 3.1 Schema (one new migration; the coordinator assigns the number, next free is 0100)

```sql
-- T1 replaces the POPRF tokens (D146). Nothing migrates (D55).
DROP TABLE IF EXISTS sealed_spent_tokens;
DROP TABLE IF EXISTS sealed_token_issuance;
DROP TABLE IF EXISTS sealed_sender_keys;
DELETE FROM sealed_message_envelopes;  -- posts paid with POPRF tokens; demo data reset

-- The posting key of each epoch a sealed post may use. Written only by the
-- accepted commit bundle that starts the epoch. Deleted when no longer
-- accepted. Holds a group-derived secret: whoever reads it can post junk
-- (never read) into that conversation until the row goes.
CREATE TABLE sealed_post_keys (
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  epoch INTEGER NOT NULL CHECK (epoch >= 1),
  post_key BLOB NOT NULL CHECK (length(post_key) = 32),
  superseded_at TEXT,                      -- NULL while current
  PRIMARY KEY (conversation_id, epoch)
) WITHOUT ROWID;
CREATE INDEX idx_sealed_post_keys_superseded ON sealed_post_keys(superseded_at)
  WHERE superseded_at IS NOT NULL;

-- kc of the epoch a commit starts, served with the commit; kept after the key goes.
ALTER TABLE conversation_mls_messages ADD COLUMN post_key_check BLOB
  CHECK (post_key_check IS NULL OR length(post_key_check) = 32);

-- Rolling per-conversation counts, one row per UTC hour (§6). The server can
-- already count sealed_message_envelopes rows, so this adds no information.
CREATE TABLE sealed_post_counts (
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  hour INTEGER NOT NULL CHECK (hour >= 0),  -- floor(unix_seconds / 3600)
  posts INTEGER NOT NULL CHECK (posts >= 0),
  bytes INTEGER NOT NULL CHECK (bytes >= 0),
  PRIMARY KEY (conversation_id, hour)
) WITHOUT ROWID;
```

`sealed_message_envelopes` and `sealed_capable_devices` (0091) stay as they
are. No column names a sender, and nothing records who registered a key: the
commit row already names its sender, as it does today.

### 3.2 Commit bundle (`POST /api/v1/conversations/{id}/mls/commits`)

- New field `post_key` (base64, exactly 32 bytes). It is **required when
  `commit` is present** and refused on the creator record (no commit, epoch
  0). A missing or wrong-length key gets 400 `invalid_input`.
- In the transaction that accepts the commit (`CreateMLSCommitBundle`, after
  the epoch update at `mls_group_store.go:365`), with `E` the new epoch:
  - removal bundle (`Removed` not empty, or `RevocationDeviceID` set):
    `DELETE FROM sealed_post_keys WHERE conversation_id = ?`;
  - otherwise: `UPDATE … SET superseded_at = now WHERE conversation_id = ? AND superseded_at IS NULL`,
    then `DELETE … WHERE conversation_id = ? AND epoch < E - 2`;
  - `INSERT sealed_post_keys(conversation_id, E, post_key, NULL)`, and write
    `post_key_check = kc` on the commit row (the server computes `kc` from
    the key).
- Idempotent retry: the stored commit's `post_key_check` must equal the kc of
  the retried `post_key`; otherwise 409 `idempotency_conflict`, as for
  different commit bytes.
- The `mls_message` JSON of a commit row gains `post_kc` (base64, may be
  absent). Nothing else changes; Welcomes do not carry it.

The key check is not proof: the server can show a correct `kc` and store a
wrong key. That is no stronger than refusing posts, which the server can
always do (§7).

### 3.3 Routes

| Route | Change |
|---|---|
| `GET /api/v1/sealed/key` | **Removed** |
| `POST /api/v1/sealed/conversations/{id}/tokens` | **Removed** |
| `GET /api/v1/sealed/conversations/{id}` (session, member) | `{eligible, epoch, post_kc, remaining}`: the issuance gate and eligibility as today, the server's current epoch, that epoch's kc (absent when there is no key) and the posts left in the rolling day. The app reads it on its foreground pass for every eligible conversation, never just before a send (the timing rule stays) |
| `POST /api/v1/sealed/messages` (no session) | Body: `token` is replaced by `"post": {"epoch": <u64>, "tag": <base64 32>}`. Other fields as today |

Checks on `POST /sealed/messages`, in order:

1. As today: no `Authorization` or cookie, disk check, JSON size, no
   plaintext keys, field shapes, `crypto_metadata` with only the five keys
   and `group_id` = conversation (`server/internal/httpapi/sealed_handlers.go:179-220`).
   New: `post.epoch` = `crypto_metadata.mls_epoch`, and the ciphertext header
   parses (§3.4) to this group id, this epoch and `content_type = 1`. Else
   400 `invalid_crypto_metadata`.
2. Transaction on the single writer. **Exact retry:** a sealed row with this
   (conversation, idempotency key) and identical ciphertext, metadata and
   `frank_commit` answers 200 with the stored envelope. This needs no tag:
   only members and the server know a key of at least 128 random bits
   together with the exact bytes. A lost reply therefore still resolves
   after the epoch's key is gone.
3. **Tag.** Load the accepted key for (conversation, epoch): the row exists
   and has `superseded_at IS NULL` or `superseded_at > now − grace`. With no
   key, use the dummy key. If `hmac.Equal` fails: 403 `sealed_post_refused`.
   An unknown conversation, an unknown or closed epoch and a bad tag all get
   this same answer, so the route reveals neither existence nor epoch to
   anyone without the key.
4. A row under this (conversation, key) with other bytes, or an identified
   envelope under the key (review H1): 409 `idempotency_conflict`.
5. **Removal pending** (only key holders get this far): 409
   `sealed_removal_pending` when

   ```sql
   EXISTS (SELECT 1 FROM conversation_mls_devices r
           WHERE r.conversation_id = ?1 AND r.removed_after_event_id IS NULL
             AND (NOT EXISTS (SELECT 1 FROM memberships m
                              WHERE m.conversation_id = r.conversation_id AND m.account_id = r.account_id)
                  OR NOT EXISTS (SELECT 1 FROM devices d WHERE d.id = r.device_id AND d.revoked_at IS NULL)))
   OR EXISTS (SELECT 1 FROM mls_revocations v WHERE v.conversation_id = ?1 AND v.state = 'pending')
   ```

   `conversation_mls_devices.device_id` has no foreign key
   (`server/migrations/0029_mls_group_membership.sql:19`), so rows outlive
   deleted devices. Only a commit sets `removed_after_event_id`
   (`mls_group_store.go:396`). The predicate is computed from roster state,
   so a new removal path cannot be missed.
6. Eligibility and the capable-devices gate as today
   (`server/internal/storage/sealed_sender_store.go:76,97`): 409
   `sealed_not_eligible`. As today, this answer proves nothing is stored
   under (conversation, key).
7. Rate limits (§6): 429 `sealed_rate_limited` with `Retry-After`. This also
   comes after the lookups, so nothing is stored.
8. Store, add to `sealed_post_counts`, write the sync event and push wakes;
   after the commit, the bare `sync.available` frame (unchanged).

Logging: never the tag, key, kc, ciphertext or body (AGENTS.md). The dummy
key is a per-process random value.

**Pruning** (an existing maintenance tick): delete `sealed_post_keys` rows
with `superseded_at < now − grace`, and `sealed_post_counts` rows older than
25 hours. Keys in a deleted conversation go by cascade.

**Config:** `PRIVATE_MESSENGER_SEALED_TOKENS_PER_DAY` is removed. New, all
with the defaults in §6: `PRIVATE_MESSENGER_SEALED_POSTS_PER_MEMBER_DAY`
(200), `PRIVATE_MESSENGER_SEALED_BYTES_PER_CONVERSATION_HOUR` (64 MiB),
`PRIVATE_MESSENGER_SEALED_EPOCH_GRACE` (10m, at most 1h).
`PRIVATE_MESSENGER_SEALED_SENDER` stays the switch.

### 3.4 Header parse (Go, `internal/mlswire`)

RFC 9420 §6 (`rfc9420.md:1457-1471`, `1636-1643`): `u16 version = 1`,
`u16 wire_format = 0x0002`, then `PrivateMessage { group_id<V>; u64 epoch;
u8 content_type; authenticated_data<V>; encrypted_sender_data<V>;
ciphertext<V> }`, with `<V>` as QUIC variable-length integers (the existing
`reader.vector()`, `server/internal/mlswire/keypackage.go:186`). Require the
whole buffer to be consumed and `content_type == 1`. The app pads before
MLS (`VAP1`), and the envelope ciphertext is the bare `MLSMessage`
(`docs/crypto.md`, "L2 padding"), so nothing has to be unwrapped first.

## 4. Crypto core (Rust)

New module `crypto/rust/src/l2_post.rs` with the constants and pure
functions of §2 (context, `kc`, `tag`), plus two FFI calls. The changed
ABI number is set by the coordinator (D145: one ABI number for the PQ
branch; if PR #197 has not merged, amend ABI 29 in place, as was done for
ABI 26).

```text
pm_crypto_group_l2_post_key(device, group_id, source: u8, out_epoch: *u64,
                            out_key: [32], out_kc: [32]) -> i32
  source 0 = current epoch (must be >= 1), 1 = this device's own pending commit
  (the new epoch). Refused (PM_CRYPTO_INVALID_STATE) for a call group
  (B6 marker), an inactive group, epoch 0, or source 1 with no own pending commit.

pm_crypto_group_l2_post_tag(device, group_id, conversation_id, idempotency_key,
                            ciphertext, frank_commit /* null or 32 */,
                            out_epoch: *u64, out_tag: [32]) -> i32
  Parses `ciphertext` as an MLSMessage PrivateMessage of this group, at the
  group's current epoch, content type application; else refused. Derives
  K_post inside and returns only the tag.
```

- K_post leaves the core only through `post_key`, and only to be sent to
  the server in a commit bundle. This is the second exporter output to leave
  the core (B6's derived media key was the first, `crypto/rust/src/b6.rs:1-9`).
  Note it in the review brief. The tag call never returns the key.
- Removed: `pm_crypto_l2_token_request`, `pm_crypto_l2_token_finalize`
  (`crypto/rust/src/ffi.rs:1784-1844`), `crypto/rust/src/l2_sealed.rs`,
  `l2_sealed_tests.rs`. The direct dependencies `voprf`, `rand_core` and
  `getrandom` go (`crypto/rust/Cargo.toml:35-40`; their only users are
  `ffi.rs:1806` and `l2_sealed*.rs`). Confirm afterwards with `cargo tree`
  that `hash2curve` and voprf's other dependencies are gone, and that
  `rand_core` and `getrandom` stay only through OpenMLS.
- `pm_crypto_group_decrypt_sealed` (ABI 23) is unchanged.

## 5. App

- **Commit upload.** After any stage call, and before the bundle is queued,
  call `post_key(source = 1)` and put `post_key` into `MlsCommitBundle`, its
  stored JSON and `toRequestJson` (`mobile/lib/core/api_client.dart:2460`).
  A re-staged commit gets a new key with its new idempotency key.
- **Key check.** After merging an incoming commit, compare
  `post_key(source = 0).kc` with the commit row's `post_kc`. On the
  foreground pass, compare it with the status route's `post_kc` for the
  current epoch too (this covers Welcome joiners, who never see the commit
  row). If they differ or `post_kc` is missing, record (conversation, epoch)
  as not sealable in a setting (no schema change). New sends in that epoch
  go identified, chosen at encrypt time as when no token is held today. The
  device may then make an ordinary self-update commit, within the server's
  self-update interval, which registers a correct key.
- **Encrypt** (`native_crypto_service.dart:3897`, where a token is taken
  today). Seal only if the conversation is eligible (status pass), its
  current epoch is sealable and the franking context loads, as today. After
  the MLS encrypt, in the same serialized turn, call `post_tag` and store
  `{epoch, tag}` in the outbox entry in place of the token.
- **Post replies:**
  - 200/201: as today.
  - 403 `sealed_post_refused`: nothing is stored under the key (step 2 came
    first). Run the MLS catch-up. If the group's epoch moved, re-encrypt the
    kept plaintext (`local_sealed_own_posts.fallback_json`) at the new epoch
    under the **same** idempotency key, record the new digest and post once
    more. If it did not move, mark the epoch not sealable and leave the
    entry waiting for the person's choice ("Send normally" / "Discard"), as
    after `sealed_not_eligible`.
  - 409 `sealed_removal_pending`: retryable. Wait until the D68 hold is
    released, then re-encrypt at the new epoch under the same key.
  - 409 `sealed_not_eligible`: as today.
  - 429 `sealed_rate_limited`: retry after `Retry-After`. If that is more
    than 60 s, also offer the choice (D128: the person decides; the server
    stored nothing).
  - 408/5xx/transport errors: as today.

  The invariant in `docs/crypto.md` still holds: an automatic re-encrypt is
  always sealed and under the same key, so at most one copy can be stored,
  and a late earlier attempt is still recognised by its digest.
- **Removed:** the token pass (`SealedSender._refresh/_fetch`), `SealedToken`,
  `SealedServerKey`, key pinning, `features/settings/sealed_key_screen.dart`
  and its Settings entry, the `ApiClient` key and token calls, the
  token-request/finalize bindings (`native_crypto_bindings.dart:618,1011-1015`),
  and the tests for them (`l2_sealed_key_screen_test.dart` and the token
  parts of the others).
- **Local schema** (next number from the coordinator, 46 after D145):
  `DROP TABLE local_sealed_tokens; DROP TABLE local_sealed_key_pins;`
  (`mobile/lib/storage/sealed_sender_sql.dart:132-152`). Drop queued outbox
  entries that carry a token (demo reset). Keep `local_sealed_own_posts`.

## 6. Rationing

There is no account on the route. The limits are:

| Layer | Key | Default | Where | Answer |
|---|---|---|---|---|
| General address budget (D39) | address | 240/min | existing limiter (`server/internal/app/app.go:1238`) | 429 (before any work) |
| Address and conversation | `HMAC(k_hour, address ‖ conversation_id)`, `k_hour` random per process, rotated hourly | 20 per minute (bucket of 20) and 300 per hour | **memory only**, never stored or logged | 429 `sealed_rate_limited` |
| Conversation burst | conversation | bucket of `30 + m`, refilled `30 + m` per minute (m = member accounts) | memory | 429 |
| Conversation day | conversation | `200 × m` posts in the last 24 hourly rows (rolling) | `sealed_post_counts` | 429 |
| Conversation bytes | conversation | 64 MiB per hour (D38's per-account hourly write cap, for the whole conversation) | `sealed_post_counts` | 429 |

All layers are charged only for a post that passed the tag check and is
about to be stored (step 7). Bad tags cost the attacker only the general
address budget and one HMAC.

**Abuse cases:**

| Case | What happens |
|---|---|
| One member floods with valid MLS messages | Receivers decrypt them, so every member sees who it is and can block or remove. The flooder's share is bounded by its address limits. When the conversation cap is hit, others wait or choose to send identified |
| One member floods with **junk** (valid tag, ciphertext that does not decrypt) | It cannot be attributed: receivers get undecryptable posts. Bounded by address limits (300/h per address) and the conversation caps. With many addresses, the member can use up the conversation's day. **New with T1** (today's tokens cap junk at 200 per account per day); owner decisions (b) and (c) |
| A removed member keeps the old key | Refused at step 5 from the moment the server records the removal (left, kicked, revoked or deleted). The removal commit deletes all older keys, and the new epoch's key comes from MLS secrets it does not have |
| Revoked device, before its revocation commit | Refused by the `mls_revocations` pending clause; then cut off as above. Today: up to about 72 h of leftover tokens |
| Removal the committer hides from the server (MLS removes, bundle does not say) | The server still counts the device as wanted, so it is not refused. Receivers reject its posts as `SenderRemoved` (`mls.rs:2754`). Accepted on past epochs for at most 10 min |
| Committer registers a wrong key | Sealed sending is unavailable in that epoch. Members detect it through `kc` and send identified. The commit's sender is known. The next commit (any self-update) fixes it |
| Server database leak | The thief can post junk into conversations while their keys are accepted (until the next commit plus 10 min). It reads nothing. Today: junk into any conversation for as long as the POPRF key lives |
| Replay of a captured request | Identical bytes get 200 with the stored row and add nothing |
| Tag moved to another post | The tag binds conversation, epoch, idempotency key, ciphertext hash and frank commit |
| Probing conversation ids | Every refusal before the key check is the same 403 after the same work. Ids are 128 random bits (`server/internal/domain/types.go:414`) |

**Receivers can add a per-sender limit.** MLS tells receivers who sent each
valid message, so the app could collapse a burst from one member without
the server learning anything. Optional, not in P9.

## 7. What the server learns: T1 compared with today

| Signal | POPRF today | T1 |
|---|---|---|
| Who asked for tokens for which conversation and day, and how many (a second batch means 32+ messages) | Learned | **Gone** (no issuance) |
| One account given its own key at first contact | Possible, not detected | **Impossible**: the key comes from MLS, not the server |
| Sender's anonymity set | Accounts that fetched tokens that day | Every device that holds the epoch: all current members. The tag is a deterministic function of the key every member shares, so even an unbounded server learns nothing about the sender from it |
| Epoch of each post, lagging senders | Already seen: `mls_epoch` metadata and the MLS header | Same; T1 adds nothing |
| Commit rate per group | Already known (D28) | Same |
| Which conversations are active | Known (the post names the conversation) | Same |
| Address and conversation together | Seen live at request time; per-address budget kept in memory | Seen live, plus an hourly, keyed, memory-only counter per (address, conversation): owner decision (a) |
| Group split by forking | n/a | A server that delivers different commits to different members (a fork) gives each side its own key and can tell the sides' posts apart. A fork also stops messages crossing between the sides, so members see it. Residual |
| IP and timing, typing, read state | As in `docs/crypto.md` "What still leaks" | Unchanged |

**Residuals that go away:** the issuance leak; first-contact key tagging;
leftover tokens; the day split; the key-pinning and changed-key screen.
**Residuals that stay:** IP and timing; the server forcing identified sends;
C2/C5/C7 conversations and attachments sent identified; posts that look the
same size. **New:** anonymous junk within the rationing caps (§6), and the
memory counter if the owner approves it.

## 8. Cryptographic checks

### 8.1 The exporter

RFC 9420 §8.5 (`rfc9420.md:3032-3054`): `MLS-Exporter(Label, Context, Length)
= ExpandWithLabel(DeriveSecret(exporter_secret, Label), "exported",
Hash(Context), Length)`. Applications SHOULD use a unique label. Exported
values "are bound to the group epoch from which the `exporter_secret` is
derived", and it is RECOMMENDED to "refresh those values after a Commit is
processed". T1 does both: one value per epoch, under its own label. OpenMLS
0.10 implements exactly this formula
(`openmls-0.10.0-rc.1/src/schedule/mod.rs:753-765`).

The derivation was checked by a third implementation, written for this note
(a Python script in this session's scratchpad, not committed; about 60 lines, easy to redo from §2). It passes all 35
exporter known-answer tests in the MLS working group's `key-schedule.json`,
across all seven RFC suites (SHA-256, SHA-384 and SHA-512). It produced the
seed vector in §10.

### 8.2 Why not the draft "safe" exporter

OpenMLS 0.10 has `safe_export_secret` (draft-ietf-mls-extensions, a
puncturable PRF keyed by component id) behind the `extensions-draft` feature
(`exporting.rs:142-200`, `staged_commit.rs:1200`), which this crate does not
enable (`crypto/rust/Cargo.toml:27`). It gives forward secrecy for an
exported value, and each component id can be evaluated only once per epoch
before the tree is punctured. T1 needs neither property: K_post is handed to
the server, and a member must derive the tag for many posts and after a
restart. Using the safe exporter would add a draft feature and persisted
puncture state, and protect nothing.

### 8.3 The window between a commit and the members processing it

The committer has K(E+1) before merging (pending export), and the server
stores it atomically with the commit. Members on E keep posting under K(E)
and are accepted for 10 minutes. Receivers that have merged E+1 still
decrypt those posts (`max_past_epochs(2)`). A member more than 2 epochs or
10 minutes behind gets 403, catches up, re-encrypts and posts again (§5).
There are no external commits (`mls.rs:936`), so every epoch change goes
through the D28 route and registers a key. Welcome joiners compute K for
their join epoch from their own group.

### 8.4 What K_post reveals

K_post is a PRF output of `exporter_secret` under its own label, which in
turn sits beside the encryption secret, not above it, in the key schedule
(RFC 9420 §8). Knowing it reveals no message key, no C7 root and no B6 media
key, under the standard assumption that HKDF is a PRF. It is an
authorization key, not a confidentiality key.

### 8.5 Post-quantum

The exporter runs HKDF-SHA512, the tag HMAC-SHA256 with a 256-bit key. A
quantum computer gives no shortcut against PRF or MAC forgery beyond generic
search, which stays at 2^128 or more. K_post is only as secret as the epoch,
and suite 0x0906 (ML-KEM-1024 and ML-DSA-87) protects the epoch.

## 9. Published approaches

| Approach | How it authorizes an unnamed sender | Post-quantum | Fit |
|---|---|---|---|
| **Signal sealed sender, one-to-one** | A 16-byte access key derived from the recipient's profile key (one AES-256 block, `derive_access_key` in libsignal `zkgroup/src/api/profiles/profile_key.rs`), registered with the server and compared with `MessageDigest.isEqual` (`Signal-Server …/auth/UnidentifiedAccessUtil.java`; constant time in current JDKs **(unverified)**). The sender is proved to the recipient by a server-signed certificate inside the encryption | The access check is symmetric, so yes; the sender certificate and profile-key handling are classical | **Closest to T1**: a symmetric secret shared by everyone allowed to post, which the server checks. T1 refreshes it every epoch and cuts it off at removal; Signal rotates the profile key, for example on block **(unverified)** |
| **Signal group send endorsements** (libsignal v0.42.0, 2024: "GroupSendEndorsement has been added, and GroupSendCredential has been removed") | The group server issues MACs over Ristretto points for each member's service-id ciphertext, with expiry at day granularity and keys rotated every 24 h. The sender combines its recipients' endorsements into a token, and the chat server checks it against the sum of the recipients' points (`rust/zkgroup/src/api/groups/group_send_endorsement.rs`, read through a fetch summary) | **No** (discrete log on ristretto255; forgeable, like our POPRF) | Solves another problem: proving to a server that does not know the group that the sender shares one with each recipient. Our server knows the conversation and fans out itself |
| **MLS working group** | No sealed-sender or anonymous-posting draft found (search only, `draft-ietf-mls-extensions-11` and earlier) **(unverified)**. The extensions draft adds the safe exporter (§8.2) and component ids | n/a | T1 uses only RFC 9420 |
| **Post-quantum anonymous credentials** | Policharla, Westerbaan, Faz-Hernández, Wood, "Post-Quantum Privacy Pass via Post-Quantum Anonymous Credentials" (ePrint 2023/414): zkDilithium plus STARKs, 85–175 KB tokens, 0.3–5 s to make one **(unverified: abstract only)**. Argo et al., ePrint 2024/131: lattice credentials under 80 KB **(unverified)**. Lattice blind signatures (tens of KB) **(unverified)**. Privacy Pass RFCs 9576–9578 and the ARC draft are classical **(unverified)** | On paper | Not deployable: not standardized, no audited Rust and Go libraries, tokens of tens to hundreds of KB. If per-member rationing is ever needed again, this is the place to look (a "T2-PQ") |

**Verdict.** T1 follows the access-key model that works in production, but
the key comes from MLS, which Signal's model cannot do. Nothing published
gives post-quantum per-member rationing with unlinkability at a usable size
today, and that is the only thing T1 gives up. The adjustments in §1 are the
changes to make.

## 10. Test vectors

New file `testing/vectors/l2-post-v1.json` (replaces `l2-sealed-v1.json`):

1. **Exporter step**: `exporter_secret` (64 bytes, SHA-512 suite), group id,
   epoch → `k_post`. Checked in Go by a test-only RFC 9420 `ExpandWithLabel`
   (crypto/hkdf, SHA-512). Also run that helper over the working group's
   `key-schedule.json` exporter cases first, if its licence allows vendoring
   **(unverified: licence not checked)**. In Rust, check a test-only helper
   against the same values; the live tests below tie OpenMLS to it.
2. **Tag and kc**: `k_post`, conversation id, epoch, idempotency key,
   ciphertext, frank commit (both 32 bytes and absent) → `tag_input`, `tag`,
   `kc`. Checked in Rust, Go and Dart (through FFI on a real group: the
   pure-function test entry, or the live test below).
3. **Header**: real `PrivateMessage` bytes from a Rust test group (accepted)
   and changed copies: wrong group, wrong epoch, `content_type` commit,
   `wire_format` public, trailing byte, short vector. Checked in Go
   (`mlswire`) and Rust (`post_tag` refusals).

Seed values, computed by the validated script in §8.1. The Rust and Go
builds must reproduce them; if either differs, find out why before going on:

```text
exporter_secret = 000102…3f (64 bytes, 0x00..0x3f)
group_id        = "conv_00112233445566778899aabbccddeeff", epoch = 7
context         = 0025636f6e765f3030313132323333343435353636373738383939616162626363646465656666 0000000000000007
k_post          = 57b98ecaae15436681da2b547630385f5e5c2fa5ab2c703172d7a44561abdb0f
k_post(epoch 8) = 0d59982656c1d6d5ae95f02a63dc14b3f8f6f0a3ef9527953fea6aeb0dae1ece
kc              = 262e7bf9f65475431b56f42e38098283f8ea2f326a3a3d1e637fbd01c304ac97
idempotency_key = "AAAAAAAAAAAAAAAAAAAAAA" (22)
ciphertext      = 000100026578616d706c652d707269766174652d6d657373616765 (tag step only)
frank_commit    = 11 × 32
tag             = 7b8a97128ade4c01a72c7aba5d079ab234e2aca3cd7ad5df88a93a8775c98a53
tag (no frank)  = 090c5a3e9c60ed6127873913cb61a3f776694adaa0fd8f009cdd8e64b6095a09
```

**Live tests (Rust, `mls.rs` tests):**
- two members of one group get the same `post_key` and `kc`;
- the committer's pending export equals the value after the merge on both sides;
- the key changes with every epoch;
- epoch 0 and call groups are refused;
- after its removal, the removed device has no group (D70 drop), so it
  cannot compute the new epoch's key;
- `post_tag` refuses a ciphertext from another epoch;
- the FFI stack check on the smallest thread stack (PQ-non-MLS §1 rule 5).

**Server tests:**
- forged tag, unknown conversation and expired epoch get the same 403 body;
- within the grace window: 201; after it, or 3 epochs back: 403;
- a removal commit closes older keys at once;
- 409 `sealed_removal_pending` for: account left (before the commit),
  revoked device, deleted account, pending revocation;
- header mismatch and a commit content type get 400;
- an exact retry gets 200 after the key is gone; a conflict gets 409 only
  with a valid tag;
- every 429 layer stores nothing and sends `Retry-After`;
- a bundle without `post_key` gets 400; a bundle retried with another
  `post_key` gets 409;
- no key, tag or kc appears in the logs.

**App tests:**
- `post_key` goes into the bundle and survives a restart from the outbox;
- a kc mismatch makes sends identified;
- 403 with an epoch change re-encrypts once under the same key;
- 403 without one waits for the choice;
- `sealed_removal_pending` waits for the D68 hold;
- schema bump drops the two tables;
- the existing resend-choice tests still pass.

## 11. Owner decisions

1. **(a) Address and conversation counters in memory** (§6): approve, or
   rely on the general address budget plus the conversation caps only. In
   that case one address can use up a conversation's day, and anonymous
   junk is bounded only by the conversation caps.
2. **(b) Undecryptable sealed posts**: today they are D54 placeholders. Should
   sealed ones be collapsed into one "N hidden messages couldn't be read"
   row, given that T1 lets a member post anonymous junk within the caps?
3. **(c) Later, optional**: a per-conversation "hidden sender off" switch for
   admins. Today the lever is C2 admins-only posting, which also limits who
   may post at all.
4. The rationing defaults (§6) are engineering defaults that can be changed
   in config; no decision needed unless the owner wants other numbers.

## 12. Step plan

| Step | Work | Done when |
|---|---|---|
| S1 | Rust: `l2_post.rs`, the two FFI calls, header check, removal of the token code and of `voprf`/`rand_core`/`getrandom`, vectors 1–3, live tests | `cargo test`, `cargo clippy`, `cargo audit`; vectors match §10 |
| S2 | Go: `sealedsender` rewritten (tag, kc, dummy key; POPRF removed), `mlswire` header parse, vector tests, `go mod tidy` (expected: `go-ristretto` leaves `go.mod`; circl stays for the ML-DSA cross-checks in tests) | `go test ./...`; `go.mod` diff shows only those changes |
| S3 | Server: migration, commit-bundle `post_key` and `post_kc`, the post route in the §3.3 order, status route, rate layers, pruning, config, removed routes and env var | server tests in §10 |
| S4 | App: bindings, bundle field, kc checks, outbox `{epoch, tag}`, reply handling, removal of token pass, key pin and screen, local schema bump | `flutter analyze`, app tests in §10 |
| S5 | Docs: `docs/crypto.md` (replace "Sealed sender with VOPRF tokens" and the token ABI; add a change log entry), `docs/operations.md` env vars, `THIRD_PARTY_NOTICES.md` (drop voprf, rand_core and circl's `oprf` use), counters in `STATE.md` (coordinator) | `scripts/test`, `scripts/lint` |
| S6 | Live on the demo server: sealed send and receive between two apps; a removed member is refused right after its removal (P9 "done when") | Evidence in `testing/evidence/` |

S1 and S2 can run in parallel; S3 needs S2; S4 needs S1 and S3. P9 needs
only the MLS suite (PQ-non-MLS §9). Franking (P8) is independent: the
sealed choice keeps needing a franking context, whichever form P8 gives it.

## 13. Evidence

Code (this tree):

- POPRF server key, epoch and checks: `server/internal/httpapi/sealed_handlers.go:22-31,63-89,179-268`.
- POPRF compare: `server/internal/sealedsender/sealedsender.go:222`.
- Eligibility and gate: `server/internal/storage/sealed_sender_store.go:76,97`.
- Tables: `server/migrations/0090_l2_sealed_tokens.sql`, `0091_l2_sealed_envelopes.sql`.
- D28 bundle: `server/internal/httpapi/mls_handlers.go:169-275`;
  `server/internal/storage/mls_group_store.go:154-420` (creator record at
  epoch 0 `:247`; the only epoch bump `:365`; removals are set only by a
  commit `:396`).
- Roster has no FK on device: `server/migrations/0029_mls_group_membership.sql:19-29`.
- Pending-change remove set: `mls_group_store.go:685-698`.
- D68 hold: `docs/crypto.md` "Member removal send hold".
- Address budgets: `server/internal/app/app.go:1238-1260`.
- Exporter uses: C7 `crypto/rust/src/mls.rs:840-866`, `c7.rs:278`;
  B6 `mls.rs:1083-1118`, `b6.rs:1-50`.
- `max_past_epochs(2)`: `mls.rs:1556`. No external commits: `mls.rs:936`.
  Removed sender refused on past epoch: `mls.rs:2754`.
- Token FFI: `crypto/rust/src/ffi.rs:1784-1844`. Deps: `crypto/rust/Cargo.toml:35-40`.
- Go modules: `server/go.mod:7,15`. circl's other users are tests only:
  `server/internal/devicesig/devicesig_test.go:11`, `b6vector_test.go:17`,
  `c4vector/leave_proof_test.go:13`.
- App: token use `mobile/lib/crypto/native_crypto_service.dart:3897`; bindings
  `native_crypto_bindings.dart:618,1011`; tables
  `mobile/lib/storage/sealed_sender_sql.dart:130-160`; schema
  `encrypted_database.dart:746`; commit upload `api_client.dart:2458-2482`.
- Group id = conversation id: `native_crypto_service.dart:7403`.
- Ids: `server/internal/domain/types.go:414`.

OpenMLS 0.10.0-rc.1 (local registry):

- `MlsGroup::export_secret`: `src/group/mls_group/exporting.rs:116`.
- `StagedCommit::export_secret`: `src/group/mls_group/staged_commit.rs:1224`.
- Formula: `src/schedule/mod.rs:753`.
- Safe exporter behind `extensions-draft`: `exporting.rs:142`, `staged_commit.rs:1200`.
- `pending_commit()`: `src/group/mls_group/mod.rs:469`.

Go toolchain: `crypto/hmac/hmac.go:59` (`Equal` = `subtle.ConstantTimeCompare`).

Sources:

- RFC 9420 source: https://github.com/mlswg/mls-protocol (`rfc9420.md`, Exporters §8.5, KDFLabel, PrivateMessage)
- MLS key-schedule test vectors: https://github.com/mlswg/mls-implementations (`test-vectors/key-schedule.json`, `test-vectors.md`)
- libsignal v0.42.0 release notes: https://github.com/signalapp/libsignal/releases/tag/v0.42.0
- Group send endorsements: https://github.com/signalapp/libsignal/blob/main/rust/zkgroup/src/api/groups/group_send_endorsement.rs
- Access key derivation: https://github.com/signalapp/libsignal/blob/main/rust/zkgroup/src/api/profiles/profile_key.rs
- Server access check: https://github.com/signalapp/Signal-Server/blob/main/service/src/main/java/org/whispersystems/textsecuregcm/auth/UnidentifiedAccessUtil.java
- Signal sealed sender (not reachable from this session): https://signal.org/blog/sealed-sender/
- PQ Privacy Pass: https://eprint.iacr.org/2023/414 ; lattice credentials: https://eprint.iacr.org/2024/131 ; https://eprint.iacr.org/2023/766
- MLS extensions draft (not reachable): https://datatracker.ietf.org/doc/html/draft-ietf-mls-extensions-11
