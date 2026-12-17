#!/usr/bin/env sh
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
CRATE="$ROOT/crypto/rust"

# The parseable policy approves only the expiring exceptions it lists. The
# guards below fail if an excepted or optional libcrux crate enters the normal
# build graph or if Veritra stops pinning the reviewed suite (D145).
sh "$ROOT/scripts/check-rust-audit-expiry.sh" --self-test
ignore_flags=$(sh "$ROOT/scripts/check-rust-audit-expiry.sh" --print-ignores)
expected_audit_version=$(sh "$ROOT/scripts/check-rust-audit-expiry.sh" --print-cargo-audit-version)
if ! command -v cargo >/dev/null 2>&1; then
  echo "Rust audit blocked: cargo is not installed" >&2
  exit 1
fi
actual_audit_version=$(cargo audit --version | awk '{print $2}')
if [ "$actual_audit_version" != "$expected_audit_version" ]; then
  echo "cargo-audit version mismatch: expected $expected_audit_version, got $actual_audit_version" >&2
  exit 1
fi
tree=$(cd "$CRATE" && cargo tree --locked --target all -e normal --prefix none)
# hpke-rs 0.8 names its libcrux backend as an optional dependency, so
# hpke-rs-libcrux, libcrux-kem and the libcrux AEADs sit in Cargo.lock (the
# libcrux-kem versions of RUSTSEC-2026-0330/0331 no longer); Veritra uses the
# RustCrypto backend and they must never be built.
for package in libcrux-aes libcrux-aesgcm libcrux-chacha20poly1305 hpke-rs-libcrux libcrux-kem; do
  if printf '%s\n' "$tree" | grep -q "^${package} v"; then
    echo "Rust audit exception is unsafe: ${package} entered the build graph" >&2
    exit 1
  fi
done

# D145: the one suite is the post-quantum MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87.
suite='pub(crate) const CIPHERSUITE: Ciphersuite = Ciphersuite::MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87;'
if ! grep -Fqx "$suite" "$CRATE/src/mls.rs"; then
  echo "Rust audit exceptions require the reviewed post-quantum MLS ciphersuite (D145)" >&2
  exit 1
fi

# The lockfile cargo audit reads. The scope check and the audit get this same
# path, so the scope is checked over exactly the graph the ignores apply to.
LOCKFILE="$CRATE/Cargo.lock"

cd "$CRATE"
# Re-check immediately before the audit so a long dependency-graph scan cannot
# carry an exception across its UTC deadline. The same call checks each
# exception's scope (crate, versions, only allowed parents) over the whole
# lockfile, whatever the dependency kind, target or feature, and, for
# lockfile-only scopes, that cargo tree finds the crate outside the build
# graph. It runs before cargo audit applies any ignore.
sh "$ROOT/scripts/check-rust-audit-expiry.sh" --lockfile "$LOCKFILE" --cargo-tree-dir "$CRATE"
# Policy IDs are validated before they reach this command. Split only the
# checker-produced option list, then pass each option as a quoted argument.
set -- $ignore_flags
cargo audit --file "$LOCKFILE" "$@"

# The phase-3 SDK workspace (D140) has its own lockfile at the root: the same
# build-graph guards, exception scopes and audit apply to it.
SDK_LOCKFILE="$ROOT/Cargo.lock"
if [ -f "$SDK_LOCKFILE" ]; then
  sdk_tree=$(cd "$ROOT" && cargo tree --workspace --locked --target all -e normal --prefix none)
  for package in libcrux-aes libcrux-aesgcm libcrux-chacha20poly1305 hpke-rs-libcrux libcrux-kem; do
    if printf '%s\n' "$sdk_tree" | grep -q "^${package} v"; then
      echo "Rust audit exception is unsafe: ${package} entered the SDK build graph" >&2
      exit 1
    fi
  done
  cd "$ROOT"
  sh "$ROOT/scripts/check-rust-audit-expiry.sh" --lockfile "$SDK_LOCKFILE" --cargo-tree-dir "$ROOT"
  cargo audit --file "$SDK_LOCKFILE" "$@"
fi
