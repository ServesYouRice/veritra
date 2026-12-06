#!/usr/bin/env sh
# Checks for the phase-3 SDK workspace (root Cargo.toml, sdk/; D139, D140).
#   check-sdk.sh test   lock drift check, tests with the gate closed and open
#   check-sdk.sh lint   rustfmt and clippy, with the gate closed and open
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
cd "$ROOT"
case "${1:-}" in
  test)
    python3 scripts/check-sdk-lock_test.py
    python3 scripts/check-sdk-lock.py
    # Closed gate: Sdk::open refuses (sdk.md §6). Open gate: the unreviewed
    # demo build. Both must pass.
    cargo test --workspace --locked
    cargo test --workspace --locked --features veritra_sdk/unreviewed-demo
    ;;
  lint)
    cargo fmt --all --check
    cargo clippy --workspace --all-targets --locked -- -D warnings
    cargo clippy --workspace --all-targets --locked --features veritra_sdk/unreviewed-demo -- -D warnings
    ;;
  *)
    echo "usage: check-sdk.sh test|lint" >&2
    exit 2
    ;;
esac
