#!/usr/bin/env python3
"""Tests for check-sdk-lock.py (D140), on canned lockfiles and the real ones."""

from __future__ import annotations

import importlib.util
import subprocess
import sys
import tempfile
import tomllib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
spec = importlib.util.spec_from_file_location("check_sdk_lock", ROOT / "scripts/check-sdk-lock.py")
lock_check = importlib.util.module_from_spec(spec)
spec.loader.exec_module(lock_check)


def lock(*entries: tuple[str, str, list[str]]) -> dict:
    return {"package": [{"name": n, "version": v, "dependencies": d} for n, v, d in entries]}


CRYPTO = lock(
    ("private_messenger_crypto", "0.1.0", ["openmls", "serde"]),
    ("openmls", "0.9.2", ["serde"]),
    ("serde", "1.0.228", []),
    ("dev-only", "1.0.0", []),
)


def test_matching_lock_passes() -> None:
    root = lock(
        ("veritra_sdk", "0.1.0", ["private_messenger_crypto", "base64"]),
        ("private_messenger_crypto", "0.1.0", ["openmls", "serde"]),
        ("openmls", "0.9.2", ["serde"]),
        ("serde", "1.0.228", []),
        ("base64", "0.22.1", []),
    )
    assert lock_check.drift(root, CRYPTO) == []


def test_a_drifted_transitive_crate_fails() -> None:
    root = lock(
        ("veritra_sdk", "0.1.0", ["private_messenger_crypto"]),
        ("private_messenger_crypto", "0.1.0", ["openmls", "serde 1.0.229"]),
        ("openmls", "0.9.2", ["serde 1.0.229"]),
        ("serde", "1.0.229", []),
        ("serde", "1.0.228", []),
    )
    assert lock_check.drift(root, CRYPTO) == ["serde 1.0.229"]


def test_a_crate_only_the_sdk_uses_may_differ() -> None:
    root = lock(
        ("veritra_sdk", "0.1.0", ["private_messenger_crypto", "serde 2.0.0"]),
        ("private_messenger_crypto", "0.1.0", ["openmls", "serde 1.0.228"]),
        ("openmls", "0.9.2", ["serde 1.0.228"]),
        ("serde", "1.0.228", []),
        ("serde", "2.0.0", []),
    )
    assert lock_check.drift(root, CRYPTO) == []


def test_the_real_lockfiles_match() -> None:
    result = subprocess.run(
        [sys.executable, str(ROOT / "scripts/check-sdk-lock.py")],
        capture_output=True,
        text=True,
        check=False,
    )
    assert result.returncode == 0, result.stderr


def test_command_line_reports_drift() -> None:
    with tempfile.TemporaryDirectory() as temp:
        root_path = Path(temp) / "root.lock"
        crypto_path = Path(temp) / "crypto.lock"
        root_path.write_text(
            '[[package]]\nname = "private_messenger_crypto"\nversion = "0.1.0"\ndependencies = ["x"]\n'
            '[[package]]\nname = "x"\nversion = "2.0.0"\n',
            encoding="utf-8",
        )
        crypto_path.write_text(
            '[[package]]\nname = "private_messenger_crypto"\nversion = "0.1.0"\ndependencies = ["x"]\n'
            '[[package]]\nname = "x"\nversion = "1.0.0"\n',
            encoding="utf-8",
        )
        assert tomllib.loads(root_path.read_text())  # well-formed
        result = subprocess.run(
            [sys.executable, str(ROOT / "scripts/check-sdk-lock.py"), str(root_path), str(crypto_path)],
            capture_output=True,
            text=True,
            check=False,
        )
        assert result.returncode == 1
        assert "x 2.0.0" in result.stderr


if __name__ == "__main__":
    for name, function in sorted(globals().items()):
        if name.startswith("test_") and callable(function):
            function()
    print("check-sdk-lock tests passed")
