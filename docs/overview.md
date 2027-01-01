# Veritra — Project Overview

Self-hosted, privacy-first messenger. AGPL-3.0-or-later.
Go server · Flutter app · Rust/OpenMLS crypto.

Orientation for someone new to the repository: what it is, how it is put
together, and how to run it. **Current work and status live in
[`STATE.md`](../STATE.md)**, not here.

**Checked** against the code at `96bbaf3` on 2026-12-30: the server was built and
started, and the rest was read. Version numbers that change often (crypto ABI,
local schema, migrations) are left out on purpose; this prints them for any
commit: `python3 scripts/release-inventory.py --commit <sha>`.

---

## 1. Does it start by itself?

**Yes, in development mode.** No config file is needed:

```sh
cd server && PRIVATE_MESSENGER_ENV=development go run ./cmd/messenger-server serve
```

| Check | Result |
| --- | --- |
| Build (Go version in `.go-version`) | ✅ clean |
| Start | ✅ `server_starting addr=:8080`, migrations run on their own |
| `GET /healthz` | ✅ `200` `{"status":"ok"}` |
| `GET /api/v1/setup/status` | ✅ `"setup_required":true` |
| `GET /setup` | ✅ a notice only; setup needs an app |
| `GET /`, `/invite`, `/join` | ✅ a short page that says to use the app |
| `doctor` | ✅ `storage: ok` |
| Data directory | ✅ database, `blobs/` and writer locks |

Without `PRIVATE_MESSENGER_ENV` the server runs as `production` and refuses to
start until it is configured. Its safety gates:

| Scenario | Behaviour |
| --- | --- |
| Production, `0.0.0.0` or `:8080`, no trusted proxies | ⛔ refuses to start |
| Production, fresh database, no setup token | ⛔ refuses to start |
| Second process on the same data directory | ⛔ refuses (`.veritra-server.lock`) |

To use the apps as well, follow [`demo.md`](demo.md).

---

## 2. Architecture

```mermaid
flowchart LR
    subgraph PHONE["📱 Flutter app (Android, iOS, Windows, macOS, Linux)"]
        direction TB
        UI["UI · chats, communities, settings"]
        CORE["Core · state, sync, outbox, pagination"]
        LDB[("Encrypted SQLite<br/>SQLite3MC + ChaCha20")]
        RS["🦀 Rust crypto (OpenMLS,<br/>post-quantum suite)"]
        UI --> CORE --> LDB
        CORE --> RS
    end

    subgraph SRV["🖥️ Go server (one binary)"]
        direction TB
        API["HTTP API + WebSocket"]
        DOM["Domain · messaging, permissions"]
        SDB[("SQLite<br/>ciphertext + metadata only")]
        BLB[("Local blobs<br/>encrypted attachments")]
        API --> DOM --> SDB
        DOM --> BLB
    end

    PHONE -->|"HTTPS · ciphertext envelopes"| API
    PHONE <-->|"WebSocket · sync events"| API
    SRV -.->|"generic wake only"| PUSH["FCM / APNs / WebPush"]
    PHONE <-.->|"one-to-one calls, DTLS-SRTP"| TURN["Self-hosted TURN"]
    PHONE <-.->|"group rooms, frames encrypted end to end"| SFU["Self-hosted LiveKit"]
```

**The rule that shapes everything:** the server never sees plaintext. It stores
ciphertext, routes it, and knows metadata (who, when, how big). No server-side
content search, no telemetry, no admin plaintext access.

---

## 3. ⚠️ The one thing to understand: the crypto gate

The encryption is **built, tested and used by the demo builds, and kept out of
release builds on purpose** until an independent review has passed.

```mermaid
flowchart TB
    CORE["Rust core (OpenMLS) + Dart service<br/>groups, messages, attachments,<br/>device linking, recovery, backups"]
    DEMO["mobile/lib/main_demo.dart<br/>uses the real encryption,<br/>labelled 'unreviewed'"]
    REL["mobile/lib/main.dart<br/>wires UnavailableCryptoService()"]
    G["scripts/release-readiness.sh<br/>stops while the gate markers are there"]
    CORE --> DEMO
    CORE -.->|"not connected"| REL
    REL --> G --> R["🚫 Release blocked"]
```

| | Demo build | Release build |
| --- | --- | --- |
| Owner setup, sign-up, messages, attachments | ✅ real encryption, unreviewed | ⛔ unavailable |
| Groups, communities, channels | ✅ | ⛔ unavailable |
| Calls and group rooms | ✅ with your own TURN and LiveKit | ⛔ unavailable |
| Plain HTTP | only to the same machine | never |

The Rust library also reports itself as unavailable (`pm_crypto_available()` in
`crypto/rust/src/lib.rs`). `scripts/check-demo-boundary.sh` keeps demo code out of
the release entry point. Never ship a demo build as a release. What opens the
gate is in [`STATE.md`](../STATE.md#release-gates).

---

## 4. Code map

| Area | Path | What it is |
| --- | --- | --- |
| Go server | `server/` | One binary, its migrations and the setup notice |
| Apps | `mobile/` | One Flutter code base for five platforms |
| Rust crypto | `crypto/rust/` | OpenMLS core and the C ABI the app loads |
| Client SDK | `sdk/` | `core` (Rust SDK), `notify` (alert bot), `testclient`, shared `vectors`; see [`sdk.md`](sdk.md) |
| Deploy | `deploy/` | Compose, Caddy, systemd, monitoring rules, a LiveKit example |
| Release | `release/`, `scripts/` | Release policy, checks, builds; see [`release-engineering.md`](release-engineering.md) |
| Evidence | `testing/` | Recorded runs and shared test vectors |
| Design | [`design.md`](design.md), [`designs/`](designs/) | Look and screens; one design note per larger feature |
| Branding | [`branding/`](branding/) | Marks, wordmarks, icons |
| State | [`STATE.md`](../STATE.md) | Single source of truth for status |

### Server modules

```mermaid
flowchart TB
    CMD["cmd/messenger-server<br/>serve and the admin commands (§8)"]
    APP["internal/app<br/>lifecycle, rate limit, metrics,<br/>security headers, retention sweeper"]
    HTTP["internal/httpapi<br/>auth · conversations · MLS · content<br/>device lists · recovery · bots<br/>calls · admin · user controls"]

    subgraph IFACE["Swappable interfaces"]
        ST["storage<br/>SQLite"]
        UP["uploads<br/>local blobs"]
        PU["push<br/>FCM · APNs · UnifiedPush / WebPush"]
        RT["realtime<br/>WebSocket hub"]
        WR["webrtc<br/>TURN and LiveKit access"]
    end

    CMD --> APP --> HTTP --> DOM["domain + messaging<br/>(no HTTP knowledge)"]
    HTTP --> IFACE
```

### Message send path

```mermaid
sequenceDiagram
    participant A as Device A
    participant S as Server
    participant B as Device B

    A->>A: 🔒 MLS encrypt (local)
    A->>S: POST envelope (ciphertext)
    S->>S: store + sync event (atomic)
    S-->>A: ack
    S->>B: WebSocket wake (sync.available, names nothing)
    S->>B: push "new_encrypted_event_available"
    B->>S: GET envelope
    B->>B: 🔓 MLS decrypt + verify (local)
    Note over S: server never holds a key
```

### Ticks, typing and read receipts (W5)

What the server keeps is message ids only, never content or times.

- **Sent** (one tick): the server accepted the message.
- **Delivered** (two ticks): a device of the recipient fetched the message's
  sync event. The server keeps one `delivery_receipts` cursor (a message id)
  per account and conversation. It writes it just after serving a
  `/sync/events` page, off the request, only when the cursor would move, and
  announces the move in realtime (`delivery_receipt.updated`, never stored).
  This is new metadata: how far a recipient's device has caught up in a
  conversation.
- **Read** (two ticks in the accent): the recipient's shared read cursor
  reaches the message. A read cursor also counts as delivered.
- **Group rule**: delivered and read mean every other member who was in the
  conversation when the message was sent (`member_since`), excluding you and
  accounts in a block with you in either direction. One member behind holds the
  tick back. A member who keeps read receipts off has a frozen shared cursor, so
  a group's read tick waits for them too.
- **Blocks hide signals both ways**: with a block between two accounts, in
  either direction, neither gets the other's delivery or read announcements
  (realtime and `read_receipt.updated` in sync) nor their typing.
- **Cursors in disappearing chats**: a member's own cursor
  (`read_receipts.message_id`) and the delivery cursor go with the message they
  point at (cascade), the shared cursor (`shared_message_id`) is cleared
  (`SET NULL`); the tick then falls back to what remains. Removing a member
  deletes their cursors.
- `GET /conversations/{id}/read-receipts` returns the other members as
  `member_since`, `delivered_through` and `read_through` (the `created_at` of
  the newest covered message). The client compares them with its own messages'
  `created_at`.
- **Size limit**: ticks and the typing line exist in DMs and groups of up to
  20 members (`storage.ReceiptMaxMembers`), never in community channels. Past
  that the server keeps no delivery cursors, lists no receipts and drops typing
  signals, because each delivery is announced to every member (growth with the
  square of the member count), and the app shows neither.
- **Read receipts switch** (Settings, Privacy; on by default). It belongs to the
  account (`accounts.send_read_receipts`, `GET`/`PUT /account/read-receipts`),
  so every linked device follows it, and each session start adopts the
  server's value. A read always moves the account's own cursor
  (`read_receipts.message_id`, for the unread count). Only a read made while
  the switch is on moves the shared cursor others see, forward only, and only
  then is `read_receipt.updated` emitted. Switching off therefore freezes what
  others see, where it was: nothing vanishes and nothing new is shown. The app
  also hides everyone's read state (like WhatsApp) and shows delivery ticks
  only. The change is forward-only: a server binary from before migration 0035
  ignores the switch.
- **Typing line** ("X is typing…"): `POST /conversations/{id}/typing` publishes
  an ephemeral `typing.updated` realtime event (conversation id and account id
  only; never stored; one per two seconds per account and conversation, else
  429; recipients exclude accounts that blocked the sender). A typer expires
  after five seconds of silence.

---

## 5. Hosting options

```mermaid
flowchart LR
    subgraph O1["Option 1 · systemd"]
        B1["messenger-server<br/>127.0.0.1:8080"] --> D1[("/var/lib")]
    end
    subgraph O2["Option 2 · Compose"]
        B2["container<br/>127.0.0.1:8080"] --> D2[("volume")]
    end
    subgraph O3["Option 3 · Compose + Caddy ⭐"]
        C["Caddy :80/:443<br/>auto TLS"] --> B3["messenger:8080"] --> D3[("volume")]
    end
```

| Option | Command | TLS | Best for |
| --- | --- | --- | --- |
| **Binary + systemd** | `deploy/systemd/` | your own proxy | bare metal / VPS |
| **Docker Compose** | `docker compose up` | your own proxy | existing proxy setup |
| **Compose + Caddy** ⭐ | `docker compose --profile caddy up` | automatic Let's Encrypt | most self-hosters |
| **Container image** | `ghcr.io/servesyourice/veritra` | — | no release published yet |

**Hardening already in place:** scratch base image (no shell), non-root UID
65532, `no-new-privileges`, memory/PID limits, loopback-only HTTP binding,
single-writer lock, `/readyz` drain on shutdown.

**Supported design:** exactly one node, SQLite, local blobs.
**Maybe later, optional:** PostgreSQL or S3-compatible storage behind the existing
interfaces. **Out of scope:** NATS, federation, several nodes.

**Optional add-ons** (all off by default): FCM · APNs · WebPush · self-hosted
TURN and LiveKit for calls · off-host backups to S3-compatible storage ·
Prometheus metrics on a private `:9090`.

---

## 6. Status and roadmap

**Status lives in one place: [`STATE.md`](../STATE.md).** Open work, decisions,
release gates and evidence pointers are all there. This
document deliberately does not repeat them — the duplicate copy is what went
stale last time. In shape: most features are built; a release waits on people
(a reviewer), hardware (signed devices), accounts (hosting, signing) and stable
upstream crypto releases.

### Sequencing (decisions D06 and D10)

```mermaid
flowchart LR
    D["🧪 Local demos first<br/>Android + iOS + Windows + Linux<br/><b>current (D10)</b>"]
    P1["📱 Phase 1 · Mobile release<br/>Android + iOS"]
    P2["🖥️ Phase 2 · Desktop<br/>Windows + Linux, then macOS<br/>same repo, same crypto core"]
    P3["🧩 Phase 3 · Embedded<br/>client SDK, stays E2EE (D19)<br/><i>deferred</i>"]
    D --> P1
    D --> P2
    P2 -->|"product trigger"| P3
```

Since D10 (2026-09-24), working local demos of both mobile and desktop come
first, and independent review, signing and device evidence wait until all three
phases are done. Mobile is still the first release. Desktop follows as **additional Flutter
targets in this repository**, reusing the reviewed Rust core — not a fork, which
would owe a separate independent security review for a second copy of the same
protocol. Embedded conversations stay end-to-end encrypted (D19), so phase 3 is a
client SDK, because there is no server-side key to hand a drop-in widget. Its
first slice was built early for the alert bot (D139); the rest is deferred. More
is in the roadmap section of [`STATE.md`](../STATE.md#roadmap).

A self-hosted internal-network deployment is Phase 2 plus this same server. It
needs no server change.

---

## 7. Verification

The last full recorded run, its date and its results are in
[`testing/evidence/`](../testing/evidence/) (the newest is
`verification-2026-10-28.md`); later changes have their own files there and CI
runs on every push. Reproduce with the commands in §8 — they fall back to pinned
Docker images when a toolchain is missing, so the checks are runnable anywhere
Docker is.

One result is worth knowing before you run them: `release-readiness.sh` is
**expected to fail** while the release gates are closed.

---

## 8. Commands

```sh
./scripts/test.sh       # Go + Rust + Flutter (Docker fallback if no toolchain)
./scripts/lint.sh       # formatters + linters
./scripts/verify.sh     # complete gate; no environment-dependent skips
./scripts/dev.sh        # local dev server
./scripts/demo.sh       # demo server for the demo apps
```

`test.sh` and `lint.sh` are fast developer paths with pinned Docker fallbacks.
`verify.sh` is the release-grade local path: it requires Go, Cargo/cargo-audit,
Flutter and Dart, runs race/coverage, native/API, license, Rust-audit and
mobile dependency checks, and writes `dist/verify-summary.json`. Missing
tooling is a blocked result, not a skipped release check. The mobile policy
requires `pubspec.lock`, scans `dart pub outdated --json --show-all` for
retractions, and rejects unpinned or insecure Gradle inputs; it does not claim
to be a vulnerability scanner.

```sh
# server subcommands
messenger-server serve | init | migrate | doctor | healthcheck
messenger-server backup <dir> | verify-backup <dir> | restore <dir>
messenger-server scheduled-backup | generate-setup-token
messenger-server schema-range | version
messenger-server reset-owner-password --account <u> --password-file <f>
```

---

## 9. Bottom line

| | |
| --- | --- |
| **Does it start?** | ✅ Yes, in development mode with no config |
| **Can I try it?** | ✅ Yes, as a local demo ([`demo.md`](demo.md)) with unreviewed encryption |
| **Can I rely on it?** | ❌ No. Release builds keep messaging off |
| **What's left?** | the independent crypto review, tests on signed devices, stable OpenMLS and voprf releases, a first real deployment, and the open packages in [`STATE.md`](../STATE.md#build-plan) |
