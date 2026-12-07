# PQ: post-quantum cryptography outside MLS

**Status: proposed (2026-12-06), design only, no code.** Against `crypto-pq`
at `8ae322fa` (crypto ABI 28, OpenMLS 0.10.0-rc.1, Go 1.26.11). It needs the
owner's answers in [Owner decisions](#owner-decisions) and an independent
review (AGENTS.md: credential, recovery and protocol decisions) before any
package below lands.

**Owner decision 2026-12-06 (option B):** fully post-quantum now, as if a
quantum computer existed today. No switches, no classical fallback. Nothing
is released, so nothing migrates: affected state is reset (D55). MLS moves to
`MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87` (0x0906) in a separate package
on this branch; this document covers everything else. This replaces D62's
"behind a switch" and, if the owner confirms, D61's X-Wing choice. D62's
"never marketed as quantum-proof" still applies.

Marked **(unverified)**: facts this document did not check against a primary
source or code. Everything else was read in this tree, in the local Cargo
registry, the Go 1.26.11 toolchain source, the RustSec database (2026-12-05)
or pkg.go.dev.

## 1. Primitives and rules

| | Choice | Sizes (bytes) | Source |
|---|---|---|---|
| Signature | ML-DSA-87 (FIPS 204), pure, **empty context** | pk 2592, sig 4627, private key stored as the 32-byte seed ξ | Same scheme as the MLS suite |
| KEM | ML-KEM-1024 (FIPS 203) inside HPKE (RFC 9180, `draft-ietf-hpke-pq`) | ek 1568, enc 1568, private key stored as the 64-byte seed | Same KEM as the MLS suite |
| HPKE suite | KEM 0x0042 ML-KEM-1024, KDF HKDF-SHA512, AEAD AES-256-GCM | | The MLS suite's own HPKE config (`openmls_traits` 0.7.0-rc.1 `types.rs:706`), so one code path |
| Symmetric | Unchanged: AES-256-GCM, HKDF/HMAC-SHA256, 256-bit keys | | ≥128-bit against Grover |

Rules for every construction below:

1. **Domain separation stays the fixed ASCII label prefix** we use today, with
   an empty ML-DSA context. Reason: the OpenMLS provider signs with an empty
   context (`openmls_rust_crypto` `provider.rs:137`, ml-dsa `try_sign` →
   `raw_sign_deterministic(msg, &[])`), and non-MLS signatures by the MLS
   credential key must go through that provider. One rule for all keys.
2. **Signing is deterministic** (what the provider does). Known-answer
   vectors then match byte for byte across Rust and Go.
3. **Public keys in long-lived structures are listed as `SHA-256(pk)`**; the
   full key travels where a verifier needs it. Truncated 16-byte ids (`kid`,
   `rk_id`) stay identifiers only, never the only binding.
4. **Sizes change, so every magic or format byte whose layout changes is
   bumped**; a signing label stays where only the signature scheme changes
   (the key type already separates them), and a new construction (§4, §5)
   gets new labels.
5. **Stack:** ML-DSA-87 takes more than 100 KiB of stack per call (comment
   in `openmls_rust_crypto` `provider.rs:95`). Every FFI entry point that
   signs or verifies is tested on the smallest thread stack we run on.

## 2. Libraries

| Side | Library | Use | Maintainer | Audit | Advisories | Licence |
|---|---|---|---|---|---|---|
| Rust | `ml-dsa` 0.1.2 (latest, 2026-10-31) | ML-DSA-87; already in the graph once OpenMLS's `draft-ietf-mls-pq-ciphersuites` feature is on. A **direct** dependency only for seed-derived keys (K0), since the provider has no keygen-from-seed | RustCrypto | README: "never been independently audited" | RUSTSEC-2025-0144 (timing in decomposition), fixed ≥ 0.1.0-rc.3 | Apache-2.0 OR MIT |
| Rust | `ml-kem` 0.3.4 via `hpke-rs-rust-crypto` 0.8.0 (`experimental`) | ML-KEM-1024 HPKE, `DeriveKeyPair` per `draft-ietf-hpke-pq` (`hpke-rs` 0.8.1 `kem.rs:189`) | RustCrypto; hpke-rs by Cryspen | ml-kem README: not audited | none for ml-kem; hpke-rs RUSTSEC-2026-0069/70/71 fixed ≥ 0.6 | Apache-2.0 OR MIT; hpke-rs MPL-2.0 |
| Rust | `x-wing` 0.1.1 | Compiled by the same `experimental` feature, **unused** after this plan | RustCrypto | not audited | none | Apache-2.0 OR MIT |
| Rust (not chosen) | `libcrux-ml-dsa` / `-ml-kem` 0.0.12 | Alternative with formally verified parts | Cryspen | hax/F* proofs for ML-KEM | ml-dsa: RUSTSEC-2026-0076/0077/0125/0126, all fixed ≤ 0.0.9 | Apache-2.0 |
| Go | `crypto/mldsa` | ML-DSA-87 verify (server), sign (tests) | Go team | none found **(unverified)** | none listed | BSD-3 |
| Go | `circl` v1.6.5 `sign/mldsa/mldsa87` | Alternative to the above on Go 1.26; already approved (D128) | Cloudflare | none known **(unverified)** | Go DB: GO-2023-1765, GO-2024-2453, GO-2025-3754, GO-2026-4550, all fixed ≤ 1.6.3; none for mldsa | BSD-3 |
| Go | `crypto/mlkem`, `crypto/hpke` | Independent cross-check of every HPKE vector in tests (`hpke.MLKEM1024()`, `DeriveKeyPair` matches hpke-rs) | Go team | | | BSD-3 |
| Tool | OpenSSL ≥ 3.5 | W12 offline signing | OpenSSL | | | Apache-2.0 |

**Go and ML-DSA.** Go 1.26.11 has ML-DSA only as the internal
`crypto/internal/fips140/mldsa` (not importable). The public `crypto/mldsa`
first ships in **Go 1.27.0 (2026-08-19)**; current is 1.27.4
(pkg.go.dev). `x/crypto` v0.59.0 has neither ML-DSA nor ML-KEM. So the
server either moves to Go 1.27 or uses circl (owner decision 1).
Recommendation: Go 1.27 and `crypto/mldsa`; circl's `mldsa87` stays in
tests only, as an independent second implementation.

**Rust choice.** Use the implementation the MLS suite already uses (RustCrypto
through `openmls_rust_crypto`), so one ML-DSA and one ML-KEM implementation
ship. libcrux would be the better choice only if OpenMLS's libcrux provider
became our MLS backend too.

## 3. Inventory

Every use of classical public-key cryptography outside MLS framing, found by
grepping `crypto/rust/src`, `server/internal`, `server/cmd`, `mobile/lib`,
`sdk/` and `serviceauth` on `sdk-m6-m3`.

### 3a. Signatures by the MLS credential key (change with the suite)

These sign with the device's MLS credential key outside MLS framing. Rust
signs through the provider, so the scheme follows the suite, but every
verifier and every fixed 32/64-byte check breaks. Each needs ML-DSA-87
verification in Go where the server checks it.

| Use | Signs | Rust | Go (server) | Dart / SDK | Today → PQ |
|---|---|---|---|---|---|
| Enrollment proof | `veritra-enrollment-proof-v1 …` | `mls.rs:272` | `httpapi/auth_handlers.go:526,711`, `account_recovery_handlers.go:190`, `cmd/veritra-load/client.go:179,249` | | Ed25519 64 → 4627; key 32 → 2592 |
| Device link v3 proof | link proof | `mls/link_v3.rs:263` | `storage/device_link_v3_store.go:169,386` | | same |
| L1 device-signed versions | `veritra-l1-device-list-sig-v1 …` | `mls/list.rs:172` | `devicelist/devicelist.go:341` | `l1_device_list.dart` | see 3c |
| C7 post, history; C1 invite v2; B6 join | `c7::SIGN_DOMAINS` | `mls.rs:1047`, `c7.rs:47,444` | `storage/membership_invite_store.go:44` (size), `room_store.go:427` (size) | `membership_models.dart:59` | 64 → 4627 per signed post |
| C4 role record entry | `u32 leaf ‖ u16 64 ‖ sig` | `mls/c4.rs:349` | | `c4_roles.dart:218` | 70 → 4633 per entry |
| C4 leave proof | LeaveTBS | `mls/leave_proof.rs:31` | | | 70 → 4633 |
| K2 handoff signature | `veritra-k2-handoff-sig-v1 …` | `history.rs:857,923` | | | 64 → 4627 |
| M6 service sign-in | `veritra-service-auth-v1 …` | `service_auth.rs` (sdk-m6-m3) | `serviceauth/serviceauth.go:61` | | 64 → 4627; vector `service-auth-v1.json` → v2 |
| Key-package and leaf size checks | | `lib.rs` limits | `mlswire/keypackage.go:28` (32/64), `community_store.go:133,185,371`, `testhook_unlisted_device.go:39` | `sdk/core/src/membership.rs:8` (`signing_key:32`) | key 2592 |
| Safety number v2 | hashes keys, no signature | `mls.rs:1424` | | | No change; values reset (bigger keys hashed). SHA-256 transcript: a second preimage costs ~2^128 with Grover |

### 3b. Recovery key (K0, K1)

| Key | Today | PQ | Format change | Size |
|---|---|---|---|---|
| `rk_pub` (backups seal to it) | DHKEM(X25519) `DeriveKeyPair` from HKDF(RK) | HPKE suite §1, `DeriveKeyPair(ikm = HKDF-Expand(PRK, "veritra-k0 recovery-hpke", 32))` | Salt `veritra-k0-v1` → `-v2` (K0 design: "Algorithm change"); `rk_id` formula unchanged over the new key | 32 → 1568 (never on the server) |
| `rk_auth` (K0-R claim proof) | Ed25519 seed | ML-DSA-87 `KeyGen_internal(ξ = HKDF-Expand(PRK, "veritra-k0 recovery-auth", 32))` | Server `account_recovery_store.go:702` 32 → 2592; proof 64 → 4627 | |
| `rk_list` (L1 recovery versions) | Ed25519 seed | ML-DSA-87, same derivation, label `"veritra-k0 device-list"` | L1 v2 (3c) | |
| K1 backup header | `enc` 32, `MAX_HEADER` 416 (`history.rs:25,48`) | `enc` 1568 | Magic `VHC1` → `VHC2`; `MAX_HEADER` → 2048 | +1536 per backup |
| RK entropy | 240 bits (30 bytes, 52 characters) | 256 bits recommended (34 bytes with check, 55 characters) | Display codec length | Owner decision 5 |

240 bits bounds every key derived from RK at 2^120 Grover work, below the
256-bit level the rest of this plan uses. Nothing is released, so the change
costs three characters now and nothing later.

### 3c. L1 approved-device list, format v2

Today (`l1.rs:10`): full 32-byte keys in the body, 64-byte signature,
`MAX_STATEMENT_BYTES` 4096. Full ML-DSA keys in the body would make one
version up to 16 × 2592 ≈ 41 KiB. Proposed:

```text
body      = "VDL2" | u8 format=1 | lp(account_id) | u64 version | [32] prev_hash
            | u64 created_at_ms | u8 change | u8 count (1..16)
            | count x ( lp(device_id) | [32] SHA-256(signing_key) )
            | u8 has_recovery | [32] SHA-256(rk_list_pub)
statement = body | u8 signer_kind | lp(signer device_id) | lp(signer_public_key) | [4627] sig
signed message, list_hash: unchanged formulas
```

- A verifier checks `SHA-256(signer_public_key)` against the previous
  version's entry, then the signature. The D102 key-package gate (server)
  and the app compare `SHA-256(leaf signature key)` to the entry.
- Format 2 (franking keys) and change 7 go away under franking option F1
  (§4). One format remains.
- Size: about 2.8 KiB body + 7.2 KiB signer key and signature ≈ 10 KiB per
  statement at most; `MAX_STATEMENT_BYTES` → 12 KiB. Server
  `devicelist/edkey.go` (Ed25519 point checks) and `frankkey.go` are
  deleted.

### 3d. HPKE uses

| Use | Today | PQ | Format change | Server change |
|---|---|---|---|---|
| C6 report key and sealed report (`report.rs`) | DHKEM(X25519) from report seed; `"VRP1" ‖ enc(32) ‖ ct` | HPKE suite §1 from the same seed derivation | `VRP1` → `VRP2`, enc 1568 | `franking.PublicKeySize` 32 → 1568 (`report_store.go:24,26,103,160,215,415`, `report_handlers.go:33`); `report_inbox_keys` reset |
| D95 key comparison code | `reportKeyFingerprint` shows the **whole key** in hex (`report_key_pins.dart:94`) | Show a code of `SHA-256("veritra-c6-key-code-v1" ‖ pk)`: 1568 bytes cannot be compared by eye | UI | |
| K1 backup | to `rk_pub` | 3b | `VHC2` | none (ciphertext only) |
| K2 transfer key (`history.rs:65,112`) | **DHKEM(X25519)**: D61's X-Wing was never built | ML-KEM-1024, HPKE suite §1 (§6) | handoff `VHH1` → `VHH2`; `MAX_HANDOFF` 8 → 16 KiB | `device_link_v3_store.go:169` `TransferPublicKey` 32 → 1568; `device_history_transfer_store.go:56` handoff ≤ 16384 |

### 3e. Other signing keys

| Use | Today | PQ | Change |
|---|---|---|---|
| W12 update feed (`update_feed.rs`, `scripts/update-feed.py`, `update_trust.dart`) | Owner's offline Ed25519 key, `openssl pkeyutl -rawin` | ML-DSA-87, same signed bytes `"veritra-update-feed-v1" ‖ update.json` | Key 2592 compiled into the app; sig 4627; script needs OpenSSL ≥ 3.5 (local OpenSSL is 3.0.13, so not tried here); new fixture. The owner makes the new key offline |

### 3f. Already post-quantum through MLS or symmetric (confirmed, no change)

| Use | Why | Note |
|---|---|---|
| C7 history keys | `MLS-Exporter("veritra-c7-rekey-v1", …, 32)` (`c7.rs:11`), then HKDF/AES-256-GCM | Exporter now runs on HKDF-SHA512; values change, vectors regenerate |
| B6 media keys | `MLS-Exporter("veritra-b6-media-v1")` (`b6.rs:5`) | Frame cryptor's AES key length is set inside libwebrtc **(unverified; possibly AES-128)**. AES-128 is NIST category 1, still PQ-adequate; check in P11 |
| Attachments | random 32-byte AES-256-GCM key sent inside MLS | |
| VBK2 legacy backups, D70 sealed state | symmetric | VBK2 retires with K1 (D91) |
| C6 franking commitment | HMAC-SHA256 | |
| Link SAS, claim tags, passwords (Argon2id), session tokens | hashes, symmetric | |

### 3g. Not ours to change (limits stated)

| Piece | Algorithm | Limit and exposure |
|---|---|---|
| Passkeys (B7, `go-webauthn` 0.18.2) | ES256/RS256/EdDSA from the platform authenticator | No platform ships ML-DSA passkeys **(unverified)**. Authentication only, so no harvest-now risk; a quantum attacker could forge a sign-in. A session alone reads no messages (E2EE) and cannot add a device (L1, D102) |
| Push | FCM: RS256 service-account JWT (`push/native.go:366`); APNs: ES256; Web Push / UnifiedPush: VAPID ES256 and RFC 8291 P-256 payload encryption (`push.go:190`, `unifiedpush.go:77`) | Required by Google, Apple and RFC 8291. Payloads are generic (AGENTS.md), so a recording yields only "a wake". Outbound TLS from Go 1.26 offers X25519MLKEM768 (operations.md) |
| App TLS (`dart:io`) | BoringSSL without X25519MLKEM768 (operations.md, "not re-checked"; no source found 2026-12-06) **(unverified)** | Content stays MLS-protected, but session tokens and metadata on the wire are harvestable. Options in owner decision 6 |
| SDK TLS (`ureq` 2.12.1, `rustls` 0.23.48, `ring` 0.17.14 on `sdk-m6-m3`) | rustls offers ML-KEM groups only with its `aws-lc-rs` provider (`rustls` source: `crypto/aws_lc_rs/pq`) | Same exposure; owner decision 6 |
| Server certificates (Web PKI), WebRTC DTLS-SRTP, platform code signing (Authenticode, Apple, APK) | ECDSA/RSA | Authentication only, set by CAs and platforms. Media content is keyed from the MLS exporter |

## 4. L2-3 franking (sealed messages)

**Today** (`l2_frank.rs`, D129): `Z = X25519(f_S, pk_V)` is a static-static
secret only the sender device and the owner can compute; per message
`t = HMAC(HKDF(Z), … c)`. The owner can check a tag but could have made it,
so a leaked report convinces no one else. **ML-KEM is not a non-interactive
key exchange**, so no drop-in exists: someone has to send a ciphertext once.

| | F1. Signed KEM binding (recommended) | F2. Owner-initiated KEM | F3. Sealed ML-DSA signature | F4. Keep X25519 |
|---|---|---|---|---|
| How | Once per (sender device, owner key): S runs HPKE `SetupBaseS(pk_V)` and keeps `K = Export("veritra-frank-dv-v2 key", 32)`. S uploads a **bind record** `enc ‖ ids ‖ kid`, signed with its credential key (ML-DSA-87). Tags per message as today under `K` | Owner encapsulates to every listed device's ML-KEM franking key and uploads `enc` per device; only S can decapsulate | Per message, an ML-DSA signature over `c`, HPKE-sealed to each pinned owner inside `d` | Unchanged |
| Owner-only proof | **Kept**: V knows `K`, so a tag proves nothing to a third party | Kept | **Lost**: the owner holds a transferable signature (reverses D129) | Kept |
| Framing resistance | **Kept**: `K` needs V's secret or S's encapsulation; the server cannot forge the bind signature | Kept | Kept | **Lost today** under the owner's assumption: `f_S`, `sk_V` follow from public keys |
| Per-message size | Unchanged (48 B per owner) | Unchanged | +4.6 KiB + 1.6 KiB per owner (≈ 30 KiB at 6 owners) | Unchanged |
| New server state | Bind table, ≈ 6.3 KiB per (device, owner key); one route to put, one to read | `enc` per (owner key, device) | none | none |
| Availability | Sender-driven; done on the sealed token pass, as pinning is today | Waits for the owner's app per new device; O(devices) per owner key | Immediate | Immediate |
| What the server learns that it does not today | Which owner keys each device pinned as proof recipients; which bind an owner fetches when checking a report (device level; D129 already accepts account level) | Which devices exist (it knows) | none | none |
| Transferable statement | "Device S set up franking with owner key `kid`", about no message | none | Every reported message | none |

**Recommendation: F1.** It keeps both properties D129 chose, adds no
per-message bytes, and uses only FIPS primitives already in the tree. The
bind signature uses the device's credential key with its own label, so the
dedicated X25519 franking key, its `VFK1` record section and L1 format 2 /
change 7 are removed (D129 named a dedicated key; owner decision 2). F2 is
better only if the owner wants no signed setup statement at all and accepts
proofs that wait for the owner to come online. Sketch:

```text
kid   = SHA-256("veritra-frank-dv-kid-v1" || pk_V)[0..16]           (unchanged)
info  = "veritra-frank-bind-v2" || lp(account_id) || lp(device_id) || kid
(enc, ctx) = HPKE.SetupBaseS(pk_V, info);  K = ctx.Export("veritra-frank-dv-v2 key", 32)
bind  = "VFB1" || lp(account_id) || lp(device_id) || kid || enc(1568)
sig   = ML-DSA-87(credential key, "veritra-frank-bind-v2-sig" || SHA-256(bind))
t     = HMAC-SHA256(K, "veritra-frank-dv-v2" || lp(conversation_id) || lp(account_id)
                       || lp(device_id) || kid || c)        entry = kid || t (48 B)
```

Owner check: fetch the bind for (account, device, kid); its signer key must
hash to the device's entry in the sender's verified L1 list (first-sight rule
of D129 unchanged); decapsulate with the report secret inside Rust; recompute
`t`. `K` lives sealed in S's device record, at most 16. A withheld bind
reads `notDesignated` (the server can already withhold). Drops `x25519-dalek`.

## 5. L2-3 sealed sender tokens

**Today** (D123, D128): RFC 9497 POPRF over ristretto255 (`voprf`, `circl`
`oprf`, `go-ristretto`), per account, conversation and day; 200 a day.

What a quantum computer breaks, property by property:

| Property | POPRF ristretto255 today | Why |
|---|---|---|
| Unlinkability of issuance and redemption | **Holds** | The blinded element `r·H(x)` is uniform for any input: information-theoretic, so a quantum server cannot link either |
| Server honesty (one key for all) | Holds **(unverified: our reading of Don–Fehr–Majenz–Schaffner 2019, Fiat–Shamir of special-sound sigma protocols in the QROM)** | The DLEQ proof is statistically sound; plus key pinning |
| Unforgeability (minting tokens) | **Broken** | Discrete log of the public key gives the POPRF key: anyone can mint tokens and post junk into any conversation whose id they know. Not harvest-now; it matters the day such a computer exists, which is the owner's assumption |

| | T1. Epoch posting key from MLS (recommended) | T2. T1 plus POPRF for rationing | T3. POPRF only (as built) | T4. PQ anonymous tokens |
|---|---|---|---|---|
| How | `K_post = MLS-Exporter("veritra-l2-post-v1", lp(group_id) ‖ u64 epoch, 32)`. The committer registers it with its D28 commit upload (any member may re-register the same value). A sealed post carries `tag = HMAC-SHA256(K_post, "veritra-l2-post-mac-v1" ‖ lp(conversation_id) ‖ u64 epoch ‖ lp(idempotency_key) ‖ SHA-256(ciphertext))`; the server checks it in constant time | Both checks on every sealed post | Unchanged | Lattice/isogeny OPRFs or blind signatures (research; none standardized, no Rust+Go libraries). ML-DSA has no blind variant: tokens signed in the clear are linkable at issuance |
| Post-quantum | **Yes**: exporter + HMAC | Membership yes; rationing classical | No (minting) | Yes, on paper |
| Unlinkability | Every member holds the same key: unconditional within the member set; no per-user key to tag, so D123's first-contact key-tagging residual is gone | As T1 | As today | Varies |
| Removed member or device | Cut off at the removal commit (new epoch; no grace for removal commits) | Same | Valid until its day ends (D128 residual) | |
| Rationing | **Per conversation and epoch**, plus per-address limits on the unauthenticated route; per-account fairness **lost**: one member can use up the conversation's sealed budget, others then send identified (they choose, D128) | Per account (classical) | Per account | |
| Timing and volume leaks | Issuance fetch and "second batch" leaks disappear (no fetch); a post under an older epoch's key shows a lagging member | As T1 + today's | As today | |
| Libraries | none new; **drops** `voprf`, `circl/oprf`, `go-ristretto` | keeps them | keeps them | new, unaudited |
| Review point | A second exporter output leaving the core (B6 was the first) | same | | |

**Recommendation: T1.** It is the only option that is post-quantum under the
owner's assumption with standard primitives, it removes three dependencies,
and it closes two D123/D128 residuals. Its cost is per-account rationing.
T2 is the better choice if the owner judges per-member fairness in plain
groups worth a classical component whose failure only lets members exceed
their share. T1 was option A in the ABI 23 options (`3573300e`,
`docs/crypto.md`); D123 chose B before post-quantum was a requirement.

## 6. K2: X-Wing or ML-KEM-1024

Recommendation: **ML-KEM-1024 in the HPKE suite of §1**, superseding D61.

| | X-Wing (D61) | ML-KEM-1024 |
|---|---|---|
| Level | ML-KEM-768 (category 3) + X25519 | Category 5, as MLS |
| Standing | `draft-connolly-cfrg-xwing-kem-06`, HPKE code point 0x647a | FIPS 203; `draft-ietf-hpke-pq` 0x0042 |
| Hedge value | Survives an ML-KEM break | None, but the history it moves was already sent under MLS's ML-KEM-1024, so a hybrid here protects nothing an ML-KEM break would not already expose |
| Code | Extra KEM path | The MLS suite's path |

X-Wing would be the better choice only if MLS itself used a hybrid suite.

## 7. Reset (nothing migrates)

| Reset | Where |
|---|---|
| Every device credential key, enrollment, L1 chain, C4 record, C1 invite v2 signature, C7 record | Server tables for device lists, invites, rooms; app state (demo builds re-setup) |
| Recovery keys (new RK, possibly new length), server recovery auth keys, K1 backups | `account_recovery_*`, K1 store |
| Report keys, D95 report pins, proof pins and first-pin settings, stored reports | `report_inbox_keys`, report tables, app settings |
| Sealed sender: POPRF key, issuance and spent tables, local tokens (schema 43 tables), franking `VFK1` | Migrations 0090/0091 tables dropped by a new migration; local schema bump |
| K2 transfers in flight | `device_history_transfers` |
| W12 update key, M6 service-account devices | Owner offline; re-enroll |
| Every vector and fixture that holds a key or signature | `testing/vectors/`, `mobile/test/fixtures/` |

Counters (crypto ABI, migrations, local schema): one ABI number for the whole
PQ branch, shared with the MLS package; the coordinator assigns them.

## 8. Test vectors

| Vector | Content | Checked in |
|---|---|---|
| `pq-mldsa87-v1.json` | seed → pk; deterministic signature per signing label in this document; negative cases (truncated, flipped hint, wrong key, trailing bytes) | Rust (`ml-dsa`, through the provider), Go (`crypto/mldsa` and circl), Dart via FFI |
| `pq-hpke-mlkem1024-v1.json` | `DeriveKeyPair(ikm)`, seal with fixed randomness, export | Rust (`hpke-rs`), Go (`crypto/hpke`) |
| Wycheproof ML-DSA / ML-KEM | upstream files | Rust (`ml-dsa`, `ml-kem` already run them upstream), Go |
| `k0-recovery-v2.json` | RK → `rk_pub`, `rk_auth_pub`, `rk_list_pub`, `rk_id`, proof signature | Rust, Go (proof verify), Dart |
| `l1-device-list-v2.json` | valid chain; one failing case per rule | Rust, Go, Dart |
| `c6-report-seal-v2.json`, `k1-header-v2`, `k2-handoff-v2` | sealed bytes | Rust, Go (`crypto/hpke`) |
| `l2-frank-dv-v2.json` | bind record, `K`, tags | Rust, Go (independent) |
| `l2-post-tag-v1.json` | exporter output → `K_post` → tag | Rust, Go |
| `service-auth-v2.json`, update-feed fixture | message, key, signature | Rust, Go / Dart |

## 9. Implementation plan

Each package is one reviewable PR, ends with `scripts/test` and
`scripts/lint`, and updates `docs/crypto.md`'s change log.

| # | Package | Done when | Route |
|---|---|---|---|
| P1 | **Primitives.** `crypto/rust/src/pq.rs` (ML-DSA-87 sign/verify through the provider; seed keygen through `ml-dsa`; the HPKE suite constant); Go `internal/pqsig` (verify, test signing); vectors 1–2 | Both vectors pass in Rust, Go and Dart; nothing else changes | Opus review |
| P2 | **Credential-key signatures (3a).** Every Rust size, Go verifier and Dart/SDK format in 3a; regenerated vectors. Lands with or right after the MLS suite package; **agree ownership with the MLS agent first** | Enrollment, link v3, invites, C4, C7, B6 join, leave proofs, K2 signature and M6 work end to end on the demo server | Opus review |
| P3 | **K0 keys (3b).** Derivations, salt v2, RK length (decision 5), server recovery sizes, K1 header `VHC2` | K0-R claim and K1 backup/restore pass live tests | Opus review |
| P4 | **L1 v2 (3c).** Format, Rust/Go/Dart parsers, D102 gate by hash, list reset migration | L1 tests and live L1-5 pass; statement ≤ 12 KiB | Opus review |
| P5 | **HPKE moves (3d).** C6 `VRP2` and the hashed key code, K2 transfer key and `VHH2`, server sizes | Report, owner review and K2 transfer pass live | Opus review |
| P6 | **W12 feed.** Rust verify, OpenSSL ≥ 3.5 script, app key, fixture | Feed verifies in Rust and Dart; script signs and verifies | Sonnet |
| P7 | **M6 service auth** on `sdk-m6-m3` after P1–P2 | `serviceauth` and the SDK pass `service-auth-v2.json` | Sonnet + Opus review |
| P8 | **Franking F1 (§4).** Bind record, server table and routes, owner check, removal of `VFK1`, L1 format 2 and `x25519-dalek` | Live C6 sealed report reads "verified"; framing tests fail as they should | **Opus designs** the detail, then review |
| P9 | **Sealed posting key T1 (§5).** Exporter key, registration in D28 upload, tag check, removal of POPRF routes, tables, `voprf`, `circl/oprf`, `go-ristretto` | Live sealed send and receive; removed member refused at the next epoch | **Opus designs**, then review |
| P10 | **Clean-up.** Remove `ed25519-dalek` and Go `crypto/ed25519` from non-test code, `THIRD_PARTY_NOTICES.md`, `cargo audit`, `docs/security-review.md` wording (D62: never "quantum-proof") | `grep` finds no Ed25519/X25519/ristretto outside tests and the MLS legacy path; audit clean | Sonnet |
| P11 | **Transport (decision 6) and checks.** SDK rustls provider; app TLS; B6 frame cryptor key length; ML-DSA stack use on every platform (G24) | Evidence in `testing/evidence/` | Owner-gated |

Order: P1 → P2 (with MLS) → P3 → P4 → P5 → P8 → P9 → P6, P7 any time after
P2 → P10 → P11. P8 needs P4 and P5; P9 needs only the MLS suite.

## Owner decisions

Answered 2026-12-07 (D146): 1 Go 1.27 and `crypto/mldsa` (done: `.go-version` 1.27.4, `server/internal/devicesig`, the smoke client); 2 F1 and 3 T1, detail researched in `PQ-research-franking-k2.md` and `PQ-research-sealed-sender-t1.md`; 4 ML-KEM-1024; 5 256 bits, 55 characters; 6 open, researched in `PQ-research-transport-limits.md`; 7 accepted; 8 discussed before acceptance (same note).

1. **Go ML-DSA:** move the server to **Go 1.27 and `crypto/mldsa`**
   (recommended), or stay on Go 1.26 with `circl` `mldsa87`.
2. **Franking:** **F1** (recommended; new server table, the server learns
   proof-recipient pins, a signed setup statement; replaces D129's dedicated
   X25519 key and L1 format 2), F2, or F3.
3. **Sealed sender:** **T1** (recommended; supersedes D123's option B, drops
   per-account rationing), T2 (keeps POPRF rationing, classical), or T3
   (as built, forgeable).
4. **K2:** ML-KEM-1024 instead of X-Wing (supersedes D61).
5. **Recovery key:** 256-bit entropy, 55 characters (recommended), or keep
   240 bits.
6. **Transport:** SDK on rustls `aws-lc-rs` (new dependency with a C build;
   licence review needed), app on platform HTTP stacks (new plugins) or wait
   for a Dart BoringSSL with X25519MLKEM768; or accept classical TLS for
   now, stated as a limit.
7. **Dependency:** `ml-dsa` 0.1.2 as a direct Rust dependency (researched
   above, per D128's rule).
8. **Accept the limits in 3g** (passkeys, push, Web PKI, DTLS, code
   signing, possibly AES-128 in the B6 frame cryptor).
