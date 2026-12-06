# Third Party Notices

This project is licensed AGPL-3.0-or-later. Dependency licenses must be compatible with that license and tracked here before release.

## Direct Runtime Dependencies

| Component | Use | License | Notes |
| --- | --- | --- | --- |
| `modernc.org/sqlite` | Pure-Go SQLite driver | BSD-style / compatible notices required | Chosen to support single-binary builds without CGO. Verify exact transitive notices during release. |
| `golang.org/x/crypto` | Password hashing helpers | BSD-3-Clause | Used for password fallback hashing. |
| `github.com/SherClockHolmes/webpush-go` | RFC 8291 Web Push encryption and VAPID | MIT | Server-side optional generic wake delivery; pinned in `server/go.mod`. |
| `github.com/go-webauthn/webauthn` v0.18.2 | Server-side WebAuthn verification for passkey sign-in (B7) | BSD-3-Clause | Owner-approved (D89), pinned in `server/go.mod`. Off unless the operator sets `PRIVATE_MESSENGER_PASSKEYS=on`. Attestation `none`; the library only verifies. Brings `github.com/go-webauthn/x` v0.3.1 (BSD-3-Clause), `github.com/fxamacker/cbor/v2` v2.9.4 (MIT), `github.com/x448/float16` v0.8.4 (MIT), `github.com/google/go-tpm` v0.9.8 (Apache-2.0), `github.com/go-viper/mapstructure/v2` v2.5.0 (MIT), `github.com/tinylib/msgp` v1.6.4 (MIT) and `github.com/philhofer/fwd` v1.2.0 (MIT); `github.com/golang-jwt/jwt/v5` moves to v5.3.1 (MIT). |
| `github.com/cloudflare/circl` v1.6.5 | L2-3 sealed sender tokens: the RFC 9497 POPRF server (`oprf`, ristretto255-SHA512) that evaluates blinded token nonces with a batch DLEQ proof and recomputes spent tokens. Since D145 also `sign/mldsa/mldsa87`: the server's check of device signatures outside MLS (`internal/devicesig`: enrollment and link proofs, L1 lists, invitation bindings, M6 service sign-in) | BSD-3-Clause | Pinned in `server/go.mod` (D123). Off unless the operator sets `PRIVATE_MESSENGER_SEALED_SENDER=1`. Brings `github.com/bwesterb/go-ristretto` v1.2.4 (MIT). No published audit of the `oprf` package; its tests run the RFC 9497 vectors. |
| `org.unifiedpush.android:connector` 3.3.3 | Android push distributor registration and RFC 8291 decryption | Apache-2.0 | Official connector; receives only a fixed generic wake event. Included in all Android flavors (`play` and `fdroid`); used without Firebase or Google Play services in the `fdroid` flavor. |
| `com.google.firebase:firebase-messaging` 25.0.1 | Native Android FCM wake delivery | Apache-2.0 | Exact dependency; data is restricted to a fixed generic wake. Firebase/Google service terms apply when enabled. Included only in the `play` flavor; completely excluded from the F-Droid (`fdroid`) flavor. |
| `flutter_webrtc` 1.6.2+hotfix.3 | Native Android/iOS WebRTC audio/video and DTLS-SRTP media | MIT | Exact Flutter dependency from the verified flutter-webrtc.org publisher; bundles platform WebRTC components whose notices are included by release packaging. |
| `livekit_client` 2.13.2 | B6 group-call media transport: the connection to the operator's LiveKit SFU (O1, D106) | Apache-2.0 | Direct Flutter dependency, exact version (published 2026-10-26; pins `flutter_webrtc` 1.6.3). Its end-to-end encryption manager is not used: the app attaches libwebrtc frame cryptors itself with MLS-derived keys, fail closed. New transitive packages, pinned in `mobile/pubspec.lock`: `asn1lib` 1.6.8 (BSD-2-Clause), `connectivity_plus` 7.3.1 and `connectivity_plus_platform_interface` 2.1.0 (BSD-3-Clause), `dart_jsonwebtoken` 3.4.1 (MIT), `mime_type` 1.0.1 (MIT), `nm` 0.5.0 (MPL-2.0, Linux only through `connectivity_plus`; file-level copyleft, unmodified, as for `dbus`), `pointycastle` 4.0.0 (MIT, with Apache-2.0 scrypt code and an LGPL-3.0/MPL-2.0 notice in its `licenses/` folder), `protobuf` 6.1.0 (BSD-3-Clause) and `sdp_transform` 0.3.2 (MIT). Native: Android adds `io.livekit:noise` 2.0.0 (Apache-2.0, a kissfft wrapper); the WebRTC SDK (`io.github.webrtc-sdk:android` / `WebRTC-SDK` 150.7871.04) and the JitPack `audioswitch` fork are the ones `flutter_webrtc` already pulls in. The SFU sees ciphertext frames and sealed track announcements only. |
| `com.google.crypto.tink:tink-android` 1.21.0 | Android keystore-backed Web Push key handling | Apache-2.0 | Forced to one Android artifact to avoid duplicate classes across secure storage and UnifiedPush. |
| `flutter_secure_storage` | Platform secure storage for mobile sessions | BSD-3-Clause | Direct Flutter dependency; platform packages are pulled transitively by `flutter pub get`. |
| `drift` 2.34.4 | Typed transactional mobile persistence and schema migrations | MIT | Direct Flutter dependency; used only over the encrypted SQLite3MC connection. |
| `sqlite3` 3.5.2 | Native SQLite bindings and verified build-hook artifacts | MIT | Configured with the `sqlite3mc` hook; system SQLite fallback is not used. |
| SQLite3 Multiple Ciphers | ChaCha20-Poly1305 encryption for the mobile database | MIT | Bundled through `sqlite3` 3.5.2 build hooks; the cipher is selected and verified explicitly before schema access. |
| `path_provider` 2.1.6 | Private application-support database location | BSD-3-Clause | Direct Flutter dependency maintained by flutter.dev. |
| `ffi` 2.2.0 | Dart bindings for the reviewed native MLS ABI | BSD-3-Clause | Direct Flutter dependency pinned in `mobile/pubspec.lock`. |
| `qr_flutter` 4.1.0 | Device-link QR rendering | BSD-3-Clause | Direct Flutter dependency pinned in `mobile/pubspec.lock`. |
| `mobile_scanner` 7.4.2 | Device-link QR scanning | BSD-3-Clause | Direct Flutter dependency. Android uses ML Kit, iOS uses the system Vision framework, and web uses ZXing; include their applicable notices/terms in release review. |
| `web` 1.1.1 | Browser API bindings used by `mobile_scanner` | BSD-3-Clause | Transitive Flutter dependency pinned in `mobile/pubspec.lock`. |
| `file_selector` 1.1.0 | Picking a file to send as an encrypted attachment, and choosing where to save one on desktop | BSD-3-Clause | Direct Flutter dependency maintained by flutter.dev; its platform packages (`file_selector_android`, `_ios`, `_linux`, `_macos`, `_windows`, `_web`, `_platform_interface`) and `cross_file` 0.3.5+5 come with it. The file is encrypted on the device before upload. |
| `desktop_drop` 0.8.4 | Dropping files onto the chat window on desktop to attach them | Apache-2.0 | Direct Flutter dependency, exact version (0.9.x needs Flutter 3.47). Desktop only; the dropped files are encrypted on the device before upload. Brings `cross_file` and `universal_platform` 1.1.0 (MIT). |
| `pasteboard` 0.6.0 | Pasting images and files from the system clipboard into the composer | Apache-2.0 | Direct Flutter dependency, exact version. Reads the clipboard only on an explicit paste. Brings `dbus` 0.7.15 (MPL-2.0, Linux only; file-level copyleft, no source changes made, compatible with AGPL-3.0-or-later), `uuid` 4.6.0 (MIT) and `xml` 7.0.1 / `petitparser` 7.0.2 (MIT) as transitive dependencies pinned in `mobile/pubspec.lock`. |
| `open_filex` 5.0.0 | Opening a decrypted non-image attachment in another app on phones | BSD-3-Clause | Direct Flutter dependency, exact version. The file is decrypted to a temporary file in the app cache and deleted afterwards and at startup. |
| `record` 7.1.2 | Recording a voice note from the microphone to a private cache file, to be sent as an encrypted attachment | BSD-3-Clause | Direct Flutter dependency, exact version (owner-approved for B1). Records only after the user taps record and the OS permission is granted; the audio never leaves the device unencrypted. Brings `record_android` 2.2.0, `record_ios` 2.1.1, `record_linux` 2.1.3, `record_macos` 2.1.1, `record_windows` 2.3.0, `record_web` 2.1.3 and `record_platform_interface` 2.1.0 (all BSD-3-Clause), pinned in `mobile/pubspec.lock`. |
| `audioplayers` 6.8.1 | Playing a received voice note inline from a decrypted temporary file | MIT | Direct Flutter dependency, exact version (owner-approved for B1; neither the repo nor `record` plays audio). Plays local files only; no network use. Brings `audioplayers_android` 5.3.0, `_darwin` 6.5.0, `_linux` 4.3.0, `_windows` 4.4.1, `_web` 5.3.0 and `_platform_interface` 7.2.0 (all MIT); other transitive packages were already in the lockfile. Linux builds need GStreamer development packages. |
| `http` 1.6.0 | HTTP client pulled in by the `file_selector` packages | BSD-3-Clause | Transitive Flutter dependency pinned in `mobile/pubspec.lock`; the app does not use it. |
| `html` 0.15.7 | Parses the metadata (title, description, Open Graph tags) of a page the sender's app fetched for a link preview (B2). Never run on received content | MIT | Direct Flutter dependency, exact version, owner approval pending (no decision recorded in STATE.md yet); maintained by dart.dev (html5lib port, licence text names "The Authors"). Brings `csslib` 1.0.2 (BSD-3-Clause, dart.dev; new to the lock) and `source_span` (already present). No network use of its own. |
| `passkeys` 2.24.1 | Passkey sign-in and registration through the platform's own passkey service (B7); the app never sees a private key | BSD-3-Clause | Direct Flutter dependency, exact version (owner-approved, D89/D93). Federated packages pinned exactly in `mobile/pubspec.yaml`: `passkeys_platform_interface` 2.11.0, `passkeys_android` 2.15.0, `passkeys_darwin` 0.4.8, `passkeys_windows` 0.1.6, `passkeys_web` 2.11.0 and `passkeys_doctor` 1.7.0 (all BSD-3-Clause, corbado.com). The app never turns on the plugin's debug mode, which would fetch the server's `.well-known` files. Off on Linux, where the plugin has no support. |
| `androidx.credentials` 1.6.0 (`credentials`, `credentials-play-services-auth`) | Android Credential Manager, used by `passkeys_android` to create and use passkeys | Apache-2.0 | Transitive Android dependency of `passkeys_android` 2.15.0 (minSdk 23; the app needs 24 or later, D41). Play services verify the app against the server's `assetlinks.json`, so Google learns the server's hostname. An F-Droid flavour would have to leave this out. |
| `device_info_plus` 13.3.0 and `package_info_plus` 10.2.2 | Pulled in by `passkeys_doctor`; the app calls neither | BSD-3-Clause | Transitive Flutter dependencies pinned in `mobile/pubspec.lock`, with their `_platform_interface` packages. Native plugins on every platform, Linux and Windows included. `web`, `convert` and `json_annotation` (BSD-3-Clause, dart.dev) come in the same way. |
| `tray_manager` 0.5.3 | Desktop tray icon and menu (Open, Quit) so the app keeps syncing with the window closed | MIT | Direct Flutter dependency, exact version; 0.6 and later need Flutter 3.47. Brings `menu_base` 0.1.1 (MIT) and `shortid` 0.1.2 (BSD-3-Clause). Linux needs `libayatana-appindicator3` at run time. No network use. |
| `window_manager` 0.5.2 | Hide-to-tray on close, show/focus, and window focus state on desktop | MIT | Direct Flutter dependency, exact version. Brings `screen_retriever` 0.2.2 (MIT) and its platform packages. No network use. |
| `local_notifier` 0.1.6 | Windows toast (and Linux/macOS) notifications built on the device after decryption | MIT | Direct Flutter dependency, exact version. Brings `uuid` 4.6.0 (MIT). Creates a Start menu shortcut on Windows, which toasts need. Linux needs `libnotify`. No network use. |
| `aes-gcm` 0.11.1 | Authenticated encryption for platform-wrapped MLS state, attachment, and backup chunks | Apache-2.0 OR MIT | Exact version pinned; does not replace MLS message protection. |
| `ed25519-dalek` 3.0.0 | Signs the K0 recovery-enrollment proof with the Ed25519 key derived from the recovery key, and checks L1 device-list signatures | BSD-3-Clause | Exact version pinned (`=3.0.0` in `crypto/rust/Cargo.toml`; this line said 2.2.0 until 2026-11-12, the version D78 first approved); direct dependency approved in D78. Since 2026-12-06 (D144) the 2.x line is gone: `openmls_basic_credential` and `openmls_rust_crypto` 0.7.0-rc.1 use 3.0.0 too. |
| `x25519-dalek` 3.0.0 | L2-3 designated-verifier franking: each device's dedicated X25519 franking key and the static-DH tag an instance owner checks with its report key | BSD-3-Clause | Exact version pinned, `default-features = false`, features `static_secrets` (an empty flag that exposes `StaticSecret`) and `zeroize`; owner-approved 2026-11-12 after research. Also used by `hpke-rs-rust-crypto` 0.8 (OpenMLS 0.10.0-rc.1; through `x-wing` before 2026-12-06); uses the already-locked `curve25519-dalek` 5.1.0 (5.0.0 until 2026-12-06, RUSTSEC-2026-0620), now the only copy. No advisories. Low-order and all-zero results and non-canonical keys are refused in `crypto/rust/src/l2_frank.rs`, not by the crate. |
| `openmls` 0.10.0-rc.1 | MLS 1.0 group state and message processing | MIT | Exact version pinned in `crypto/rust/Cargo.lock`; sensitive debug features are disabled. A release candidate, pinned by owner decision D144 (2026-12-06; 0.9.2 before) to drop `curve25519-dalek` 4.1.3; replace with 0.10.0 when it ships. Maintained by the OpenMLS project (Phoenix R&D / Cryspen); the SRLabs audit funded by the Sovereign Tech Agency covered earlier releases (fixes in 0.7.3/0.8.1), not this one. Not yanked; no advisory against it. Needs Rust 1.94. Brings `maybe-async` 0.2.11 (MIT, a proc macro for its sync/async traits) and `syn` 3 (MIT OR Apache-2.0, build time). |
| `openmls_basic_credential` 0.7.0-rc.1 | Basic MLS credential signing keys | MIT | Exact version pinned (0.6.0 before D144); used to bind the application device identity to MLS credentials. Release candidate, as `openmls`. |
| `openmls_rust_crypto` 0.7.0-rc.1 | RustCrypto provider for OpenMLS | MIT | Exact version pinned (0.6.0 before D144); native provider core only, pending platform-secure persistence review. Release candidate, as `openmls`. Brings `hpke-rs` 0.8.1 (MPL-2.0, Cryspen; file-level copyleft, unmodified) and RustCrypto's elliptic-curve 0.14 family (`p256`, `p384`, `k256` 0.14, `primefield`, `wnaf`, `serdect`; Apache-2.0 OR MIT). |
| `openmls_traits` 0.7.0-rc.1 | OpenMLS provider and storage traits | MIT | Exact version pinned (0.6.0 before D144). Release candidate, as `openmls`. |
| `ml-dsa` 0.1.2 | D145: verifies, outside MLS, the signatures a device's ML-DSA-87 MLS credential key makes (L1 device lists, C7 records, C4 leave proofs, enrollment and device-link proofs, K2 frames, handoffs, M6 service sign-in challenges); OpenMLS signs and verifies MLS with the same crate | Apache-2.0 OR MIT | Exact version pinned (`=0.1.2`); direct dependency added 2026-12-06 with the owner's post-quantum decision D145, already in the graph through `openmls_rust_crypto` and `openmls_basic_credential` (feature `draft-ietf-mls-pq-ciphersuites`), so the pin adds no crate. Maintained by RustCrypto (`RustCrypto/signatures`); the README states it has never been independently audited. One past advisory, RUSTSEC-2025-0144 (timing side channel in decomposition, fixed in 0.1.0-rc.3); 0.1.2 is not affected. Signs deterministically (FIPS 204 deterministic variant). |
| `serde_json` 1.0.154 | Serializes a key-package hash reference into the storage key OpenMLS's memory storage uses, for a direct lookup | MIT OR Apache-2.0 | Exact version pinned; direct dependency approved in D76 (already in the graph through `openmls_memory_storage`). |
| `sha2` 0.11.1 | SHA-256 enrollment key-package commitment | Apache-2.0 OR MIT | Exact version pinned; used only to bind the public key package into the signed enrollment proof. |
| `tls_codec` 0.5.0 | RFC 9420 TLS presentation-language encoding | MIT | Exact version pinned for MLS transport serialization. |
| `voprf` 0.6.0-pre.2 | L2-3 sealed sender tokens: the RFC 9497 POPRF client (ristretto255-SHA512) that blinds token nonces and checks the server's proof | MIT | Exact version pinned, `default-features = false`, feature `ristretto255-ciphersuite` only (D123; 0.5.0 until D144). A pre-release by owner decision D144; replace with 0.6.0 when it ships. Maintained by Kevin Lewi (facebook/voprf); not yanked, no advisory. Brings `derive-where` and `displaydoc` (MIT OR Apache-2.0, build-time macros) and `hash2curve` 0.14.0 (RustCrypto, Apache-2.0 OR MIT); uses the already-locked `elliptic-curve` 0.14.3, `curve25519-dalek` 5.1.0 and `sha2` 0.11.1. No published audit of any voprf release (the 2021 NCC Group review of opaque-ke covered a pre-RFC voprf). |
| `rand_core` 0.10.1 | The RNG traits `voprf` 0.6 takes | MIT OR Apache-2.0 | Exact version pinned, no default features (0.6.4 with `getrandom` until D144). Already in the graph through `rand` 0.10 and `chacha20` 0.10. |
| `getrandom` 0.4.3 | OS randomness (`SysRng`) for the token nonces and blinds | MIT OR Apache-2.0 | Exact version pinned, feature `sys_rng` (D144). Already in the graph with that feature through `crypto-bigint` 0.7 and `rand` 0.10; rust-random project. |
| Flutter SDK | Mobile client framework | BSD-3-Clause | Toolchain, not vendored. |

## Mobile Localization Dependencies

Added for T44C (localization scaffolding). The Serbian translation added no further dependency.

| Component | Use | License | Notes |
| --- | --- | --- | --- |
| `flutter_localizations` (Flutter SDK 3.44.0) | Material/Cupertino/Widgets localizations and locale-aware date formatting | BSD-3-Clause | Part of the Flutter SDK (`sdk: flutter`); not fetched from pub.dev. |
| `intl` 0.20.2 | Message lookup and plural/date formatting used by the generated `mobile/lib/l10n` code | BSD-3-Clause | Direct Flutter dependency pinned to the exact version `flutter_localizations` requires in Flutter 3.44.0; maintained by dart.dev. Its `path` dependency was already in the lock. |

## Generated Data

| Data | Use | License | Notes |
| --- | --- | --- | --- |
| Unicode character names and the Emoji property (Unicode 15.0, read from Perl 5.38) | `mobile/lib/features/chat/emoji_data.dart`: the emoji list of the reaction picker, with searchable names | Unicode License v3 | Generated by `scripts/gen-emoji-data.py`; not a dependency. The Unicode copyright notice and permission notice apply to the names. |
| ISO 3166-1 alpha-2 country names (tzdata `iso3166.tab`) | The same file: flag names for search | Public domain | Same generator. |

### Unicode License v3

The character names and emoji properties above are from the Unicode Character Database and are used under this notice:

```
COPYRIGHT AND PERMISSION NOTICE

Copyright © 1991-2025 Unicode, Inc.

NOTICE TO USER: Carefully read the following legal agreement. BY
DOWNLOADING, INSTALLING, COPYING OR OTHERWISE USING DATA FILES, AND/OR
SOFTWARE, YOU UNEQUIVOCALLY ACCEPT, AND AGREE TO BE BOUND BY, ALL OF THE
TERMS AND CONDITIONS OF THIS AGREEMENT. IF YOU DO NOT AGREE, DO NOT
DOWNLOAD, INSTALL, COPY, DISTRIBUTE OR USE THE DATA FILES OR SOFTWARE.

Permission is hereby granted, free of charge, to any person obtaining a
copy of data files and any associated documentation (the "Data Files") or
software and any associated documentation (the "Software") to deal in the
Data Files or Software without restriction, including without limitation
the rights to use, copy, modify, merge, publish, distribute, and/or sell
copies of the Data Files or Software, and to permit persons to whom the
Data Files or Software are furnished to do so, provided that either (a)
this copyright and permission notice appear with all copies of the Data
Files or Software, or (b) this copyright and permission notice appear in
associated Documentation.

THE DATA FILES AND SOFTWARE ARE PROVIDED "AS IS", WITHOUT WARRANTY OF ANY
KIND, EXPRESS OR IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF
MERCHANTABILITY, FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT OF
THIRD PARTY RIGHTS. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR HOLDERS
INCLUDED IN THIS NOTICE BE LIABLE FOR ANY CLAIM, OR ANY SPECIAL INDIRECT
OR CONSEQUENTIAL DAMAGES, OR ANY DAMAGES WHATSOEVER RESULTING FROM LOSS OF
USE, DATA OR PROFITS, WHETHER IN AN ACTION OF CONTRACT, NEGLIGENCE OR
OTHER TORTIOUS ACTION, ARISING OUT OF OR IN CONNECTION WITH THE USE OR
PERFORMANCE OF THE DATA FILES OR SOFTWARE.

Except as contained in this notice, the name of a copyright holder shall
not be used in advertising or otherwise to promote the sale, use or other
dealings in these Data Files or Software without prior written
authorization of the copyright holder.
```

## Reference Projects Studied, Not Copied

Signal/libsignal, OpenMLS, Matrix/Synapse/Element, SimpleX Chat, Mattermost, Zulip, Rocket.Chat, Stoat/Revolt, PocketBase, Pion, LiveKit, Caddy, UnifiedPush, ntfy, and MiroTalk were studied for architecture, deployment, crypto, licensing, and self-hosting lessons. No source code from these projects is copied into this repository.

OpenMLS dependency review (2026-09-24, OpenMLS 0.9.0 / hpke-rs 0.7; patch
update to OpenMLS 0.9.2 and sha2 0.11.1 on 2026-10-23, same graph and
licenses, for GHSA-gc79-23g3-8g52, GHSA-p276-g3f3-wwgh and GHSA-94v4-rg25-x625): the
locked graph contains 205 third-party packages. Every package declares a
license. The observed SPDX expressions are MIT, Apache-2.0, ISC, BSD-1-Clause,
BSD-2-Clause, BSD-3-Clause, MPL-2.0, Unicode-3.0, LLVM-exception,
LGPL-2.1-or-later, Unlicense, and dual-/multi-license alternatives that include
MIT or Apache-2.0. `cargo audit` reports no vulnerabilities and needs no
exceptions. The post-quantum crates (`ml-kem`, `ml-dsa`, `x-wing`) compile but
stay unreachable while the classical suite is pinned, and `crabgrind` builds
only under `cfg(valgrind_ct_test)`. No sensitive OpenMLS debug feature is
enabled. Preserve the generated SPDX SBOM and upstream license texts with
releases; Android/iOS artifact review remains required before enabling the
mobile ABI.

G27 update (2026-11-21): `hpke-rs-libcrux` is replaced through
`[patch.crates-io]` by an empty in-repository placeholder
(`crypto/rust/stubs/hpke-rs-libcrux`, AGPL-3.0-or-later, no third-party code)
that is never built, so the 14 libcrux crates behind it leave `Cargo.lock`.
The locked graph now holds 195 third-party packages, all with declared
licenses; `cargo audit` needs one exception (RUSTSEC-2026-0387, see
`crypto/rust/audit-policy.json`).

SDK dependency review (2026-12-05, D139/D140; phase-3 SDK in `sdk/`, root
`Cargo.lock`): the SDK links the crypto core as a path dependency, and
`scripts/check-sdk-lock.py` keeps every crate the core builds with at the
version `crypto/rust/Cargo.lock` locks, so the review above covers them. Crates
the SDK adds of its own:

| Crate | Used for | License | Notes |
|---|---|---|---|
| `base64` 0.22.1 | Standard base64 of commit-bundle and envelope fields, as the server and the Dart client write them (`veritra_sdk`) | MIT OR Apache-2.0 | Exact version pinned in `sdk/core/Cargo.toml`; no dependencies of its own; no advisories. |
| `serde` 1.0.228 (with `derive`) | The SDK's sealed session state and the bot's storm-guard state as JSON | MIT OR Apache-2.0 | Same version the core already locks; `derive` adds `serde_derive` 1.0.228, also already in the core's graph. |
| `ureq` 2.12.1 | The SDK's and the bot's blocking HTTPS client (D141): Veritra API, and the bot's read-only Grafana, GitHub and Healthchecks polls | MIT OR Apache-2.0 | Exact version, `default-features = false`, feature `tls` only (no compression, cookies, JSON or proxy features). Brings `rustls` 0.23.48 (Apache-2.0 OR ISC OR MIT), `ring` 0.17.14 (Apache-2.0 AND ISC), `rustls-webpki` 0.103.17 and `untrusted` 0.9.0 (ISC), `rustls-pki-types` 1.16.0, `url` 2.5.9, `idna` 1.1.0, `percent-encoding`, `form_urlencoded`, `once_cell`, `log`, `smallvec`, `utf8_iter`, `utf_types` (MIT OR Apache-2.0), the ICU4X normalizer crates (`icu_*`, `zerovec`, `yoke`, `zerofrom`, `zerotrie`, `tinystr`, `litemap`, `writeable`, `potential_utf`; Unicode-3.0), `synstructure` (MIT), `stable_deref_trait`, and `webpki-roots` 0.26.11/1.0.12 (CDLA-Permissive-2.0: the Mozilla CA list as data; new to the project, permissive, compatible with AGPL distribution with its notice kept). No advisories at review. Owner's default in D106 accepts SDK-owned transport dependencies after this review. |

Together with `aes-gcm`, `sha2` and `getrandom` (already listed above, same versions)
these are every crate the SDK and `veritra-notify` add; `cargo audit` runs on
the root `Cargo.lock` too (`scripts/audit-rust.sh`).

D144 update (2026-12-06, OpenMLS 0.10.0-rc.1 / hpke-rs 0.8.1 / voprf
0.6.0-pre.2): the placeholder is gone, since hpke-rs 0.8 locks patched
libcrux versions; its libcrux backend and 16 libcrux crates behind it
(Cryspen, Apache-2.0) sit in `Cargo.lock` but are never built, and
`scripts/audit-rust.sh` fails if they enter the build graph. hpke-rs 0.8
builds `libcrux-sha3` 0.0.12 with `libcrux-intrinsics`, `-platform`,
`-secrets` and `-traits` (Apache-2.0) and `hax-lib` (Apache-2.0).
`curve25519-dalek` 4.1.3, `ed25519-dalek` and `x25519-dalek` 2, `x-wing`,
`ml-kem`, `ml-dsa`, `crypto-bigint` 0.5.5 and `rand_core` 0.6 left the
graph. The locked graph holds 175 third-party packages, all with declared
licenses from the same SPDX set as above; `cargo audit` needs no
exception.

D145 update (2026-12-06, the post-quantum MLS suite
`MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87`): the feature
`draft-ietf-mls-pq-ciphersuites` of `openmls`, `openmls_traits`,
`openmls_basic_credential` and `openmls_rust_crypto` brings nine RustCrypto
crates into the build graph, all `Apache-2.0 OR MIT` with both licence texts
shipped: `ml-dsa` 0.1.2 (`RustCrypto/signatures`), `ml-kem` 0.3.4,
`module-lattice` 0.2.4 and `x-wing` 0.1.1 (`RustCrypto/KEMs`), `kem` 0.3.0
(`RustCrypto/traits`), `sha3` 0.12.0 (`RustCrypto/hashes`), `keccak` 0.2.2
(`RustCrypto/sponges`), `shake` 0.1.0 (`RustCrypto/XOFs`) and `sponge-cursor`
0.1.0 (`RustCrypto/utils`). None has an independent audit (the `ml-dsa`,
`ml-kem` and `x-wing` READMEs say so). Past RustSec advisories:
RUSTSEC-2025-0144 (`ml-dsa`, timing side channel, fixed in 0.1.0-rc.3) and
RUSTSEC-2026-0012 (`keccak`, unsound opt-in ARMv8 assembly backend, fixed in
0.1.6); the locked versions are not affected. `x-wing` is compiled by
`hpke-rs-rust-crypto` but the Veritra suite uses plain ML-KEM-1024 HPKE.
The same feature adds 69 lockfile-only packages that are never built
(`openmls_libcrux_crypto` with `libcrux-ml-dsa` 0.0.12, `libcrux-ecdsa`,
`libcrux-ed25519`; `openmls_sqlite_storage` with `rusqlite`,
`libsqlite3-sys`, `refinery`; `openmls_test`; `url`/`idna`/`icu_*`, `time`,
`toml` and others); their licences are from the SPDX set above plus
`foldhash` 0.2.0 (Zlib, permissive and AGPL-compatible). The locked
`libcrux-ml-dsa` 0.0.12 and `libcrux-sha3` 0.0.12 are past every advisory
filed against them (RUSTSEC-2026-0074, -0076, -0077, -0125, -0126, -0207,
-0208). The locked graph holds 253 third-party packages, 131 of them in the
normal build graph; `cargo audit` needs no exception.

Go dependency review (2026-07-29): `go-licenses` reported MIT licenses for
`webpush-go`, `go-humanize`, `golang-jwt/jwt`, and `modernc.org/libc`, and
BSD-3-Clause licenses for `google/uuid`, `bigfft`, `golang.org/x/crypto`,
`golang.org/x/sys`, `modernc.org/memory`, and `modernc.org/sqlite`.
`modernc.org/mathutil` 1.7.1 was not classified by the scanner; its packaged
license and source header were reviewed manually and are BSD-3-Clause.

## Build and Release Dependencies

| Component | Use | License | Notes |
| --- | --- | --- | --- |
| GitHub Actions official actions | Checkout, Go setup, artifact upload, provenance attestation | MIT | Pinned to immutable commits in workflow files. |
| `subosito/flutter-action` | Pinned Flutter SDK setup in CI | MIT | Build-only; pinned to an immutable commit. |
| `anchore/sbom-action` / Syft | SPDX SBOM generation | Apache-2.0 | Release-only; pinned to an immutable commit. |
| `drift_dev` 2.34.5 | Generates checked Drift table and query bindings | MIT | Development-only; generated source is committed for reproducible builds. |
| `build_runner` 2.15.1 | Runs Dart source generation | BSD-3-Clause | Development-only and pinned for the Flutter 3.44/Dart toolchain. |

## Release Checklist

- Run dependency license scan.
- Update this file with exact versions and transitive notices.
- Preserve attribution for any permissively licensed code or assets.
- Re-check GPL/AGPL compatibility before adding copyleft dependencies.
