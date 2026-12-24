#!/usr/bin/env python3
"""Adversarial tests for the release evidence validator."""

from __future__ import annotations

import posix_shell

import contextlib
import copy
import hashlib
import importlib.util
import io
import json
import os
import plistlib
import random
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import warnings
import zipfile
import zlib
from pathlib import Path


def _rmtree(path, ignore_errors=False):
    """rmtree that also removes read-only repository objects on Windows."""

    def clear_readonly(func, target, _exc):
        os.chmod(target, 0o700)
        func(target)

    if sys.version_info >= (3, 12):
        shutil.rmtree(path, ignore_errors=ignore_errors, onexc=clear_readonly)
    else:
        shutil.rmtree(path, ignore_errors=ignore_errors, onerror=clear_readonly)


ROOT = Path(__file__).resolve().parents[1]
CHECKER = ROOT / "scripts/check-release-evidence.py"
# Set by fixture() to real commits of the fixture's own git repository.
COMMIT = ""
TREE = ""
APPROVALS_COMMIT = ""
OTHER_COMMIT = "fedcba9876543210fedcba9876543210fedcba98"
CI_RUN_ID = 123
APPROVAL_FILES = {
    "production_crypto": "production-crypto.json",
    "independent_review": "independent-review.json",
}
GIT_ENV = {
    **{key: value for key, value in os.environ.items() if not key.startswith("GIT_")},
    "GIT_CONFIG_GLOBAL": os.devnull,
    "GIT_CONFIG_NOSYSTEM": "1",
    "GIT_AUTHOR_NAME": "fixture",
    "GIT_AUTHOR_EMAIL": "fixture@example.invalid",
    "GIT_COMMITTER_NAME": "fixture",
    "GIT_COMMITTER_EMAIL": "fixture@example.invalid",
}
JOBS = {
    "server": "success",
    "crypto": "success",
    "mobile": "success",
    "mobile-ios": "success",
    "compose-smoke": "success",
    "licenses": "success",
    "vulnerabilities": "success",
}
MOBILE_POLICY = {
    "record_schema": "veritra-mobile-artifact/1",
    "required": [
        {"platform": "ios", "artifact_type": "signed-release"},
        {"platform": "android", "artifact_type": "signed-release"},
    ],
    "debug_ci_jobs": {"ios": "mobile-ios", "android": "mobile"},
}
SIGNED_IPA = "Veritra-ios.ipa"
SIMULATOR_ZIP = "veritra-demo-ios-simulator.zip"
SIGNED_APK = "Veritra-android.apk"
EMULATOR_APK = "app-debug.apk"

spec = importlib.util.spec_from_file_location("write_release_evidence", ROOT / "scripts/write-release-evidence.py")
assert spec and spec.loader
writer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(writer)
checker_spec = importlib.util.spec_from_file_location("check_release_evidence", CHECKER)
assert checker_spec and checker_spec.loader
checker = importlib.util.module_from_spec(checker_spec)
checker_spec.loader.exec_module(checker)


def write_json(path: Path, value: object) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value), encoding="utf-8")


# --- Synthetic iOS artifacts. No signing material: every "signature",
# "profile" and "code signature" below is placeholder bytes.

ARM64 = 0x0100000C
X86_64 = 0x01000007


def macho(*, platform: int = 2, cputype: int = ARM64, code_signature: bool = True) -> bytes:
    commands = struct.pack("<IIIIII", 0x32, 24, platform, 0x000D0000, 0x00120000, 0)
    count = 1
    if code_signature:
        commands += struct.pack("<IIII", 0x1D, 16, 4096, 16)
        count += 1
    header = struct.pack("<IiiIIIII", 0xFEEDFACF, cputype, 0, 2, count, len(commands), 0, 0)
    return header + commands + b"\0" * 64


def fat(*slices: bytes) -> bytes:
    offset = 4096
    header = struct.pack(">II", 0xCAFEBABE, len(slices))
    body = b""
    for piece in slices:
        cputype = struct.unpack_from("<i", piece, 4)[0]
        header += struct.pack(">iiIII", cputype, 0, offset + len(body), len(piece), 12)
        body += piece
    return header.ljust(offset, b"\0") + body


TEAM_ID, BUNDLE_ID = "ABCDE12345", "org.veritra.privateMessenger"


def profile(
    get_task_allow: bool,
    *,
    teams: object = (TEAM_ID,),
    app_id: str = f"{TEAM_ID}.{BUNDLE_ID}",
    team_entitlement: str | None = TEAM_ID,
) -> bytes:
    entitlements: dict[str, object] = {"get-task-allow": get_task_allow, "application-identifier": app_id}
    if team_entitlement is not None:
        entitlements["com.apple.developer.team-identifier"] = team_entitlement
    plist = plistlib.dumps({"Name": "synthetic fixture", "TeamIdentifier": list(teams), "Entitlements": entitlements})
    return b"SYNTHETIC-CMS-PLACEHOLDER" + plist + b"SYNTHETIC-CMS-PLACEHOLDER"


def build_app_zip(
    path: Path,
    *,
    prefix: str = "Payload/Runner.app/",
    platform_name: str = "iphoneos",
    supported: tuple[str, ...] = ("iPhoneOS",),
    executable: bytes | None = None,
    code_resources: bool = True,
    provisioning: bytes | None = None,
    extra_apps: tuple[str, ...] = (),
    bundle_id: str | None = BUNDLE_ID,
    before: tuple[tuple[str, bytes], ...] = (),
    comment: bytes = b"",
    build_info: bytes | None = None,
) -> str:
    """``before`` members are written first (duplicate names allowed)."""
    path.parent.mkdir(parents=True, exist_ok=True)
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")  # zipfile warns on the duplicate names under test
        with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as archive:
            for name, content in before:
                archive.writestr(prefix + name, content)
            info = {"CFBundleExecutable": "Runner", "DTPlatformName": platform_name, "CFBundleSupportedPlatforms": list(supported)}
            if bundle_id is not None:
                info["CFBundleIdentifier"] = bundle_id
            archive.writestr(prefix + "Info.plist", plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
            archive.writestr(prefix + "Runner", macho() if executable is None else executable)
            if code_resources:
                archive.writestr(prefix + "_CodeSignature/CodeResources", b"synthetic placeholder")
            if provisioning is not None:
                archive.writestr(prefix + "embedded.mobileprovision", provisioning)
            if build_info is not None:
                archive.writestr(prefix + "veritra-crypto/build-info.txt", build_info)
            archive.writestr(prefix + "Frameworks/App.framework/App", b"synthetic")
            for app in extra_apps:
                archive.writestr(f"Payload/{app}/Info.plist", b"")
            archive.comment = comment
    return "sha256:" + hashlib.sha256(path.read_bytes()).hexdigest()


# The crypto crate of the fixture candidate: the build record's commit must
# have exactly this crypto/rust tree, and its lock hash this Cargo.lock's.
def lock_bytes(*packages: tuple[str, str]) -> bytes:
    body = "".join(f'\n[[package]]\nname = "{name}"\nversion = "{version}"\n' for name, version in packages)
    return ("# synthetic Cargo.lock\nversion = 4\n" + body).encode()


# Both locks pin stable OpenMLS and voprf (D144); crypto_pin_cases varies them.
STABLE_PINS = (("openmls", "0.10.0"), ("openmls_traits", "0.7.0"), ("voprf", "0.6.0"))
CRYPTO_LOCK = lock_bytes(*STABLE_PINS)
CRYPTO_FILES = {"crypto/rust/Cargo.lock": CRYPTO_LOCK, "crypto/rust/src/lib.rs": b"// synthetic crate\n"}


def build_info_bytes(revision: str | None = None, lock: bytes = CRYPTO_LOCK, dirty: str = "false") -> bytes:
    """A crypto build record as scripts/build-mobile-crypto.sh writes it,
    built at ``revision`` (the fixture candidate by default)."""
    return (
        f"source_revision={revision or COMMIT}\ncargo_lock_sha256={hashlib.sha256(lock).hexdigest()}\n"
        f"source_tree_dirty={dirty}\nrustc 1\n"
    ).encode()


CLEAN = object()  # build_info default: a clean record of the fixture candidate


def build_signed_ipa(path: Path, **overrides: object) -> str:
    # The Runner's Crypto Build Record phase copies the record into the bundle.
    options: dict[str, object] = {"provisioning": profile(False), "build_info": build_info_bytes()}
    options.update(overrides)
    return build_app_zip(path, **options)  # type: ignore[arg-type]


def build_simulator_app(path: Path, prefix: str) -> str:
    # The shape the mobile-ios CI job builds: iphonesimulator, arm64 simulator
    # Mach-O, ad-hoc code resources and no provisioning profile.
    return build_app_zip(
        path,
        prefix=prefix,
        platform_name="iphonesimulator",
        supported=("iPhoneSimulator",),
        executable=macho(platform=7),
    )


def signed_record(file_name: str, digest: str) -> dict[str, object]:
    return {
        "schema": "veritra-mobile-artifact/1",
        "platform": "ios",
        "artifact_type": "signed-release",
        "commit": COMMIT,
        "file": file_name,
        "digest": digest,
        "build": {"sdk": "iphoneos", "configuration": "release", "entry_point": "lib/main.dart"},
        "signing": {"status": "signed", "identity": "distribution", "verifier": "codesign", "verification": "pass"},
        "provenance": {
            "builder": "github-actions",
            "workflow": ".github/workflows/ios-signed.yml",
            "job": "ios-signed-release",
            "run_id": "456",
            "source_commit": COMMIT,
        },
    }


# --- Synthetic Android artifacts. No real signing material: the keys are
# throwaway ones generated at run time from fixed seeds (never committed), the
# certificates are hand-built DER around them, laid out as APK Signature
# Scheme v2/v3 blocks that really verify.

APK_V2, APK_V3 = 0x7109871A, 0xF05368C0
APP_ID = "org.veritra.private_messenger"


def is_prime(n: int, rng: random.Random) -> bool:
    if n < 2:
        return False
    for small in (2, 3, 5, 7, 11, 13, 17, 19, 23, 29, 31, 37):
        if n % small == 0:
            return n == small
    d, r = n - 1, 0
    while d % 2 == 0:
        d, r = d // 2, r + 1
    for _ in range(16):
        x = pow(rng.randrange(2, n - 1), d, n)
        if x in (1, n - 1):
            continue
        for _ in range(r - 1):
            x = pow(x, 2, n)
            if x == n - 1:
                break
        else:
            return False
    return True


def rsa_prime(rng: random.Random, bits: int) -> int:
    while True:
        candidate = rng.getrandbits(bits) | (1 << (bits - 1)) | 1
        if is_prime(candidate, rng):
            return candidate


def rsa_key(seed: int, bits: int = 1024) -> tuple[int, int, int]:
    """(n, e, d) for a throwaway key from a fixed seed."""
    rng = random.Random(seed)
    while True:
        p, q = rsa_prime(rng, bits // 2), rsa_prime(rng, bits // 2)
        phi = (p - 1) * (q - 1)
        if p != q and phi % 65537:
            return p * q, 65537, pow(65537, -1, phi)


def der(tag: int, payload: bytes) -> bytes:
    size = len(payload)
    head = bytes([size]) if size < 0x80 else bytes([0x80 | (size.bit_length() + 7) // 8]) + size.to_bytes((size.bit_length() + 7) // 8, "big")
    return bytes([tag]) + head + payload


def der_int(value: int) -> bytes:
    raw = value.to_bytes(value.bit_length() // 8 + 1, "big")
    return der(0x02, raw)


def spki_rsa(n: int, e: int) -> bytes:
    algorithm = der(0x30, bytes.fromhex("06092a864886f70d0101010500"))
    return der(0x30, algorithm + der(0x03, b"\0" + der(0x30, der_int(n) + der_int(e))))


def rsa_sign(key: tuple[int, int, int], message: bytes, hash_name: str = "sha256") -> bytes:
    n, _, d = key
    size = (n.bit_length() + 7) // 8
    info = {"sha256": "3031300d060960864801650304020105000420", "sha512": "3051300d060960864801650304020305000440"}[hash_name]
    suffix = bytes.fromhex(info) + hashlib.new(hash_name, message).digest()
    block = b"\x00\x01" + b"\xff" * (size - len(suffix) - 3) + b"\x00" + suffix
    return pow(int.from_bytes(block, "big"), d, n).to_bytes(size, "big")


def name_der(common_name: str, extra: tuple[tuple[str, str], ...] = ()) -> bytes:
    oids = {"C": "0603550406", "O": "060355040a", "CN": "0603550403"}
    parts = [(key, value) for key, value in extra] + [("CN", common_name)]
    return der(0x30, b"".join(der(0x31, der(0x30, bytes.fromhex(oids[key]) + der(0x0C, value.encode()))) for key, value in parts))


def make_certificate(common_name: str, spki: bytes, extra: tuple[tuple[str, str], ...] = ()) -> bytes:
    """A DER X.509 certificate around ``spki``. Its own signature is a dummy:
    Android does not verify it, and neither does the checker."""
    sig_alg = der(0x30, bytes.fromhex("06092a864886f70d01010b0500"))
    validity = der(0x30, der(0x17, b"260101000000Z") + der(0x17, b"360101000000Z"))
    tbs = der(0x30, der(0xA0, der_int(2)) + der_int(1) + sig_alg + name_der(common_name, extra) + validity
              + name_der(common_name, extra) + spki)
    return der(0x30, tbs + sig_alg + der(0x03, b"\0" + b"\x01" * 64))


RSA_KEYS = {name: rsa_key(seed) for name, seed in (("release", 1), ("other", 2), ("debug", 3), ("stranger", 4))}
RELEASE_CERT = make_certificate("Veritra Release", spki_rsa(*RSA_KEYS["release"][:2]))
OTHER_CERT = make_certificate("Someone Else", spki_rsa(*RSA_KEYS["other"][:2]))
DEBUG_CERT = make_certificate("Android Debug", spki_rsa(*RSA_KEYS["debug"][:2]), (("C", "US"), ("O", "Android")))
SIGNING_KEYS = {RELEASE_CERT: RSA_KEYS["release"], OTHER_CERT: RSA_KEYS["other"], DEBUG_CERT: RSA_KEYS["debug"]}
STRANGER_SPKI = spki_rsa(*RSA_KEYS["stranger"][:2])  # a public key that is nobody's certificate


def fingerprint(cert: bytes) -> str:
    return hashlib.sha256(cert).hexdigest()


def lp(data: bytes) -> bytes:
    return struct.pack("<I", len(data)) + data


ANDROID_NS = "http://schemas.android.com/apk/res/android"
ATTR_DEBUGGABLE = 0x0101000F
ATTR_MIN_SDK = 0x0101020C
ATTR_TARGET_SDK = 0x01010270


def string_pool(strings: list[str]) -> bytes:
    offsets, data = b"", b""
    for value in strings:
        offsets += struct.pack("<I", len(data))
        data += struct.pack("<H", len(value)) + value.encode("utf-16-le") + b"\0\0"
    data = data.ljust((len(data) + 3) // 4 * 4, b"\0")
    header = 28
    pool = struct.pack("<IIIII", len(strings), 0, 0, header + len(offsets), 0) + offsets + data
    return struct.pack("<HHI", 0x0001, header, 8 + len(pool)) + pool


def resource_map(*ids: int) -> bytes:
    return struct.pack("<HHI", 0x0180, 8, 8 + 4 * len(ids)) + struct.pack(f"<{len(ids)}I", *ids)


def axml(
    package: str = APP_ID,
    debuggable: object = None,
    *,
    debuggable_name: str = "debuggable",
    second_pool: bool = False,
    late_pool_package: str | None = None,
    second_map: bool = False,
    late_map: int | None = None,
    nested_manifest: str | None = None,
    wrapper: str | None = None,
    pool_after_node: bool = False,
    map_after_node: bool = False,
    min_sdk: object = 24,
    package_attrs: tuple[tuple[str | None, str | None, str | None], ...] | None = None,
    repeat_debuggable: bool = False,
    extra_debuggable: str | None = None,
    root_name: str = "manifest",
    unmapped_min_sdk: tuple[tuple[str | None, int, int], ...] = (),
    uses_sdk_in_application: bool = False,
    after_root: str | None = None,
    root_ends: int = 1,
    target_sdk_first: bool = False,
) -> bytes:
    """A compiled AndroidManifest.xml: <manifest package><uses-sdk
    minSdkVersion?><application debuggable?>.

    The keyword options add parser tricks: a second string pool or resource
    map before the first node; a pool (naming ``late_pool_package`` where the
    package was) or a map (giving the debuggable attribute ``late_map``)
    after it; the only pool or map moved after it; a second <manifest>
    inside the root; a root that wraps it. ``package_attrs`` replaces the
    package attribute with (namespace, raw string, typed string) triples;
    ``repeat_debuggable`` writes the debuggable attribute twice, and
    ``extra_debuggable`` adds a second, false one under another name with the
    same resource ID. ``min_sdk`` is None (no <uses-sdk>), an int, or a
    (type, value) pair. ``unmapped_min_sdk`` adds (namespace, type, value)
    attributes to <uses-sdk> named "minSdkVersion" but with no resource ID
    (a second copy of the name, past the resource map), after the framework
    one; ``uses_sdk_in_application`` moves <uses-sdk> inside <application>.
    ``after_root`` adds an empty element after the root closes, and
    ``root_ends`` is how many end nodes close the root (0 leaves it open).
    ``target_sdk_first`` puts a framework targetSdkVersion (a higher resource
    ID) before minSdkVersion in <uses-sdk>.
    """
    attr_names = [debuggable_name, "minSdkVersion"] + ([extra_debuggable] if extra_debuggable else [])
    attr_ids = [ATTR_DEBUGGABLE, ATTR_MIN_SDK] + ([ATTR_DEBUGGABLE] if extra_debuggable else [])
    if target_sdk_first:
        attr_names.append("targetSdkVersion")
        attr_ids.append(ATTR_TARGET_SDK)
    strings = attr_names + ["package", "manifest", "application", "uses-sdk", "android", ANDROID_NS, package]
    package_specs = package_attrs if package_attrs is not None else ((None, package, package),)
    unmapped_namespaces = [namespace for namespace, _, _ in unmapped_min_sdk]
    for value in [part for spec in package_specs for part in spec] + [nested_manifest, wrapper, root_name, after_root] + unmapped_namespaces:
        if value and value not in strings:
            strings.append(value)
    index = {value: position for position, value in enumerate(strings)}
    unmapped_name = len(strings)  # index of the ID-less "minSdkVersion"
    if unmapped_min_sdk:
        strings.append("minSdkVersion")
    none = 0xFFFFFFFF

    def element(name: str, attributes: list[bytes]) -> bytes:
        body = struct.pack("<IIIIHHHHHH", 1, none, none, index[name], 20, 20, len(attributes), 0, 0, 0)
        body += b"".join(attributes)
        return struct.pack("<HHI", 0x0102, 16, 8 + len(body)) + body

    def end(name: str) -> bytes:
        return struct.pack("<HHIIIII", 0x0103, 16, 24, 1, none, none, index[name])

    def attribute(namespace: str | None, name: str, raw: str | None, value_type: int, value: int) -> bytes:
        return struct.pack("<IIIHBBI", none if namespace is None else index[namespace], index[name],
                           none if raw is None else index[raw], 8, 0, value_type, value)

    package_attributes = [
        attribute(namespace, "package", raw, 0x03 if typed else 0x00, index[typed] if typed else 0)
        for namespace, raw, typed in package_specs
    ]
    application_attrs = []
    if debuggable is not None:
        value_type, value = debuggable if isinstance(debuggable, tuple) else (0x12, none if debuggable else 0)
        application_attrs.append(attribute(ANDROID_NS, debuggable_name, None, value_type, value))
        if repeat_debuggable:
            application_attrs.append(application_attrs[0])
    if extra_debuggable:
        application_attrs.append(attribute(ANDROID_NS, extra_debuggable, None, 0x12, 0))
    sdk_attrs = []
    if target_sdk_first:
        sdk_attrs.append(attribute(ANDROID_NS, "targetSdkVersion", None, 0x10, 35))
    if min_sdk is not None:
        value_type, value = min_sdk if isinstance(min_sdk, tuple) else (0x10, min_sdk)
        sdk_attrs.append(attribute(ANDROID_NS, "minSdkVersion", None, value_type, value))
    for sdk_namespace, value_type, value in unmapped_min_sdk:
        sdk_attrs.append(struct.pack("<IIIHBBI", none if sdk_namespace is None else index[sdk_namespace], unmapped_name,
                                     none, 8, 0, value_type, value))
    uses_sdk = element("uses-sdk", sdk_attrs) + end("uses-sdk") if sdk_attrs or min_sdk is not None else b""
    namespace = struct.pack("<HHIIIII", 0x0100, 16, 24, 1, none, index["android"], index[ANDROID_NS])
    pools = string_pool(strings) * (2 if second_pool else 1)
    maps = resource_map(*attr_ids) * (2 if second_map else 1)
    head = (b"" if pool_after_node else pools) + (b"" if map_after_node else maps)
    late = (pools if pool_after_node else b"") + (maps if map_after_node else b"")
    if late_pool_package is not None:
        late += string_pool([late_pool_package if value == package else value for value in strings])
    if late_map is not None:
        late += resource_map(late_map)
    manifest = element(root_name, package_attributes)
    if nested_manifest:
        manifest += element("manifest", [attribute(None, "package", nested_manifest, 0x03, index[nested_manifest])])
        manifest += end("manifest")
    if not uses_sdk_in_application:
        manifest += uses_sdk
    application_body = uses_sdk if uses_sdk_in_application else b""
    tree = manifest + element("application", application_attrs) + application_body + end("application")
    tree += end(root_name) * root_ends
    if after_root:
        tree += element(after_root, []) + end(after_root)
    if wrapper:
        tree = element(wrapper, []) + tree + end(wrapper)
    body = head + namespace + late + tree
    return struct.pack("<HHI", 0x0003, 8, 8 + len(body)) + body


def apk_digests(zip_bytes: bytes) -> dict[str, bytes]:
    """The APK Signature Scheme v2 content digest of an unsigned zip, per hash.

    Written from the scheme's description, separately from the checker: the
    zip entries, central directory and end record are chunked per section
    (1 MiB, 0xa5 prefix), then hashed together under a 0x5a prefix. The end
    record's central directory offset is the signing block's start, which in
    an unsigned zip is where the central directory starts.
    """
    eocd = zip_bytes.rfind(b"PK\x05\x06")
    cd_offset = struct.unpack_from("<I", zip_bytes, eocd + 16)[0]
    sections = [zip_bytes[:cd_offset], zip_bytes[cd_offset:eocd], zip_bytes[eocd:]]
    result = {}
    for name in ("sha256", "sha512"):
        chunks = [
            hashlib.new(name, b"\xa5" + struct.pack("<I", len(part)) + part).digest()
            for section in sections
            for part in (section[i:i + (1 << 20)] for i in range(0, len(section), 1 << 20))
        ]
        result[name] = hashlib.new(name, b"\x5a" + struct.pack("<I", len(chunks)) + b"".join(chunks)).digest()
    return result


PLACEHOLDER_DIGESTS = {"sha256": b"\0" * 32, "sha512": b"\0" * 64}


def apk_signer(
    cert: bytes,
    scheme: int,
    digests: dict[str, bytes] | None = None,
    *,
    algorithm: int = 0x0103,
    tamper: str = "",
    public_key: bytes | None = None,
) -> bytes:
    """One signer that genuinely verifies (RSA PKCS#1 v1.5, SHA-256 by default).

    ``digests`` are the content digests of the zip being signed; without them
    the signer carries placeholder digests, for blocks that are not meant to
    verify. ``tamper`` breaks one thing on purpose: "signature" (a bit flipped
    in the signature), "digest" (a wrong digest, correctly signed), "algorithm"
    (an algorithm ID Android does not define, correctly signed) or
    "other-key" (signed by a key that is not the certificate's).
    """
    hash_name = "sha256" if algorithm in (0x0101, 0x0103) else "sha512"
    digest = (digests or PLACEHOLDER_DIGESTS)[hash_name]
    if tamper == "digest":
        digest = bytes([digest[0] ^ 1]) + digest[1:]
    entry = struct.pack("<I", 0x0FFF if tamper == "algorithm" else algorithm)
    digest_list = lp(lp(entry + lp(digest)))
    certificates = lp(lp(cert))
    sdks = struct.pack("<II", 24, 0x7FFFFFFF)
    signed_data = digest_list + certificates + (lp(b"") if scheme == APK_V2 else sdks + lp(b""))
    own = SIGNING_KEYS.get(cert, RSA_KEYS["stranger"])  # a malformed certificate has no key
    key = RSA_KEYS["stranger"] if tamper == "other-key" else own
    signature = rsa_sign(key, signed_data, hash_name)
    if tamper == "signature":
        signature = bytes([signature[0] ^ 1]) + signature[1:]
    signatures = lp(lp(entry + lp(signature)))
    spki = public_key if public_key is not None else spki_rsa(*own[:2])
    return lp(signed_data) + (b"" if scheme == APK_V2 else sdks) + signatures + lp(spki)


def apk_signing_block(pairs: list[tuple[int, bytes]]) -> bytes:
    body = b"".join(struct.pack("<QI", len(value) + 4, pair_id) + value for pair_id, value in pairs)
    size = len(body) + 8 + 16
    return struct.pack("<Q", size) + body + struct.pack("<Q", size) + b"APK Sig Block 42"


def build_apk(
    path: Path,
    *,
    manifest: bytes | None = None,
    dex: bool = True,
    crypto: bool = True,
    build_info: bytes | None | object = CLEAN,
    signers: dict[int, list[bytes]] | None = None,
    signer_options: dict[str, object] | None = None,
    options_schemes: tuple[int, ...] | None = None,
    after_signing: object = None,
    block: bytes | None = None,
    v1_only: bool = False,
    before: tuple[tuple[str, bytes], ...] = (),
    comment: bytes = b"",
) -> str:
    """Build an APK; by default signed (v2 and v3) with RELEASE_CERT.

    ``signer_options`` go to ``apk_signer`` (only for ``options_schemes`` if given); ``after_signing`` changes the
    finished file's bytes (an edit made after signing).

    ``before`` entries are written first (duplicate names allowed), and
    ``comment`` becomes the zip comment.
    """
    if build_info is CLEAN:
        build_info = build_info_bytes()
    buffer = io.BytesIO()
    with warnings.catch_warnings():
        warnings.simplefilter("ignore")  # zipfile warns on the duplicate names under test
        with zipfile.ZipFile(buffer, "w", zipfile.ZIP_DEFLATED) as archive:
            for name, content in before:
                archive.writestr(name, content)
            archive.writestr("AndroidManifest.xml", axml() if manifest is None else manifest)
            if dex:
                archive.writestr("classes.dex", b"dex\n035\0synthetic")
            if crypto:
                archive.writestr("lib/arm64-v8a/libprivate_messenger_crypto.so", b"\x7fELF synthetic")
            if build_info is not None:
                archive.writestr("assets/veritra-crypto/build-info.txt", build_info)  # type: ignore[arg-type]
            archive.writestr("resources.arsc", b"synthetic")
            if v1_only:
                archive.writestr("META-INF/CERT.RSA", RELEASE_CERT)
            archive.comment = comment
    data = buffer.getvalue()
    if signers is None and block is None and not v1_only:
        signers = {APK_V2: [RELEASE_CERT], APK_V3: [RELEASE_CERT]}
    if block is None and signers:
        pairs = [(0x42726577, b"\0" * 8)]  # verity padding, ignored by the checker
        digests = apk_digests(data)
        for scheme, certs in signers.items():
            pairs.append((scheme, lp(b"".join(lp(apk_signer(cert, scheme, digests, **((signer_options or {}) if options_schemes is None or scheme in options_schemes else {}))) for cert in certs))))
        block = apk_signing_block(pairs)
    if block:
        eocd = data.rfind(b"PK\x05\x06")
        cd_size, cd_offset = struct.unpack_from("<II", data, eocd + 12)
        data = (data[:cd_offset] + block + data[cd_offset:eocd + 16]
                + struct.pack("<I", cd_offset + len(block)) + data[eocd + 20:])
    if after_signing is not None:
        data = after_signing(data)  # type: ignore[operator]
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
    return "sha256:" + hashlib.sha256(data).hexdigest()


# Known-answer vectors made once with OpenSSL-backed code over MESSAGE: the public keys
# (SubjectPublicKeyInfo) and signatures only; no private key is kept.
KAT_MESSAGE = b"veritra apk signature known answer"
KAT_KEYS = {
    "rsa": (
        "30820122300d06092a864886f70d01010105000382010f003082010a0282010100b91b7e13c0be38d96b50bcfb1009d4"
        "e393e44b3375c3650d43e8bdfda6a33884cde8c8042f94fe7f01ee35003812aa1121c28af0166be49cc689b954607988"
        "bbd54df293e74bdb3216aa8eda5065536b63b59cf403c336637edb8b6ad070ff638a94b2426272fd5f768e1fc227f9d4"
        "6befb566c640a95ba17f203bb708f40fb4f327da83c9b12e35d0bd9df10abda023d88185fcf6a0534e388670c74f4832"
        "c006237b37cef6ebf39af77e1a21209deef0c36a2e69acb163e0cdd3837e33831bc4e91fd4b1f83e78aa191a2b445cfd"
        "d5880d87cb91f050695cc0e05b7a058f4af5518ae0e4a27f9d774dffd9fa05688a80b5ee3ae7183ce263df0b76adba36"
        "f50203010001"
    ),
    "p256": (
        "3059301306072a8648ce3d020106082a8648ce3d03010703420004380a9439073aa125ba1cf9f1cde5624cf8d7c3145b"
        "c9b4097764c61f73b182cadc2c8f1f5218aad865b39cc7d6ca2399350f2c9cf59aa978504dcdb8ab35fb06"
    ),
    "p384": (
        "3076301006072a8648ce3d020106052b81040022036200043de733302020ebc7d0e78e02858ebef8f6c9915593bdd4ef"
        "d4629a9afcda67690e8a7bde7f357049a254e9a6c5b05656583b40487cd28b2a57291e546ba0a75451af51397d8d297b"
        "5d6338726ab80127ce0bb8d313a2bc056a7c24b5e5c3c1a3"
    ),
}
KAT_SIGNATURES = [
    (0x0103, "rsa", (
        "223dccb7551da6d31fe8cfa4450008f878a9da4155752dfc08d63040b5540d92dc09a837440a43ab42a98d2103196b86"
        "169764dab13a59c03f092c9091dee8ba11b14da0d55c95f436345ac1df560c632bd21b3488154fe1a68a6564861d88d2"
        "1c70a35966c010f77af6897f92baf07f269a17feb44eb1ae3049ab8d2cff34379c191153eb95d3926100a2cec5c27551"
        "1b1bf540bd01869354d13bacf8d3a84b2fc0b4bbff56a4ace4229cd4e82d7513c44f1f71e079fe05ab9dab3c317fc421"
        "f8cc1a62628247afb02cbfc3122c73ec7e8b608039819af3b22eeb714a389729da387a7b67ccc70b477617db2b9ceb11"
        "035d9ef4617fd75b9f8ac0c286700943"
    )),
    (0x0101, "rsa", (
        "6c74ba3dce4a57b46be6d25ff5fcd2e886f40001c5ff9be998e2fe8f279111f1d2eb9b92b0b05e1164adf4b7082c9a29"
        "03da27b6c327542df5a93f85602d1da9a17f313298fa379a8972d40ea85173ba05488dc482a597486487356bf21d37d5"
        "8fd3696bd2617eb0182d67cd980d756e9782e74ed633ad69b023743159de855532b2ebdab36d0540a0fb4c3ec4dc2534"
        "a0ed0daa9d7473830f9f2a182ae924890a6b963c01f71423aa24224f96952f352e05404a90234e6016c3c48f51737212"
        "996793230fb01e7b3f7232030f07af5aa83835c428cc20f55ed266be1346a1beebe7c82c1e766d04563630df87003d16"
        "b740bce8f420fa4deb3d0f07deb90eb0"
    )),
    (0x0201, "p256", (
        "304502205e062396b2adb9e4b7b265e5b6c298754af453c1e4c45f5b2414ed7eb493b3f6022100a0b3a9fffc192c572a"
        "89ed19405471d290e82579358574f9c762ba44168b32be"
    )),
    (0x0201, "p384", (
        "306502310091ee64a7a83208b9ab4a305686805ddd8ebf91f504e7cd65aab3b5b0ea4b5493a484aed6184ba87819ea27"
        "7192660df1023047d58c2fb5e46e4997356a0d6927e26d67166dc354cc67f7d1f53af3220aca6c649d96e23ea019b342"
        "4917cad3bcdbc2"
    )),
    (0x0104, "rsa", (
        "88968b2855a8822ba03467eca760d01d775118e9f153c669cb672390a73d6af4e6b4cb4092d4595b1068cea08f2c072b"
        "f1e99fe7e6cb9e78b7e6fab78fb1581091e64820aca4910db3f5bc8344e7775721d22a747c23e75826d64ee5e31b2e80"
        "f02ee5eff5f482e5fa54ca0547de02b99f2715405d5002a0023dbe889a32089d2f1690af3cb00494ad5612c442385d29"
        "09595adc33b4bd842529fafc9a4dedb9e1efc0231383cd2e12c10f086ff5f3a605007903c20e732b84a0a89c1152e0c8"
        "8ace04930a7103cc9d35e27729be2a180f30b236f0896875515df016d1ac260062bf1d2cf7993bb0e3f772df4cdf8143"
        "11fcfd786aaf0b372dcc2f37533d6ee2"
    )),
    (0x0102, "rsa", (
        "22dfd3ed362b0ed47e06f01b20ac3c1604de5cc14de8f5a5ca89dd7ff2fdadc16d2a675e8040f00894959e803e522e0f"
        "b76cefa5e690db9fe4f2edf7ef813f74b65824f2a31b747d2633999b3af141922af1d9e58286a9e04c9ea7d6182c071f"
        "5918e2a2bc9df858ea949b4454721c95f31d01673e326580463f86e086bfe641fd986d644bb4e60437f3669fb9a88ed3"
        "86b50a6daedd560009dcac38451d51aa900aa3664c3f138c0df3864f9841574efa27d80e83a61bb12ab62465e5068b5e"
        "8a8108d6e114b92b5f2a4cd6a7ab6ff69635dea0078ea8a4f575ceab5f61bd963b4eafabc80e732a8d3b9c29078d74a4"
        "a8297bda785a347b85ce9afbf0b635db"
    )),
    (0x0202, "p256", (
        "30450221009120ed92f641841a3d74262d5e7397ccb895f30de5687c10723ea54d1986927e0220335c62d8536110052b"
        "26f680a413eebf3b59e54d93b2c29ea2f2787e23ac31a5"
    )),
    (0x0202, "p384", (
        "3065023100c3f3aff01ceff591df00fce95be685d632ec5c07ee90d8e8f8032f68ed1708bc200167d7becdd2f375cdf9"
        "73b1b4549e023045e78953c85efc398b1217008abdf4b56723aeb086ad8919d92438ab31a3b77ad6507ee0d399ea1b7b"
        "540cb4cb1a810c"
    )),
]


def signature_vector_cases() -> None:
    """The checker's RSA and ECDSA verifiers against vectors made elsewhere (TASK-130)."""
    for algorithm, key, signature in KAT_SIGNATURES:
        spki, sig = bytes.fromhex("".join(KAT_KEYS[key])), bytes.fromhex("".join(signature))
        name = f"0x{algorithm:04x} {key}"
        assert checker.apk_signature_verifies(algorithm, spki, KAT_MESSAGE, sig), f"{name} vector does not verify"
        assert not checker.apk_signature_verifies(algorithm, spki, KAT_MESSAGE + b"!", sig), f"{name}: other message verifies"
        for position in (0, len(sig) // 2, len(sig) - 1):
            broken = sig[:position] + bytes([sig[position] ^ 0x01]) + sig[position + 1:]
            assert not checker.apk_signature_verifies(algorithm, spki, KAT_MESSAGE, broken), f"{name}: a broken signature verifies"
        assert not checker.apk_signature_verifies(algorithm, spki, KAT_MESSAGE, sig + b"\0"), f"{name}: trailing byte verifies"
        if key.startswith("p"):
            # DER integers are signed and minimally encoded. Removing a
            # required sign byte preserves the unsigned magnitude but makes
            # the signature invalid; adding padding must not verify either.
            (sequence,) = checker.der_items(sig)
            parts = checker.der_items(sig, sequence[1], sequence[2])
            integers = [sig[part[1] : part[2]] for part in parts]
            for index, integer in enumerate(integers):
                malformed = [b"", b"\0" + integer]
                if integer[0] == 0:
                    malformed.append(integer[1:])
                for replacement in malformed:
                    values = integers.copy()
                    values[index] = replacement
                    broken = der(0x30, b"".join(der(0x02, value) for value in values))
                    assert not checker.apk_signature_verifies(algorithm, spki, KAT_MESSAGE, broken), f"{name}: invalid DER integer {index} verifies"
            # Non-minimal DER length encodings preserve every signed value.
            body = sig[sequence[1] : sequence[2]]
            malformed_lengths = [b"\x30\x81" + bytes([len(body)]) + body,
                                 b"\x30\x82\0" + bytes([len(body)]) + body]
            for index, integer in enumerate(integers):
                values = [der(0x02, value) for value in integers]
                values[index] = b"\x02\x81" + bytes([len(integer)]) + integer
                malformed_lengths.append(der(0x30, b"".join(values)))
            for broken in malformed_lengths:
                assert not checker.apk_signature_verifies(algorithm, spki, KAT_MESSAGE, broken), f"{name}: non-minimal DER length verifies"
    # A key of the wrong kind for the algorithm never verifies.
    rsa_spki, ec_spki = bytes.fromhex("".join(KAT_KEYS["rsa"])), bytes.fromhex("".join(KAT_KEYS["p256"]))
    rsa_vector = next(bytes.fromhex("".join(sig)) for alg, key, sig in KAT_SIGNATURES if alg == 0x0103)
    ec_vector = next(bytes.fromhex("".join(sig)) for alg, key, sig in KAT_SIGNATURES if alg == 0x0201 and key == "p256")
    assert not checker.apk_signature_verifies(0x0201, rsa_spki, KAT_MESSAGE, ec_vector)
    assert not checker.apk_signature_verifies(0x0103, ec_spki, KAT_MESSAGE, rsa_vector)
    # The certificate's public key info is found in a hand-built certificate.
    assert checker.certificate_public_key_info(RELEASE_CERT) == spki_rsa(*RSA_KEYS["release"][:2])


def comment_smuggled_apk(path: Path, trailing: bytes) -> str:
    """Review finding: a debuggable, debug-signed APK whose zip comment hides
    a second view (a clean manifest, a release signing block, a central
    directory and an end record) that a backwards end-record scan picks.

    With ``trailing`` bytes after the hidden end record, the comment is what
    gives it away; without, the outer end record is what remains.
    """
    build_apk(path, manifest=axml(debuggable=True), signers={APK_V2: [DEBUG_CERT]})
    data = path.read_bytes()
    eocd = len(data) - 22
    cd_size, cd_offset = struct.unpack_from("<II", data, eocd + 12)
    clean, name = axml(), b"AndroidManifest.xml"
    local = struct.pack("<IHHHHHIIIHH", 0x04034B50, 20, 0, 0, 0, 0, zlib.crc32(clean), len(clean), len(clean),
                        len(name), 0) + name + clean
    directory, position, count = bytearray(), cd_offset, 0
    while position < cd_offset + cd_size:
        name_size, extra_size, comment_size = struct.unpack_from("<HHH", data, position + 28)
        entry = bytearray(data[position:position + 46 + name_size + extra_size + comment_size])
        if data[position + 46:position + 46 + name_size] == name:
            struct.pack_into("<H", entry, 10, 0)  # stored
            struct.pack_into("<III", entry, 16, zlib.crc32(clean), len(clean), len(clean))
            struct.pack_into("<I", entry, 42, len(data))  # the comment starts at the old end of file
        directory += entry
        position += len(entry)
        count += 1
    block = apk_signing_block([(APK_V2, lp(lp(apk_signer(RELEASE_CERT, APK_V2))))])
    hidden_offset = len(data) + len(local) + len(block)
    hidden_end = struct.pack("<IHHHHIIH", 0x06054B50, 0, 0, count, count, len(directory), hidden_offset, 0)
    comment = local + block + bytes(directory) + hidden_end + trailing
    data = data[:eocd + 20] + struct.pack("<H", len(comment)) + comment
    path.write_bytes(data)
    return "sha256:" + hashlib.sha256(data).hexdigest()


def android_signed_record(file_name: str, digest: str, cert: bytes = RELEASE_CERT) -> dict[str, object]:
    return {
        "schema": "veritra-mobile-artifact/1",
        "platform": "android",
        "artifact_type": "signed-release",
        "commit": COMMIT,
        "file": file_name,
        "digest": digest,
        "build": {"sdk": "android", "configuration": "release", "entry_point": "lib/main.dart"},
        "signing": {
            "status": "signed",
            "identity": "release",
            "verifier": "apksigner",
            "verification": "pass",
            "certificate_sha256": fingerprint(cert),
        },
        "provenance": {
            "builder": "github-actions",
            "workflow": ".github/workflows/android-signed.yml",
            "job": "android-signed-release",
            "run_id": "457",
            "source_commit": COMMIT,
        },
    }


APPROVALS_POLICY = {
    "production_crypto": {
        "path": "release/approvals/{commit}/production-crypto.json",
        "status": "approved",
        "behavior_test": "pass",
        "not_author": True,
    },
    "independent_review": {
        "path": "release/approvals/{commit}/independent-review.json",
        "status": "approved",
        "not_author": True,
    },
}


# --- A real git repository: a base commit, the frozen candidate, then the
# approvals in a later commit, then unrelated later work on the branch.


def git(root: Path, *args: str) -> str:
    return subprocess.run(
        ["git", "-C", str(root), *args], check=True, capture_output=True, text=True, env=GIT_ENV
    ).stdout.strip()


def commit_on(root: Path, start: str, files: dict[str, bytes | None], message: str = "change") -> str:
    """Commit ``files`` (None deletes) on a detached HEAD at ``start``."""
    if start:
        git(root, "checkout", "-q", "--detach", start)
    for path, content in files.items():
        if content is None:
            git(root, "rm", "-q", path)
            continue
        target = root / path
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(content)
        git(root, "add", path)
    git(root, "commit", "-q", "-m", message)
    return git(root, "rev-parse", "HEAD")


def merge_on(root: Path, first: str, second: str) -> str:
    git(root, "checkout", "-q", "--detach", first)
    git(root, "merge", "-q", "--no-ff", "-m", "merge", second)
    return git(root, "rev-parse", "HEAD")


def approval_path(name: str, commit: str | None = None) -> str:
    return f"release/approvals/{commit or COMMIT}/{APPROVAL_FILES[name]}"


def approval_record(name: str, **changes: object) -> dict[str, object]:
    record: dict[str, object] = {
        "schema": "veritra-release-approval/1",
        "approval": name,
        "status": "approved",
        "reviewed_commit": COMMIT,
        "reviewed_tree": TREE,
        "reviewer": f"{name}-reviewer",
        "reviewer_is_author": False,
    }
    if name == "production_crypto":
        record["behavior_test"] = "pass"
    for key, value in changes.items():
        if value is REMOVE:
            record.pop(key, None)
        else:
            record[key] = value
    return record


REMOVE = object()


def approval_bytes(record: object) -> bytes:
    return (json.dumps(record, indent=2, sort_keys=True) + "\n").encode("utf-8")


def approval_files(**records: object) -> dict[str, bytes | None]:
    """Both approvals for the candidate; keyword arguments replace one."""
    files: dict[str, bytes | None] = {}
    for name in APPROVAL_FILES:
        value = records.get(name, approval_record(name))
        files[approval_path(name)] = value if isinstance(value, bytes) or value is None else approval_bytes(value)
    return files


def manifest_approvals(root: Path, approvals_commit: str) -> dict[str, object]:
    recorded: dict[str, object] = {"commit": approvals_commit}
    for name in APPROVAL_FILES:
        blob = subprocess.run(
            ["git", "-C", str(root), "cat-file", "blob", f"{approvals_commit}:{approval_path(name)}"],
            check=True,
            capture_output=True,
            env=GIT_ENV,
        ).stdout
        recorded[name] = {
            "path": approval_path(name),
            "digest": "sha256:" + hashlib.sha256(blob).hexdigest(),
            "record": json.loads(blob),
        }
    return recorded


FIXTURE_POLICY = {
    "schema_version": 3,
    "required_ci_jobs": list(JOBS),
    "mobile_artifacts": MOBILE_POLICY,
    "android": {"release_certificate_sha256": fingerprint(RELEASE_CERT)},
    "ios": {"team_id": TEAM_ID, "bundle_id": BUNDLE_ID},
    "approvals": APPROVALS_POLICY,
}


def policy_bytes(policy: object) -> bytes:
    return (json.dumps(policy, indent=2, sort_keys=True) + "\n").encode("utf-8")


def fixture() -> tuple[Path, dict[str, object]]:
    global COMMIT, TREE, APPROVALS_COMMIT
    temp = Path(tempfile.mkdtemp(prefix="veritra-release-evidence-"))
    git(temp, "init", "-q", "-b", "main")
    # The base commit has no crypto crate; the candidate adds it (CRYPTO_FILES).
    base = commit_on(temp, "", {"README": b"base\n"}, "base")
    # The policy and the toolchain version are part of the candidate commit:
    # the checker binds both, and the checkout, to it.
    COMMIT = commit_on(temp, base, {
        "src.txt": b"frozen candidate\n",
        ".go-version": b"1.25.12\n",
        "release/release-policy.json": policy_bytes(FIXTURE_POLICY),
        "Cargo.lock": CRYPTO_LOCK,
        **CRYPTO_FILES,
    }, "candidate")
    TREE = git(temp, "rev-parse", f"{COMMIT}^{{tree}}")
    approved = commit_on(temp, COMMIT, approval_files(), "approve the candidate")
    # Later, unrelated work on the protected branch does not disturb them.
    APPROVALS_COMMIT = commit_on(temp, approved, {"README": b"later work\n"}, "later work")
    git(temp, "checkout", "-q", "--detach", COMMIT)
    signed_digest = build_signed_ipa(temp / "dist" / SIGNED_IPA)
    manifest = {
        "schema_version": 3,
        "candidate_commit": COMMIT,
        "binary_commit": COMMIT,
        "ci_run_id": CI_RUN_ID,
        "ci_conclusion": "success",
        "ci_jobs": JOBS.copy(),
        "approvals": manifest_approvals(temp, APPROVALS_COMMIT),
        "container": {
            "image": "ghcr.io/example/veritra:v1",
            "digest": "sha256:" + "a" * 64,
            "commit": COMMIT,
            "toolchain": "1.25.12",
        },
        "mobile_artifacts": [
            signed_record(SIGNED_IPA, signed_digest),
            android_signed_record(SIGNED_APK, build_apk(temp / "dist" / SIGNED_APK)),
        ],
    }
    write_json(temp / "dist/release-evidence.json", manifest)
    return temp, manifest


POLICY_PATH = "release/release-policy.json"


@contextlib.contextmanager
def candidate_policy(root: Path, policy: object):
    """Run cases against a candidate whose committed policy is ``policy``.

    The checker binds the policy to the candidate commit, so a case that needs
    a different policy builds a new candidate commit that holds it (with its
    own approvals and a later commit), points COMMIT, TREE and
    APPROVALS_COMMIT at it, and restores them afterwards. It yields a function
    that rebinds a manifest built for the fixture candidate to the new one.
    """
    global COMMIT, TREE, APPROVALS_COMMIT
    old = (COMMIT, TREE, APPROVALS_COMMIT)
    try:
        new = commit_on(root, old[0], {POLICY_PATH: policy_bytes(policy)}, "candidate with a different policy")
        COMMIT, TREE = new, git(root, "rev-parse", f"{new}^{{tree}}")
        approved = commit_on(root, new, approval_files(), "approve the candidate with a different policy")
        APPROVALS_COMMIT = commit_on(root, approved, {"README": b"later work\n"}, "later work")
        git(root, "checkout", "-q", "--detach", new)

        def rebind(manifest: dict[str, object]) -> dict[str, object]:
            value = json.loads(json.dumps(manifest).replace(old[0], new))
            value["approvals"] = manifest_approvals(root, APPROVALS_COMMIT)
            return value

        yield rebind
    finally:
        COMMIT, TREE, APPROVALS_COMMIT = old
        git(root, "checkout", "-q", "--detach", COMMIT)


def run(
    root: Path, *extra: str, env: dict[str, str] | None = None, head: str | None = None
) -> subprocess.CompletedProcess[str]:
    # The checker needs the checkout at the candidate: approval cases move HEAD,
    # so each run starts from COMMIT unless ``head`` says otherwise.
    git(root, "checkout", "-q", "--detach", head or COMMIT)
    # A later --approvals-commit in ``extra`` overrides the default one.
    environment = {
        key: value for key, value in os.environ.items() if key != "MOBILE_ARTIFACTS_DIR" and not key.startswith("GIT_")
    }
    environment.update(env or {})
    return subprocess.run(
        [
            sys.executable,
            str(CHECKER),
            "--root",
            str(root),
            "--expected-commit",
            COMMIT,
            "--approvals-commit",
            APPROVALS_COMMIT,
            *extra,
        ],
        text=True,
        capture_output=True,
        check=False,
        env=environment,
    )


def expect_valid(root: Path, manifest: dict[str, object], *extra: str, env: dict[str, str] | None = None) -> None:
    write_json(root / "dist/release-evidence.json", manifest)
    result = run(root, *extra, env=env)
    if result.returncode != 0:
        raise AssertionError(f"expected valid evidence to pass: {result.stderr.strip()}")


def expect_blocked(
    root: Path,
    manifest: dict[str, object],
    *reasons: str,
    absent: tuple[str, ...] = (),
    extra: tuple[str, ...] = (),
    env: dict[str, str] | None = None,
    head: str | None = None,
) -> None:
    # Each negative case must fail for its own reason, not a leftover one.
    write_json(root / "dist/release-evidence.json", manifest)
    result = run(root, *extra, env=env, head=head)
    missing = [reason for reason in reasons if reason not in result.stderr]
    leaked = [text for text in absent if text in result.stderr]
    if result.returncode == 0 or missing or leaked:
        raise AssertionError(
            f"expected {missing or reasons!r} without {leaked!r}, got rc={result.returncode}: {result.stderr.strip()}"
        )


def crypto_binding_cases(root: Path) -> list[tuple[str, bytes, str]]:
    """(name, build record, expected refusal) for a record not tied to the release.

    The record must name a commit this repository has, whose crypto/rust tree
    is the release's, and the hash of the release's crypto/rust/Cargo.lock.
    Each reason is specific to its case (stderr holds every error).
    """
    other_source = commit_on(root, COMMIT, {"crypto/rust/src/lib.rs": b"// edited crate\n"}, "other crypto source")
    other_lock = commit_on(root, COMMIT, {"crypto/rust/Cargo.lock": CRYPTO_LOCK + b"# edited\n"}, "other lock")
    no_crypto = commit_on(root, COMMIT, {"crypto/rust/src/lib.rs": None, "crypto/rust/Cargo.lock": None}, "no crypto")
    differ = "was built from crypto/rust sources (commit {}) that differ from the release commit's"
    return [
        ("unknown-commit", build_info_bytes("1" * 40), f"was built at commit {'1' * 40}, which is not a commit in this repository"),
        ("other-source", build_info_bytes(other_source), differ.format(other_source)),
        ("other-lock-tree", build_info_bytes(other_lock), differ.format(other_lock)),
        ("no-crypto-tree", build_info_bytes(no_crypto), f"was built at commit {no_crypto}, which has no crypto/rust tree"),
        ("wrong-lock-hash", build_info_bytes(lock=b"another lock"), "Cargo.lock hash is not the release commit's crypto/rust/Cargo.lock"),
        ("short-revision", build_info_bytes("abc123"), "has no single, valid source_revision record"),
        ("no-revision", b"cargo_lock_sha256=" + hashlib.sha256(CRYPTO_LOCK).hexdigest().encode() + b"\nsource_tree_dirty=false\n",
         "has no single, valid source_revision record"),
        ("no-lock", b"source_revision=" + COMMIT.encode() + b"\nsource_tree_dirty=false\n", "has no single, valid cargo_lock_sha256 record"),
        ("twice", build_info_bytes() + b"source_revision=" + b"1" * 40 + b"\n", "has no single, valid source_revision record"),
    ]


def qa01_cases(root: Path, manifest: dict[str, object]) -> None:
    # A renamed/moved placeholder cannot satisfy positive approval evidence.
    approvals = manifest["approvals"]
    crypto = approvals.pop("production_crypto")
    expect_blocked(root, manifest, "has no production_crypto approval")
    approvals["production_crypto"] = crypto
    expect_valid(root, manifest)

    manifest["ci_jobs"]["mobile-ios"] = "skipped"
    expect_blocked(root, manifest, "required CI job 'mobile-ios' is missing or not successful")
    manifest["ci_jobs"]["mobile-ios"] = "success"

    # The manifest cannot say more than git holds at the approvals commit.
    review = approvals["independent_review"]["record"]
    review["status"] = "pending"
    expect_blocked(root, manifest, "independent_review approval does not match the approvals commit")
    review["status"] = "approved"

    review["reviewer_is_author"] = True
    expect_blocked(root, manifest, "independent_review approval does not match the approvals commit")
    review["reviewer_is_author"] = False

    manifest["binary_commit"] = OTHER_COMMIT
    expect_blocked(root, manifest, "packaged binary commit evidence does not match candidate")
    manifest["binary_commit"] = COMMIT

    manifest["container"]["digest"] = "sha256:" + "a" * 63
    expect_blocked(root, manifest, "container digest is not an immutable sha256 digest")
    manifest["container"]["digest"] = "sha256:" + "a" * 64

    manifest["container"]["commit"] = OTHER_COMMIT
    expect_blocked(root, manifest, "container commit label does not match candidate")
    manifest["container"]["commit"] = COMMIT

    expect_valid(root, manifest)


def approval_cases(root: Path, valid: dict[str, object]) -> None:
    """Approvals come from a later commit that descends from the candidate."""
    base = git(root, "rev-parse", f"{COMMIT}^")

    def check(approvals_commit: str, *reasons: str, preflight: bool = False) -> None:
        manifest = copy.deepcopy(valid)
        extra = ("--approvals-commit", approvals_commit) + (("--preflight",) if preflight else ())
        if reasons:
            expect_blocked(root, manifest, *reasons, extra=extra)
        else:
            manifest["approvals"] = manifest_approvals(root, approvals_commit)
            expect_valid(root, manifest, *extra)

    def approved(**records: object) -> str:
        return commit_on(root, COMMIT, approval_files(**records), "approve")

    # Accepted: the fixture's tip (approvals, then later work); the approval
    # commit itself; approvals merged as a pull request; each approval in
    # its own change; the preflight gate alone.
    check(APPROVALS_COMMIT)
    check(APPROVALS_COMMIT, preflight=True)
    check(approved())
    main_moved_on = commit_on(root, COMMIT, {"README": b"main moved on\n"})
    check(merge_on(root, main_moved_on, approved()))
    files = approval_files()
    first, second = list(files)
    one = commit_on(root, COMMIT, {first: files[first]})
    check(commit_on(root, commit_on(root, one, {"README": b"between\n"}), {second: files[second]}))

    # No approvals commit, or not a usable one.
    for bad in ("", "abc", APPROVALS_COMMIT.upper(), APPROVALS_COMMIT[:39]):
        check(bad, "approvals commit is not a full lowercase SHA-1")
        check(bad, "approvals commit is not a full lowercase SHA-1", preflight=True)
    check("f" * 40, "approvals commit is not in this repository")
    # A file cannot name the commit it is in, so the candidate itself never
    # holds its approvals.
    check(COMMIT, "approvals commit must be a later commit than the candidate")
    # Approvals on a line that never contained the candidate.
    sibling = commit_on(root, base, approval_files(), "approve from the side")
    check(sibling, "approvals commit does not descend from the candidate commit")

    # A pull request head may hold perfect approvals; the protected branch
    # tip without them still blocks, and the workflow never reads PR refs.
    pull_request_head = approved()
    protected_tip = commit_on(root, COMMIT, {"README": b"no approvals merged\n"})
    check(protected_tip, "production_crypto approval is missing", "independent_review approval is missing")
    check(merge_on(root, protected_tip, pull_request_head))
    # A replace ref cannot make the protected tip read as the approved head.
    git(root, "replace", protected_tip, pull_request_head)
    try:
        assert git(root, "cat-file", "-p", f"{protected_tip}:{approval_path('production_crypto')}")
        check(protected_tip, "production_crypto approval is missing")
    finally:
        git(root, "replace", "-d", protected_tip)
    # Nor can a graft (review finding: --no-replace-objects leaves grafts on).
    # An orphan commit holding the candidate's tree plus perfect approvals
    # passes every check once grafted onto the candidate.
    orphan = git(root, "commit-tree", git(root, "rev-parse", f"{approved()}^{{tree}}"), "-m", "orphan approvals")
    check(orphan, "approvals commit does not descend from the candidate commit")
    graft_line = f"{orphan} {COMMIT}\n"
    grafts = root / ".git/info/grafts"
    grafts.parent.mkdir(parents=True, exist_ok=True)
    try:
        grafts.write_text(graft_line, encoding="utf-8")
        assert git(root, "merge-base", "--is-ancestor", COMMIT, orphan) == ""  # the graft is live
        check(orphan, "approvals commit does not descend from the candidate commit")
    finally:
        grafts.unlink()
    caller_grafts = root / "caller-grafts"
    caller_grafts.write_text(graft_line, encoding="utf-8")
    expect_blocked(root, copy.deepcopy(valid), "approvals commit does not descend from the candidate commit",
                   extra=("--approvals-commit", orphan), env={"GIT_GRAFT_FILE": str(caller_grafts)})
    # git reads only the --root repository (review finding): the caller's
    # GIT_* variables cannot point it at other objects. Here the approvals
    # sit in a commit that only another copy of the repository holds, found
    # through an alternate object directory, or with GIT_DIR naming that copy.
    other = root.parent / (root.name + "-other")
    shutil.copytree(root, other, ignore=shutil.ignore_patterns("dist", "*-artifacts"))
    try:
        outside = commit_on(other, COMMIT, approval_files(), "approve outside the repository")
        try:
            git(root, "cat-file", "-e", f"{outside}^{{commit}}")
            raise AssertionError("the outside approvals commit is in the repository")
        except subprocess.CalledProcessError:
            pass
        manifest = copy.deepcopy(valid)
        manifest["approvals"] = manifest_approvals(other, outside)
        for redirect in ({"GIT_ALTERNATE_OBJECT_DIRECTORIES": str(other / ".git/objects")},
                         {"GIT_OBJECT_DIRECTORY": str(other / ".git/objects")},
                         {"GIT_DIR": str(other / ".git")}):
            expect_blocked(root, manifest, "approvals commit is not in this repository",
                           extra=("--approvals-commit", outside), env=redirect)
            expect_blocked(root, manifest, "approvals commit is not in this repository",
                           extra=("--approvals-commit", outside, "--preflight"), env=redirect)
    finally:
        _rmtree(other)

    # Approvals for another commit, or at another commit's path.
    check(approved(production_crypto=approval_record("production_crypto", reviewed_commit=OTHER_COMMIT)),
          f"production_crypto approval is not bound to candidate {COMMIT}")
    elsewhere = commit_on(root, COMMIT, {
        approval_path(name, OTHER_COMMIT): approval_bytes(approval_record(name)) for name in APPROVAL_FILES
    })
    check(elsewhere, "production_crypto approval is missing from the approvals commit")
    check(approved(independent_review=approval_record("independent_review", reviewed_tree="0" * 40)),
          "independent_review approval is not bound to the candidate source tree")
    check(approved(production_crypto=approval_record("production_crypto", reviewed_tree=REMOVE)),
          "production_crypto approval fields do not match the protected approval schema")

    # One approval cannot stand in for the other.
    swapped = approval_record("independent_review", behavior_test="pass")
    check(approved(production_crypto=swapped), "production_crypto approval names a different approval")

    # Content.
    check(approved(independent_review=approval_record("independent_review", status="pending")),
          "independent_review approval is not 'approved'")
    check(approved(production_crypto=approval_record("production_crypto", behavior_test="fail")),
          "production_crypto behavior evidence is not 'pass'")
    for author in (True, None, "false", 0):
        check(approved(independent_review=approval_record("independent_review", reviewer_is_author=author)),
              "independent_review reviewer is not independently identified")
    for reviewer in ("", "   ", None, 7):
        check(approved(independent_review=approval_record("independent_review", reviewer=reviewer)),
              "missing independent_review reviewer")
    # The reviewer cannot be the candidate's git author (fixture <fixture@example.invalid>),
    # by name or email; a self-declared check, so only these exact identities.
    for reviewer in ("fixture", " FIXTURE ", "Fixture@Example.Invalid", "Someone <fixture@example.invalid>",
                     "fixture (mailto:fixture@example.invalid)"):
        check(approved(independent_review=approval_record("independent_review", reviewer=reviewer)),
              "independent_review reviewer is the candidate commit's git author")
    check(approved(production_crypto=approval_record("production_crypto", reviewer="fixture")),
          "production_crypto reviewer is the candidate commit's git author")
    for reviewer in ("fixture reviewer", "Other <other.fixture@example.invalid>"):
        check(approved(independent_review=approval_record("independent_review", reviewer=reviewer)))
    check(approved(independent_review=approval_record("independent_review", schema="veritra-release-approval/0")),
          "independent_review approval schema is not veritra-release-approval/1")
    check(approved(independent_review=approval_record("independent_review", notes="extra")),
          "independent_review approval fields do not match the protected approval schema")
    check(approved(independent_review=approval_record("independent_review", behavior_test="pass")),
          "independent_review approval fields do not match the protected approval schema")
    check(approved(production_crypto=approval_record("production_crypto", behavior_test=REMOVE)),
          "production_crypto approval fields do not match the protected approval schema")
    check(approved(independent_review=approval_bytes([approval_record("independent_review")])),
          "independent_review approval fields do not match the protected approval schema")
    check(approved(independent_review=b"{not json"), "independent_review approval is not valid JSON")
    check(approved(independent_review=b"\xff\xfe"), "independent_review approval is not valid JSON")
    check(approved(independent_review=b" " * (64 * 1024 + 1)), "independent_review approval is too large")

    # An approval must land in its own change, after the candidate.
    smuggled = commit_on(root, COMMIT, {**approval_files(), "src.txt": b"changed with the approval\n"})
    check(smuggled, "production_crypto approval did not land in its own change touching only release/approvals/")
    branch = commit_on(root, approved(), {"src.txt": b"code in the same pull request\n"})
    check(merge_on(root, main_moved_on, branch), "did not land in its own change")
    with_other_candidate = commit_on(root, COMMIT, {
        **approval_files(), approval_path("production_crypto", OTHER_COMMIT): b"{}\n"
    })
    check(with_other_candidate, "did not land in its own change")
    touched_later = commit_on(root, APPROVALS_COMMIT, {
        approval_path("independent_review"): approval_bytes(approval_record("independent_review", reviewer="renamed")),
        "README": b"and something else\n",
    })
    check(touched_later, "independent_review approval did not land in its own change")
    # The candidate sat on a side branch while the approval landed on main;
    # the approval change came before the candidate reached the branch.
    side = commit_on(root, base, {"README": b"main before the candidate\n"})
    early = commit_on(root, side, approval_files())
    check(merge_on(root, early, COMMIT), "production_crypto approval landed before the candidate commit")

    # The manifest must hold exactly what git holds at the approvals commit.
    def tampered(mutate) -> dict[str, object]:
        manifest = copy.deepcopy(valid)
        mutate(manifest["approvals"])
        return manifest

    expect_blocked(root, tampered(lambda a: a.__setitem__("commit", COMMIT)),
                   "release evidence approvals are not from the verified approvals commit")
    expect_blocked(root, tampered(lambda a: a["production_crypto"].__setitem__("digest", "sha256:" + "0" * 64)),
                   "release evidence production_crypto approval does not match the approvals commit")
    expect_blocked(root, tampered(lambda a: a["production_crypto"].__setitem__("path", "release/production-crypto-approval.json")),
                   "release evidence production_crypto approval does not match the approvals commit")
    expect_blocked(root, tampered(lambda a: a["production_crypto"]["record"].__setitem__("reviewer", "someone else")),
                   "release evidence production_crypto approval does not match the approvals commit")
    expect_blocked(root, tampered(lambda a: a.__setitem__("extra", {})),
                   "release evidence approvals do not match the protected set")
    expect_blocked(root, tampered(lambda a: a.pop("independent_review")), "release evidence has no independent_review approval")
    manifest = copy.deepcopy(valid)
    manifest.pop("approvals")
    expect_blocked(root, manifest, "release evidence has no approvals record")
    # The schema 2 shape, with approvals inlined at the top level, is stale.
    legacy = copy.deepcopy(valid)
    legacy.pop("approvals")
    legacy["schema_version"] = 2
    legacy["production_crypto"] = valid["approvals"]["production_crypto"]["record"]
    expect_blocked(root, legacy, "release evidence schema version is not current", "release evidence has no approvals record")

    # The approval rules cannot be moved back into the candidate tree.
    original_policy = (root / POLICY_PATH).read_text(encoding="utf-8")
    for tampered_approvals in (
        dict(APPROVALS_POLICY, production_crypto=dict(APPROVALS_POLICY["production_crypto"], path="release/production-crypto-approval.json")),
        {"independent_review": APPROVALS_POLICY["independent_review"]},
        dict(APPROVALS_POLICY, independent_review=dict(APPROVALS_POLICY["independent_review"], not_author=False)),
    ):
        policy = json.loads(original_policy)
        policy["approvals"] = tampered_approvals
        with candidate_policy(root, policy) as rebind:
            expect_blocked(root, rebind(valid), "release policy approvals do not match the protected set")
    expect_valid(root, valid)


def qa02_cases(root: Path, valid: dict[str, object]) -> None:
    dist = root / "dist"
    signed = valid["mobile_artifacts"][0]
    no_signed = "release evidence has no valid ios signed-release artifact"
    label = "ios signed-release artifact"

    def variant(mutate) -> dict[str, object]:
        manifest = copy.deepcopy(valid)
        mutate(manifest)
        return manifest

    android = valid["mobile_artifacts"][1]

    def with_record(record: dict[str, object]) -> dict[str, object]:
        # The iOS record under test, next to the valid Android one.
        return variant(lambda m: m.__setitem__("mobile_artifacts", [record, android]))

    def record(**changes: object) -> dict[str, object]:
        value = copy.deepcopy(signed)
        for key, change in changes.items():
            if isinstance(change, dict) and isinstance(value.get(key), dict):
                value[key].update(change)
            else:
                value[key] = change
        return value

    def signed_bytes(name: str, **options: object) -> dict[str, object]:
        digest = build_signed_ipa(dist / name, **options)
        return record(file=name, digest=digest)

    # Missing evidence.
    expect_blocked(root, variant(lambda m: m.pop("mobile_artifacts")), "has no mobile artifact records", no_signed)
    expect_blocked(root, with_record_list([], valid), no_signed)
    expect_blocked(root, variant(lambda m: m.__setitem__("mobile_artifacts", {"ios": signed})), "has no mobile artifact records")

    # Simulator-only: exactly what the mobile-ios CI job publishes. The record
    # itself is valid simulator-debug evidence, and it still cannot release.
    build_simulator_app(dist / SIMULATOR_ZIP, "Runner.app/")  # ditto --keepParent layout
    simulator = writer.simulator_record(COMMIT, "789", dist / SIMULATOR_ZIP)
    expect_blocked(root, with_record_list([simulator], valid), no_signed, absent=("simulator-debug artifact",))
    # Simulator record next to a valid signed one is fine (informational only).
    expect_valid(root, with_record_list([simulator, signed, android], valid))

    # Simulator evidence relabelled as signed-release.
    relabelled = copy.deepcopy(simulator)
    relabelled["artifact_type"] = "signed-release"
    expect_blocked(
        root,
        with_record_list([relabelled], valid),
        f"{label} file name is not a plain .ipa name",
        f"{label} build is not iphoneos/release",
        f"{label} signing status is not 'signed'",
        f"{label} signature was not verified as a distribution signature",
        f"{label} provenance is the debug simulator CI build",
        no_signed,
    )
    # Simulator bytes wrapped as an .ipa behind an otherwise perfect record.
    wrapped = record(file="wrapped-simulator.ipa", digest=build_simulator_app(dist / "wrapped-simulator.ipa", "Payload/Runner.app/"))
    expect_blocked(
        root,
        with_record(wrapped),
        "signed ios artifact is not built for iphoneos devices",
        "signed ios app bundle has no embedded provisioning profile",
        "signed ios executable is not built for iOS devices",
        no_signed,
    )
    # Forged device Info.plist and profile over a simulator executable.
    expect_blocked(root, with_record(signed_bytes("forged-plist.ipa", executable=macho(platform=7))), "signed ios executable is not built for iOS devices", no_signed)
    expect_blocked(root, with_record(signed_bytes("x86.ipa", executable=macho(cputype=X86_64))), "signed ios executable is not an arm64 device Mach-O")
    expect_blocked(root, with_record(signed_bytes("fat-mixed.ipa", executable=fat(macho(), macho(cputype=X86_64)))), "not an arm64 device Mach-O")
    expect_blocked(root, with_record(signed_bytes("fat-sim.ipa", executable=fat(macho(), macho(platform=7)))), "not built for iOS devices")
    expect_blocked(root, with_record(signed_bytes("garbage-macho.ipa", executable=struct.pack("<IiiIIIII", 0xFEEDFACF, ARM64, 0, 2, 3, 0xFFFF, 0, 0))), "is not a readable Mach-O")
    expect_blocked(root, with_record(signed_bytes("short-macho.ipa", executable=b"\xcf\xfa")), "is not a readable Mach-O")
    short_build = struct.pack("<IIII", 0x32, 16, 2, 0) + struct.pack("<IIII", 0x1D, 16, 4096, 16)
    short_header = struct.pack("<IiiIIIII", 0xFEEDFACF, ARM64, 0, 2, 2, len(short_build), 0, 0)
    expect_blocked(root, with_record(signed_bytes("short-build.ipa", executable=short_header + short_build)), "is not a readable Mach-O")
    expect_valid(root, with_record(signed_bytes("fat-device.ipa", executable=fat(macho()))))
    # Same digest as a simulator build cannot be both.
    twin = copy.deepcopy(simulator)
    twin["digest"] = signed["digest"]
    expect_blocked(root, with_record_list([twin, signed], valid), "ios signed-release artifact has the same digest as a debug build")

    # Skipped or missing simulator CI: a signed artifact never replaces it.
    expect_blocked(root, variant(lambda m: m["ci_jobs"].__setitem__("mobile-ios", "skipped")), "required CI job 'mobile-ios' is missing or not successful")
    expect_blocked(root, variant(lambda m: m["ci_jobs"].pop("mobile-ios")), "required CI job 'mobile-ios' is missing or not successful")

    # Unsigned: honest record, and a record that claims a signature the bytes lack.
    expect_blocked(root, with_record(record(signing={"status": "unsigned"})), f"{label} signing status is not 'signed'", no_signed)
    unsigned_bytes = signed_bytes("unsigned.ipa", executable=macho(code_signature=False), code_resources=False, provisioning=None)
    expect_blocked(
        root,
        with_record(unsigned_bytes),
        "signed ios app bundle has no code signature resources",
        "signed ios app bundle has no embedded provisioning profile",
        "signed ios executable has no code signature",
        no_signed,
    )
    expect_blocked(root, with_record(signed_bytes("no-lc-sig.ipa", executable=macho(code_signature=False))), "signed ios executable has no code signature")
    # D134: a crypto library built from uncommitted sources never ships.
    dirty = b"source_revision=" + b"0" * 40 + b"\nsource_tree_dirty=true\n"
    expect_blocked(root, with_record(signed_bytes("dirty-crypto.ipa", build_info=dirty)),
                   "signed ios artifact crypto library was built from uncommitted crypto sources", no_signed)
    expect_blocked(root, with_record(signed_bytes("no-build-info.ipa", build_info=None)), "signed ios artifact has no crypto build record", no_signed)
    for name, text in (("empty", b""), ("odd", b"source_tree_dirty=maybe\n"), ("twice", b"source_tree_dirty=false\nsource_tree_dirty=true\n")):
        expect_blocked(root, with_record(signed_bytes(f"bad-info-{name}.ipa", build_info=text)),
                       "signed ios artifact crypto library has no single, valid source_tree_dirty record", no_signed)
    # The record is tied to the release (not only "clean"): its commit must
    # hold the release's crypto tree and its lock hash must be the release's.
    for name, text, reason in crypto_binding_cases(root):
        expect_blocked(root, with_record(signed_bytes(f"binding-{name}.ipa", build_info=text)),
                       reason, no_signed)
    # The release commit itself names the same crypto tree: that record is fine.
    expect_valid(root, with_record(signed_bytes("binding-candidate.ipa", build_info=build_info_bytes(COMMIT))))
    # Only the app's own record counts, not one elsewhere in the archive.
    expect_blocked(root, with_record(signed_bytes("misplaced-info.ipa", build_info=None, before=(("Frameworks/veritra-crypto/build-info.txt", build_info_bytes()),))),
                   "signed ios artifact has no crypto build record", no_signed)
    # A bad record is reported even when the bundle is missing its executable.
    build_signed_ipa(dist / "no-exe.ipa", build_info=dirty)
    with zipfile.ZipFile(dist / "no-exe.ipa") as archive:
        members = [(i.filename, archive.read(i)) for i in archive.infolist() if not i.filename.endswith("/Runner")]
    with zipfile.ZipFile(dist / "no-exe.ipa", "w", zipfile.ZIP_DEFLATED) as archive:
        for name, content in members:
            archive.writestr(name, content)
    no_exe = "sha256:" + hashlib.sha256((dist / "no-exe.ipa").read_bytes()).hexdigest()
    expect_blocked(root, with_record(record(file="no-exe.ipa", digest=no_exe)),
                   "signed ios app bundle is missing its executable", "signed ios artifact crypto library was built from uncommitted crypto sources")
    # Development-signed or unverified signatures are not release evidence.
    expect_blocked(root, with_record(signed_bytes("development.ipa", provisioning=profile(True))), "signed ios provisioning profile is not a distribution profile")
    expect_blocked(root, with_record(signed_bytes("bad-profile.ipa", provisioning=b"not a profile")), "provisioning profile has no readable property list")
    for signing in ({"identity": "development"}, {"verification": "fail"}, {"verifier": ""}):
        expect_blocked(root, with_record(record(signing=signing)), f"{label} signature was not verified as a distribution signature")

    # Wrong commit (stale evidence).
    expect_blocked(root, with_record(record(commit=OTHER_COMMIT)), f"{label} is not bound to the candidate commit", no_signed)
    expect_blocked(root, with_record(record(provenance={"source_commit": OTHER_COMMIT})), f"{label} provenance is not bound to the candidate commit", no_signed)

    # Wrong platform.
    for platform in ("iOS", "Android", "macos", None):
        expect_blocked(root, with_record(record(platform=platform)), "mobile artifact 0 has an unsupported platform or artifact type", no_signed)
    # An iOS record relabelled as Android is checked as Android, and fails.
    expect_blocked(
        root,
        with_record_list([record(platform="android")], valid),
        "android signed-release artifact file name is not a plain .apk name",
        "android signed-release artifact build is not android/release",
        "android signed-release artifact has no valid signing certificate SHA-256 fingerprint",
        no_signed,
    )

    # Wrong type.
    expect_blocked(root, with_record(record(artifact_type="simulator-debug")), "ios simulator-debug artifact", no_signed)
    for kind in ("signed", "release", "signed-debug", None):
        expect_blocked(root, with_record(record(artifact_type=kind)), "unsupported platform or artifact type", no_signed)
    expect_blocked(root, with_record(record(build={"entry_point": "lib/main_demo.dart"})), f"{label} build is not iphoneos/release")
    expect_blocked(root, with_record(record(build={"configuration": "debug"})), f"{label} build is not iphoneos/release")
    expect_blocked(root, with_record(record(build={"sdk": "iphonesimulator"})), f"{label} build is not iphoneos/release")

    # Malformed digest, and well-formed digests that do not match the bytes.
    for digest in ("sha256:" + "b" * 63, "sha256:" + "B" * 64, "sha1:" + "b" * 40, "b" * 64, "", None, 7):
        expect_blocked(root, with_record(record(digest=digest)), f"{label} digest is not an immutable sha256 digest", no_signed)
    expect_blocked(root, with_record(record(digest="sha256:" + "b" * 64)), f"{label} file does not match its recorded digest", no_signed)

    # Missing or unsafe artifact files.
    expect_blocked(root, with_record(record(file="absent.ipa")), f"{label} file is missing from the artifact directory")
    for name in ("../Veritra-ios.ipa", "sub/Veritra-ios.ipa", ".hidden.ipa", "Veritra-ios.zip", ""):
        expect_blocked(root, with_record(record(file=name)), f"{label} file name is not a plain .ipa name")
    empty = root / "empty-artifacts"
    empty.mkdir()
    expect_blocked(root, valid, f"{label} file is missing", extra=("--artifacts-dir", str(empty)))
    expect_blocked(root, valid, f"{label} file is missing", env={"MOBILE_ARTIFACTS_DIR": str(empty)})
    elsewhere = root / "staged-artifacts"
    elsewhere.mkdir()
    shutil.copy(dist / SIGNED_IPA, elsewhere / SIGNED_IPA)
    shutil.copy(dist / SIGNED_APK, elsewhere / SIGNED_APK)
    expect_valid(root, valid, env={"MOBILE_ARTIFACTS_DIR": str(elsewhere)})
    not_zip = dist / "not-a-zip.ipa"
    not_zip.write_bytes(b"synthetic, not an archive")
    expect_blocked(root, with_record(record(file=not_zip.name, digest="sha256:" + hashlib.sha256(not_zip.read_bytes()).hexdigest())),
                   "signed ios artifact has a zip comment or does not end with its end of central directory record")
    # A zip without the app's Info.plist is still unreadable.
    no_plist = dist / "no-plist.ipa"
    with zipfile.ZipFile(no_plist, "w") as archive:
        archive.writestr("Payload/Runner.app/Runner", macho())
    expect_blocked(root, with_record(record(file=no_plist.name, digest="sha256:" + hashlib.sha256(no_plist.read_bytes()).hexdigest())),
                   "signed ios artifact is not a readable iOS app archive")
    expect_blocked(root, with_record(signed_bytes("two-apps.ipa", extra_apps=("Other.app",))), "must hold exactly one Payload/*.app bundle")

    # The central directory must end exactly at the end record (review
    # finding). Otherwise zipfile silently shifts every offset by the
    # difference and reads the directory before the end record, while a
    # reader trusting the recorded offset, or walking local headers from
    # byte 0, sees another archive. Bytes before the first entry that no
    # directory entry names are refused too.
    good_ipa = (dist / SIGNED_IPA).read_bytes()
    ipa_end = len(good_ipa) - 22
    ipa_cd_offset = struct.unpack_from("<I", good_ipa, ipa_end + 16)[0]

    def ipa_raw(name: str, data: bytes) -> dict[str, object]:
        (dist / name).write_bytes(data)
        return record(file=name, digest="sha256:" + hashlib.sha256(data).hexdigest())

    def cd_offset(data: bytes, value: int) -> bytes:
        end = len(data) - 22
        return data[:end + 16] + struct.pack("<I", value) + data[end + 20:]

    misplaced = "signed ios artifact central directory is not where its end record says"
    for name, data in (
        ("prefixed.ipa", b"PREFIX" + good_ipa),
        ("directory-offset-low.ipa", cd_offset(good_ipa, ipa_cd_offset - 1)),
        ("directory-offset-high.ipa", cd_offset(good_ipa, ipa_cd_offset + 1)),
    ):
        expect_blocked(root, with_record(ipa_raw(name, data)), misplaced, no_signed)
    # Prepended bytes with every offset moved to match: a consistent zip,
    # but one whose first bytes no entry accounts for.
    stub = b"PREFIX"
    shifted_directory = bytearray(good_ipa[ipa_cd_offset:ipa_end])
    position = 0
    while position < len(shifted_directory):
        name_size, extra_size, comment_size = struct.unpack_from("<HHH", shifted_directory, position + 28)
        local = struct.unpack_from("<I", shifted_directory, position + 42)[0]
        struct.pack_into("<I", shifted_directory, position + 42, local + len(stub))
        position += 46 + name_size + extra_size + comment_size
    stubbed = cd_offset(stub + good_ipa[:ipa_cd_offset] + bytes(shifted_directory) + good_ipa[ipa_end:],
                        ipa_cd_offset + len(stub))
    expect_blocked(root, with_record(ipa_raw("stubbed.ipa", stubbed)),
                   "signed ios artifact has bytes before its first entry", no_signed, absent=(misplaced,))

    # Review finding: another app, a zip comment and two profiles (zipfile
    # reads the last, a distribution one; the first allows debugging) passed.
    reviewer_ipa = signed_bytes("reviewer.ipa", prefix="Payload/Other.app/", bundle_id="com.someone.else",
                                before=(("embedded.mobileprovision", profile(True)),), comment=b"anything")
    expect_blocked(root, with_record(reviewer_ipa),
                   "signed ios artifact has a zip comment or does not end with its end of central directory record", no_signed)
    expect_blocked(root, with_record(signed_bytes("comment.ipa", comment=b"anything")), "signed ios artifact has a zip comment")
    expect_blocked(root, with_record(signed_bytes("two-profiles.ipa", before=(("embedded.mobileprovision", profile(True)),))),
                   "signed ios artifact has duplicate or ambiguous entry names", no_signed)
    # The pinned team and bundle ID: Info.plist and the profile.
    for name, options, reason in (
        ("other-bundle.ipa", {"bundle_id": "com.someone.else"}, "signed ios artifact is not the pinned bundle ID"),
        ("no-bundle.ipa", {"bundle_id": None}, "signed ios artifact is not the pinned bundle ID"),
        ("other-team.ipa", {"provisioning": profile(False, teams=("ZZZZZ99999",))}, "not for the pinned team and bundle ID"),
        ("two-teams.ipa", {"provisioning": profile(False, teams=(TEAM_ID, "ZZZZZ99999"))}, "not for the pinned team and bundle ID"),
        ("other-app-id.ipa", {"provisioning": profile(False, app_id=f"{TEAM_ID}.com.someone.else")},
         "not for the pinned team and bundle ID"),
        ("wildcard-app-id.ipa", {"provisioning": profile(False, app_id=f"{TEAM_ID}.*")}, "not for the pinned team and bundle ID"),
        ("other-team-entitlement.ipa", {"provisioning": profile(False, team_entitlement="ZZZZZ99999")},
         "not for the pinned team and bundle ID"),
    ):
        expect_blocked(root, with_record(signed_bytes(name, **options)), reason, no_signed)
    expect_valid(root, with_record(signed_bytes("no-team-entitlement.ipa", provisioning=profile(False, team_entitlement=None))))

    # The pins live in the policy. Unpinned (null, the repository today): no
    # iOS signed-release record counts, while Android and the preflight are
    # unaffected. A malformed pin blocks both gates.
    original_policy = (root / POLICY_PATH).read_text(encoding="utf-8")
    try:
        for ios_pins in ({"team_id": None, "bundle_id": BUNDLE_ID}, {"team_id": TEAM_ID, "bundle_id": None},
                         {"team_id": None, "bundle_id": None}):
            with candidate_policy(root, dict(json.loads(original_policy), ios=ios_pins)) as rebind:
                expect_blocked(root, rebind(valid), f"{label} cannot count until the iOS team and bundle IDs are pinned (pin first",
                               "signed ios artifact is not the pinned bundle ID", no_signed,
                               absent=("android signed-release", "release policy ios"))
                expect_valid(root, rebind(valid), "--preflight")
        for ios_pins, bad in (
            ({"team_id": TEAM_ID.lower(), "bundle_id": BUNDLE_ID}, "team_id"),
            ({"team_id": TEAM_ID[:9], "bundle_id": BUNDLE_ID}, "team_id"),
            ({"team_id": 12345, "bundle_id": BUNDLE_ID}, "team_id"),
            ({"team_id": TEAM_ID, "bundle_id": "noDots"}, "bundle_id"),
            ({"team_id": TEAM_ID, "bundle_id": "org.veritra.private_messenger"}, "bundle_id"),
            ({"team_id": TEAM_ID, "bundle_id": "org..veritra"}, "bundle_id"),
            ({"team_id": TEAM_ID, "bundle_id": BUNDLE_ID, "profile": None}, "team_id"),
            ({"team_id": TEAM_ID}, "bundle_id"),
            (None, "team_id"),
            (REMOVE, "bundle_id"),
        ):
            policy = json.loads(original_policy)
            if ios_pins is REMOVE:
                policy.pop("ios")
            else:
                policy["ios"] = ios_pins
            malformed = f"release policy ios.{bad} is not null or"
            with candidate_policy(root, policy) as rebind:
                expect_blocked(root, rebind(valid), malformed, "pin first")
                expect_blocked(root, rebind(valid), malformed, extra=("--preflight",))
        # Pinned to another team: the fixture's IPA no longer counts.
        other_team = dict(json.loads(original_policy), ios={"team_id": "ZZZZZ99999", "bundle_id": BUNDLE_ID})
        with candidate_policy(root, other_team) as rebind:
            expect_blocked(root, rebind(valid), "signed ios provisioning profile is not for the pinned team and bundle ID", no_signed)
    finally:
        git(root, "checkout", "-q", "--detach", COMMIT)
    expect_valid(root, valid)

    # Provenance must be a separate GitHub Actions build, never the simulator CI.
    for provenance in (
        {"workflow": ".github/workflows/ci.yml"},
        {"job": "mobile-ios"},
        {"run_id": str(CI_RUN_ID)},
        {"run_id": "0" + str(CI_RUN_ID)},  # review finding: string compare missed this
    ):
        expect_blocked(root, with_record(record(provenance=provenance)), f"{label} provenance is the debug simulator CI build")
    for provenance in (
        {"builder": "local"},
        {"workflow": "ci.yml"},
        {"workflow": "../workflows/x.yml"},
        {"job": ""},
        {"run_id": 456},
        {"run_id": "abc"},
        {"run_id": "１２３"},  # full-width digits pass str.isdigit
        {"run_id": ""},
    ):
        expect_blocked(root, with_record(record(provenance=provenance)), f"{label} provenance does not name a GitHub Actions workflow, job and run")

    # Schema shape.
    expect_blocked(root, with_record(record(signed=True)), "mobile artifact 0 fields do not match the protected record schema")
    without_provenance = record()
    without_provenance.pop("provenance")
    expect_blocked(root, with_record(without_provenance), "fields do not match the protected record schema")
    expect_blocked(root, with_record(record(schema="veritra-mobile-artifact/0")), "record schema is not veritra-mobile-artifact/1")
    expect_blocked(root, with_record(record(signing="signed")), "build, signing and provenance must be objects")
    expect_blocked(root, with_record_list([signed, copy.deepcopy(signed)], valid), "more than one ios signed-release artifact")
    expect_blocked(root, with_record_list(["signed"], valid), "mobile artifact 0 fields do not match")

    # A stale (schema 1) manifest without mobile records is not current.
    expect_blocked(root, variant(lambda m: m.__setitem__("schema_version", 1)), "release evidence schema version is not current")

    # The requirement cannot be dropped from the policy.
    original_policy = (root / POLICY_PATH).read_text(encoding="utf-8")
    for tampered in (
        dict(MOBILE_POLICY, required=[]),
        dict(MOBILE_POLICY, required=[{"platform": "ios", "artifact_type": "simulator-debug"}]),
        dict(MOBILE_POLICY, debug_ci_jobs={}),
        dict(MOBILE_POLICY, debug_ci_jobs={"ios": "mobile-ios"}),
        dict(MOBILE_POLICY, required=MOBILE_POLICY["required"][:1]),
        dict(MOBILE_POLICY, required=[MOBILE_POLICY["required"][0], {"platform": "android", "artifact_type": "emulator-debug"}]),
    ):
        policy = json.loads(original_policy)
        policy["mobile_artifacts"] = tampered
        with candidate_policy(root, policy) as rebind:
            expect_blocked(root, rebind(valid), "release policy mobile artifact rules do not match the protected set")
    policy = json.loads(original_policy)
    policy.pop("mobile_artifacts")
    with candidate_policy(root, policy) as rebind:
        expect_blocked(root, rebind(valid), "release policy mobile artifact rules do not match the protected set")

    # The writer's manifest shape passes, with the simulator record alongside.
    written = writer.build_manifest(
        json.loads(original_policy),
        {"run_id": CI_RUN_ID, "conclusion": "success", "jobs": JOBS.copy()},
        COMMIT,
        valid["container"]["image"],
        valid["container"]["digest"],
        "1.25.12\n",
        writer.git_approval_loader(APPROVALS_COMMIT, root),
        [simulator, signed, android],
        APPROVALS_COMMIT,
    )
    expect_valid(root, written)

    # One valid synthetic signed artifact passes.
    expect_valid(root, valid)


def android_cases(root: Path, valid: dict[str, object]) -> None:
    dist = root / "dist"
    ios, signed = valid["mobile_artifacts"]
    no_signed = "release evidence has no valid android signed-release artifact"
    label = "android signed-release artifact"

    def with_android(*records: object) -> dict[str, object]:
        return with_record_list([ios, *records], valid)

    def record(**changes: object) -> dict[str, object]:
        value = copy.deepcopy(signed)
        for key, change in changes.items():
            if isinstance(change, dict) and isinstance(value.get(key), dict):
                value[key].update(change)
            else:
                value[key] = change
        return value

    def apk(name: str, cert: bytes = RELEASE_CERT, **options: object) -> dict[str, object]:
        value = android_signed_record(name, build_apk(dist / name, **options), cert)  # type: ignore[arg-type]
        return value

    # Valid: v2 + v3 (the fixture), v2 only, and the emulator-debug record the
    # mobile CI job writes, next to the signed one.
    expect_valid(root, with_android(signed))
    expect_valid(root, with_android(apk("v2.apk", signers={APK_V2: [RELEASE_CERT]})))
    expect_valid(root, with_android(apk("debuggable-false.apk", manifest=axml(debuggable=False))))
    # v3 alone is not enough (review finding): Android 7.0-8.1 never read v3
    # and, without v2, verify v1, here from another key.
    other_v1 = (("META-INF/MANIFEST.MF", b"Manifest-Version: 1.0\n"), ("META-INF/OTHER.SF", b"x"),
                ("META-INF/OTHER.RSA", OTHER_CERT))
    for name, options in (("v3.apk", {}), ("v3-other-v1.apk", {"before": other_v1})):
        expect_blocked(root, with_android(apk(name, signers={APK_V3: [RELEASE_CERT]}, **options)),
                       "signed android artifact has no APK Signature Scheme v2 signature", no_signed)
    # Releases older than 7.0 verify only v1, so minSdkVersion must be 24+.
    expect_valid(root, with_android(apk("min-sdk-28.apk", manifest=axml(min_sdk=28))))
    expect_valid(root, with_android(apk("min-sdk-hex.apk", manifest=axml(min_sdk=(0x11, 24)))))
    for name, min_sdk, shown in (("min-sdk-23.apk", 23, 23), ("no-uses-sdk.apk", None, 1),
                                 ("min-sdk-string.apk", (0x03, 0), 1), ("min-sdk-ref.apk", (0x01, 0x7F010000), 1)):
        expect_blocked(root, with_android(apk(name, manifest=axml(min_sdk=min_sdk))),
                       f"verify only v1 signatures (minSdkVersion {shown} < 24)", no_signed)
    # Android reads minSdkVersion as Android does (review finding): a signed
    # int, so 0xFFFFFFFF is -1, not 4294967295; only the framework attribute
    # (resource ID 0x0101020C), so a "minSdkVersion" in no or another
    # namespace neither sets nor overrides it; and only from a <uses-sdk>
    # directly under the root manifest.
    sdk_ns = "http://example.invalid/sdk"
    for name, manifest, shown in (
        ("min-sdk-minus-one.apk", axml(min_sdk=(0x10, 0xFFFFFFFF)), -1),
        ("min-sdk-sign-bit.apk", axml(min_sdk=(0x11, 0x80000000)), -(1 << 31)),
        ("min-sdk-other-ns.apk", axml(min_sdk=None, unmapped_min_sdk=((sdk_ns, 0x10, 24),)), 1),
        ("min-sdk-no-ns.apk", axml(min_sdk=None, unmapped_min_sdk=((None, 0x10, 24),)), 1),
        ("min-sdk-23-other-ns-24.apk", axml(min_sdk=23, unmapped_min_sdk=((sdk_ns, 0x10, 24),)), 23),
        ("min-sdk-23-no-ns-24.apk", axml(min_sdk=23, unmapped_min_sdk=((None, 0x10, 24),)), 23),
        ("min-sdk-in-application.apk", axml(uses_sdk_in_application=True), 1),
    ):
        expect_blocked(root, with_android(apk(name, manifest=manifest)),
                       f"verify only v1 signatures (minSdkVersion {shown} < 24)", no_signed)
    # An ID-less "minSdkVersion" next to the framework one changes nothing.
    expect_valid(root, with_android(apk("min-sdk-24-other-ns-1.apk",
                                        manifest=axml(min_sdk=24, unmapped_min_sdk=((sdk_ns, 0x10, 1),)))))
    emulator_digest = build_apk(dist / EMULATOR_APK, manifest=axml(debuggable=True), signers={APK_V2: [DEBUG_CERT]})
    emulator = writer.emulator_record(COMMIT, "790", dist / EMULATOR_APK)
    assert emulator["digest"] == emulator_digest
    expect_valid(root, with_android(emulator, signed))

    # Emulator-only: the CI demo APK alone never releases, and is itself valid.
    expect_blocked(root, with_android(emulator), no_signed, absent=("emulator-debug artifact",))
    expect_blocked(root, with_android(), no_signed)
    # The emulator record relabelled as signed-release.
    relabelled = copy.deepcopy(emulator)
    relabelled["artifact_type"] = "signed-release"
    expect_blocked(
        root,
        with_android(relabelled),
        f"{label} build is not android/release from an allowed entry point",
        f"{label} signing status is not 'signed'",
        f"{label} signature was not verified as a release signature",
        f"{label} has no valid signing certificate SHA-256 fingerprint",
        f"{label} provenance is the debug emulator CI build",
        no_signed,
    )
    # The demo APK's bytes behind an otherwise perfect signed record.
    expect_blocked(
        root,
        with_android(record(file=EMULATOR_APK, digest=emulator_digest, signing={"certificate_sha256": fingerprint(DEBUG_CERT)})),
        "signed android artifact is debuggable",
        "signed android artifact is signed with the Android debug certificate",
        no_signed,
    )
    expect_blocked(root, with_android(apk("debug-key.apk", DEBUG_CERT, signers={APK_V2: [DEBUG_CERT]})),
                   "signed with the Android debug certificate")
    expect_blocked(root, with_android(apk("debuggable.apk", manifest=axml(debuggable=True))), "signed android artifact is debuggable")
    # A debuggable value the checker cannot read as false fails closed.
    expect_blocked(root, with_android(apk("debuggable-ref.apk", manifest=axml(debuggable=(0x01, 0x7F010000)))), "is debuggable")
    expect_blocked(root, with_android(apk("debuggable-int.apk", manifest=axml(debuggable=(0x10, 0)))), "is debuggable")
    # Same digest as the emulator build.
    twin = copy.deepcopy(emulator)
    twin["digest"] = signed["digest"]
    expect_blocked(root, with_android(twin, signed), "android signed-release artifact has the same digest as a debug build")

    # Unsigned: the CI release APK has no signing block; v1-only is not enough.
    expect_blocked(root, with_android(apk("unsigned.apk", signers={})), "has no APK Signature Scheme v2 signature", no_signed)
    expect_blocked(root, with_android(apk("v1-only.apk", v1_only=True)), "has no APK Signature Scheme v2 signature")
    expect_blocked(root, with_android(apk("other-block.apk", block=apk_signing_block([(0x42726577, b"\0" * 8)]))),
                   "has no APK Signature Scheme v2 signature")
    expect_blocked(root, with_android(record(signing={"status": "unsigned"})), f"{label} signing status is not 'signed'", no_signed)
    for signing in ({"identity": "debug"}, {"identity": "distribution"}, {"verification": "fail"}, {"verifier": ""}):
        expect_blocked(root, with_android(record(signing=signing)), f"{label} signature was not verified as a release signature")

    # Signing certificate: the pinned release certificate, named by the record,
    # one signer only. Review finding: a record naming its own (non-debug)
    # key was accepted, since it was only compared with itself.
    own_key = {APK_V2: [OTHER_CERT], APK_V3: [OTHER_CERT]}
    expect_blocked(root, with_android(apk("own-key.apk", OTHER_CERT, signers=own_key)),
                   f"{label} signing certificate is not the pinned release certificate",
                   "signed android artifact signer certificate is not the pinned release certificate", no_signed)
    expect_blocked(root, with_android(apk("other-cert.apk", OTHER_CERT, signers={APK_V2: [RELEASE_CERT]})),
                   f"{label} signing certificate is not the pinned release certificate", no_signed,
                   absent=("signer certificate is not the pinned",))
    expect_blocked(root, with_android(apk("mixed.apk", signers={APK_V2: [RELEASE_CERT], APK_V3: [OTHER_CERT]})),
                   "signer certificate is not the pinned release certificate")
    expect_blocked(root, with_android(apk("v2-off-pin.apk", signers={APK_V2: [OTHER_CERT], APK_V3: [RELEASE_CERT]})),
                   "signer certificate is not the pinned release certificate")
    expect_blocked(root, with_android(apk("other-signer.apk", signers={APK_V2: [OTHER_CERT]})),
                   "signed android artifact signer certificate is not the pinned release certificate",
                   absent=(f"{label} signing certificate is not the pinned",))
    expect_blocked(root, with_android(apk("two-signers.apk", signers={APK_V2: [RELEASE_CERT, OTHER_CERT]})),
                   "signed android artifact must have exactly one signer")
    expect_blocked(root, with_android(apk("no-signer.apk", signers={APK_V2: []})), "must have exactly one signer")
    # The pinned certificate is public (it ships in every APK), so naming it
    # proves nothing: the signature and the content digests must verify too.
    # Each case carries RELEASE_CERT and is blocked for its own reason (TASK-130).
    unverified = "signed android artifact APK Signature Scheme v2 signature does not verify: "
    pinned_fixtures = (
        ("bad-signature.apk", {"tamper": "signature"}, "signature 0x0103 does not verify under the signer's public key"),
        ("wrong-digest.apk", {"tamper": "digest"}, "signed content digest 0x0103 does not cover this APK's contents"),
        ("signed-by-stranger.apk", {"tamper": "other-key"}, "signature 0x0103 does not verify under the signer's public key"),
        ("foreign-public-key.apk", {"public_key": STRANGER_SPKI}, "public key is not the certificate's"),
        ("unknown-algorithm.apk", {"tamper": "algorithm"}, "unsupported signature algorithm 0x0fff"),
    )
    for name, options, why in pinned_fixtures:
        expect_blocked(root, with_android(apk(name, signers={APK_V2: [RELEASE_CERT]}, signer_options=options)),
                       unverified + why, no_signed, absent=("signer certificate is not the pinned",))
    # A v3 block that does not verify blocks too, next to a good v2 one.
    mixed_path = dist / "good-v2-bad-v3.apk"
    build_apk(mixed_path, signers={APK_V2: [RELEASE_CERT], APK_V3: [RELEASE_CERT]}, signer_options={"tamper": "signature"},
              options_schemes=(APK_V3,))
    both = checker.apk_errors(mixed_path, fingerprint(RELEASE_CERT), lambda text: None)
    assert len(both) == 1 and "Scheme v3 signature does not verify: signature 0x0103" in both[0], both
    # Edited after signing: the digests no longer cover the file. Flip a byte
    # of an entry the checker never reads, so only the digest check can see it.
    def edit_after_signing(data: bytes) -> bytes:
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            info = archive.getinfo("resources.arsc")
        at = info.header_offset + 30 + len(info.filename) + len(info.extra)
        return data[:at] + bytes([data[at] ^ 0x01]) + data[at + 1:]
    expect_blocked(root, with_android(apk("edited-after-signing.apk", after_signing=edit_after_signing)),
                   "signed content digest 0x0103 does not cover this APK's contents", no_signed)
    # The old placeholder form (the certificate copied into an unsigned
    # block, with made-up digests and signature) is exactly what this stops.
    copied = apk_signing_block([(0x42726577, b"\0" * 8)] + [(scheme, lp(lp(
        lp(lp(lp(struct.pack("<I", 0x0103) + lp(b"\0" * 32))) + lp(lp(RELEASE_CERT)) + lp(b""))
        + lp(lp(struct.pack("<I", 0x0103) + lp(b"sig"))) + lp(b"public key")))) for scheme in (APK_V2,)])
    expect_blocked(root, with_android(apk("copied-certificate.apk", block=copied)),
                   unverified + "public key is not the certificate's", no_signed)
    # A signature over another APK's digests does not carry over to this one.
    other_digests = apk_digests(b"PK\x05\x06" + b"\0" * 18)
    expect_blocked(root, with_android(apk("replayed.apk", block=apk_signing_block([(APK_V2, lp(lp(apk_signer(RELEASE_CERT, APK_V2, other_digests))))]))),
                   "does not cover this APK's contents", no_signed)
    # Sections over 2 MiB are chunked: the digests of a large APK verify too.
    big = dist / "big.apk"
    build_apk(big, before=(("assets/big.bin", random.Random(7).randbytes(2_600_000)),))
    assert checker.apk_errors(big, fingerprint(RELEASE_CERT), lambda text: None) == []
    # Valid fixtures: SHA-512 PKCS#1 signatures verify as well.
    expect_valid(root, with_android(apk("sha512.apk", signer_options={"algorithm": 0x0104})))
    for bad in (fingerprint(RELEASE_CERT).upper(), fingerprint(RELEASE_CERT)[:63], "sha256:" + fingerprint(RELEASE_CERT), "", None, 7):
        expect_blocked(root, with_android(record(signing={"certificate_sha256": bad})),
                       f"{label} has no valid signing certificate SHA-256 fingerprint", no_signed)
    without = record()
    without["signing"].pop("certificate_sha256")
    expect_blocked(root, with_android(without), f"{label} has no valid signing certificate SHA-256 fingerprint")

    # Malformed signing blocks fail closed.
    good_block = apk_signing_block([(APK_V2, lp(lp(apk_signer(RELEASE_CERT, APK_V2))))])
    for name, block in (
        ("size-mismatch.apk", struct.pack("<Q", 999) + good_block[8:]),
        ("short-pair.apk", apk_signing_block([(APK_V2, b"")])[:8] + struct.pack("<Q", 2) + apk_signing_block([(APK_V2, b"")])[16:]),
        ("dup-pair.apk", apk_signing_block([(APK_V2, lp(lp(apk_signer(RELEASE_CERT, APK_V2))))] * 2)),
        ("bad-signer.apk", apk_signing_block([(APK_V2, lp(lp(b"\xff\xff\xff\xff")))])),
        ("no-cert.apk", apk_signing_block([(APK_V2, lp(lp(lp(lp(b"") + lp(b"") + lp(b"")))))])),
        ("trailing.apk", apk_signing_block([(APK_V2, lp(lp(apk_signer(RELEASE_CERT, APK_V2))) + b"x")])),
    ):
        expect_blocked(root, with_android(apk(name, block=block)), "signed android artifact has a malformed APK signing block", no_signed)
    # An empty certificate, even when the record names its fingerprint.
    expect_blocked(root, with_android(apk("empty-cert.apk", b"", signers={APK_V2: [b""]})), "malformed APK signing block")
    # The signing block must sit right before the central directory the end
    # record names; bytes prepended to the archive (zip readers tolerate
    # them) break that.
    shifted = dist / "shifted-directory.apk"
    data = b"PREFIX" + (dist / SIGNED_APK).read_bytes()
    shifted.write_bytes(data)
    expect_blocked(root, with_android(record(file=shifted.name, digest="sha256:" + hashlib.sha256(data).hexdigest())),
                   "malformed APK signing block")

    # Wrong app, missing parts, not an APK.
    expect_blocked(root, with_android(apk("other-app.apk", manifest=axml(package="org.example.other"))),
                   "signed android artifact is not the org.veritra.private_messenger app")
    expect_blocked(root, with_android(apk("no-crypto.apk", crypto=False)), "does not ship the arm64-v8a crypto library")
    # D134: a crypto library built from uncommitted sources never ships.
    dirty = b"source_revision=" + b"0" * 40 + b"\nsource_tree_dirty=true\n"
    expect_blocked(root, with_android(apk("dirty-crypto.apk", build_info=dirty)),
                   "crypto library was built from uncommitted crypto sources", "has no valid android signed-release artifact")
    expect_blocked(root, with_android(apk("no-build-info.apk", build_info=None)), "has no crypto build record")
    for name, text in (("empty", b""), ("odd", b"source_tree_dirty=maybe\n"), ("twice", b"source_tree_dirty=false\nsource_tree_dirty=true\n")):
        expect_blocked(root, with_android(apk(f"bad-info-{name}.apk", build_info=text)), "has no single, valid source_tree_dirty record")
    for name, text, reason in crypto_binding_cases(root):
        expect_blocked(root, with_android(apk(f"binding-{name}.apk", build_info=text)), reason, "has no valid android signed-release artifact")
    expect_valid(root, with_android(apk("binding-candidate.apk", build_info=build_info_bytes(COMMIT))))
    expect_blocked(root, with_android(apk("no-dex.apk", dex=False)), "signed android artifact is not an Android app package")
    expect_blocked(root, with_android(apk("text-manifest.apk", manifest=b"<manifest package='org.veritra.private_messenger'/>")),
                   "signed android artifact is not a readable APK")
    expect_blocked(root, with_android(apk("cut-manifest.apk", manifest=axml()[:60])), "signed android artifact is not a readable APK")
    not_zip = dist / "not-a-zip.apk"
    not_zip.write_bytes(b"synthetic, not an archive")
    expect_blocked(root, with_android(record(file=not_zip.name, digest="sha256:" + hashlib.sha256(not_zip.read_bytes()).hexdigest())),
                   "signed android artifact has a zip comment or does not end with its end of central directory record")
    ipa_as_apk = dist / "ipa-as.apk"
    shutil.copy(dist / SIGNED_IPA, ipa_as_apk)
    expect_blocked(root, with_android(record(file=ipa_as_apk.name, digest="sha256:" + hashlib.sha256(ipa_as_apk.read_bytes()).hexdigest())),
                   "signed android artifact is not an Android app package")

    # Zip parsing tricks (review finding): each shows a lenient reader a
    # different archive than the one Android reads, or is not an APK at all.
    def raw(name: str, data: bytes) -> dict[str, object]:
        (dist / name).write_bytes(data)
        return record(file=name, digest="sha256:" + hashlib.sha256(data).hexdigest())

    for name, trailing, reason in (
        ("smuggled-comment.apk", b"X", "has a zip comment or does not end with its end of central directory record"),
        ("smuggled-end.apk", b"", "has more than one end of central directory record"),
    ):
        smuggled = record(file=name, digest=comment_smuggled_apk(dist / name, trailing))
        expect_blocked(root, with_android(smuggled), f"signed android artifact {reason}", no_signed,
                       absent=("is debuggable", "debug certificate"))
    expect_blocked(root, with_android(apk("comment.apk", comment=b"release notes")), "has a zip comment")
    # An end record at the very end that claims a comment past the end of
    # the file: zipfile accepts it, apksig finds no end record.
    claimed = (dist / SIGNED_APK).read_bytes()[:-2] + struct.pack("<H", 5)
    expect_blocked(root, with_android(raw("claimed-comment.apk", claimed)),
                   "signed android artifact has a zip comment or does not end with its end of central directory record")
    good = (dist / SIGNED_APK).read_bytes()
    end = len(good) - 22
    entries = struct.unpack_from("<H", good, end + 10)[0]
    for name, data, reason in (
        ("zip64.apk", good[:end] + b"PK\x06\x07" + bytes(16) + good[end:], "is a multi-disk or ZIP64 archive"),
        ("disk.apk", good[:end + 4] + struct.pack("<H", 1) + good[end + 6:], "is a multi-disk or ZIP64 archive"),
        ("directory-disk.apk", good[:end + 6] + struct.pack("<H", 1) + good[end + 8:], "is a multi-disk or ZIP64 archive"),
        ("disk-entries.apk", good[:end + 8] + struct.pack("<H", entries - 1) + good[end + 10:], "is a multi-disk or ZIP64 archive"),
        ("entry-count.apk", good[:end + 8] + struct.pack("<HH", entries - 1, entries - 1) + good[end + 12:],
         "central directory does not match its end record"),
    ):
        expect_blocked(root, with_android(raw(name, data)), f"signed android artifact {reason}", no_signed)
    # Two entries with one name: zipfile reads the last, Android may read the
    # first. A NUL byte zipfile cuts off is the same ambiguity.
    duplicate = "signed android artifact has duplicate or ambiguous entry names"
    expect_blocked(root, with_android(apk("dup-manifest.apk", before=(("AndroidManifest.xml", axml(debuggable=True)),))),
                   duplicate, no_signed)
    expect_blocked(root, with_android(apk("dup-dex.apk", before=(("classes.dex", b"other"),))), duplicate)
    apk("nul-name.apk", dex=False, before=(("classes.dexX", b"dex\n035\0synthetic"),))
    expect_blocked(root, with_android(raw("nul-name.apk", (dist / "nul-name.apk").read_bytes().replace(b"classes.dexX", b"classes.dex\0"))),
                   duplicate)

    # Manifest parser tricks (review finding): Android reads the string pool
    # and resource map before the first XML node only, and the root manifest.
    for name, manifest in (
        ("late-pool.apk", axml(package="org.example.other", late_pool_package=APP_ID)),
        ("second-pool.apk", axml(second_pool=True)),
        ("late-map.apk", axml(debuggable=True, debuggable_name="dbg", late_map=0x7F010000)),
        ("second-map.apk", axml(second_map=True)),
        ("pool-after-node.apk", axml(pool_after_node=True)),
        ("map-after-node.apk", axml(map_after_node=True)),
        ("nested-manifest.apk", axml(package="org.example.other", nested_manifest=APP_ID)),
        ("wrapped-manifest.apk", axml(wrapper="root")),
        ("root-not-manifest.apk", axml(root_name="root")),
        # Element nesting is tracked (for <uses-sdk>), so it must balance,
        # and nothing may follow the root.
        ("after-root.apk", axml(min_sdk=None, after_root="uses-sdk")),
        ("root-left-open.apk", axml(root_ends=0)),
        ("root-closed-twice.apk", axml(root_ends=2)),
    ):
        expect_blocked(root, with_android(apk(name, manifest=manifest)), "signed android artifact is not a readable APK", no_signed)
    # debuggable is found by its resource ID, whatever its name string says.
    expect_blocked(root, with_android(apk("debuggable-by-id.apk", manifest=axml(debuggable=True, debuggable_name="dbg"))),
                   "signed android artifact is debuggable")
    expect_valid(root, with_android(apk("false-by-id.apk", manifest=axml(debuggable=False, debuggable_name="dbg"))))

    # The package as Android reads it (review finding): the "package"
    # attribute with no namespace, as its raw string. Each case below read
    # as Veritra to the old checker while Android read org.evil.app.
    evil, other_ns = "org.evil.app", "http://example.invalid/ns"
    unreadable, not_app = "signed android artifact is not a readable APK", f"signed android artifact is not the {APP_ID} app"
    for name, attrs, reason in (
        ("package-raw-typed.apk", ((None, evil, APP_ID),), unreadable),
        ("package-typed-only.apk", ((None, None, APP_ID),), unreadable),
        ("package-twice.apk", ((None, evil, evil), (None, APP_ID, APP_ID)), unreadable),
        ("package-namespaced.apk", ((None, evil, evil), (other_ns, APP_ID, APP_ID)), not_app),
        ("package-only-namespaced.apk", ((other_ns, APP_ID, APP_ID),), not_app),
    ):
        expect_blocked(root, with_android(apk(name, manifest=axml(package_attrs=attrs))), reason, no_signed)
    # A namespaced "package" next to the real one is not the package.
    expect_valid(root, with_android(apk("package-plus-namespaced.apk",
                                        manifest=axml(package_attrs=((None, APP_ID, APP_ID), (other_ns, evil, evil))))))
    # Two attributes of one name, or one resource ID, in an element.
    for name, manifest in (
        ("debuggable-twice.apk", axml(debuggable=False, repeat_debuggable=True)),
        ("debuggable-two-names.apk", axml(debuggable=False, extra_debuggable="debuggable2")),
        # Android 6 walks attributes in ascending resource-ID order, so a
        # minSdkVersion after targetSdkVersion is never seen there (review).
        ("target-sdk-before-min-sdk.apk", axml(min_sdk=24, target_sdk_first=True)),
    ):
        expect_blocked(root, with_android(apk(name, manifest=manifest)), "signed android artifact is not a readable APK", no_signed)

    # Record binding: file, digest, commit, build, type.
    for name in ("Veritra-android.aab", "../Veritra-android.apk", "Veritra-android.zip", ""):
        expect_blocked(root, with_android(record(file=name)), f"{label} file name is not a plain .apk name", no_signed)
    expect_blocked(root, with_android(record(file="absent.apk")), f"{label} file is missing from the artifact directory")
    expect_blocked(root, with_android(record(digest="sha256:" + "b" * 64)), f"{label} file does not match its recorded digest")
    expect_blocked(root, with_android(record(digest="sha256:" + "B" * 64)), f"{label} digest is not an immutable sha256 digest")
    expect_blocked(root, with_android(record(commit=OTHER_COMMIT)), f"{label} is not bound to the candidate commit", no_signed)
    expect_blocked(root, with_android(record(provenance={"source_commit": OTHER_COMMIT})), f"{label} provenance is not bound to the candidate commit")
    for build in ({"configuration": "debug"}, {"entry_point": "lib/main_demo.dart"}, {"sdk": "iphoneos"}):
        expect_blocked(root, with_android(record(build=build)), f"{label} build is not android/release from an allowed entry point")
    expect_blocked(root, with_android(record(artifact_type="emulator-debug")), "android emulator-debug artifact", no_signed)
    expect_blocked(root, with_android(signed, copy.deepcopy(signed)), "release evidence has more than one android signed-release artifact")

    # Provenance must be a separate workflow, never the mobile CI job.
    for provenance in ({"workflow": ".github/workflows/ci.yml"}, {"job": "mobile"}, {"run_id": str(CI_RUN_ID)}, {"run_id": "00" + str(CI_RUN_ID)}):
        expect_blocked(root, with_android(record(provenance=provenance)), f"{label} provenance is the debug emulator CI build")
    for provenance in ({"builder": "local"}, {"workflow": "android.yml"}, {"run_id": 457}, {"run_id": "４５７"}):
        expect_blocked(root, with_android(record(provenance=provenance)), f"{label} provenance does not name a GitHub Actions workflow, job and run")
    # gh reads the workflow as a regular expression (review finding): "c..yml"
    # would match ci.yml, so the base name cannot contain a dot.
    for workflow in ("c..yml", "ci.yml.yml", "android.signed.yml", ".yml", "a+.yml", "a*.yml", "android-signed.yml/x.yml"):
        expect_blocked(root, with_android(record(provenance={"workflow": ".github/workflows/" + workflow})),
                       f"{label} provenance does not name a GitHub Actions workflow, job and run")
    for workflow in ("android_signed.yaml", "Android-Signed-2.yml"):
        expect_valid(root, with_android(record(provenance={"workflow": ".github/workflows/" + workflow})))

    # Emulator-debug records are checked, and a bad one blocks the release.
    for changes, reason in (
        ({"digest": "sha256:" + "e" * 63}, "android emulator-debug artifact digest is not an immutable sha256 digest"),
        ({"provenance": dict(emulator["provenance"], job="mobile-ios")}, "android emulator-debug artifact provenance is not the mobile CI job"),
        ({"provenance": dict(emulator["provenance"], workflow=".github/workflows/android-signed.yml")}, "provenance is not the mobile CI job"),
        ({"build": dict(emulator["build"], configuration="release")}, "android emulator-debug artifact build is not android/debug"),
        ({"signing": {"status": "signed"}}, "android emulator-debug artifact signing status is not 'debug'"),
        ({"file": "app-debug.zip"}, "android emulator-debug artifact file name is not a plain .apk name"),
        ({"commit": OTHER_COMMIT}, "android emulator-debug artifact is not bound to the candidate commit"),
    ):
        broken = copy.deepcopy(emulator)
        broken.update(changes)
        expect_blocked(root, with_android(broken, signed), reason)

    # Skipped mobile CI: the emulator build job stays required.
    expect_blocked(root, variant_ci(valid, "mobile", "skipped"), "required CI job 'mobile' is missing or not successful")
    expect_blocked(root, variant_ci(valid, "mobile", None), "required CI job 'mobile' is missing or not successful")

    # The pin lives in the policy. Unpinned (null, the repository today): no
    # Android signed-release record counts, whatever key signed it, while the
    # iOS record and the preflight are unaffected.
    original_policy = (root / POLICY_PATH).read_text(encoding="utf-8")

    def android_policy(android: object):
        policy = json.loads(original_policy)
        if android is REMOVE:
            policy.pop("android")
        else:
            policy["android"] = android
        return candidate_policy(root, policy)

    unpinned = "pin the release certificate first"
    try:
        with android_policy({"release_certificate_sha256": None}) as rebind:
            expect_blocked(root, rebind(valid), unpinned, "signer certificate is not the pinned release certificate", no_signed,
                           absent=("ios signed-release", "release policy android"))
            expect_blocked(root, rebind(with_android(apk("unpinned-own-key.apk", OTHER_CERT, signers=own_key))), unpinned, no_signed)
            expect_valid(root, rebind(valid), "--preflight")
        good = fingerprint(RELEASE_CERT)
        for android in (
            {"release_certificate_sha256": good.upper()},
            {"release_certificate_sha256": good[:63]},
            {"release_certificate_sha256": "sha256:" + good},
            {"release_certificate_sha256": ""},
            {"release_certificate_sha256": 7},
            {"release_certificate_sha256": [good]},
            {"release_certificate_sha256": good, "previous_certificate_sha256": None},
            {},
            None,
            good,
            REMOVE,
        ):
            malformed = "release policy android.release_certificate_sha256 is not null or 64 lowercase hex characters"
            with android_policy(android) as rebind:
                expect_blocked(root, rebind(valid), malformed, unpinned)
                expect_blocked(root, rebind(valid), malformed, extra=("--preflight",))
        # Pinned to another key: the fixture's release-signed APK no longer counts.
        with android_policy({"release_certificate_sha256": fingerprint(OTHER_CERT)}) as rebind:
            expect_blocked(root, rebind(valid), f"{label} signing certificate is not the pinned release certificate",
                           "signed android artifact signer certificate is not the pinned release certificate", no_signed)
            expect_valid(root, rebind(with_android(apk("pinned-other.apk", OTHER_CERT, signers=own_key))))
    finally:
        git(root, "checkout", "-q", "--detach", COMMIT)
    expect_valid(root, valid)


def crypto_source_cases(root: Path, valid: dict[str, object]) -> None:
    """The crypto build record must name a commit whose crypto/rust tree is
    the release commit's, and the release commit's Cargo.lock hash."""
    dist = root / "dist"
    ios, android = valid["mobile_artifacts"]
    # A later commit that changes nothing under crypto/rust, one that changes a
    # crate source, and the base commit, which has no crate at all.
    same_crypto = commit_on(root, COMMIT, {"docs.txt": b"a docs-only change\n"}, "docs after the candidate")
    other_crypto = commit_on(root, COMMIT, {"crypto/rust/src/lib.rs": b"// a different crate\n"}, "crypto change")
    no_crypto = git(root, "rev-parse", f"{COMMIT}^")
    git(root, "checkout", "-q", "--detach", COMMIT)
    git(root, "tag", "-a", "-m", "a tag, not a commit", "crypto-source-tag", COMMIT)
    tag = git(root, "rev-parse", "crypto-source-tag")
    assert tag != COMMIT

    def ios_case(name: str, info: bytes) -> dict[str, object]:
        manifest = copy.deepcopy(valid)
        manifest["mobile_artifacts"] = [signed_record(name, build_signed_ipa(dist / name, build_info=info)), android]
        return manifest

    def android_case(name: str, info: bytes) -> dict[str, object]:
        manifest = copy.deepcopy(valid)
        manifest["mobile_artifacts"] = [ios, android_signed_record(name, build_apk(dist / name, build_info=info))]
        return manifest

    for platform, case, suffix in (("ios", ios_case, ".ipa"), ("android", android_case, ".apk")):
        prefix = f"signed {platform} artifact crypto library "
        no_valid = f"release evidence has no valid {platform} signed-release artifact"
        # Built at another commit with the same crypto tree: it is the release's crypto.
        expect_valid(root, case("same-crypto" + suffix, build_info_bytes(same_crypto)))
        expect_blocked(root, case("unknown-commit" + suffix, build_info_bytes(OTHER_COMMIT)),
                       prefix + f"was built at commit {OTHER_COMMIT}, which is not a commit in this repository", no_valid)
        expect_blocked(root, case("other-crypto" + suffix, build_info_bytes(other_crypto)),
                       prefix + f"was built from crypto/rust sources (commit {other_crypto}) that differ from the release commit's", no_valid)
        expect_blocked(root, case("no-crypto" + suffix, build_info_bytes(no_crypto)),
                       prefix + f"was built at commit {no_crypto}, which has no crypto/rust tree", no_valid)
        expect_blocked(root, case("other-lock" + suffix, build_info_bytes(lock=b"another lock\n")),
                       prefix + "Cargo.lock hash is not the release commit's crypto/rust/Cargo.lock", no_valid)
        clean = build_info_bytes().decode()
        revision_line = f"source_revision={COMMIT}\n"
        lock_line = next(line for line in clean.splitlines(keepends=True) if line.startswith("cargo_lock_sha256="))
        for name, text, why in (
            ("two-revisions", revision_line + clean, "has no single, valid source_revision record"),
            ("no-revision", clean.replace(revision_line, ""), "has no single, valid source_revision record"),
            ("short-revision", clean.replace(revision_line, f"source_revision={COMMIT[:12]}\n"), "has no single, valid source_revision record"),
            ("upper-revision", clean.replace(revision_line, f"source_revision={COMMIT.upper()}\n"), "has no single, valid source_revision record"),
            ("option-revision", clean.replace(revision_line, "source_revision=--all\n"), "has no single, valid source_revision record"),
            ("two-locks", lock_line + clean, "has no single, valid cargo_lock_sha256 record"),
            ("no-lock", clean.replace(lock_line, ""), "has no single, valid cargo_lock_sha256 record"),
        ):
            expect_blocked(root, case(name + suffix, text.encode()), prefix + why, no_valid)
        # The dirty flag is still checked on a record that is otherwise bound.
        expect_blocked(root, case("bound-but-dirty" + suffix, build_info_bytes(dirty="true")),
                       prefix + "was built from uncommitted crypto sources", no_valid)
        # An annotated tag peels to the candidate, but it is not the commit itself.
        expect_blocked(root, case("tag-revision" + suffix, build_info_bytes(tag)),
                       prefix + f"was built at commit {tag}, which is not a commit in this repository", no_valid)
    # A release commit with no crate, or with a crate but no Cargo.lock,
    # cannot be compared, so nothing counts.
    without_lock = commit_on(root, COMMIT, {"crypto/rust/Cargo.lock": None}, "no lock")
    assert checker.crypto_source_binding_error(root, no_crypto, build_info_bytes(COMMIT).decode()) == (
        "cannot be compared: the release commit has no crypto/rust tree"
    )
    assert checker.crypto_source_binding_error(root, without_lock, build_info_bytes(without_lock).decode()) == (
        "cannot be compared: the release commit has no crypto/rust/Cargo.lock"
    )
    git(root, "checkout", "-q", "--detach", COMMIT)
    # With no release commit to compare with (no binding), a clean record of
    # an otherwise valid artifact still refuses: the check fails closed.
    no_context = "crypto library build record cannot be compared with the release"
    ipa_problems = checker.ipa_errors(dist / SIGNED_IPA, {"team_id": TEAM_ID, "bundle_id": BUNDLE_ID})
    assert ipa_problems == [f"signed ios artifact {no_context}"], ipa_problems
    apk_problems = checker.apk_errors(dist / SIGNED_APK, fingerprint(RELEASE_CERT))
    assert apk_problems == [f"signed android artifact {no_context}"], apk_problems
    # The same artifacts pass with the release binding.
    def bound(text: str) -> str | None:
        return checker.crypto_source_binding_error(root, COMMIT, text)

    assert checker.ipa_errors(dist / SIGNED_IPA, {"team_id": TEAM_ID, "bundle_id": BUNDLE_ID}, bound) == []
    assert checker.apk_errors(dist / SIGNED_APK, fingerprint(RELEASE_CERT), bound) == []


def variant_ci(valid: dict[str, object], job: str, conclusion: str | None) -> dict[str, object]:
    manifest = copy.deepcopy(valid)
    if conclusion is None:
        manifest["ci_jobs"].pop(job)
    else:
        manifest["ci_jobs"][job] = conclusion
    return manifest


def with_record_list(records: list[object], valid: dict[str, object]) -> dict[str, object]:
    manifest = copy.deepcopy(valid)
    manifest["mobile_artifacts"] = copy.deepcopy(records)
    return manifest


def crypto_pin_cases(root: Path) -> None:
    """Release preflight needs stable OpenMLS and voprf in both locks (D144).
    Review finding: the G27 advisory check passed with release candidates."""
    global COMMIT, TREE, APPROVALS_COMMIT
    old = (COMMIT, TREE, APPROVALS_COMMIT)
    rc = (("openmls", "0.10.0-rc.1"), ("openmls_traits", "0.7.0"), ("voprf", "0.6.0"))
    pre = (("openmls", "0.10.0"), ("openmls_traits", "0.7.0-rc.2"), ("voprf", "0.6.0-pre.2"))
    cases = [
        ({"Cargo.lock": lock_bytes(*rc)}, ["Cargo.lock locks openmls 0.10.0-rc.1, not a stable release"]),
        ({"crypto/rust/Cargo.lock": lock_bytes(*pre)}, [
            "crypto/rust/Cargo.lock locks openmls_traits 0.7.0-rc.2, not a stable release",
            "crypto/rust/Cargo.lock locks voprf 0.6.0-pre.2, not a stable release",
        ]),
        ({"Cargo.lock": lock_bytes(("openmls", "0.10.0"))}, ["Cargo.lock does not lock voprf"]),
        # A candidate without the workspace lock fails closed.
        ({"Cargo.lock": None}, ["candidate commit does not contain Cargo.lock"]),
    ]
    try:
        for files, reasons in cases:
            new = commit_on(root, old[0], files, "candidate with other crypto pins")
            COMMIT, TREE = new, git(root, "rev-parse", f"{new}^{{tree}}")
            approved = commit_on(root, new, approval_files(), "approve it")
            APPROVALS_COMMIT = commit_on(root, approved, {"README": b"later work\n"}, "later work")
            expect_blocked(root, {}, *reasons, extra=("--preflight",))
    finally:
        COMMIT, TREE, APPROVALS_COMMIT = old
        git(root, "checkout", "-q", "--detach", COMMIT)


def binding_cases(root: Path, valid: dict[str, object]) -> None:
    """The policy and the checkout are the candidate commit's, exactly (TASK-131)."""
    drifted = "working tree release/release-policy.json differs from the candidate commit"
    policy_file = root / POLICY_PATH
    committed = policy_file.read_bytes()
    expect_valid(root, valid)
    expect_valid(root, valid, "--preflight")
    try:
        # A working-tree policy that differs from the committed one, even by a
        # harmless-looking change, blocks both gates.
        for edited in (
            policy_bytes(dict(FIXTURE_POLICY, required_ci_jobs=list(JOBS) + ["extra"])),
            committed + b" ",
            committed.replace(b"\n", b"\r\n"),
        ):
            policy_file.write_bytes(edited)
            expect_blocked(root, valid, drifted)
            expect_blocked(root, valid, drifted, extra=("--preflight",))
        policy_file.unlink()
        expect_blocked(root, valid, "missing evidence file")
        policy_file.write_bytes(committed)
        expect_valid(root, valid)
        # Same for the canonical Go toolchain version.
        (root / ".go-version").write_bytes(b"1.99.0\n")
        expect_blocked(root, valid, "working tree .go-version differs from the candidate commit")
        (root / ".go-version").write_bytes(b"1.25.12\n")
        expect_valid(root, valid)
        # A --policy file from elsewhere is not the candidate's committed policy.
        other = root.parent / (root.name + "-other-policy.json")
        try:
            write_json(other, dict(FIXTURE_POLICY, android={"release_certificate_sha256": None}))
            expect_blocked(root, valid, "release policy is not the candidate commit's release/release-policy.json",
                           extra=("--policy", str(other)))
            write_json(other, FIXTURE_POLICY)
            expect_valid(root, valid, "--policy", str(other))  # the same content is fine
        finally:
            other.unlink(missing_ok=True)
    finally:
        policy_file.write_bytes(committed)
        (root / ".go-version").write_bytes(b"1.25.12\n")
    # A --root checked out at another commit is not the candidate, even when
    # its tree holds the same policy (the approvals commit descends from it).
    wrong = "checkout at --root is not the candidate commit"
    expect_blocked(root, valid, wrong, head=APPROVALS_COMMIT)
    expect_blocked(root, valid, wrong, head=APPROVALS_COMMIT, extra=("--preflight",))
    # A candidate that is not in the repository at all.
    expect_blocked(root, valid, "candidate commit is not in the repository at --root",
                   extra=("--expected-commit", "0" * 40))
    expect_valid(root, valid)


def codeowners_cases() -> None:
    """CODEOWNERS covers the gate: itself, the workflows, release/ (policy,
    pins, approvals) and every script the gate runs, with its tests. Review
    finding: owning only release/approvals/ let a normal pull request drop
    that rule or change a pin first."""
    owners: dict[str, list[str]] = {}
    for line in (ROOT / ".github/CODEOWNERS").read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.lstrip().startswith("#"):
            pattern, *names = line.split()
            assert names, f"CODEOWNERS line without an owner: {line}"
            owners[pattern] = names
    for pattern in owners:
        assert (ROOT / pattern.lstrip("/")).exists(), f"CODEOWNERS names a missing path: {pattern}"
    for required in ("/.github/CODEOWNERS", "/.github/workflows/", "/release/"):
        assert required in owners, f"CODEOWNERS does not cover {required}"
    gate = ("scripts/release-readiness.sh", "scripts/release-image.sh", ".github/workflows/release.yml",
            "scripts/check-rust-audit-expiry.sh")
    scripts = set()
    for source in gate:
        scripts |= set(re.findall(r"scripts/[A-Za-z0-9_.-]+\.(?:sh|py)\b", (ROOT / source).read_text(encoding="utf-8")))
    for script in sorted(scripts):
        test = script.rsplit(".", 1)[0] + "_test.py"
        for path in (script, test) if (ROOT / test).exists() else (script,):
            assert "/" + path in owners, f"CODEOWNERS does not cover {path}, which the release gate runs"


def promotion_cases() -> None:
    """release.yml promotes the version and latest tags from the attested
    digest, never from the build tag, and reads both back. Review finding:
    both tags came from build-<sha> and only the version tag was checked."""
    script = ROOT / "scripts/promote-release-image.sh"
    workflow = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
    step = workflow[workflow.index("- name: Promote verified image tags"):]
    step = step[: step.index("\n      - ")]
    assert "sh scripts/promote-release-image.sh \"$IMAGE\" \"$DIGEST\" \"$RELEASE_TAG\" > dist/container-image-digest.txt" in step, step
    assert "DIGEST: ${{ steps.container.outputs.digest }}" in step and "build-" not in step, step
    before_attest = workflow[: workflow.index("- name: Attest release artifacts")]
    assert "schema-range > dist/schema-range.json" in before_attest
    # The previous image is read from published releases before latest moves.
    previous_step = before_attest.index("sh scripts/previous-release-image.sh \"$GITHUB_REPOSITORY\" \"$GITHUB_REF_NAME\" > dist/previous-image.txt")
    assert previous_step < before_attest.index("- name: Promote verified image tags"), "previous image read after promotion"
    image, digest, other = "ghcr.io/example/veritra", "sha256:" + "a" * 64, "sha256:" + "b" * 64
    with tempfile.TemporaryDirectory(prefix="veritra-promote-") as temp:
        stub = Path(temp) / "docker"
        log = Path(temp) / "docker.log"
        digests = Path(temp) / "digests"
        # inspect answers with the digest that the digests file gives its tag.
        stub.write_text(
            "#!/bin/sh\n"
            'echo "$*" >> "$STUB_LOG"\n'
            'if [ "$3" = inspect ]; then\n'
            '  awk -v tag="${4##*:}" \'$1 == tag { print "Name: x"; print "Digest: " $2 }\' "$STUB_DIGESTS"\n'
            "fi\n",
            encoding="utf-8",
        )
        stub.chmod(0o755)

        def promote(*args: str, **tags: str) -> subprocess.CompletedProcess[str]:
            log.write_text("", encoding="utf-8")
            digests.write_text("".join(f"{tag.replace('_', '.')} {value}\n" for tag, value in tags.items()),
                               encoding="utf-8")
            env = dict(os.environ, PATH=f"{temp}{os.pathsep}{os.environ['PATH']}", STUB_LOG=str(log),
                       STUB_DIGESTS=str(digests))
            return subprocess.run([posix_shell.find("sh"), str(script), *args], text=True, capture_output=True,
                                  check=False, env=env)

        good = promote(image, digest, "v1.2.3", v1_2_3=digest, latest=digest)
        assert good.returncode == 0, good.stderr
        assert good.stdout == f"{image}:v1.2.3@{digest}\n", good.stdout
        calls = log.read_text(encoding="utf-8").splitlines()
        assert calls == [
            f"buildx imagetools create --tag {image}:v1.2.3 --tag {image}:latest {image}@{digest}",
            f"buildx imagetools inspect {image}:v1.2.3",
            f"buildx imagetools inspect {image}:latest",
        ], calls
        for tags, reason in (
            ({"v1_2_3": digest, "latest": other}, f"{image}:latest names {other}, not the attested {digest}"),
            ({"v1_2_3": other, "latest": digest}, f"{image}:v1.2.3 names {other}, not the attested {digest}"),
            ({"v1_2_3": digest}, f"{image}:latest names no digest"),
        ):
            result = promote(image, digest, "v1.2.3", **tags)
            assert result.returncode != 0 and reason in result.stderr, (tags, result.stderr)
        # A malformed digest, image or tag stops before anything is pushed.
        for args in ((image, "build-abc", "v1.2.3"), (image, "sha256:" + "A" * 64, "v1.2.3"),
                     (image + ":build-x", digest, "v1.2.3"), (image, digest, "latest"), (image, digest)):
            result = promote(*args)
            assert result.returncode != 0 and log.read_text(encoding="utf-8") == "", (args, result.stderr)


def previous_release_cases() -> None:
    """previous-image.txt names the last published release's image. Review
    finding A1: read from latest, a re-run of a failed release (latest
    already moved, nothing published) named its own first attempt."""
    script = ROOT / "scripts/previous-release-image.sh"
    repo, image = "example/veritra", "ghcr.io/example/veritra"
    older = f"{image}:v0.9.0@sha256:" + "c" * 64
    with tempfile.TemporaryDirectory(prefix="veritra-previous-") as temp:
        # gh answers from STUB_RELEASE ("tag" or "tag asset-line"), or 404.
        stub = Path(temp) / "gh"
        stub.write_text(
            "#!/bin/sh\n"
            'case "$*" in\n'
            '  *releases/latest*)\n'
            '    [ -n "${STUB_ERROR-}" ] && { echo "$STUB_ERROR" >&2; exit 1; }\n'
            '    [ -n "${STUB_RELEASE-}" ] || { echo "gh: Not Found (HTTP 404)" >&2; exit 1; }\n'
            '    tag=${STUB_RELEASE%% *}; [ "$tag" = "$STUB_RELEASE" ] && echo "$tag" || echo "$tag https://api.example/asset/1" ;;\n'
            '  *asset/1*) echo "${STUB_RELEASE#* }" ;;\n'
            '  *) exit 9 ;;\n'
            "esac\n",
            encoding="utf-8",
        )
        stub.chmod(0o755)

        def previous(tag: str = "v1.0.0", **env_extra: str) -> subprocess.CompletedProcess[str]:
            env = {k: v for k, v in os.environ.items() if not k.startswith("STUB_")}
            env.update(PATH=f"{temp}{os.pathsep}{os.environ['PATH']}", **env_extra)
            return subprocess.run([posix_shell.find("sh"), str(script), repo, tag], text=True,
                                  capture_output=True, check=False, env=env)

        # A failed attempt publishes nothing, so a re-run names the same image.
        for _attempt in (1, 2):
            result = previous(STUB_RELEASE=f"v0.9.0 {older}")
            assert result.returncode == 0 and result.stdout == older + "\n", result.stderr
        first = previous()
        assert first.returncode == 0 and first.stdout == "none\n", first.stderr
        for env, reason in (
            ({"STUB_ERROR": "gh: Bad credentials (HTTP 401)"}, "could not read the latest published release"),
            ({"STUB_RELEASE": f"v1.0.0 {older}"}, "v1.0.0 is already the latest published release"),
            ({"STUB_RELEASE": "v0.9.0"}, "release v0.9.0 has no container-image-digest.txt"),
            ({"STUB_RELEASE": f"v0.9.0 {image}:v0.9.0"}, "does not name an image by digest"),
        ):
            result = previous(**env)
            assert result.returncode != 0 and reason in result.stderr and result.stdout == "", (env, result.stderr)


def release_readiness_cases() -> None:
    """scripts/release-readiness.sh says which gates ran (review finding).

    Without release evidence it runs only the preflight, which release.yml
    does on purpose before anything is built, and it used to end with
    "release readiness gates passed" all the same. The script runs here in
    a scratch root next to stub gates that pass, with no crypto markers.
    """
    if shutil.which("sh") is None:
        # scripts/test.ps1 runs this suite on Windows, where the script
        # itself cannot run either.
        print("release readiness cases skipped: no sh on PATH")
        return
    temp = Path(tempfile.mkdtemp(prefix="veritra-release-readiness-"))
    try:
        scripts = temp / "scripts"
        scripts.mkdir()
        shutil.copy(ROOT / "scripts/release-readiness.sh", scripts)
        for stub in ("check-go-toolchain.sh", "check-rust-audit-expiry.sh", "check-demo-boundary.sh"):
            (scripts / stub).write_text("exit 0\n", encoding="utf-8")
        calls = temp / "checker-calls"
        # The stub checker logs its arguments, and fails a full (non-preflight) run on request.
        (scripts / "check-release-evidence.py").write_text(
            "import os, sys\n"
            f"with open({str(calls)!r}, 'a', encoding='utf-8') as log:\n"
            "    log.write(' '.join(sys.argv[1:]) + '\\n')\n"
            "sys.exit(1 if os.environ.get('STUB_EVIDENCE_FAILS') and '--preflight' not in sys.argv else 0)\n",
            encoding="utf-8",
        )
        (temp / "crypto/rust/src").mkdir(parents=True)
        (temp / "crypto/rust/src/lib.rs").write_text("// production crypto wired\n", encoding="utf-8")
        (temp / "mobile/lib").mkdir(parents=True)
        (temp / "mobile/lib/main.dart").write_text("// production crypto wired\n", encoding="utf-8")
        base = {key: value for key, value in os.environ.items() if not key.startswith(("RELEASE_", "GIT_", "STUB_"))}
        base.update(RELEASE_COMMIT=OTHER_COMMIT, RELEASE_APPROVALS_COMMIT=OTHER_COMMIT)

        def readiness(**env: str) -> tuple[subprocess.CompletedProcess[str], list[str]]:
            calls.unlink(missing_ok=True)
            result = subprocess.run([posix_shell.find("sh"), str(scripts / "release-readiness.sh")], text=True, capture_output=True,
                                    check=False, env={**base, **env})
            logged = calls.read_text(encoding="utf-8").splitlines() if calls.exists() else []
            return result, logged

        # Preflight only: it passes, and says the evidence was not checked.
        result, logged = readiness()
        assert result.returncode == 0, result.stderr
        assert len(logged) == 1 and "--preflight" in logged[0], logged
        assert "release readiness preflight gates passed" in result.stdout, result.stdout
        assert "release evidence was not checked" in result.stdout, result.stdout
        assert "release readiness gates passed" not in result.stdout, result.stdout
        # With evidence: the full check runs, and the output says so.
        evidence = temp / "evidence.json"
        result, logged = readiness(RELEASE_EVIDENCE_FILE=str(evidence))
        assert result.returncode == 0, result.stderr
        assert len(logged) == 2 and f"--evidence {evidence}" in logged[1] and "--preflight" not in logged[1], logged
        assert f"release readiness gates passed, including the release evidence in {evidence}" in result.stdout
        result, logged = readiness(RELEASE_EVIDENCE_FILE=str(evidence), STUB_EVIDENCE_FAILS="1")
        assert result.returncode != 0 and "gates passed" not in result.stdout, result.stdout
        # Set but empty is a misconfigured final gate, not a preflight.
        result, logged = readiness(RELEASE_EVIDENCE_FILE="")
        assert result.returncode != 0, result.stdout
        assert "RELEASE_EVIDENCE_FILE is set but empty" in result.stderr, result.stderr
        assert "gates passed" not in result.stdout, result.stdout
        # A local dist/release-evidence.json is checked when present.
        (temp / "dist").mkdir()
        (temp / "dist/release-evidence.json").write_text("{}", encoding="utf-8")
        result, logged = readiness()
        assert result.returncode == 0 and len(logged) == 2, (result.stderr, logged)
        assert "--evidence " + (temp / "dist/release-evidence.json").as_posix() in logged[1], logged
        assert "including the release evidence" in result.stdout, result.stdout
        # Crypto not wired: blocked before anything is reported as passed.
        (temp / "mobile/lib/main.dart").write_text("UnavailableCryptoService()\n", encoding="utf-8")
        result, _ = readiness()
        assert result.returncode != 0 and "production MLS crypto is not wired" in result.stderr, result.stderr
        assert "gates passed" not in result.stdout, result.stdout
    finally:
        _rmtree(temp)


def main() -> int:
    codeowners_cases()
    promotion_cases()
    previous_release_cases()
    signature_vector_cases()
    release_readiness_cases()
    root, manifest = fixture()
    try:
        expect_valid(root, manifest)
        qa01_cases(root, manifest)
        approval_cases(root, manifest)
        binding_cases(root, manifest)
        crypto_pin_cases(root)
        crypto_source_cases(root, manifest)
        qa02_cases(root, manifest)
        android_cases(root, manifest)
        # The repository policy must equal the protected rules the fixtures use.
        repo_policy = json.loads((ROOT / "release/release-policy.json").read_text(encoding="utf-8"))
        assert repo_policy["mobile_artifacts"] == MOBILE_POLICY, "repository policy drifted from the fixture"
        assert repo_policy["approvals"] == APPROVALS_POLICY, "repository approval rules drifted from the fixture"
        pin = repo_policy["android"]["release_certificate_sha256"]
        assert set(repo_policy["android"]) == {"release_certificate_sha256"}, "repository android policy drifted"
        assert pin is None or (len(pin) == 64 and set(pin) <= set("0123456789abcdef")), "malformed repository pin"
        assert set(repo_policy["ios"]) == {"team_id", "bundle_id"}, "repository ios policy drifted"
        errors: list[str] = []
        checker.signing_pins(repo_policy, errors)
        assert not errors, errors
        assert repo_policy["schema_version"] == 3
    finally:
        _rmtree(root)
    print("release evidence adversarial tests passed")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
