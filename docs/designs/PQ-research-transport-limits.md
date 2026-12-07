# PQ research: transport TLS and the "not ours to change" limits

**Status: research note, 2026-12-07. No code changed.** This note answers
owner question 14 (transport TLS, PQ-non-MLS decision 6, D146 "open,
research first") and question 15 (the §3g limits, D146 "discussed before
acceptance"). It was checked against `crypto-pq` at `daa0211f` (server on Go
1.27.4, Flutter pinned at 3.44.0, SDK on `ureq` 2.12.1 / `rustls` 0.23.48 /
`ring` 0.17.14).

**How facts were checked.** Read directly: this tree; the Go 1.26.0 and
1.27.0 `crypto/tls` source; the Dart SDK and Flutter `DEPS` files and the
BoringSSL source at the pinned revisions; the libwebrtc fork that
`flutter_webrtc` uses (`webrtc-sdk/webrtc`, branches `m144_release` and
`m150_release`); the local Cargo registry (`rustls` 0.23.48, `aws-lc-rs`,
`ureq` 2.12.1); crates.io, pub.dev and proxy.golang.org metadata; the
`go-webauthn` 0.18.2 module; GitHub issues and release pages. Not reachable
from this session (network policy): go.dev, rfc-editor.org,
datatracker.ietf.org, doc.traefik.io, letsencrypt.org, 1password.com.
Facts that come only from search result summaries of those sites say
**(search only)**. Facts not checked at all say **(unverified)**.

## Short answers

- **App TLS:** upgrade Flutter from 3.44 to **3.50.x (Dart 3.14)**. Its
  BoringSSL offers X25519MLKEM768 first by default on all five platforms,
  with no new dependency and no code change. Platform plugins
  (`cupertino_http`, `cronet_http`) are not needed.
- **SDK TLS:** move `rustls` from `ring` to the **`aws-lc-rs` provider**
  (most simply by moving to `ureq` 3, whose default is exactly that). That
  is a new C dependency with permissive licences; it needs the licence
  review AGENTS.md asks for.
- **Edge:** already offers X25519MLKEM768. Once the app and the SDK offer it
  too, the owner can make the Veritra host **PQ-only** (TLS 1.3, hybrid
  groups only). That is the only way to be sure no classical session
  happens, because neither `dart:io` nor `ureq` lets the client refuse a
  classical group or read which group was used.
- **Certificates:** no public CA issues post-quantum (ML-DSA) TLS
  certificates today. Nothing to do but wait (2027 at the earliest).
- **§3g:** most limits hold, but **two are partly ours to fix**, and one
  §3g sentence is wrong:
  1. **One-to-one calls (B5) are not keyed from MLS.** They rely on DTLS-SRTP
     alone, so §3g's "media content is keyed from the MLS exporter" is true
     for group calls (B6) only. Fix: put B6's exporter-keyed frame
     encryption on B5 too.
  2. **The B6 frame cryptor uses AES-128-GCM** (confirmed in libwebrtc
     source). AES-256 needs a `flutter_webrtc` option that does not exist
     yet.
  3. **Passkeys can be offered as ML-DSA now.** The server's `go-webauthn`
     0.18.2 already verifies ML-DSA-44/65/87 when built with Go 1.27, which
     the server now is. Authenticators that support it create
     post-quantum passkeys; everyone else falls back to today's
     algorithms.

---

## 14. Transport TLS

### Why it matters

Messages and attachments are MLS-protected and do not depend on TLS. What a
recorded classical TLS session reveals later is everything the app sends
outside MLS:

- **the account password and `device_secret`**, sent as plain JSON fields
  inside TLS at sign-up, sign-in and device steps
  (`mobile/lib/core/api_client.dart:548`, `:578`, `:601`, `:799`, `:880`);
- session bearer tokens, SFU join tokens (`room_handlers.go:93`), sealed
  sender tokens, push registration tokens;
- metadata: who talks to whom, when and how much, and C1/C4 control
  traffic that is not inside MLS.

The password is the strongest reason to treat app PQ TLS as needed today: a
harvest-now attacker who later breaks X25519 learns the password, and people
reuse passwords.

### Where each stack stands (2026-12-07)

| Stack | X25519MLKEM768 | ML-KEM-1024 group | Evidence |
|---|---|---|---|
| Flutter 3.44.0 (`dart:io`, our pin) | **No.** BoringSSL `b0ae229` defaults to X25519, P-256, P-384 | No | Flutter `3.44.0/DEPS` `dart_boringssl_rev`; BoringSSL `ssl/ssl_key_share.cc` at that revision |
| Flutter 3.47.0–3.47.7 (Dart 3.13) | No (BoringSSL `2e508c9`, same defaults) | No | Flutter `3.47.7/DEPS` |
| **Flutter 3.47.8 and 3.50.x** (Dart 3.13.7 / **3.14.2**) | **Yes, first by default.** BoringSSL `c7eb007`: X25519MLKEM768, X25519, P-256, P-384 | BoringSSL knows pure `MLKEM1024` (0x0202) but does not offer it by default, and `dart:io` has no API to turn it on | Flutter `3.50.2/DEPS`; `ssl_key_share.cc` `DefaultSupportedGroupIds()` at `c7eb007`; Dart's `security_context.cc` and `secure_socket_filter.cc` set no group list |
| `dart:io` API | No way to choose groups or read the negotiated group | | dart-lang/sdk#63670 (open; reporter says 3.47.8 is the first Flutter that offers it, which the DEPS files confirm) |
| `dart:io` with ML-DSA server certificates | Fails (`HANDSHAKE_FAILURE_ON_CLIENT_HELLO`) | | dart-lang/sdk#65167 **(search only)** |
| iOS/macOS 26 URLSession and Network.framework (`cupertino_http` 3.2.0) | Yes, by default | No: SecP256r1MLKEM768 and SecP384r1MLKEM1024 are not offered and cannot be turned on | Apple support article 122756; Apple developer forum thread 814148 **(search only)** |
| Android Cronet (`cronet_http` 1.10.2, Cronet 143) | Yes, by default (Chromium BoringSSL) | No | immich-app/immich#33889 (log evidence from a Pixel 6a); `cronet_http` `build.gradle` pins Cronet 143.7445.0 |
| Android platform Conscrypt (OkHttp, `HttpsURLConnection`) | **Not by default** on Android 17 as observed; reportedly behind a staged flag **(unverified)** | | immich#33889; nextcloud/android#18211 **(search only)** |
| Bundled Conscrypt 2.7.0+ | Yes, by default (2.7.0, Aug 2026); 2.6.0 added `MLKEM1024` for TLS and `Conscrypt.setNamedGroups` | Available, opt-in | google/conscrypt releases page |
| `rustls` 0.23.48 + `ring` (our SDK) | **No.** `ring` has no ML-KEM; last `ring` release 0.17.14, 2025-03-11 | No | crates.io; `rustls` `src/crypto/ring/mod.rs` |
| `rustls` 0.23.48 + `aws-lc-rs` | **Yes, first by default** (`DEFAULT_KX_GROUPS`: X25519MLKEM768, P-384, X25519, P-256). The old `prefer-post-quantum` feature is now a no-op | Pure `MLKEM1024` and `SECP256R1MLKEM768` exist in `ALL_KX_GROUPS`, opt-in. No SecP384r1MLKEM1024 | `rustls` `src/crypto/aws_lc_rs/mod.rs:254`, `src/lib.rs:302` |
| `rustls-post-quantum` crate | Obsolete for this purpose: the group is in the default provider now (latest 0.2.4 / 0.3.0-dev.2) | | crates.io |
| `rustls-graviola` 0.4.6 | Yes, first (pure Rust plus formally verified assembly, no C compiler) | No | crate source `src/kx.rs`; x86_64 and aarch64 only |
| `ureq` 3.6.0 | Yes: default feature `rustls` pulls `rustls` with `aws-lc-rs` | as rustls | crates.io feature list |
| Go 1.26 `crypto/tls` (server outbound calls) | Yes, default; also SecP256r1MLKEM768 and SecP384r1MLKEM1024 by default | SecP384r1MLKEM1024 default | Go `go1.26.0/src/crypto/tls/defaults.go` |
| **Go 1.27 `crypto/tls`** (server now) | Yes, default (same three hybrids) | Adds pure **`MLKEM1024`** (0x0202), supported but **not** default. Also ML-DSA-44/65/87 TLS 1.3 signature schemes | Go `go1.27.0/src/crypto/tls/defaults.go`, `common.go:158`, `:433` |
| Traefik (k3s edge) | Yes (TLSOption sets it). Traefik master is on Go 1.27.4; its docs show SecP256r1MLKEM768 and SecP384r1MLKEM1024 needing Go 1.26+ and warn when a TLSOption has no PQ group **(search only)** | Whether Traefik's curve-name table knows `MLKEM1024` **(unverified)**. An unknown name makes Traefik refuse every connection (operations.md) | traefik `go.mod`; Traefik TLS algorithms page **(search only)** |
| Caddy 2.11 (compose edge) | Yes, default | **(unverified)** | operations.md |

Standards: the hybrid groups are RFC 10024, "Post-Quantum Traditional
(PQ/T) Hybrid Key Agreement Mechanisms for TLS 1.3", August 2026
**(search only)**. Pure ML-KEM groups are `draft-ietf-tls-mlkem` (cited in
libwebrtc's `crypto_options.h`).

### ML-KEM-1024 in TLS: not now

The owner chose ML-KEM-1024 for MLS and K2. For transport, X25519MLKEM768
(ML-KEM-768, NIST category 3) is the right floor:

- It is the only PQ group every client stack we use offers by default.
  ML-KEM-1024 exists only as pure `MLKEM1024` (no classical hedge), opt-in
  in BoringSSL (no `dart:io` API), rustls and Go 1.27; Apple does not offer
  it at all. The hybrid SecP384r1MLKEM1024 exists in Go only.
- Transport protects short-lived session keys and the data listed above,
  not long-term keys. Category 3 is what the IETF, browsers and OS vendors
  ship.
- Adding a curve name Traefik may not know risks refusing every connection.

Optional and harmless: add `SecP384r1MLKEM1024` to the Traefik TLSOption,
because Go clients (smoke client, monitoring) already offer it and the
k3s Traefik is built with Go 1.26+ **(unverified for v3.7.13)**. Do not add
pure `MLKEM1024` to the public edge.

### Plan

**App (all five platforms).**

1. Upgrade Flutter 3.44.0 to the current stable **3.50.2** (Dart 3.14.2),
   and widen `mobile/pubspec.yaml`'s `sdk: ">=3.4.0 <3.13.0"`. The app uses
   `dart:io` `HttpClient` and `WebSocket.connect` throughout (7 files,
   including `core/api_client.dart:56` and `sync/sync_service.dart:175`), so
   every connection gets the new default with no code change. On iOS and
   macOS too: Flutter's `dart:io` uses BoringSSL there, not URLSession.
2. Do **not** add `cupertino_http` or `cronet_http`:
   - The Flutter upgrade already gives PQ on every platform.
   - `cronet_http` has no WebSocket, so sync would stay on `dart:io`
     anyway.
   - It depends on Google Play Services, or on an embedded Cronet that adds
     several MB per ABI **(unverified size)**. That matters for people
     without Google services (the reason UnifiedPush exists).
   - Both plugins mean moving every call site to `package:http`.
   - Neither offers ML-KEM-1024.
   Keep them as the fallback only if the upgrade is blocked.
3. Upgrade risk: three stable releases of plugin and engine changes, and
   the larger ClientHello (about 1.8 KB): #63670 reports some hosts behind
   Cloudflare failing on a 1460-byte path MTU. Our own edges are Go and
   Caddy, which handle it.
4. Release and store review: no new third-party code, the same standard
   algorithms, and no change to export-compliance answers **(unverified for
   each store, but no new category of cryptography is added)**.

**SDK (`sdk/core`, `sdk/notify`).**

| Option | PQ | New dependency | Build | Licence | Note |
|---|---|---|---|---|---|
| **S1: `ureq` 3.6 with default `rustls` (aws-lc-rs)** (recommended) | X25519MLKEM768 first | `aws-lc-rs` 1.19 + `aws-lc-sys` 0.47 (C), replaces `ring` (only `rustls` and `rustls-webpki` use it, per `Cargo.lock`) | C compiler. Non-FIPS builds use the `cc` builder; CMake is only a fallback (`aws-lc-sys` `builder/main.rs`); `rustls` enables `prebuilt-nasm` for Windows | `aws-lc-rs`: ISC AND (Apache-2.0 OR ISC); `aws-lc-sys`: ISC, Apache-2.0, MIT, BSD-3-Clause and ISC/MIT-0 alternatives. All compatible with AGPL-3.0 | `ureq` 2 to 3 is an API migration; the SDK is unreleased (D141), so now is the cheap time. Binary grows by roughly 1–3 MB **(unverified; measure in P11)** |
| S2: keep `ureq` 2.12, pass a `rustls::ClientConfig` built on `aws-lc-rs` via `AgentBuilder::tls_config` | Same | Same plus `ring` stays compiled, because `ureq` 2's `tls` feature hard-enables `rustls/ring` | Same | Same | Two crypto libraries in one binary; worse than S1 |
| S3: `rustls-graviola` | X25519MLKEM768 | `graviola` (Apache-2.0 OR ISC OR MIT-0) | No C compiler | Permissive | x86_64 (2014+ CPUs) and aarch64 with crypto extensions only; younger project, no audit found **(unverified)**; would rule out other targets later (sdk.md plans UniFFI for apps) |
| S4: stay on `ring` | **None** | None | | | Classical only. `ring` shows no sign of gaining ML-KEM (no release since 2025-03) |

ML-KEM-1024 is possible in S1 by putting `kx_group::MLKEM1024` first in the
SDK's `ClientConfig`, but the edge would have to offer pure `MLKEM1024`
(see above). Not recommended.

**Edge (owner's infra repository and `deploy/caddy/Caddyfile`).**

- Now: nothing to change (X25519MLKEM768 already offered). Optionally add
  `SecP384r1MLKEM1024` as above.
- After the app floor is Flutter 3.50 and the SDK is on S1: offer a
  **PQ-only** TLSOption for the Veritra host: `minVersion: VersionTLS13`,
  `curvePreferences: [X25519MLKEM768, SecP256r1MLKEM768, SecP384r1MLKEM1024]`.
  For Caddy, set `curves x25519mlkem768` **(Caddy name list unverified)**.
  Who it locks out: TLS 1.2 clients, OpenSSL older than 3.5 (old `curl`),
  browsers older than about 2024–2025, and Android or iOS system stacks
  without PQ. That matters only for things that are not the app, such as
  monitoring probes and web pages for invite links. This is an owner
  decision.

### How to check that PQ was really negotiated

The client stacks cannot report the group (`dart:io` has no API; `ureq`
hides the connection), so the reliable test is a **server that accepts only
the PQ group**. A handshake that succeeds proves the client offered it, and
the server logs what was chosen.

1. **CI test server (new, small):** a Go 1.27 test TLS server with
   `CurvePreferences: []tls.CurveID{tls.X25519MLKEM768}`, a test CA, and
   `ConnectionState().CurveID` written to the test log.
   - App: a `flutter test` on Linux (real `dart:io`, test CA through
     `SecurityContext`) that must connect. Run the same in the Android
     emulator and iOS simulator integration jobs, since all use BoringSSL.
   - SDK: a `cargo test` that builds the SDK's real `ClientConfig` and
     connects to the same server. It can also assert
     `ClientConnection::negotiated_key_exchange_group()` equals
     `X25519MLKEM768` using `rustls` directly.
   - Control: a server limited to `X25519` must also connect (the classical
     fallback still works). A server limited to `X25519MLKEM768` must fail
     against Flutter 3.44: that proves the test can tell the difference.
2. **Live edge:** the existing operations.md commands (`openssl s_client
   -groups X25519MLKEM768`, the Go `CurveID` program).
3. **Packet capture on a device:** in the ServerHello `key_share`,
   `tshark -Y 'tls.handshake.extensions_key_share_group == 4588'`
   (0x11EC = X25519MLKEM768; 0x11EB = SecP256r1MLKEM768; 0x11ED =
   SecP384r1MLKEM1024; 0x0202 = MLKEM1024).
4. Put the results in `testing/evidence/` (P11).

---

## 15. The §3g limits

### Recommendation per item

- **Passkeys:** ask for ML-DSA first, then today's algorithms. This is a
  three-line change in `server/internal/httpapi/passkey_handlers.go:66–70`,
  now possible because the server is on Go 1.27. Accept that most
  authenticators will keep creating ES256 passkeys for now.
- **Push:** accept. Nothing secret travels in it. Do now: keep the FCM
  service account limited to sending messages (least privilege), so a
  future RSA forgery gains nothing more.
- **Web PKI certificates:** accept and wait. No public CA issues PQ
  certificates. Merkle Tree Certificates are expected in 2027.
- **WebRTC DTLS-SRTP:** split the limit.
  - **B5 (one-to-one):** fix it in our code by adding B6-style
    exporter-keyed frame encryption, because DTLS is B5's only content
    protection today.
  - **DTLS itself:** first check whether our libwebrtc build already
    negotiates DTLS 1.3 with X25519MLKEM768 (the m150 source says yes by
    default).
- **Code signing:** accept for the platform signatures. Our own update path
  is already planned on ML-DSA-87 (W12, §3e). Adopt APK Signature Scheme
  v3.2 (hybrid ML-DSA) for APKs we distribute ourselves once the tooling
  supports it.
- **B6 frame cryptor AES-128:** it is AES-128-GCM today. Ask
  `flutter_webrtc` to expose the `key_size` option the libwebrtc fork now
  has, then set 256. Until then, state AES-128 as a limit: NIST category 1,
  with no practical quantum attack on AES-128 known.

### The limits

"HNDL" = a harvest-now, decrypt-later attacker who records today and breaks
classical public-key cryptography later. "Forger" = a future attacker who
can forge classical signatures once a quantum computer exists.

| Limit | Exposed to HNDL | Exposed to a forger | What we can do now | What we wait for |
|---|---|---|---|---|
| Passkeys (B7: ES256/EdDSA/RS256) | Nothing: signatures carry no secret | Sign-in as the user, so a session: metadata and account actions. No messages (MLS), no new device (L1, D102) | **List ML-DSA-87/65/44 (COSE −50/−49/−48) first**; `go-webauthn` 0.18.2 verifies them on Go 1.27. Watch whether real authenticators create them | ML-DSA support in Apple, Google and Microsoft platform authenticators: none confirmed. A Safari/macOS report exists **(search only)** and 1Password ships ML-DSA passkeys **(search only)**. COSE ML-DSA is RFC 9964 (May 2026) **(search only)** |
| Push: FCM RS256 JWT, APNs ES256 JWT, VAPID ES256, RFC 8291 P-256 payload encryption | Only "a wake happened" plus timing. The payload is the fixed generic object (`push.go:263–275`). Our outbound TLS already offers PQ (Go 1.27) | Forged FCM, APNs or Web Push messages, meaning spurious wakes or generic notifications. A forged Google service-account key (its public key is published) gains whatever IAM roles the account has | Keep payloads generic (done). **Restrict the FCM service account to the messaging role only.** Rotate the APNs key on schedule | Google and Apple PQ auth for their push APIs: no public plan found. Web Push: `draft-thomson-webpush-hpke-00` (July 2026, individual draft, HPKE so PQ-ready) **(search only)**. No VAPID PQ draft found |
| Web PKI server certificates (ECDSA/RSA) | Nothing: authentication only | Active man-in-the-middle of TLS after the quantum computer exists: tokens, passwords, metadata. Not message content (MLS), and not updates (ML-DSA feed) | Nothing practical. ML-DSA certificates in a private PKI work with Go 1.27, but `dart:io` cannot verify them (sdk#65167) and browsers would not trust them | Chrome: no plan for PQ X.509 in its root store; Merkle Tree Certificates instead (`draft-ietf-plants-merkle-tree-certs`); pilot 2027 **(search only)**. Let's Encrypt: MTC staging late 2026, production 2027 **(search only)**. A CA/B Forum ballot for pure ML-DSA chains closed unmerged 2026-10-21 **(search only)** |
| WebRTC DTLS-SRTP, **B5 one-to-one** | **Call audio and video content**, unless DTLS negotiated a PQ group. SDP and fingerprints travel inside MLS (`security-review.md:57`), so the handshake is authenticated, but the key exchange is ECDHE | Nothing extra: fingerprints are MLS-authenticated (ML-DSA-87) | **Add exporter-keyed frame encryption to B5** (reuse B6's `b6.rs` schedule and `WebRtcFrameKeys`). Check whether DTLS already uses X25519MLKEM768 (packet capture) | — (this one is ours) |
| WebRTC DTLS-SRTP, **B6 group** hop to the SFU | What the SFU sees: RTP headers, audio-level extension, sizes, timing. Content is frame-encrypted with exporter keys | Nothing beyond that | Same DTLS check. LiveKit's own DTLS stack PQ status **(unverified)** | libwebrtc: PQ DTLS default-on in `webrtc-sdk` `m150_release` (kill switch `WebRTC-EnableDtlsPqc`); opt-in in `m144_release`. Whether the 150.7871.04 binary we ship includes the default **(unverified)** |
| Code signing: Authenticode, Apple, APK v2/v3 | Nothing: no secret | A forged signature on a malicious build. Our desktop updater checks the installer's SHA-256 from the signed feed (`update_installer.dart:79`, `:91`); the feed moves from Ed25519 to ML-DSA-87 (§3e) | Ship the §3e ML-DSA-87 feed key. Adopt **APK v3.2** (hybrid, ML-DSA-65/87 plus classical, Android 17+) for APKs we distribute ourselves when `apksigner` supports it **(tool support unverified)** | Windows: Microsoft plans PQ code signing in 2027; RSA-3072/SHA-384 by end of 2026 (KB 5125813) **(search only)**. Apple: no public PQ codesign plan found. Google Play App Signing support for v3.2 **(unverified)** |
| B6 frame cryptor AES-128-GCM | Nothing from public-key breaks: keys come from the PQ MLS exporter. Grover's algorithm makes AES-128 "category 1" in theory; no practical attack | Nothing | Request or patch the `key_size` option (below). Our 32-byte `K(s,t)` is already 256-bit; only libwebrtc's HKDF output length is 128 | `flutter_webrtc` and `webrtc_interface` exposing `keySize`; a WebRTC-SDK binary with the `key_size` field |

### Details

**B5 is not keyed from MLS (finding).** `mobile/lib/calls/call_media.dart`,
`call_service.dart` and `call_controller.dart` create no frame cryptor; the
B6 design says "B5 (one-to-one) stays as it is: peer to peer through TURN"
(`B6-group-calls.md:34`). So B5 media is protected only by DTLS-SRTP, whose
key exchange is classical ECDHE unless both ends negotiate DTLS 1.3 with
X25519MLKEM768. Anyone who records the TURN relay or the network path can
decrypt a B5 call later. §3g's last row ("Media content is keyed from the
MLS exporter") should say "B6 only" until B5 gets frame encryption. The fix
reuses existing pieces: the conversation (or a call-only) MLS group's
exporter, the `b6.rs` per-sender key schedule, and `WebRtcFrameKeys` with
its fail-closed settings. That makes it **Opus designs** work (MLS exporter
use and call ordering).

**DTLS in our libwebrtc.** `flutter_webrtc` 1.6.3 pins WebRTC-SDK
`150.7871.04` (Android `build.gradle:78`, iOS podspec). In `webrtc-sdk`
`m150_release`:

- `rtc_base/ssl_stream_adapter.cc`
  `GetDefaultEphemeralKeyExchangeCipherGroups` offers X25519MLKEM768 first
  unless the `WebRTC-EnableDtlsPqc` trial is set to Disabled.
- `openssl_stream_adapter.cc` `GetMaxVersion` allows DTLS 1.3 when no
  version is given.
- In `m144_release` the same group list needed the trial to be Enabled.

The plugin does not let the app set field trials
(`MethodCallHandlerImpl.java:254`, `FlutterWebRTCPlugin.m:169`). So
whether B5 and the SFU hop already use PQ DTLS depends on whether the
shipped binary includes that change. Check by packet capture (DTLS
ServerHello group 0x11EC), or by `RTCTransportStats` fields `tlsVersion`
and `tlsGroup` in `getStats` **(field availability unverified)**.

**AES-128 in the B6 frame cryptor (confirmed).**

- How keys reach it: `WebRtcFrameKeys` sets `KeyDerivationAlgorithm.kHKDF`
  (`mobile/lib/calls/room/webrtc_frame_keys.dart:41`), and `livekit_sfu.dart`
  uses `Algorithm.kAesGcm` (`:672`, `:686`).
- In `webrtc-sdk` `m137_release`, `SetKeyFromMaterial` calls
  `DeriveKeys(password, ratchet_salt, 128)`. HKDF-SHA256 then outputs 16
  bytes, and `GetAesGcmAlgorithmFromKeySize(16)` picks
  `EVP_aead_aes_128_gcm`.
- `m150_release` adds `KeyProviderOptions::key_size` (128 by default, or
  256; every participant must match). But `webrtc_interface` 1.5.1
  `KeyProviderOptions` and the plugin's native bridges have no such field,
  so the app cannot ask for 256 today.
- Options:
  - (a) Upstream request or PR to `flutter-webrtc` for `keySize`, then pin
    the release.
  - (b) A vendored, patched plugin (a dependency decision for the owner).
  - (c) Accept AES-128 as a limit.
- Recommendation: (a), with (c) as the stated interim. When it lands, all
  devices in a call must switch together, so it needs a call-protocol
  version bump.

**Passkeys.**

- `go-webauthn` 0.18.2 declares `AlgMLDSA44/65/87 = -48/-49/-50` behind
  `//go:build go1.27` (`protocol/webauthncose/cose_algorithm_identifier_mldsa.go`)
  and verifies with the standard `crypto/mldsa`.
- The server lists only EdDSA, ES256 and RS256 (`passkey_handlers.go:66–70`).
- Change: put `AlgMLDSA87`, `AlgMLDSA65`, `AlgMLDSA44` first (which ones to
  accept is the owner's choice). Credential records grow: an ML-DSA-87
  public key is 2592 bytes. Check the passkey table and request limits.
- Authenticators that do not support ML-DSA ignore it and pick ES256, so
  nothing breaks.
- The phones' platform passkey providers decide whether they create ML-DSA
  keys. None of Apple, Google or Microsoft has confirmed it for passkeys
  **(search only)**.

**Push.** FCM sign-in is an RS256 service-account JWT to
`oauth2.googleapis.com` (`push/native.go:143–149`); APNs is ES256
(`native.go:213`, `:323`); Web Push and UnifiedPush use VAPID ES256 and RFC
8291 P-256 (`unifiedpush.go:80`, `:186`). Google, Apple and RFC 8291 fix
these; we cannot change them. The payload is the same generic object for
every message, so decrypting it later reveals nothing the push's existence
did not.

**Certificates.** PQ signatures in TLS certificates are **not available
from any public CA** today. Go 1.27 can serve ML-DSA certificates, but our
app cannot verify them, and no browser trusts a PQ root. The forger risk is
active and future, not retroactive, and the content behind it is already
MLS-protected.

---

## Owner decisions

1. **App:** upgrade Flutter 3.44 to 3.50.x now for PQ TLS (recommended),
   or add platform HTTP plugins, or accept classical.
2. **SDK:** move to `aws-lc-rs` (new C dependency; licences ISC, Apache-2.0,
   MIT, BSD-3; licence review and `THIRD_PARTY_NOTICES.md`), via `ureq` 3
   (recommended) or `ureq` 2 plus a custom config; or `rustls-graviola`; or
   accept classical.
3. **Edge:** make the Veritra host PQ-only (TLS 1.3, hybrid groups only)
   once 1 and 2 ship. This locks out old clients and probes.
4. **B5 calls:** add exporter-keyed frame encryption (Opus designs). This
   corrects §3g's DTLS row.
5. **B6 AES-256:** upstream request (recommended), a patched plugin, or
   accept AES-128.
6. **Passkeys:** list ML-DSA first (which parameter sets).
7. **Accept as stated limits:** push algorithms, Web PKI certificates,
   platform code signing, and DTLS until the binary check, with the
   "do now" items above.

## Sources

Read directly:

- Flutter `DEPS` at tags 3.44.0, 3.47.7, 3.47.8, 3.50.0, 3.50.2 and the stable `CHANGELOG.md`: https://github.com/flutter/flutter/blob/3.50.2/DEPS
- Dart SDK `DEPS` at 3.12.0, 3.13.0, 3.14.0 and `runtime/bin/security_context.cc`: https://github.com/dart-lang/sdk/blob/3.14.0/DEPS
- BoringSSL `ssl/ssl_key_share.cc` at `c7eb007fd10627f1abb41a3e368b85e24cd20af9` and `b0ae229f686f2be70689584d1e1c6a727a2cdfab`: https://github.com/google/boringssl/blob/c7eb007fd10627f1abb41a3e368b85e24cd20af9/ssl/ssl_key_share.cc
- dart-lang/sdk#63670 (X25519MLKEM768 in `dart:io`): https://github.com/dart-lang/sdk/issues/63670
- finamp#1923 (Flutter 3.47.8 first with PQ): https://github.com/finamp-app/finamp/issues/1923
- Go `crypto/tls` at go1.26.0 and go1.27.0: https://github.com/golang/go/blob/go1.27.0/src/crypto/tls/defaults.go , https://github.com/golang/go/blob/go1.27.0/src/crypto/tls/common.go
- Traefik `go.mod` (Go 1.27.4): https://github.com/traefik/traefik/blob/master/go.mod
- rustls 0.23.48 source (local registry), crates.io pages: https://crates.io/crates/rustls , https://crates.io/crates/ureq , https://crates.io/crates/ring , https://crates.io/crates/aws-lc-rs , https://crates.io/crates/rustls-post-quantum , https://crates.io/crates/rustls-graviola
- pub.dev: https://pub.dev/packages/cronet_http , https://pub.dev/packages/cupertino_http
- google/conscrypt releases: https://github.com/google/conscrypt/releases
- immich#33889 (Android OkHttp vs Cronet): https://github.com/immich-app/immich/issues/33889
- libwebrtc fork: https://github.com/webrtc-sdk/webrtc/blob/m150_release/api/crypto/frame_crypto_transformer.h , https://github.com/webrtc-sdk/webrtc/blob/m137_release/api/crypto/frame_crypto_transformer.h , https://github.com/webrtc-sdk/webrtc/blob/m150_release/rtc_base/ssl_stream_adapter.cc , https://github.com/webrtc-sdk/webrtc/blob/m144_release/rtc_base/ssl_stream_adapter.cc , https://github.com/webrtc-sdk/webrtc/blob/m150_release/experiments/field_trials.py
- go-webauthn 0.18.2 (local module; proxy.golang.org lists it as latest): https://github.com/go-webauthn/webauthn/tree/v0.18.2/protocol/webauthncose
- Keycloak#50084 (ML-DSA passkeys status): https://github.com/keycloak/keycloak/issues/50084

From search results only (pages not fetched):

- Apple, quantum-secure TLS in iOS 26: https://support.apple.com/en-gb/122756 ; forum on SecP groups: https://developer.apple.com/forums/thread/814148 ; Apple Platform Security, quantum-secure cryptography: https://support.apple.com/guide/security/secc7c82e533/web
- dart-lang/sdk#65167 (ML-DSA server auth): https://github.com/dart-lang/sdk/issues/65167
- nextcloud/android#18211 (platform Conscrypt PQ flag): https://github.com/nextcloud/android/issues/18211
- RFC 10024: https://www.rfc-editor.org/rfc/rfc10024.html
- Traefik TLS algorithms: https://doc.traefik.io/traefik/security/tls-algorithms/
- AWS SDK for Rust on rustls PQ: https://docs.aws.amazon.com/sdk-for-rust/latest/dg/http.html
- mediasoup DTLS 1.3 / PQC trial notes: https://github.com/versatica/mediasoup/issues/2092 ; W3C webrtc-extensions#207: https://github.com/w3c/webrtc-extensions/issues/207
- ML-DSA for WebAuthn draft: https://www.ietf.org/archive/id/draft-vitap-ml-dsa-webauthn-04.html ; 1Password PQ passkeys: https://1password.com/blog/post-quantum-passkeys ; Corbado overview: https://www.corbado.com/blog/are-passkeys-quantum-safe
- Web Push HPKE draft: https://www.ietf.org/archive/id/draft-thomson-webpush-hpke-00.html
- Let's Encrypt PQ plan: https://letsencrypt.org/2026/06/03/pq-certs ; MTC overview: https://postquantum.com/security-pqc/googles-merkle-tree-mtc-https/
- Microsoft next-generation code signing: https://support.microsoft.com/help/5125813 ; AD CS ML-DSA: https://learn.microsoft.com/windows-server/identity/ad-cs/ml-dsa-overview
- APK Signature Scheme v3.2: https://source.android.com/docs/security/features/apksigning/v3-2
