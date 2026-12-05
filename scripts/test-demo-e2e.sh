#!/bin/sh
set -eu
# Live test of the demo message flow (Stages 1.9 and 4): real OpenMLS
# clients against a local server that the test starts, stops and restarts
# to check offline use.

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TEMP_ROOT=$(mktemp -d)
trap 'rm -rf "$TEMP_ROOT"' EXIT INT TERM

(cd "$ROOT/server" && go build -trimpath -o "$TEMP_ROOT/veritra-server" ./cmd/messenger-server)
(cd "$ROOT/crypto/rust" && cargo build --locked --release)

# flutter test resolves the project from the current directory, not from the
# path it is given, so it must run from the Flutter project root.
cd "$ROOT/mobile"
VERITRA_DEMO_E2E_SERVER="$TEMP_ROOT/veritra-server" \
VERITRA_DEMO_E2E_DATA="$TEMP_ROOT/data" \
VERITRA_DEMO_E2E_PORT="${VERITRA_DEMO_E2E_PORT:-18082}" \
VERITRA_CRYPTO_LIBRARY="$ROOT/crypto/rust/target/release/libprivate_messenger_crypto.so" \
  flutter test test/demo_e2e_test.dart

# SDK M3 and M7 (D139): the Rust SDK test client exchanges text with the
# Flutter demo client, and the veritra-notify bot runs end to end. Both are
# built with their unreviewed-demo gate open, for this test only.
(cd "$ROOT" && cargo build --locked --release -p veritra_sdk_testclient -p veritra_notify --features veritra_sdk/unreviewed-demo)
mkdir -p "$TEMP_ROOT/live-data"
VERITRA_LIVE_E2E_SERVER="$TEMP_ROOT/veritra-server" \
VERITRA_LIVE_E2E_DATA="$TEMP_ROOT/live-data" \
VERITRA_LIVE_E2E_PORT_BASE="${VERITRA_LIVE_E2E_PORT_BASE:-18100}" \
VERITRA_SDK_TESTCLIENT="$ROOT/target/release/veritra-sdk-testclient" \
VERITRA_NOTIFY_BIN="$ROOT/target/release/veritra-notify" \
VERITRA_CRYPTO_LIBRARY="$ROOT/crypto/rust/target/release/libprivate_messenger_crypto.so" \
  flutter test test/sdk_demo_e2e_test.dart test/notify_bot_e2e_test.dart
