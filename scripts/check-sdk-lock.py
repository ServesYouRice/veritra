#!/usr/bin/env python3
"""Fails when the SDK workspace builds the crypto core with other crates (D140).

`crypto/rust` keeps its own Cargo.lock, which release provenance hashes. The
root workspace (the SDK) links the core as a path dependency and has its own
Cargo.lock. Every crate the core depends on in the root lock, transitively,
must be locked at a version that `crypto/rust/Cargo.lock` also locks, so the
SDK can never build the core against a dependency the app does not use.

Usage: check-sdk-lock.py [ROOT_LOCK CRYPTO_LOCK]
"""

from __future__ import annotations

import sys
import tomllib
from pathlib import Path

CORE = "private_messenger_crypto"


def packages(lock: dict) -> list[dict]:
    return lock.get("package", [])


def closure(lock: dict, root: str) -> set[tuple[str, str]]:
    """(name, version) of `root` and everything it depends on in `lock`."""
    by_name: dict[str, list[dict]] = {}
    for package in packages(lock):
        by_name.setdefault(package["name"], []).append(package)

    def resolve(entry: str) -> dict:
        # A dependency entry is "name", "name version" or
        # "name version (source)"; the version is given when ambiguous.
        parts = entry.split(" ")
        candidates = by_name.get(parts[0], [])
        if len(parts) > 1:
            candidates = [p for p in candidates if p["version"] == parts[1]]
        if len(candidates) != 1:
            raise SystemExit(f"check-sdk-lock: cannot resolve {entry!r} in the lockfile")
        return candidates[0]

    roots = by_name.get(root, [])
    if len(roots) != 1:
        raise SystemExit(f"check-sdk-lock: {root} is not locked exactly once")
    seen: set[tuple[str, str]] = set()
    stack = [roots[0]]
    while stack:
        package = stack.pop()
        key = (package["name"], package["version"])
        if key in seen:
            continue
        seen.add(key)
        stack.extend(resolve(entry) for entry in package.get("dependencies", []))
    return seen


def drift(root_lock: dict, crypto_lock: dict) -> list[str]:
    locked = {(p["name"], p["version"]) for p in packages(crypto_lock)}
    return sorted(f"{name} {version}" for name, version in closure(root_lock, CORE) - locked)


def main(argv: list[str]) -> int:
    repo = Path(__file__).resolve().parent.parent
    if len(argv) == 3:
        root_path, crypto_path = Path(argv[1]), Path(argv[2])
    elif len(argv) == 1:
        root_path, crypto_path = repo / "Cargo.lock", repo / "crypto/rust/Cargo.lock"
    else:
        print(__doc__, file=sys.stderr)
        return 2
    with root_path.open("rb") as handle:
        root_lock = tomllib.load(handle)
    with crypto_path.open("rb") as handle:
        crypto_lock = tomllib.load(handle)
    bad = drift(root_lock, crypto_lock)
    if bad:
        print(
            "SDK lock drift: the root Cargo.lock builds the crypto core with crates "
            "crypto/rust/Cargo.lock does not lock:",
            file=sys.stderr,
        )
        for line in bad:
            print(f"  {line}", file=sys.stderr)
        return 1
    print(f"SDK lock: the core's {len(closure(root_lock, CORE))} crates match crypto/rust/Cargo.lock")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
