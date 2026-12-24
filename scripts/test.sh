#!/usr/bin/env sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"
sh "$ROOT/scripts/check-go-toolchain.sh"
sh "$ROOT/scripts/check-demo-boundary.sh"
GO_VERSION="$(tr -d '[:space:]' < "$ROOT/.go-version")"
 
if command -v python3 >/dev/null 2>&1; then
  python3 "$ROOT/scripts/check-release-evidence_test.py"
  python3 "$ROOT/scripts/check-dart-retractions_test.py"
  python3 "$ROOT/scripts/check-ci-evidence_test.py"
  python3 "$ROOT/scripts/write-release-evidence_test.py"
  python3 "$ROOT/scripts/check-coverage_test.py"
  python3 "$ROOT/scripts/l10n-sr-latn_test.py"
  python3 "$ROOT/scripts/passkey-entitlements_test.py"
  python3 "$ROOT/scripts/build-crypto_test.py"
  python3 "$ROOT/scripts/check-dart-licenses_test.py"
  python3 "$ROOT/scripts/check-demo-boundary_test.py"
  python3 "$ROOT/scripts/check-go-toolchain_test.py"
  python3 "$ROOT/scripts/check-rust-audit-policy_test.py"
  python3 "$ROOT/scripts/check-gradle-inputs_test.py"
  python3 "$ROOT/scripts/check-gradle-locks_test.py"
  python3 "$ROOT/scripts/repro_test.py"
  python3 "$ROOT/scripts/release-rc_test.py"
  python3 "$ROOT/scripts/update-feed_test.py"
  python3 "$ROOT/scripts/g24-matrix_test.py"
  python3 "$ROOT/scripts/build-windows-installer_test.py"
  python3 "$ROOT/scripts/ios-crypto-build-record_test.py"
  python3 "$ROOT/scripts/release-image_test.py"
  python3 "$ROOT/scripts/release-build-workflow_test.py"
  python3 "$ROOT/scripts/verify-attestation_test.py"
  python3 "$ROOT/scripts/release-inventory_test.py"
elif command -v python >/dev/null 2>&1; then
  python "$ROOT/scripts/check-release-evidence_test.py"
  python "$ROOT/scripts/check-dart-retractions_test.py"
  python "$ROOT/scripts/check-ci-evidence_test.py"
  python "$ROOT/scripts/write-release-evidence_test.py"
  python "$ROOT/scripts/check-coverage_test.py"
  python "$ROOT/scripts/l10n-sr-latn_test.py"
  python "$ROOT/scripts/passkey-entitlements_test.py"
  python "$ROOT/scripts/build-crypto_test.py"
  python "$ROOT/scripts/check-dart-licenses_test.py"
  python "$ROOT/scripts/check-demo-boundary_test.py"
  python "$ROOT/scripts/check-go-toolchain_test.py"
  python "$ROOT/scripts/check-rust-audit-policy_test.py"
  python "$ROOT/scripts/check-gradle-inputs_test.py"
  python "$ROOT/scripts/check-gradle-locks_test.py"
  python "$ROOT/scripts/repro_test.py"
  python "$ROOT/scripts/release-rc_test.py"
  python "$ROOT/scripts/update-feed_test.py"
  python "$ROOT/scripts/g24-matrix_test.py"
  python "$ROOT/scripts/build-windows-installer_test.py"
  python "$ROOT/scripts/ios-crypto-build-record_test.py"
  python "$ROOT/scripts/release-image_test.py"
  python "$ROOT/scripts/release-build-workflow_test.py"
  python "$ROOT/scripts/verify-attestation_test.py"
  python "$ROOT/scripts/release-inventory_test.py"
else
  echo "release-policy fixtures need python3 or python; none found" >&2
  exit 1
fi

if command -v go >/dev/null 2>&1; then
  (cd "$ROOT/server" && go test ./...)
else
  docker run --rm -v "$ROOT:/workspace" -w /workspace/server "golang:${GO_VERSION}@sha256:69a66737734b5ce5a8fd0d5f4a6f2cfa052d4c5771d9617947b0603680551deb" go test ./...
fi

# The Android rules that are plain Java and their JVM tests (TASK-012): a
# JDK is enough, no Android SDK.
sh "$ROOT/scripts/test-android-rules.sh"

if command -v cargo >/dev/null 2>&1; then
  (cd "$ROOT/crypto/rust" && cargo test)
else
  docker run --rm -v "$ROOT:/workspace" -w /workspace/crypto/rust rust:1.94.0@sha256:f17e723020f87c1b4ac4ff6d73c9dfbb7d5cb978754c76641e47337d65f61e12 cargo test
fi

# The phase-3 SDK workspace (D139): lock drift check and tests.
if command -v cargo >/dev/null 2>&1; then
  sh "$ROOT/scripts/check-sdk.sh" test
else
  docker run --rm -v "$ROOT:/workspace" -w /workspace rust:1.94.0@sha256:f17e723020f87c1b4ac4ff6d73c9dfbb7d5cb978754c76641e47337d65f61e12 sh -c 'apt-get update -qq >/dev/null && apt-get install -y -qq python3 >/dev/null && sh scripts/check-sdk.sh test'
fi

# The native crypto tests must run, not skip: build the host library and
# require it (TASK-098). Docker runs below have no host library.
if command -v cargo >/dev/null 2>&1 && [ "$(uname -s)" = "Linux" ]; then
  (cd "$ROOT/crypto/rust" && cargo build --release --locked)
  VERITRA_CRYPTO_LIBRARY="$ROOT/crypto/rust/target/release/libprivate_messenger_crypto.so"
  VERITRA_REQUIRE_NATIVE_CRYPTO=1
  export VERITRA_CRYPTO_LIBRARY VERITRA_REQUIRE_NATIVE_CRYPTO
fi

if command -v flutter >/dev/null 2>&1; then
  (cd "$ROOT/mobile" && flutter pub get --enforce-lockfile && flutter test)
else
  docker run --rm -v "$ROOT:/workspace" -w /workspace/mobile ghcr.io/cirruslabs/flutter:3.44.0@sha256:46691e311715845de03a3ba4753a475476936805b29431b1f00f1816981033f8 sh -c 'flutter pub get --enforce-lockfile && flutter test'
fi
