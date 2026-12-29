# Independent security review brief

Production messaging stays off in release builds (`mobile/lib/main.dart`,
`PM_CRYPTO_UNAVAILABLE`, `UnavailableCryptoService`) until this review is done
and every gate in [`../STATE.md`](../STATE.md#release-gates) passes. An LLM
review cannot satisfy it. Independent reviewer: **not assigned**.

Moved here from the former `docs/board.md` on 2026-10-23; the change log of
the crypto surface since the freeze is in [`crypto.md`](crypto.md).

## Frozen design surface

This page names no version numbers for the crypto ABI, the local database, the
server migrations or the crypto crates, because a list kept by hand falls
behind the code. Read them from the candidate itself:

```sh
python3 scripts/release-inventory.py --commit <candidate sha>
```

It also gives the lock hashes, toolchains, server build flags and artifact
hashes. Each release publishes it as `dist/release-inventory.json`. Sign it
together with the commit it names.

- MLS 1.0 through OpenMLS, with one suite,
  `MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87` (0x0906, D145): ML-KEM-1024 for
  key exchange and ML-DSA-87 for signatures. There is no classical suite and no
  switch; key packages, Welcomes, groups and sealed state of any other suite are
  refused. The OpenMLS crates and the ML-DSA crate are release candidates or
  unaudited (D144, D146), an accepted and stated limit.
- Application marker `mls10-openmls-v1`; the server rejects other markers.
- The native ABI in `crypto/rust/include/veritra_crypto.h`. The app refuses a
  library with another ABI version. It includes sender binding (D25) and staged
  membership commits (D28).
- Credentials bind length-prefixed account/device identity and the MLS
  signature key. Key packages are checked against the expected account/device.
- Local state uses SQLite3MC ChaCha20 with a random 256-bit key in platform
  secure storage (Windows DPAPI and the Linux Secret Service on desktop, D26).
  MLS state, rollback counter, affected ciphertext rows, decrypted history,
  dedupe marker, and sync cursor commit atomically.
- Other readable copies, all inside the same encrypted database and nowhere
  else: unsent composer drafts (`local_drafts`, W6, and one row per channel
  of a community's shared group in `local_metadata` under
  `composer.channel_draft.`; deleted in the transaction that queues the
  message), the full-text index of message text
  (`local_message_search`, W10; FTS5 with secure-delete, kept equal to
  `local_messages` by triggers, so an edit, delete, expiry or wipe leaves it at
  once) and the device's copy of conversation mutes. None goes in a backup
  (except history, as before), a log, a push or a request. Expired messages
  (W2) are deleted from `local_messages`, their reactions and the index; the
  expiry is the server's `expires_at`, stamped when the message was decrypted or
  first echoed, and it is not MLS-authenticated. The only exceptions where
  expiry is read from cached envelopes are the schema 10 upgrade and the
  restore of a format 1 or 2 backup, once, for rows that predate the column.
- Decrypted history (D22/D23) lives in `local_messages` and
  `local_message_reactions`, keyed by the authenticated
  `<sender_device_id>:<action_id>`. Edits and deletes apply only when the
  authenticated sender account matches the original. Server-visible
  `crypto_metadata` does not name the payload type.
- `VAP1` application payloads use versioned JSON, padded to at least 1,024 bytes
  and above that by the Padmé rule in 256-byte steps (D146). What padding does
  not hide is listed in [`crypto.md`](crypto.md#l2-padding-abi-23).
  Authenticated context duplicates and verifies conversation, sender device,
  action ID, type, and version after decryption.
- Attachments and backups use independently authenticated AES-256-GCM chunks
  with unique keys/nonces. Attachment keys and content metadata travel only in
  MLS payloads. Recovery uses user-held 256-bit capability and encryption keys;
  older capabilities are invalidated.
- Membership changes (D28) are staged commits accepted only on the group's
  current epoch, bundled with their Welcome and roster change; the server
  delivers encrypted events only inside each device's join cursor.
- Revocation is pending, commit-submitted, then complete only after every
  snapshotted active device confirms processing the MLS removal.
- Device-link and peer-verification transcripts are domain-separated and
  length-prefixed. Safety hashes sort MLS credential/signature-key records and
  bind group ID and epoch.
- Push carries only `new_encrypted_event_available`; no sender or content.
- Call SDP/ICE is an authenticated MLS application payload. Media uses WebRTC
  DTLS-SRTP and operator-controlled TURN. Call lifecycle timing is visible.

## Required review surface

- `crypto/rust/src/mls.rs`, `mls/state.rs`, `attachment.rs`, `ffi.rs`, `lib.rs`
- `mobile/lib/crypto/`, `mobile/lib/storage/`, `mobile/lib/calls/`
- server MLS, message, attachment, backup, revocation, push, and call paths
- every migration in `server/migrations/` that touches MLS messages, key
  packages, devices and signed device lists, revocations, recovery, backups,
  push wake jobs, sessions, call authorization or group membership, including
  rollback and upgrade behaviour. The inventory names the first and the latest
- Android/iOS native push and native crypto packaging
- in-memory voice playback on iOS, macOS and Linux
  (`mobile/lib/features/chat/loopback_clip_server.dart`): a decrypted note is
  served over `http://127.0.0.1` on a random port and a 256-bit random path,
  so it needs the ATS key `NSAllowsLocalNetworking` on iOS and macOS (local
  loads only) and the macOS sandbox entitlement
  `com.apple.security.network.server` (which is not loopback-scoped: the
  code, not the sandbox, keeps the listener on 127.0.0.1)
- `THIRD_PARTY_NOTICES.md`, lockfiles, CI, and release scripts
- the phase-3 SDK slice built early for the alert bot (D139, D140): the M6
  service sign-in signer (`crypto/rust/src/service_auth.rs`,
  `MlsDevice::sign_service_challenge`; ML-DSA-87 since D145, vector
  `service-auth-v2.json`); the
  `veritra_sdk` crate (`sdk/core`: codecs, session, sync stop, outboxes,
  staged commits, sealed state); the server's service accounts, scoped
  challenge-signed tokens, per-principal limits and audit; and the
  `veritra-notify` bot; the bot's owner key and the final change 8, Retire, in
  its device list (`docs/designs/L1-bot-retirement.md`, vector
  `l1-owner-key-v1.json`). The SDK gate (`unreviewed-demo`) stays closed in
  every release build
- the OpenMLS 0.9.0 → 0.9.2 upgrade, the `hpke-rs-libcrux` placeholder that
  retired the libcrux advisory exceptions, and the RUSTSEC-2026-0387 exception
  (G27)
- the OpenMLS 0.9.2 → 0.10.0-rc.1 and voprf 0.5.0 → 0.6.0-pre.2 move (D144):
  release candidates, the explicit 0.9 leaf capabilities, and the 0.9 state
  fixture (`crypto/rust/tests/openmls_0_9_state.rs`)

## Mandatory failure cases

Test credential substitution, wrong conversation/group, unknown payload
version, padding/framing corruption, replay, duplicate/out-of-order delivery,
offline epoch gaps, wrong local database key, state rollback, interrupted
atomic commit, attachment reorder/truncation/wrong key, backup rollback/wrong
key/process death, revoked-device reconnect, stale-epoch membership commits,
malicious push payloads, plaintext call metadata, and ABI ownership/panic
failures.

The server is untrusted for confidentiality. It necessarily observes account,
device, membership, conversation, timing, ciphertext sizes, call lifecycle,
push-provider token, and attachment/backup size metadata. Anonymous routing,
federation and hidden metadata are not claimed. Post-quantum protection covers
the MLS groups and device signatures only. Recovery keys, franking, sealed
sender, the device-history transfer, the update signature and app transport
still use classical keys ([`designs/PQ-non-MLS.md`](designs/PQ-non-MLS.md)), so
the product is not called quantum-proof (D62).

## Reviewer reproduction

```sh
./scripts/lint.sh
./scripts/test.sh
./scripts/license-check.sh
./scripts/audit-rust.sh
./scripts/build-mobile-crypto.sh android
cd mobile && flutter analyze && flutter test && flutter build apk --release --flavor play
```

On macOS, also run `./scripts/build-mobile-crypto.sh ios`, an unsigned release
build (it refuses a crypto library built from uncommitted sources, D134), and
the approved signing workflow. The release workflow generates SBOM,
checksums, and provenance only after every gate passes.

## Signed-device matrix (G24)

Every row is pending until it is run on signed builds of one frozen candidate
commit. Record sanitized platform versions and artifact digests, never device
identifiers or signing material.

The exact steps per row, the preflight and the evidence record are in
[`g24-device-matrix.md`](g24-device-matrix.md) (`scripts/g24-matrix.py`).

| Real-device flow | Android | iOS |
|---|---|---|
| Setup, invite, DM/group | Pending hardware | Pending hardware |
| Device link and SAS | Pending hardware | Pending hardware |
| Offline catch-up and restart | Pending hardware | Pending hardware |
| Attachment and backup restore | Pending hardware | Pending hardware |
| Revocation reconnect ordering | Pending hardware | Pending hardware |
| FCM/APNs background wake | Pending credentials/hardware | Pending credentials/hardware |
| TURN call under network changes | Pending TURN/hardware | Pending TURN/hardware |
| LAN TLS with a private CA (T48B) | Pending hardware | Pending hardware |
| TalkBack/VoiceOver/large text/reduced motion | Pending hardware | Pending hardware |

### Signed artifact evidence

The release needs exactly one `signed-release` record per platform
(`veritra-mobile-artifact/1`, decision D37), built from the candidate by a
workflow other than CI, staged with its file for `release.yml`, and attested
there with `gh attestation verify`. The debug builds hosted CI makes are
recorded and checked, but never count: iOS `simulator-debug` (job
`mobile-ios`) and Android `emulator-debug` (the demo APK, job `mobile`).

| Platform | Signed file | Structural checks in `check-release-evidence.py` |
|---|---|---|
| iOS | `.ipa` | One `Payload/*.app`, iphoneos plist whose `CFBundleIdentifier` is the pinned `ios.bundle_id`, arm64 iOS Mach-O with a code signature, distribution profile (`get-task-allow=false`) whose `TeamIdentifier` is exactly the pinned `ios.team_id` and whose `application-identifier` is `<team>.<bundle>` (and `com.apple.developer.team-identifier`, when present, the team). A crypto build record `veritra-crypto/build-info.txt` in the app that says `source_tree_dirty=false` exactly once (D134; the Runner's Crypto Build Record phase copies it in and refuses a release build without it). The same zip rules as Android: no comment, one end record, no ZIP64 or multi-disk records, no duplicate entry names |
| Android | `.apk` (not `.aab`) | `org.veritra.private_messenger` (the no-namespace `package` attribute, raw string equal to the typed one, as Android reads it), not debuggable, `minSdkVersion` 24 or later (older releases verify only v1), arm64 crypto library, a crypto build record `assets/veritra-crypto/build-info.txt` that says `source_tree_dirty=false` exactly once (D134), an APK Signature Scheme v2 block (Android 7.0-8.1 never read v3) and any v3 blocks, each with exactly one signer whose certificate SHA-256 is the pinned `android.release_certificate_sha256` (the record's `signing.certificate_sha256` must name it too) and is not the Android debug certificate. Each block's public key must be that certificate's, and its signatures and signed content digests must verify over the APK (RSA PKCS#1 v1.5 or PSS, ECDSA P-256 or P-384; the pinned certificate is public, so naming it proves nothing). Archives a lenient parser could read differently from Android are refused: a zip comment, a second end-of-central-directory signature, ZIP64 or multi-disk records, duplicate entry names, and a manifest with a second (or late) string pool or resource map, a `manifest` element that is not the single root, or two attributes of one name or resource ID in an element |

Both bind the platform, type, candidate commit, the file's sha256 and the
provenance (workflow, job, run, source commit). A signed file with the same
digest as a debug build blocks. The checks are structural, plus the Android signature and digest verification above; the signed build
runs `codesign --verify` or `apksigner verify`, and the attestation proves
which workflow and commit made the file. Signing-key rotation (several
certificates) is not accepted yet.

#### Pinning the Android release certificate

`release/release-policy.json` holds `"android": {"release_certificate_sha256": null}`.
While it is null, the checker refuses every Android `signed-release` record
("pin the release certificate first"), so the release stays blocked. The
owner pins the certificate of the key that signs the G24 release APK once,
before the candidate is frozen:

1. Read its SHA-256 from a signed APK with
   `apksigner verify --print-certs app-play-release.apk` ("Signer #1 certificate
   SHA-256 digest"), or from the keystore with
   `keytool -list -v -keystore release.jks -alias <alias>` (the `SHA256:`
   line, with the colons removed and the letters lower-cased).
2. Write it as 64 lowercase hex characters, for example
   `"release_certificate_sha256": "3f2a…"` (all 64), in a reviewed pull
   request to `main`. Anything else (upper case, colons, a `sha256:` prefix,
   extra keys) blocks every gate.
3. Freeze the candidate after that merge. The checker reads the policy from
   the candidate tree, so the pin is part of what the approvals review.

Changing the key means changing the pin the same way.

#### Pinning the iOS team and bundle IDs

`release/release-policy.json` also holds `"ios": {"team_id": null, "bundle_id": null}`.
While either is null, the checker refuses every iOS `signed-release` record
("pin first"). The owner sets both in the same reviewed pull request as the
Android pin, before the candidate is frozen:

- `team_id`: the 10-character Apple Developer Team ID (upper-case letters
  and digits), shown under Membership in the developer account, or as
  `TeamIdentifier` in the distribution profile
  (`security cms -D -i profile.mobileprovision`).
- `bundle_id`: the app's bundle ID, `PRODUCT_BUNDLE_IDENTIFIER` of the
  Runner target (`org.veritra.privateMessenger` in the Xcode project today),
  which must also be the profile's explicit App ID; wildcard profiles fail.

A real export has not been run through these checks yet. G24 must confirm on
its first signed `.ipa` that Xcode writes no zip comment or ZIP64 records.

## Recording an approval

An approval file cannot sit in the commit it approves: it would have to
contain that commit's own SHA. So the frozen candidate is merged to `main`
first, and each approval lands later, in its own pull request, at
`release/approvals/<candidate sha>/production-crypto.json` or
`independent-review.json`:

```json
{
  "schema": "veritra-release-approval/1",
  "approval": "independent_review",
  "status": "approved",
  "reviewed_commit": "<candidate sha>",
  "reviewed_tree": "<output of: git rev-parse CANDIDATE^{tree}>",
  "reviewer": "<name>",
  "reviewer_is_author": false
}
```

`production_crypto` also has `"behavior_test": "pass"`. No other keys are
allowed. The release tag points at the candidate. `release.yml` reads the
approvals from the tip of the default branch, never from the tag or a pull
request, and `scripts/check-release-evidence.py` blocks unless:

- that tip descends from the candidate;
- each approval names the candidate and its tree;
- each approval has a non-empty `reviewer` and `reviewer_is_author` exactly
  `false`, and the `reviewer` is not the candidate commit's git author (the
  whole field equal to its name, or its email as one word of the field, as
  in `Name <email>`; ignoring case, raw and after `.mailmap`);
- the change that put each approval on `main` (a merged pull request counts
  as one change) came after the candidate and touched nothing outside
  `release/approvals/<candidate sha>/`.

The reviewer checks are self-declared: `reviewer` is free text and git
author names and emails are whatever the committer configured. They catch an
author approving under their own recorded identity, not a false name; the
real control is who may merge to `main`.

Git is read with replace refs and grafts disabled (`GIT_NO_REPLACE_OBJECTS=1`,
`GIT_GRAFT_FILE` pointed at a path that cannot exist), so local history
rewrites cannot make an unrelated commit descend from the candidate.

The published release evidence records the approvals commit and the sha256
of each approval file.

## Findings log

Record each independent finding with its ID, severity, affected revision and
file, remediation revision, reviewer retest, and residual-risk decision.
Critical and high findings are fixed and independently retested; lower ones
need an explicit residual-risk acceptance. Only then are both fail-closed
gates changed, after G24 is rerun on the final reviewed commit.

| ID | Severity | Revision / file | Remediation | Retest | Decision |
|---|---|---|---|---|---|
| — | — | — | — | — | No reviewer assigned yet |
