#!/usr/bin/env python3
"""Tests for scripts/release-inventory.py.

Review of 2026-12-12: the reviewer brief named ABI 6, local schema 12 and
migrations 0021-0029 while the code had moved far on. The inventory must
follow the sources: change one and the inventory changes with it, and a
source it cannot read stops it instead of printing a stale value.
"""

from __future__ import annotations

import hashlib
import json
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts" / "release-inventory.py"
COMMIT = "c" * 40

SOURCES = (
    "crypto/rust/include/veritra_crypto.h",
    "mobile/lib/storage/encrypted_database.dart",
    "Cargo.lock",
    "crypto/rust/Cargo.lock",
    "server/go.sum",
    "mobile/pubspec.lock",
    "mobile/pubspec.yaml",
    ".go-version",
    "rust-toolchain.toml",
    "server/Dockerfile",
    ".github/workflows/release.yml",
)


def run(root: Path, *args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        [sys.executable, str(SCRIPT), "--root", str(root), "--commit", COMMIT, *args],
        text=True, capture_output=True, check=False,
    )


def inventory(root: Path, *args: str) -> dict[str, object]:
    result = run(root, *args)
    assert result.returncode == 0, result.stderr
    return json.loads(result.stdout)


def copy_sources(target: Path) -> None:
    for path in SOURCES:
        (target / path).parent.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(ROOT / path, target / path)
    shutil.copytree(ROOT / "server/migrations", target / "server/migrations")


def edit(path: Path, pattern: str, replacement: str) -> None:
    text, count = re.subn(pattern, replacement, path.read_text(encoding="utf-8"), flags=re.M)
    assert count == 1, (path, pattern, count)
    path.write_text(text, encoding="utf-8")


def test_matches_the_repository() -> None:
    data = inventory(ROOT)
    header = (ROOT / SOURCES[0]).read_text(encoding="utf-8")
    assert f"#define PM_CRYPTO_ABI_VERSION ({data['crypto_abi_version']}u)" in header
    dart = (ROOT / SOURCES[1]).read_text(encoding="utf-8")
    assert f"static const currentSchemaVersion = {data['local_database_version']};" in dart
    migrations = sorted(p.name for p in (ROOT / "server/migrations").glob("*.sql"))
    assert data["server_migrations"] == {"first": migrations[0], "latest": migrations[-1], "count": len(migrations)}
    for lock in ("Cargo.lock", "crypto/rust/Cargo.lock"):
        text = (ROOT / lock).read_text(encoding="utf-8")
        crates = data["crypto_crates"][lock]
        assert "openmls" in crates and "voprf" in crates, crates
        for name, versions in crates.items():
            for version in versions:
                assert f'name = "{name}"\nversion = "{version}"' in text, (lock, name, version)
        digest = "sha256:" + hashlib.sha256((ROOT / lock).read_bytes()).hexdigest()
        assert data["lock_files"][lock] == digest
    assert data["toolchains"]["go"] == (ROOT / ".go-version").read_text(encoding="utf-8").strip()
    assert data["commit"] == COMMIT and data["artifacts"] == {}


def test_follows_each_source_and_hashes_artifacts() -> None:
    with tempfile.TemporaryDirectory(prefix="veritra-inventory-") as temp:
        root = Path(temp)
        copy_sources(root)
        before = inventory(root)
        edit(root / SOURCES[0], r"^#define PM_CRYPTO_ABI_VERSION \(\d+u\)", "#define PM_CRYPTO_ABI_VERSION (1234u)")
        edit(root / SOURCES[1], r"^(\s*)static const currentSchemaVersion = \d+;", r"\1static const currentSchemaVersion = 4321;")
        (root / "server/migrations/9999_later.sql").write_text("-- later\n", encoding="utf-8")
        edit(root / "Cargo.lock", r'^(name = "voprf"\nversion = )"[^"]+"', r'\1"9.9.9"')
        dist = root / "dist"
        dist.mkdir()
        (dist / "a.bin").write_bytes(b"artifact")
        after = inventory(root, "--dist", str(dist))
        assert after["crypto_abi_version"] == 1234
        assert after["local_database_version"] == 4321
        assert after["server_migrations"]["latest"] == "9999_later.sql"
        assert after["server_migrations"]["count"] == before["server_migrations"]["count"] + 1
        assert after["crypto_crates"]["Cargo.lock"]["voprf"] == ["9.9.9"]
        assert after["lock_files"]["Cargo.lock"] != before["lock_files"]["Cargo.lock"]
        assert after["artifacts"] == {"a.bin": "sha256:" + hashlib.sha256(b"artifact").hexdigest()}


def test_refuses_what_it_cannot_read() -> None:
    with tempfile.TemporaryDirectory(prefix="veritra-inventory-") as temp:
        root = Path(temp)
        copy_sources(root)
        header = root / SOURCES[0]
        original = header.read_text(encoding="utf-8")
        # Two definitions, or none, is not a version.
        header.write_text(original + "#define PM_CRYPTO_ABI_VERSION (1u)\n", encoding="utf-8")
        result = run(root)
        assert result.returncode != 0 and "crypto ABI version" in result.stderr, result.stderr
        header.write_text(original.replace("PM_CRYPTO_ABI_VERSION", "OTHER"), encoding="utf-8")
        assert run(root).returncode != 0
        header.write_text(original, encoding="utf-8")
        (root / "crypto/rust/Cargo.lock").unlink()
        result = run(root)
        assert result.returncode != 0 and "crypto/rust/Cargo.lock" in result.stderr, result.stderr
    result = subprocess.run([sys.executable, str(SCRIPT), "--root", str(ROOT), "--commit", "HEAD"],
                            text=True, capture_output=True, check=False)
    assert result.returncode != 0 and "full SHA-1" in result.stderr, result.stderr


def test_release_workflow_publishes_it() -> None:
    workflow = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
    write = workflow.index("python3 scripts/release-inventory.py --commit \"$GITHUB_SHA\" --dist dist")
    assert workflow.index("- name: Promote verified image tags") < write < workflow.index("- name: Attest release artifacts")


def main() -> int:
    for name, test in sorted(globals().items()):
        if name.startswith("test_") and callable(test):
            test()
    print("release inventory tests passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())
