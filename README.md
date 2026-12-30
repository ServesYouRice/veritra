<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/branding/concept-06/veritra-wordmark-dark.svg">
  <img src="docs/branding/concept-06/veritra-wordmark.svg" alt="Veritra" width="380">
</picture>

Veritra is an open-source, self-hostable, privacy-first messaging app. The first product shape is closer to WhatsApp or Signal than Discord: direct messages, private group chats, lightweight communities, optional channels, simple roles, and end-to-end encrypted message envelopes.

This repository is an alpha. The apps work as local demos with real end-to-end encryption that nobody independent has reviewed yet, and release builds keep messaging switched off until that review. See [`STATE.md`](STATE.md) for the current state and the open work, and [`docs/overview.md`](docs/overview.md) for an architecture walkthrough.

## Current Status

- License: AGPL-3.0-or-later.
- Server: Go modular monolith, single binary target, SQLite-first.
- Apps: one Flutter client for Android, iOS, Windows, macOS and Linux. All five build in CI; only the Linux app has been run by hand.
- Crypto: MLS through OpenMLS with one post-quantum suite (ML-KEM-1024 and ML-DSA-87), in a Rust core. The server holds ciphertext only. Built and tested, **not independently reviewed**, and off in release builds.
- Client SDK: a first Rust slice (`sdk/`) and a one-way alert bot built on it. Unreviewed and unreleased.
- Hosting: single binary; Docker Compose with Caddy, or systemd, with optional backups to S3-compatible storage. [`docs/operations.md`](docs/operations.md) also lists what a single-node Kubernetes (k3s) setup needs; no Kubernetes manifests live here.

## Roadmap

One product, one repository, three phases — decided as **D06**, reordered by **D10** (see [`STATE.md`](STATE.md#standing-decisions)).

1. **Mobile** — Android and iOS. The first release.
2. **Desktop** — Windows and Linux, then macOS. Additional Flutter targets in this repository reusing the same Rust crypto core, not a fork. A self-hosted internal-network deployment is this plus the same server.
3. **Embedded chat** — deferred. Embedded conversations stay end-to-end encrypted (D19), so the deliverable is a client SDK rather than a drop-in widget, because the server holds no key it could hand one.

Since D10 (2026-09-24), working local demos of phases 1 and 2 come first: a
locally started server plus the Android, iOS, Windows and Linux apps. Demo builds
use real end-to-end encryption that has not yet been independently reviewed;
release builds stay fail-closed until it has.

The roadmap and what is left are in [`STATE.md`](STATE.md#roadmap).

## Quickstart

To try the apps, run the local demo: [`docs/demo.md`](docs/demo.md) starts a
server on your own machine and connects the demo builds to it.

Local Go, Flutter, and Rust toolchains are optional. The preferred path is Dockerized checks:

```sh
./scripts/test.sh
./scripts/lint.sh
./scripts/verify.sh  # complete local gate; fails if required tools are absent
```

On Windows PowerShell:

```powershell
.\scripts\test.ps1
.\scripts\lint.ps1
```

If local script execution is disabled:

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\test.ps1
powershell -ExecutionPolicy Bypass -File .\scripts\lint.ps1
```

If Go is installed locally:

```sh
cd server
export PRIVATE_MESSENGER_ENV=development
go run ./cmd/messenger-server migrate
go run ./cmd/messenger-server serve
```

An unset `PRIVATE_MESSENGER_ENV` means `production`, which needs a setup
token on a fresh database and a trusted proxy for a non-loopback listener;
local runs set `development` as above.

Then open:

```text
http://localhost:8080/setup
```

The browser page is a setup notice only. Owner setup must come from a client that can generate a real device key package. Remote first-owner setup also requires a high-entropy `PRIVATE_MESSENGER_SETUP_TOKEN`; generate one with `messenger-server generate-setup-token`. Tokenless setup is loopback-only.

Release builds of the app start with an empty server field and require an HTTPS
origin; only demo builds accept `http://localhost:8080`. For a public deployment, use the
Compose+Caddy profile or another trusted TLS reverse proxy. For a LAN-only
deployment, use Caddy's internal TLS and install its CA certificate on the
device; the app does not bypass certificate validation.

Default data lives under `./data` unless `PRIVATE_MESSENGER_DATA_DIR` is set.

## Security Defaults

- Invite-only registration by default.
- No phone numbers.
- No telemetry or analytics.
- No request-body logging.
- No message-content logs.
- Server stores encrypted message envelopes and encrypted attachment blobs only.
- Server-side search over message contents is forbidden.
- Admins cannot silently read DMs, private groups, private channels, or attachment contents.

## Repository Layout

```text
server/     Go server, migrations, setup notice
mobile/     Flutter client for Android, iOS, Windows, macOS and Linux
crypto/     Rust crypto core (OpenMLS) and its C ABI
sdk/        Rust client SDK (first slice) and the alert bot
deploy/     Docker Compose, Caddy, systemd, monitoring rules, LiveKit example
scripts/    Checks, demo, build and release commands
testing/    Recorded evidence and shared test vectors
release/    Release policy
docs/       Authoritative project documentation (see below)
```

Authoritative project documentation lives in [`docs/`](docs/):

| File | What it is |
| --- | --- |
| [`overview.md`](docs/overview.md) | Architecture walkthrough — what it is, how it fits together, how to run it |
| [`design.md`](docs/design.md) | The K2 · Bone palette, per-screen spec, and how it landed in Flutter |
| [`operations.md`](docs/operations.md) | Self-hosting and deployment: setup, secrets, upgrade, rollback, backups, restore drill, monitoring |
| [`crypto.md`](docs/crypto.md) | The MLS/OpenMLS boundary, its C ABI and change log |
| [`security-review.md`](docs/security-review.md) | Independent review brief, signed-device matrix, findings log |
| [`demo.md`](docs/demo.md) | Running the local demos |
| [`https-second-pc.md`](docs/https-second-pc.md) | HTTPS for a second computer on your network |
| [`release-engineering.md`](docs/release-engineering.md) | How releases are built and checked |
| [`sdk.md`](docs/sdk.md) | The client SDK: what is built and what is still an outline |
| [`notify-bot.md`](docs/notify-bot.md) | The one-way alert bot |
| [`designs/`](docs/designs/) | Design notes per feature |
| [`branding/`](docs/branding/) | Marks, wordmarks, icons |

Superseded audits, plans, task contracts, testing reports, and brand
explorations are intentionally kept out of the working tree. Git history is
the recovery path when an authoritative card cites a specific old revision.

Two documents are authoritative and should be read before changing anything:
[`AGENTS.md`](AGENTS.md) for the non-negotiable boundaries, and
[`STATE.md`](STATE.md) for the current state, standing decisions and open work.

## Important Caveat

Do not use Veritra for real secrets yet. The encryption is built and used by the demo builds, but no independent reviewer has checked it. Any feature that would require plaintext on the server is rejected or documented as future work.

See [`STATE.md`](STATE.md) for release gates, decisions, and open work.
