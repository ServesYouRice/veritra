#!/usr/bin/env sh
set -eu

ROOT="$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)"

NOTICES="$ROOT/THIRD_PARTY_NOTICES.md"
missing=0

check_notice() {
  component="$1"
  if ! grep -Fq "$component" "$NOTICES"; then
    echo "missing THIRD_PARTY_NOTICES.md entry: $component" >&2
    missing=1
  fi
}

check_notice "modernc.org/sqlite"
check_notice "golang.org/x/crypto"
check_notice "github.com/SherClockHolmes/webpush-go"
check_notice "github.com/go-webauthn/webauthn"
check_notice "github.com/cloudflare/circl"
check_notice "github.com/bwesterb/go-ristretto"

if grep -Eq '^openmls[[:space:]]*=' "$ROOT/crypto/rust/Cargo.toml"; then
  check_notice "aes-gcm"
  check_notice "ed25519-dalek"
  check_notice "openmls"
  check_notice "openmls_basic_credential"
  check_notice "openmls_rust_crypto"
  check_notice "openmls_traits"
  check_notice "serde_json"
  check_notice "sha2"
  check_notice "tls_codec"
  check_notice "voprf"
  check_notice "rand_core"
  check_notice "getrandom"
  check_notice "x25519-dalek"
  check_notice "ml-dsa"
fi

# Phase-3 SDK crates (D139): every direct dependency of an sdk/ crate that is
# not the crypto core needs its own notice.
for manifest in "$ROOT"/sdk/*/Cargo.toml; do
  [ -f "$manifest" ] || continue
  for crate in $(sed -n '/^\[dependencies\]/,/^\[/p' "$manifest" | sed -n 's/^\([A-Za-z0-9_-]*\)[[:space:]]*=.*/\1/p'); do
    case "$crate" in
      private_messenger_crypto|veritra_sdk|serde_json|rand_core) ;;
      *) check_notice "\`$crate\`" ;;
    esac
  done
done

if grep -Eq '^[[:space:]]+flutter_secure_storage:' "$ROOT/mobile/pubspec.yaml"; then
  check_notice "flutter_secure_storage"
fi

if grep -Eq '^[[:space:]]+ffi:' "$ROOT/mobile/pubspec.yaml"; then
  check_notice "ffi"
fi

if grep -Eq '^[[:space:]]+qr_flutter:' "$ROOT/mobile/pubspec.yaml"; then
  check_notice "qr_flutter"
fi

if grep -Eq '^[[:space:]]+mobile_scanner:' "$ROOT/mobile/pubspec.yaml"; then
  check_notice "mobile_scanner"
fi

for dependency in drift sqlite3 path_provider flutter_webrtc livekit_client file_selector flutter_localizations intl html passkeys; do
  if grep -Eq "^[[:space:]]+${dependency}:" "$ROOT/mobile/pubspec.yaml"; then
    check_notice "$dependency"
  fi
done

if grep -Fq 'org.unifiedpush.android:connector' "$ROOT/mobile/android/app/build.gradle.kts"; then
  check_notice "org.unifiedpush.android:connector"
fi

if grep -Fq 'com.google.crypto.tink:tink-android' "$ROOT/mobile/android/app/build.gradle.kts"; then
  check_notice "com.google.crypto.tink:tink-android"
fi

if grep -Fq 'com.google.firebase:firebase-messaging' "$ROOT/mobile/android/app/build.gradle.kts"; then
  check_notice 'com.google.firebase:firebase-messaging'
fi

if grep -Fq 'passkeys' "$ROOT/mobile/pubspec.yaml"; then
  check_notice "androidx.credentials"
fi

if [ "$missing" -ne 0 ]; then
  exit 1
fi

echo "license notices: direct dependency entries present"
echo "release note: still run a full transitive license scan before publishing."
