#!/usr/bin/env sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
sh "$ROOT/scripts/check-go-toolchain.sh"
GO_VERSION="$(tr -d '[:space:]' < "$ROOT/.go-version")"
sh "$ROOT/scripts/check-conflict-markers.sh"

# Keep gofmt and go vet as distinct checks so a formatting failure does not mask
# vet output (and vice versa); each reports its own result. The child shell has
# no errexit, so gofmt's own failure (a parse error prints nothing on stdout)
# is checked explicitly.
go_lint='unformatted="$(gofmt -l .)" || { echo "gofmt failed" >&2; exit 1; }; if [ -n "$unformatted" ]; then echo "gofmt needed:"; echo "$unformatted"; exit 1; fi; go vet ./...'
if command -v go >/dev/null 2>&1; then
  (cd "$ROOT/server" && sh -c "$go_lint")
else
  docker run --rm -v "$ROOT:/workspace" -w /workspace/server "golang:${GO_VERSION}@sha256:6c84d962396dfb090cedb41e7ec9e9f979888641bb159a317a2bcb11c4f99bd5" sh -c "$go_lint"
fi

if command -v cargo >/dev/null 2>&1; then
  (cd "$ROOT/crypto/rust" && cargo fmt --check && cargo clippy --all-targets -- -D warnings)
else
  docker run --rm -v "$ROOT:/workspace" -w /workspace/crypto/rust rust:1.94.0@sha256:f17e723020f87c1b4ac4ff6d73c9dfbb7d5cb978754c76641e47337d65f61e12 sh -c 'rustup component add rustfmt clippy >/dev/null && cargo fmt --check && cargo clippy --all-targets -- -D warnings'
fi

if command -v cargo >/dev/null 2>&1; then
  sh "$ROOT/scripts/check-sdk.sh" lint
else
  docker run --rm -v "$ROOT:/workspace" -w /workspace rust:1.94.0@sha256:f17e723020f87c1b4ac4ff6d73c9dfbb7d5cb978754c76641e47337d65f61e12 sh -c 'rustup component add rustfmt clippy >/dev/null && sh scripts/check-sdk.sh lint'
fi

if command -v flutter >/dev/null 2>&1; then
  (cd "$ROOT/mobile" && flutter pub get --enforce-lockfile && flutter analyze && dart format --set-exit-if-changed .)
else
  docker run --rm -v "$ROOT:/workspace" -w /workspace/mobile ghcr.io/cirruslabs/flutter:3.44.0@sha256:46691e311715845de03a3ba4753a475476936805b29431b1f00f1816981033f8 sh -c 'flutter pub get --enforce-lockfile && flutter analyze && dart format --set-exit-if-changed .'
fi
