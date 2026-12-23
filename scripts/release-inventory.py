#!/usr/bin/env python3
"""Release inventory: what a candidate contains, read from the source itself.

Usage: release-inventory.py [--root DIR] [--commit SHA] [--dist DIR]

Prints JSON with the crypto ABI version from the C header, the app's local
database version, the server migrations, the versions of the crypto crates in
both Cargo.lock files, the hashes of every lock file, the toolchains, the
server build flags and, with --dist, the SHA-256 of every file there. The
independent reviewer signs this inventory with the commit it names, instead
of reconstructing the boundary from change logs (review of 2026-12-12).
Nothing here is typed in by hand, so it cannot fall behind the code.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import subprocess
import sys
from pathlib import Path

HEADER = "crypto/rust/include/veritra_crypto.h"
LOCAL_SCHEMA = "mobile/lib/storage/encrypted_database.dart"
MIGRATIONS = "server/migrations"
CRYPTO_LOCKS = ("Cargo.lock", "crypto/rust/Cargo.lock")
LOCK_FILES = (*CRYPTO_LOCKS, "server/go.sum", "mobile/pubspec.lock")
# Crates whose versions decide the cryptography.
CRYPTO_CRATE = re.compile(r"openmls.*|voprf|hpke-rs.*|libcrux.*|ml-dsa|ml-kem")
BUILD_SOURCES = ("server/Dockerfile", ".github/workflows/release.yml")


class InventoryError(Exception):
    pass


def read(root: Path, path: str) -> str:
    try:
        return (root / path).read_text(encoding="utf-8")
    except OSError as error:
        raise InventoryError(f"cannot read {path}: {error.strerror}") from None


def one(pattern: str, text: str, what: str) -> str:
    found = re.findall(pattern, text, re.M)
    if len(found) != 1:
        raise InventoryError(f"expected exactly one {what}, found {len(found)}")
    return found[0]


def sha256(path: Path) -> str:
    return "sha256:" + hashlib.sha256(path.read_bytes()).hexdigest()


def crate_versions(lock: str) -> dict[str, list[str]]:
    versions: dict[str, list[str]] = {}
    for block in re.split(r"(?m)^\[\[package\]\]\s*$", lock)[1:]:
        name = re.search(r'(?m)^name = "([^"]+)"\s*$', block)
        version = re.search(r'(?m)^version = "([^"]+)"\s*$', block)
        if name and version and CRYPTO_CRATE.fullmatch(name.group(1)):
            versions.setdefault(name.group(1), []).append(version.group(1))
    return {name: sorted(found) for name, found in sorted(versions.items())}


def inventory(root: Path, commit: str, dist: Path | None) -> dict[str, object]:
    migrations = sorted(path.name for path in (root / MIGRATIONS).glob("[0-9][0-9][0-9][0-9]_*.sql"))
    if not migrations:
        raise InventoryError(f"no migrations in {MIGRATIONS}")
    builds: dict[str, list[str]] = {}
    for source in BUILD_SOURCES:
        lines = [" ".join(line.split()) for line in read(root, source).splitlines() if re.search(r"\bgo build\b|^\s*LDFLAGS=", line)]
        if not lines:
            raise InventoryError(f"no go build line in {source}")
        builds[source] = lines
    artifacts: dict[str, str] = {}
    if dist is not None:
        if not dist.is_dir():
            raise InventoryError(f"{dist} is not a directory")
        artifacts = {path.name: sha256(path) for path in sorted(dist.iterdir()) if path.is_file()}
    return {
        "schema_version": 1,
        "commit": commit,
        "crypto_abi_version": int(one(r"^#define PM_CRYPTO_ABI_VERSION \((\d+)u\)", read(root, HEADER), "crypto ABI version")),
        "local_database_version": int(
            one(r"^\s*static const currentSchemaVersion = (\d+);", read(root, LOCAL_SCHEMA), "local database version")
        ),
        "server_migrations": {"first": migrations[0], "latest": migrations[-1], "count": len(migrations)},
        "crypto_crates": {lock: crate_versions(read(root, lock)) for lock in CRYPTO_LOCKS},
        "lock_files": {lock: sha256(root / lock) for lock in LOCK_FILES},
        "toolchains": {
            "go": read(root, ".go-version").strip(),
            "rust": one(r'^channel = "([^"]+)"', read(root, "rust-toolchain.toml"), "Rust channel"),
            "flutter": one(r"^  flutter: ([^\s#]+)", read(root, "mobile/pubspec.yaml"), "Flutter version"),
        },
        "server_build": builds,
        "artifacts": artifacts,
    }


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument("--commit")
    parser.add_argument("--dist", type=Path)
    args = parser.parse_args(argv)
    commit = args.commit
    if commit is None:
        result = subprocess.run(["git", "-C", str(args.root), "rev-parse", "HEAD"], capture_output=True, text=True)
        commit = result.stdout.strip() if result.returncode == 0 else ""
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        print("release-inventory: the commit is not a full SHA-1", file=sys.stderr)
        return 1
    try:
        data = inventory(args.root, commit, args.dist)
    except InventoryError as error:
        print(f"release-inventory: {error}", file=sys.stderr)
        return 1
    print(json.dumps(data, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
