# PQ research: franking F1 and K2 on ML-KEM-1024

**Status: design for P8 (franking F1) and the K2 half of P5, 2026-12-07.**
Against `crypto-pq` at `57a4c0dc` (crypto ABI 29, L1 format 3, OpenMLS
0.10.0-rc.1, hpke-rs 0.8.1, ml-kem 0.3.4, Go 1.27.4). It answers D146
("franking F1; K2 on ML-KEM-1024 (supersedes D61); detail to be researched
before it is built"). No code changed. It needs the independent review that
AGENTS.md asks for protocol and credential changes before it lands, and
the coordinator assigns the counters (crypto ABI, migration, local schema).

Marked **(unverified)**: facts not checked against a primary source or the
code. The IETF and IACR sites could not be reached from this session (the
network refused `datatracker.ietf.org` and `www.ietf.org`), so draft text is
taken from the two implementations in the tree (hpke-rs 0.8.1, Go 1.27.4
`crypto/hpke`) and from search-result summaries.

## Recommendation

**F1, as sketched in PQ-non-MLS §4, is sound, and should be built with
these changes:**

1. Bind the full `SHA-256(pk_V)` (not only the 16-byte `kid`) in the bind
   record and in the HPKE `info` (PQ-non-MLS rule 3); `kid` stays the
   designation entry id.
2. Put the sender's account and device ids in the HPKE `info`, so the
   exported key belongs to one identity. A bind copied under another
   identity then gives a different key, which nobody can compute.
3. Make binds **immutable**. The device seals its key and the pending bind
   in its device record before it uploads, so a crash or a lost response
   never needs a second bind.
4. **The server verifies the bind signature** against the caller's listed
   key and accepts binds only from approved devices, and only for current
   instance-owner keys. An owner reads binds **per account**, and only for
   its own current key.
5. A missing or invalid bind reads **senderUnverified**, never
   **proofFailed**.
6. The tree is at **L1 format 3**, whose last section is the franking-key
   list. Removing it means **L1 format 4**, which needs a guard migration
   and a demo reset (owner point A). PQ-non-MLS §4 said "format 2", which no
   longer exists.
7. `x25519-dalek` stops being a direct dependency, but it **stays in the
   build**: hpke-rs-rust-crypto 0.8.0 needs it for DHKEM(X25519) and
   X-Wing.

No established messenger has a post-quantum designated-verifier franking
scheme to copy. Facebook's franking trusts the server, which sees the
sender. Signal has none. The academic schemes that also let a receiver
check a message would be provable to the moderator (AMF, Tyagi et al.),
but they are built on discrete logarithms, and Hecate needs the moderator
online to issue tokens. F1 keeps D129's properties with FIPS primitives
already in the tree. Its accepted gap is the same as D129's: a receiver
cannot check that a sealed message's tags are valid.

**K2:** use HPKE base mode with KEM 0x0042 ML-KEM-1024, KDF 0x0003
HKDF-SHA512 and AEAD 0x0002 AES-256-GCM, the MLS suite's own HPKE
configuration. The handoff header becomes `VHH2` and `MAX_HANDOFF` becomes
16 KiB. The transfer state stores the 32-byte `ikm`, not the 64-byte seed.
The link transcript, the enrollment proof (label `-v4`), the K2 control
frames (0x03), the server's `TransferPublicKey` check (1568 bytes) and its
16 KiB handoff limit change with it. hpke-rs (through the OpenMLS provider)
and Go `crypto/hpke` both support this suite with matching `DeriveKeyPair`.
No new dependency is needed.

---

## Part 1. Franking F1: specification

### 1.1 Notation and constants

```text
lp(x)     = u16 big-endian length || x; every id is 1..128 bytes
HPKE      = RFC 9180 base mode, suite (KEM 0x0042 ML-KEM-1024, KDF 0x0003
            HKDF-SHA512, AEAD 0x0002 AES-256-GCM); one suite constant shared
            with C6 VRP2, K1, K2 (crate::pq, P1)
pk_V      = an instance owner's C6 report public key: ML-KEM-1024 ek, 1568
            bytes, from its report seed (P5, VRP2 derivation)
sk_V      = its 64-byte decapsulation seed, derived inside Rust, never exported
sk_S/pk_S = the sender device's ML-DSA-87 credential key (the key its L1
            entry lists; 2592-byte public key), signing with empty context
vkh       = SHA-256(pk_V)                                   32 bytes
kid       = SHA-256("veritra-frank-dv-kid-v1" || pk_V)[0..16]   unchanged
```

| Label | Use |
|---|---|
| `veritra-frank-bind-v2` | HPKE `info` prefix |
| `veritra-frank-dv-v2 key` | HPKE exporter context |
| `veritra-frank-bind-v2-sig` | ML-DSA signing prefix of a bind |
| `veritra-frank-dv-v2` | tag label (was `-v1`) |
| `VFB1` | bind record magic |
| `VFD1` | device record section (replaces `VFK1`) |

### 1.2 Byte formats

```text
bind      = "VFB1" | u8 version = 1 | lp(account_id) | lp(device_id)
            | [32] vkh | [1568] enc
info      = "veritra-frank-bind-v2" | lp(account_id) | lp(device_id) | [32] vkh
(enc, ctx)= HPKE.SetupBaseS(pk_V, info)
K         = ctx.Export("veritra-frank-dv-v2 key", 32)
sig       = ML-DSA-87.Sign(sk_S, "veritra-frank-bind-v2-sig" | bind)   [4627]
statement = bind | sig
t         = HMAC-SHA256(K, "veritra-frank-dv-v2" | lp(conversation_id)
                           | lp(account_id) | lp(device_id) | kid | c)
entry     = kid | t                                     48 bytes (unchanged)
d         = 1..16 entries, kids strictly ascending; empty = plain form (unchanged)
```

- `c` is the 32-byte C6 commitment (`report::frank_commit`), unchanged.
- The whole bind is signed, not a hash of it, so the binding does not also
  rest on SHA-256's collision resistance. ML-DSA hashes the message with
  the public key's hash `tr` internally.
- Parsing is strict. The magic and version must match. Ids are 1 to 128
  bytes. `enc` is exactly 1568 bytes and the signature exactly 4627. No
  bytes may trail. Every ML-KEM ciphertext encoding is well formed, so
  `enc` has no other syntax check.
- Sizes: the bind is 1611 to 1865 bytes, and a **statement is 6238 to 6492
  bytes**.
- The wire form of `d` (`"frank":{"k":…,"d":…}`), the schema 43 columns and
  the report body v3 are unchanged.

### 1.3 Sender: device record section `VFD1`

This section replaces `VFK1` at the same position: last in the device
record, after the transfers and the held seed
(`crypto/rust/src/mls/records.rs:464-471`, `mls/list.rs:83-120`).

```text
section = "VFD1" | u8 version = 1 | u8 n (0..64)
          | n x ( [32] vkh | u8 state | body )      vkh strictly ascending
  state 1 pending  : [32] K | u16 len | statement (6238..6492)
  state 2 confirmed: [32] K
  state 3 refused  : (empty)
at most 16 entries in state 1
```

- K lives only in this section. It is held in `SecretVLBytes` and wiped
  when dropped. No function returns K, and the FFI never sees it.
- An entry is never deleted because its key stopped being a proof
  recipient: a recipient the person removes and later accepts again then
  needs no second bind. When the section would grow past 64 entries, the
  confirmed or refused entry least recently used by `designate` is dropped.
  The size is at most about 106 KiB (16 pending entries), well under
  `MAX_DEVICE_BYTES` (1 MiB, `records.rs:52`).
- A record without the section (a device made after this change, before
  its first bind) holds `n = 0`. A record holding `VFK1` is refused: the
  state is reset, nothing migrates.

### 1.4 Sender flow

The work runs in the **sealed preparation pass**. Today that is the token
pass (`app_state_device_list.dart:227`, `_sealedFrankContext`); after T1 it
is whatever pass replaces it (`PQ-research-sealed-sender-t1.md`). It never
runs on a send.

1. Read the owner keys as today (`_observeOwnerKeys`, unchanged, owner key
   watch). Check that this device is approved on its own verified list
   with its signing key (unchanged). **Change 7 and
   `_publishOwnFrankKey` go.**
2. `owner_keys` are the proof recipients (`OwnerProofPins.effective`, at
   most 16), now 1568 bytes each.
3. Call `pm_crypto_l2_frank_bind_prepare(handle, owner_keys)`. For each
   valid key without an entry, native code runs SetupBaseS and Export,
   signs, and stores the entry as **pending**. It returns the statements of
   every pending entry whose key is in `owner_keys`. The call changes the
   device state, so **the app seals the device record before any upload**.
4. Upload each statement with `PUT /api/v1/sealed/frank-binds`:
   - 201, or 200 (the same bytes were already stored):
     `bind_settle(vkh, stored)`, which makes the entry confirmed and drops
     the statement.
   - 409 `frank_bind_exists`: `bind_settle(vkh, refused)`. K is dropped
     and the owner is never tagged by this device.
   - Any other answer, or no answer: the entry stays pending and is
     retried on the next pass.
5. Once a day, or after any 409, read `GET /api/v1/sealed/frank-binds/mine`.
   For each confirmed entry whose vkh the server does not list, call
   `bind_settle(vkh, missing)`. That drops the entry, and the next prepare
   makes a new bind. This handles a server that lost rows (a restore from
   backup). Do this only when the GET succeeded.
6. Seal the record. `SealedFrankContext` keeps only `ownerKeys`
   (`listedKey` goes, `crypto_service.dart:517-541`).
7. On send: `pm_crypto_l2_frank_designate(handle, conversation_id, commit,
   owner_keys)`. It writes one entry for each owner key that has a
   **confirmed** entry and skips the rest. No confirmed key means the plain
   form, as today. The sealed key screen counts confirmed recipients
   ("provable to N owners").

Why persist before uploading: if a device uploaded and then crashed before
sealing K, the server would hold a bind whose K is lost. Binds are
immutable, so the device could never tag that owner again. Persisting
first means a retry sends the same bytes, which is idempotent.

Why binds are immutable: if a device could replace its bind, an owner
checking an older report would test its tags against the new key and read
**proofFailed**, which tells the person the sender lied. Immutability
costs only that rare refused state.

### 1.5 Crypto ABI

These replace `pm_crypto_l2_frank_public_key`, `pm_crypto_l2_frank_designate`
and `pm_crypto_l2_frank_dv_verify` (`crypto/rust/src/ffi.rs:1845,1871,1927`).

| Function | In | Out | Notes |
|---|---|---|---|
| `pm_crypto_l2_frank_bind_prepare(handle, owner_keys)` | n × 1568, 1 ≤ n ≤ 16 | `u16 count \| count × (u16 len \| statement)` | Changes state. A key that fails the ML-KEM encapsulation-key check (FIPS 203 §7.2; ml-kem `pke.rs:179-191`), or a repeated key, is skipped, never fatal. The ids are the device's own. Signs through the provider (ML-DSA-87, deterministic) |
| `pm_crypto_l2_frank_bind_settle(handle, vkh, outcome)` | 32 bytes; outcome 1 stored, 2 refused, 3 missing | none | Changes state. Stored is accepted only from pending; missing only from confirmed; anything else is `PM_CRYPTO_INVALID_ARGUMENT` |
| `pm_crypto_l2_frank_bind_state(handle)` | | `n × (vkh \| u8 state)` | Read only, for the screen and step 5 |
| `pm_crypto_l2_frank_designate(handle, conversation_id, commit, owner_keys)` | as today, keys 1568 bytes | `m × 48`, `m ≤ n` | No `listed_key` argument any more |
| `pm_crypto_l2_frank_dv_verify(seed, sender_signing_key, statement, conversation_id, account_id, device_id, commit, designation)` | key 2592 bytes, statement ≤ 6492 | u8 verdict | See 1.7 |

The verify call takes the seed and derives `(sk_V, pk_V)` inside Rust, as
today. It runs, in this order:

1. Parse `designation`. Malformed → 0.
2. Find this owner's `kid`. Absent → 2.
3. Parse the statement. It must name `account_id` and `device_id`, and its
   vkh must equal `SHA-256(pk_V)`. Then verify the signature with
   `sender_signing_key`. Any failure → 3.
4. Run `hpke_setup_receiver_and_export` → K, then recompute the tag and
   compare in constant time. Equal → 1, otherwise → 0.

Wrong id, seed or commitment lengths are `PM_CRYPTO_INVALID_ARGUMENT`, as
today. Every call that signs or verifies is tested on the smallest thread
stack the app uses (PQ-non-MLS §1 rule 5).

Provider calls (no new dependency): `OpenMlsCrypto::hpke_setup_sender_and_export`
and `hpke_setup_receiver_and_export` (`openmls_traits` 0.7.0-rc.1
`crypto.rs:131-151`), which `openmls_rust_crypto` implements over hpke-rs
base mode (`provider.rs:506-539`). The provider's `HpkeConfig` has no
export-only AEAD, and the AEAD id enters the key schedule through
`suite_id`. So the AEAD is fixed at 0x0002, and Go must use `AES256GCM()`,
not `ExportOnly()`.

### 1.6 Server

**Table** (a new migration). Rows are about 6.5 KB, so the table is an
ordinary rowid table, not `WITHOUT ROWID`.

```sql
CREATE TABLE sealed_frank_binds (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  device_id  TEXT NOT NULL CHECK (length(device_id) BETWEEN 1 AND 128),
  key_sha256 BLOB NOT NULL CHECK (length(key_sha256) = 32),
  statement  BLOB NOT NULL CHECK (length(statement) BETWEEN 6238 AND 6492),
  created_at TEXT NOT NULL,
  UNIQUE (account_id, device_id, key_sha256)
);
CREATE INDEX sealed_frank_binds_account_key ON sealed_frank_binds(account_id, key_sha256);
```

**Routes.** They are registered in `registerSealedSender`
(`sealed_handlers.go:23`), so with the switch off they answer 404 like the
other sealed routes.

`PUT /api/v1/sealed/frank-binds`: `withAuth`, `withWriteBudget`, body
`{"statement":"<base64>"}`, body limit 16 KiB. The server, in this order:

1. Parses the statement strictly, with a Go parser in
   `internal/sealedsender/frankbind.go`. Failure → 400 `invalid_frank_bind`.
2. Requires a person's session with a device. The account and device ids
   must equal the principal's (`domain.Principal.AccountID/DeviceID`),
   else 403 `frank_bind_identity`.
3. Requires the device to be approved at the head of its list
   (`device_list_devices.removed_version IS NULL`), and reads its
   `signing_key`. Otherwise → 403 `device_not_approved`.
4. Runs `devicesig.Verify(signing_key, "veritra-frank-bind-v2-sig" | bind,
   sig)` (`server/internal/devicesig/devicesig.go:36`, Go 1.27
   `crypto/mldsa`). Failure → 400 `invalid_frank_bind`.
5. Requires `key_sha256` to equal `SHA-256(public_key)` of a current
   `instance_owner` row in `report_inbox_keys` for an active owner, the
   same set `reportInbox` lists (`report_store.go:330-334`). Otherwise →
   409 `frank_bind_key_unknown`.
6. Inserts the row. The same bytes already stored → 200
   `{"created":false}`. Different bytes under the same `(account, device,
   key_sha256)` → 409 `frank_bind_exists`. A new row → 201
   `{"created":true}`.

Steps 5 and 6 run in one transaction on the single writer.

`GET /api/v1/sealed/frank-binds/mine`: `withAuth`, the calling device only.
It answers `{"key_sha256":["<base64>",…]}`, at most 64 entries in
`key_sha256` order.

`GET /api/v1/sealed/frank-binds?account_id=&after_device_id=`: `withAuth`.
The caller must be an active owner with a current instance report key, else
404 `frank_binds_unavailable`. The server returns the binds of `account_id`
(every device, listed or removed) under `SHA-256(the caller's current
key)`: `{"binds":[{"device_id":…,"statement":"<base64>"}],"next":"<device_id>"|null}`,
16 per page in device-id order. The owner pages until it finds the claimed
device. It reads every page, not only the first match, so a short read
does not tell the server which device it is checking. The server learns
the account (D129 accepted that), not the device.

**No audit entries and no logging of statements.** Audit rows would keep,
for good, which owner keys each device pinned. Every id in an error answer
is the caller's own.

**Retention.** Rows go with the account (cascade). They are kept for
removed devices, because a report about an older message must still
verify. They are kept after an owner replaces a key: D129 says old proofs
lapse, and the GET serves only the current key, so old rows are dead
weight but harmless. Bound: about 6.5 KB × proof-recipient keys × devices
ever listed. An optional maintenance prune of rows whose key is no longer
listed can come later. Do not prune in the key-replace transaction: a key
that comes back (a restored seed) would turn old reports into
proofFailed.

### 1.7 Owner check (app)

`ReportsService._verifySealed` (`mobile/lib/core/reports_service.dart:832-939`)
keeps its order. Only the key lookup and the native call change:

1. The context, the first-stored envelope and the commitment checks are
   unchanged.
2. The seed is loaded and this owner's `kid` must be in `d`. Otherwise
   **notDesignated**, and nothing is fetched.
3. Replace `senderFrankKey` with `DeviceListsService.signingKeyOf(account,
   device)`. It is modelled on `frankKeyOf` (`device_lists.dart:776`): the
   claimed device's key from the verified chain, listed now or removed
   since (`local_device_list_keys` keeps every pair,
   `device_list_sql.dart:42-49`), plus the first pin time. It returns null
   when the device appears with more than one key, or the list is in
   conflict or unavailable. Null → **senderUnverified**.
4. `api.getFrankBinds(account)`: read every page and take the claimed
   device's statement. None, or an error → **senderUnverified**.
5. Native verdict: 1 → **verified** or **verifiedServerTrusted**, by the
   unchanged first-sight rule on the signing key's list pin; 0 →
   **proofFailed**; 2 → **notDesignated**; 3 → **senderUnverified**.

No verdict, screen or localisation string is added.

### 1.8 Lifecycle

| Event | What happens |
|---|---|
| Device added (change 2) | It has no binds. It makes them on its first preparation pass. No list step is needed (change 7 is gone) |
| Device removed | The server refuses further PUTs (403). Existing binds stay, so reports about its earlier messages still verify against its removed-but-listed key. It cannot send sealed after removal anyway (new MLS epoch; T1 posting key) |
| Owner replaces its seed | The new `pk_V'` shows as `changed` on the proof screen. Only after the person accepts is it a proof recipient, and the next pass binds it. Tags under the old key lapse (D129). The old entry ages out of `VFD1` |
| Owner demoted or deleted | The GET answers 404 for it. PUTs for its key get 409 `frank_bind_key_unknown`, and the sender keeps the entry pending until the person accepts the owner as `missing` |
| Device record rolled back (D70 restore) | A pending entry re-uploads the same bytes (200). An entry lost entirely gets a new bind → 409 → refused. Tags made under the lost K still verify against the stored bind |
| Server loses rows | Step 5 notices and rebinds. Reports tagged under the lost bind read senderUnverified |
| Server withholds or swaps binds | senderUnverified (it can already withhold) |
| Reinstall or K0-R recovery | A new device id, so new binds |

### 1.9 What the server learns that it does not today

- At PUT, which owner keys each device pinned as proof recipients
  (PQ-non-MLS §4 already accepted this).
- At GET, which account an owner is checking (D129 already accepts this;
  the sketch's device-level lookup is avoided).
- A transferable statement, "device S set up franking with owner key vkh",
  about no message.

It does not learn anything that links a bind to any sealed post. Binds are
made once per (device, key), never per message.

### 1.10 Test vectors and tests

**`testing/vectors/l2-frank-dv-v2.json`** replaces `l2-frank-dv-v1.json`.

- Inputs: the report seed and the derived `pk_V` (P5's derivation); the
  sender's ML-DSA seed ξ and `pk_S`; ids; `enc` and `K` from one recorded
  Rust run (no fixed encapsulation randomness is needed: verifiers
  decapsulate); bind, signature (deterministic, so reproducible) and
  statement; two commits with their tags and the sorted `d` for three owner
  keys.
- Negative cases with expected verdicts:
  - bad magic, version 2, trailing byte, an id of 0 or 129 bytes, `enc`
    of 1567 bytes → 3;
  - account or device id differs from the claimed one → 3;
  - vkh of another key → 3;
  - one flipped bit in `enc` → 3 (the signature covers `enc`);
  - one flipped bit in the signature, or the signer is another device's
    key → 3;
  - tag bit flipped → 0;
  - this owner's kid absent → 2;
  - entries not sorted → 0;
  - info built without the ids → 0, which shows the ids are bound.
- Checked in Rust (generator and verifier), in Dart through FFI, and in Go
  independently: `hpke.MLKEM1024().DeriveKeyPair(ikm)`,
  `hpke.NewRecipient(enc, sk, hpke.HKDFSHA512(), hpke.AES256GCM(),
  info).Export("veritra-frank-dv-v2 key", 32)`, `crypto/mldsa` verify, and
  `crypto/hmac`. The Go server's own parser and signature check run on the
  same file.

Tests that must fail as they should ("done when", P8):

- Rust and Go: a bind the server made with its own encapsulation and no
  valid S signature → 3. S's bind with `enc` re-encapsulated → 3.
  Member M tags for S without K → 0. A bind of D1 offered for D2 → 3.
- Server, in `httpapi` tests: PUT by a removed device → 403; for another
  device's ids → 403; with a bad signature → 400; for a key no owner lists
  → 409; repeat with the same bytes → 200; different bytes → 409. GET by a
  non-owner → 404. GET by an owner returns only binds under its own key,
  paged.
- App: crash between prepare and PUT, then the retry sends identical bytes
  (fake API). A 409 marks the key refused, and `d` omits that owner. The
  server losing a row leads to a rebind. A withheld bind reads
  senderUnverified. The first-sight rule's verified and serverTrusted
  cases still pass.
- Live: a C6 report about a sealed message reads "verified" on the demo
  server.

### 1.11 Removal list

**Rust**

- In `l2_frank.rs`, the X25519 parts: `check_public`, `below_p`, `P`,
  `shared`, `public_key`, `generate_secret`, `secret_from_bytes`, and the
  `StaticSecret` uses (lines 35-372).
- `report::x25519_secret` (`report.rs:118-134`, removed by P5 anyway).
- `MlsDevice.frank_secret`, `l2_frank_public_key` and `frank_secret_bytes`
  (`mls.rs:149,1015-1052`).
- `VFK1` and `decode_device_sections`' franking half (`mls/list.rs:83-120`).
- The franking checks in `l1_sign_device_list` and `l1_sign_recovery`
  (`mls/list.rs:140-143,163-167,226-231`).
- `records.rs:464-471,803-811` (replaced by `VFD1`) and `state.rs:199-202`.
- In `l1.rs`, the franking section, `Change::FrankKey`, `frank_key()` and
  the chain rules (lines 15-16, 33-42).
- `pm_crypto_l2_frank_public_key`.
- `l1_frank_tests.rs`.
- The direct `x25519-dalek` line in `Cargo.toml:41-45`. The crate stays in
  the graph through hpke-rs-rust-crypto (`cargo tree -i x25519-dalek`).

**Go**

- `internal/devicelist/frankkey.go`.
- `Body.FrankKeys`, `FrankKey`, `FrankKeyOf`, `ChangeFrankKey`,
  `ErrBadFrankKey`, `frankKept` and `SeenFrankKeyElsewhere`
  (`devicelist.go:69-71,119-135,274-294,382-419,445-447,500-517,561-589,668-670`).
- `device_list_store.go:328-360,430-433`.
- `internal/sealedsender/frank_dv_test.go` (replaced by the v2 vector
  test). Its `x/crypto/curve25519` import goes, and `x/crypto` stays for
  other uses.

**Dart**

- `frankKeyOf` and `listedFrankKey` (`l1_device_list.dart:285`,
  `device_list_records.dart:138`).
- `DeviceListFrankKey`, `_ownFrankKeys` and `_publishOwnFrankKey`
  (`app_state_device_list.dart:104-117,590,854,937`).
- `currentFrankKey` and the `l2FrankPublicKey` binding.
- The `local_device_list_keys.frank_key` column (a local schema step).
- `SealedFrankContext.listedKey`.
- `frankKeyOf` in `device_lists.dart` (becomes `signingKeyOf`).

**Docs and vectors**

- `l1-device-list-frank-v3.json` is removed and `l1-device-list-v3.json`
  becomes `-v4`.
- `docs/crypto.md` "Franking a sealed message" (lines 648-830), including
  "Only while the switch is on" (condition A) and "Downgrade": both go,
  because the L1 list no longer carries a franking key.
- `docs/designs/L1-approved-device-list.md`, changes 7 and format 2/3.

**L1 format 4** (owner point A). The body is format 3 without the last
section (`u8 n | n × (lp(id) | frank_key)`). Change 7 is out of range
(malformed). `MAX_STATEMENT_BYTES` stays 56 KiB: the largest statement
shrinks by 16 × 162 + 1 bytes (a test asserts the exact maximum). The
migration refuses `device_list_versions` rows whose statement byte 5 is
not `0x04`, the 0098 guard pattern, so instances reset (D55). Dart local
schema: the chains are re-read.

---

## Part 2. Franking F1: evidence and analysis

### 2.1 The sketch against the current code

| Sketch (PQ-non-MLS §4) | Code today | Finding |
|---|---|---|
| "removal of `VFK1`, L1 format 2" | L1 is **format 3** with the franking section always present (`l1.rs:10-22,33-42,57-63`); format 2 is refused | The removal is a format 3 → 4 bump. Owner point A |
| "Drops `x25519-dalek`" | Also required by hpke-rs-rust-crypto 0.8.0 and x-wing 0.1.1 (`cargo tree -i x25519-dalek`) | Only the direct dependency goes |
| `info` holds `kid` only | Rule 3 says 16-byte ids are never the only binding | Use `vkh` (32 bytes). §1.1 |
| Sign `SHA-256(bind)` | | Sign the whole bind (1.9 KB); same cost, one assumption fewer |
| "`K` lives sealed in S's device record, at most 16" | The record has a fixed 37-byte `VFK1` (`mls/list.rs:83-84`) | `VFD1` with pending, confirmed and refused states, at most 64 entries (§1.3) |
| "A withheld bind reads `notDesignated`" | `notDesignated` today means "not tagged for you", and is checked before any fetch | Withheld or invalid → `senderUnverified`. `notDesignated` keeps its meaning |
| "one route to put, one to read" by (account, device, kid) | | PUT, read by account (hides the device), plus `mine` for loss detection (§1.6) |
| Owner check through the L1 list's franking key | `_verifySealed` calls `senderFrankKey` (`reports_service.dart:879-886`) | Use the signing key (`signingKeyOf`); the chain already stores it for removed devices |
| Report keys are 32 bytes | `franking.PublicKeySize` 32 (`report_handlers.go:32-35`), `report_inbox_keys.public_key` CHECK 32 (`0047:27`) | P5 first (VRP2, 1568 bytes). P8 needs it, as PQ-non-MLS §9 says |
| Sender context from the token pass | `_sealedFrankContext` publishes change 7, then reads pins (`app_state_device_list.dart:227-267`) | The bind work replaces the change-7 step. It survives T1 (§1.4) |

### 2.2 Properties claimed, checked

**Owner-only proof (deniability toward third parties).** V can compute K
(`Decaps(sk_V, enc)` and then Export), so V can make a valid tag for any
commitment. A tag therefore convinces nobody else, exactly as with D129's
static DH, where V could compute Z. A third party without `sk_V` cannot
even check a tag. The bind signature can be checked by anyone, but it
names no message. The server holds binds but neither K nor `sk_V`.
Recovering K from `(pk_V, enc)` breaks ML-KEM IND-CCA; HPKE base-mode
secrecy rests on that.

**Framing resistance against the server.** To make V accept a tag
attributed to S, the server needs K for a bind that verifies under S's
listed key. It has three options:

- Forge the ML-DSA signature (EUF-CMA).
- Substitute S's listed key. That is the L1 first-sight trust-on-first-use
  limit D129 already handles with `verifiedServerTrusted`.
- Learn K from an honest bind (IND-CCA).

In HPKE base mode anyone can encapsulate to `pk_V`. That is exactly why
the signature is essential: without it, the server could upload its own
`enc` and frame S. Keeping the server's session check alone would be
unsafe.

**Identity misbinding.** A device D′, or the server, that copies S's `enc`
into a bind naming D′ makes V derive K under a different `info`. Nobody
knows that K: it needs the ML-KEM shared secret. So the copy is useless,
and that is why the ids are in `info`. The signature also covers the ids.
The server matches them to the session at PUT, and the owner matches them
to the claimed sender.

**KEM binding (Cremers–Dax–Medinger, "Keeping up with the KEMs";
Schmieg 2024/523).** ML-KEM with seed-format private keys is
MAL-BIND-K-CT but **not MAL-BIND-K-PK**. The expanded key format loses
MAL-BIND-K-CT too. Sources: the 2024/523 abstract and a pqc-forum post
that the search summaries quote **(unverified against the paper text)**.

F1 does not depend on MAL-BIND-K-PK:

- V's key is honest (V generated it from its seed). Both stacks store and
  load the 64-byte seed: hpke-rs `pq_kem.rs:62-68,126-131`, Go `pq.go:500-514`.
- The ciphertext is fixed by the signature.
- `pk_V` is bound twice, through `vkh` in the signed bind and in `info`.
- A malicious key the server inserts through first-use pinning gives the
  server only its own K, for its own key. It is a separate entry, and it
  gives nothing toward V's entry.

Re-encapsulation (another `enc′` that gives the same K under an honest
key) would need a collision in ML-KEM's G or J. It would not help anyway,
because `enc` is signed.

**Key commitment of HMAC tags.** HMAC keys that differ only by trailing
zero bytes, or that are longer than the block and get hashed, are
equivalent. That is the classic pitfall when HMAC serves as a commitment
(Grubbs–Lu–Ristenpart, CRYPTO 2017). Both HMAC keys here have a fixed
length: `kf` 32 bytes (checked, `report.rs:56`) and K 32 bytes. HMAC-SHA256
with a known key is still collision resistant (SHA-256), so a sender cannot
make one tag cover two commitments. Each owner's entry has its own K, so
"verifies for V1, not for V2" is possible, but only the way garbage
entries already allow. **Facebook's attachment-franking bug** (Dodis et
al., CRYPTO 2018) came from a non-committing AEAD on the attachment.
Veritra sends messages with attachments identified only (`docs/crypto.md` 628-634).
Whether the C6 payload commits to the attachment ciphertext hash is
**(unverified)**: check it in the G25 review.

**Replay.** Across accounts and devices, the ids are signed and also in
`info`. Across owners, `vkh` is signed and checked. Across instances, a
bind verifies only against that instance's L1 chain and owner key. The
server origin was left out on purpose: canonicalisation risk, no gain.
Across time, binds are immutable, and there is one per (device, key).

**Withholding and swapping.** These are detected as senderUnverified,
never as proofFailed. Withholding is accepted, as in D129.

**Device removal and owner key rotation.** See §1.8.

**First-sight pinning.** Unchanged on both sides. Proof pins (owner keys)
and the sender's list pin (`verified` / `verifiedServerTrusted`) keep D129's
rules (`docs/crypto.md` 730-830).

**What F1 does not give (unchanged from D129).** A receiver cannot check
`d`, so a malicious sender can send sealed messages nobody can attribute.
The plain form already allows this. AMF calls the missing property
"receiver binding".

### 2.3 How others do franking

| System | Mechanism | Fit for Veritra sealed messages |
|---|---|---|
| Facebook Messenger secret conversations | The sender commits with HMAC under a per-message key inside the E2EE payload. Facebook's server, which sees the sender, MACs the commitment with the context. A report reveals the message, the key and the server tag (Messenger "Secret Conversations" whitepaper **(unverified: field list)**) | Needs the server to know the sender. That is C6 v1 for identified messages (the server row), and it is impossible for sealed ones |
| Signal | No franking. Reports carry no cryptographic proof of content **(unverified)**. Sealed sender has no abuse attribution | Nothing to reuse |
| AMF (Tyagi, Grubbs, Len, Miers, Ristenpart, CRYPTO 2019; ePrint 2019/565 **(unverified number)**) | Designated-verifier signatures for the judge and the receiver: receiver binding, universal deniability. Schnorr OR-proofs over a DL group | Not post-quantum. No standard post-quantum instance and no libraries **(unverified, none found)** |
| Hecate (Issa, Alhaddad, Varia, USENIX Security 2022; ePrint 2021/1686) | The moderator pre-issues tokens holding the encrypted sender identity under the moderator's signature. The receiver checks the signature; the moderator opens a token on report | It could become post-quantum (ML-DSA and symmetric crypto), and it gives receiver binding. But the owner's app would have to be online to issue tokens per device, which is F2's availability problem, and it is a new token flow. Worth revisiting if receiver binding becomes a requirement |
| D129 (built) | Static X25519 DH plus HMAC | Broken by a quantum attacker (keys follow from public keys) |
| **F1** | Signed KEM bind once per (device, owner key), plus HMAC | Keeps D129's properties, adds no bytes per message, post-quantum |

Conclusion: no change of scheme. The changes are the hardening in the
Recommendation.

---

## Part 3. K2 on ML-KEM-1024: specification

### 3.1 Suite and keys

- HPKE base mode, KEM 0x0042 ML-KEM-1024, KDF 0x0003 HKDF-SHA512, AEAD
  0x0002 AES-256-GCM. This is the MLS suite's `HpkeConfig`
  (`openmls_traits` `types.rs:706`) and P1's `crate::pq` constant. Nenc =
  Npk = 1568 bytes, Nsk = 64 (the seed), Nsecret = 32
  (hpke-rs-crypto 0.8.0 `types.rs:66,136,177`).
- Transfer key: a fresh 32 random bytes `ikm`, then
  `derive_hpke_keypair(suite, ikm)` (as now, `history.rs:116-135`). This is
  `SHAKE256.LabeledDerive(ikm, "DeriveKeyPair", "", 64)` with
  `suite_id = "KEM" || 0x0042`, identical in hpke-rs (`kem.rs:189-192,
  213-229`, with no `draft-connolly-cfrg-hpke-mlkem` feature in our graph)
  and in Go (`crypto/hpke/pq.go:508-514`).
- **The transfer state stores `ikm` (32 bytes), not the seed.**
  `restore_for_state` re-derives the pair and compares the public key.
  That replaces the seal/open round trip (`history.rs:140-169`) with an
  exact check, and keeps the state field 32 bytes.
- `pk` is 1568 bytes. ml-kem checks the encapsulation key (FIPS 203
  modulus check) on every seal, so a bad key fails as `Crypto`.

### 3.2 Formats

| Item | Today | K2 v2 |
|---|---|---|
| Link context and transcript field `transfer_public_key` | `[u8; 32]` (`link_v3.rs:33,69-85`) | `[u8; 1568]`, lp-encoded in the transcript as now. Dart `k2_transcript.dart:43` the same |
| Enrollment proof message | `veritra-device-link-enrollment-v3`, 32-byte key appended fixed (`link_v3.rs:296-317`); 3041 bytes | Label `veritra-device-link-enrollment-v4`, 1568 bytes appended; 4577 bytes. Go rebuilds the same message (`device_link_v3_store.go:184`) |
| Transfer record | `ITEM_VERSION` 2, private 32 (`transfer.rs:19,945-951`) | `ITEM_VERSION` 3; `transfer_public_key` 1568; `ikm` 32. Largest record about 10.1 KiB by my count, under `MAX_TRANSFER_BYTES` 12 KiB (`transfer.rs:14`); a test asserts it |
| K2 control frames | `PK2Q`/`PK2R` 0x02 (`docs/crypto.md` 1404) | 0x03; `K2LinkContext` and `K2ReceiveResult` key fields 1568 (`k2_native_controls.dart:51,91`); frame caps recomputed in `ffi/k2.rs` |
| Handoff | `"VHH1" \| lp(enc 32) \| lp(ct) \| lp(sig 4627)`, `MAX_HANDOFF` 8 KiB (`history.rs:51-58,889-897`) | `"VHH2" \| lp(enc 1568) \| lp(ct) \| lp(sig 4627)`; exactly 1568 required when opening; `MAX_HANDOFF` 16384 |
| Handoff labels | `veritra-k2-handoff-v1`, `-aad-v1`, `-sig-v1` | `-v2` each (a new KEM and a new layout; PQ-non-MLS rule 4) |
| Handoff plaintext | version 1; recovery identity `[32] rk_pub \| [16] rk_id` (`history.rs:735-738,780-787`) | Unchanged until P3. With P3, version 2 and `rk_pub` 1568 bytes. The plaintext is at most 2388 bytes, so a handoff is at most **8609** (7073 before P3) |
| Server | `TransferPublicKey` exactly 32 (`device_link_v3_store.go:169`); handoff ≤ 8192 (`device_history_transfer_store.go:56`); `device_links_v3.transfer_public_key` CHECK 32 (`0098:172`) | 1568; ≤ 16384; a new migration rebuilds `device_links_v3` (with its children, as 0098 does) with CHECK 1568 and deletes rows whose key is not 1568 (links last 30 minutes; transfers cascade or are terminal) |

### 3.3 What changes in the flow

The flow itself does not change. The handoff is still HPKE base mode to
the recipient's transfer key, pinned in the SAS-checked transcript, plus
an ML-DSA-87 signature over `enc` and the ciphertext by the source's
pinned key (`history.rs:844-899`). ML-KEM has no Auth mode in HPKE
(hpke-rs returns `UnsupportedKemOperation`, `kem.rs:105-111`), and none is
needed. The signature covers `enc`, so the KEM-binding limits above do not
apply.

Points to watch:

1. **`history::suite()` is shared by K1 and K2** (`history.rs:65-71`,
   used by `seal_backup_with` at 563-582). Unless P3 (K1 `VHC2`) lands in the
   same change, give K2 its own suite function. Changing the shared one
   breaks K1 while `rk_pub` is still X25519.
2. Claim bodies grow by about 2.1 KB of base64. That is far inside the
   claim route's 48 KiB key-package allowance.
3. **Vector `testing/vectors/k2-handoff-v2.json`** (new; no K2 vector
   exists today). Rust seals; Go opens it independently with
   `hpke.MLKEM1024().DeriveKeyPair(ikm)`,
   `hpke.NewRecipient(enc, sk, HKDFSHA512(), AES256GCM(),
   info).Open(aad, ct)` and `crypto/mldsa` verify. Negative cases:
   - `enc` of 1567 or 1569 bytes;
   - one flipped bit each in `enc`, the ciphertext and the signature;
   - a context field changed (every `context_aad` field);
   - 16385 bytes in total.
4. `device-link-v4.json` and `device-link-enrollment.py` regenerate (the
   message is now 4577 bytes).

### 3.4 Libraries

| Side | Support | Evidence |
|---|---|---|
| Rust | `openmls_rust_crypto` 0.7.0-rc.1 maps `HpkeKemType::MlKem1024` to hpke-rs 0.8.1 (`provider.rs:68`). hpke-rs-rust-crypto 0.8.0 `experimental` (enabled by `draft-ietf-mls-pq-ciphersuites`; `cargo tree -e features`) runs ml-kem 0.3.4 with seed keys and the encapsulation-key check | `pq_kem.rs:62-68,95-101,126-131`; ml-kem `encapsulation_key.rs:32-36`, `pke.rs:179-191` |
| Go | 1.27.4 `crypto/hpke`: `MLKEM1024()` (id 0x0042), `HKDFSHA512()`, `AES256GCM()`, `NewRecipient(...).Export/Open`, `DeriveKeyPair`. There is no public deterministic encapsulation, so vectors record `enc` | `go doc crypto/hpke`; `pq.go:379-392,458-464,508-514`. Upstream `testdata/hpke-pq.json` has 0x0042 only with KDF 0x0002 and 0x0013, so our suite needs our own vector |
| New dependencies | none | |

---

## Part 4. Sources

- RFC 9180 (HPKE): https://www.rfc-editor.org/rfc/rfc9180. The key
  schedule and Export were read from hpke-rs and Go, not from the RFC
  page.
- draft-ietf-hpke-pq (-05 is the latest found; text not read, host
  blocked): https://www.ietf.org/ietf-ftp/internet-drafts/draft-ietf-hpke-pq-05.txt
  ; -03: https://www.ietf.org/archive/id/draft-ietf-hpke-pq-03.txt
- draft-connolly-cfrg-hpke-mlkem-04 (binding statement, via search
  summary): https://datatracker.ietf.org/doc/html/draft-connolly-cfrg-hpke-mlkem-04
- ML-KEM security considerations, draft-sfluhrer-05:
  https://www.ietf.org/archive/id/draft-sfluhrer-cfrg-ml-kem-security-considerations-05.html
- Schmieg, "Unbindable Kemmy Schmidt", ePrint 2024/523:
  https://eprint.iacr.org/2024/523 ; pqc-forum discussion:
  https://groups.google.com/a/list.nist.gov/g/pqc-forum/c/8cNYhg23B9k
- Cremers, Dax, Medinger, "Keeping up with the KEMs", ePrint 2023/1933
  **(unverified number)**
- Tyagi et al., "Asymmetric Message Franking", CRYPTO 2019, ePrint 2019/565
  **(unverified number)**
- Issa, Alhaddad, Varia, "Hecate", ePrint 2021/1686:
  https://eprint.iacr.org/2021/1686 ;
  https://www.usenix.org/conference/usenixsecurity22/presentation/issa
- Eskandarian, secret-shared abuse reporting, ePrint 2023/1144:
  https://eprint.iacr.org/2023/1144
- Grubbs, Lu, Ristenpart, "Message Franking via Committing AEAD", CRYPTO
  2017; Dodis, Grubbs, Ristenpart, Woodage, "Fast Message Franking",
  CRYPTO 2018 **(read from memory, unverified)**
- Facebook, "Messenger Secret Conversations" technical whitepaper
  **(read from memory, unverified)**

Local code read: the files cited inline, plus the Cargo registry sources
for `hpke-rs-0.8.1`, `hpke-rs-crypto-0.8.0`, `hpke-rs-rust-crypto-0.8.0`,
`ml-kem-0.3.4`, `openmls_traits-0.7.0-rc.1` and
`openmls_rust_crypto-0.7.0-rc.1`, and the Go 1.27.4 `crypto/hpke` source.

## Owner points

- **A. L1 format 4.** Removing the franking section is a format bump with
  a guard migration, so dev and demo instances reset their L1 chains again
  (as for D145). The alternative is to keep format 3 with the section
  forced empty (`n = 0`): no reset, but a dead byte for good, which goes
  against PQ-non-MLS rule 4. Recommended: format 4, landing with P5's
  report-key reset, which resets anyway.
- **B. Receiver binding stays absent** (as in D129). A receiver cannot tell
  whether a sealed message's tags are valid. Hecate-style moderator tokens
  could add that later, at the cost of the owner being online. Recorded
  as a stated limit, not a blocker.
- Not owner points: `x25519-dalek` and `x-wing` stay compiled through
  hpke-rs-rust-crypto (no action possible here). No dependency changes.
