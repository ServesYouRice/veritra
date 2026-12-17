"""Regenerates the "proof" part of testing/vectors/k0-recovery-v1.json.

Run: python3 -I testing/vectors/k0-recovery-v1.py testing/vectors/k0-recovery-v1.json
(needs the `cryptography` package, 47 or later, for ML-DSA-87).

The "recovery_key" part is kept as it is and checked here: the RK auth key is
HKDF-SHA256(salt "veritra-k0-v1", entropy), expanded with
"veritra-k0 recovery-auth" to the 32-byte Ed25519 seed (docs/crypto.md, K0).
The proof is that key's Ed25519 signature (deterministic) over
"veritra-k0-recovery-proof-v1" | lp(challenge) | signing_key |
SHA-256(key_package) | lp(origin), lp a u16 big-endian length.

D145: signing_key is the new device's MLS signature key, ML-DSA-87 since the
post-quantum suite, 2592 bytes (was a 32-byte Ed25519 key). The key here is
the ML-DSA-87 public key from the 32-byte seed 0x21 * 32. Only that key, the
message and the signature change; the label, the challenge, the key package,
the origin and the RK stay.
"""

import hashlib
import hmac
import json
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import ed25519, mldsa

RAW = serialization.Encoding.Raw
RAW_PUBLIC = serialization.PublicFormat.Raw


def hkdf_extract(salt: bytes, ikm: bytes) -> bytes:
    return hmac.new(salt, ikm, hashlib.sha256).digest()


def hkdf_expand_32(prk: bytes, info: bytes) -> bytes:
    return hmac.new(prk, info + b"\x01", hashlib.sha256).digest()


def lp(value: bytes) -> bytes:
    assert len(value) < 65536
    return len(value).to_bytes(2, "big") + value


path = sys.argv[1]
raw = open(path).read()
vector = json.loads(raw)
entropy = bytes.fromhex(vector["recovery_key"]["entropy_hex"])
prk = hkdf_extract(b"veritra-k0-v1", entropy)
auth = ed25519.Ed25519PrivateKey.from_private_bytes(
    hkdf_expand_32(prk, b"veritra-k0 recovery-auth")
)
assert (
    auth.public_key().public_bytes(RAW, RAW_PUBLIC).hex()
    == vector["recovery_key"]["rk_auth_pub_hex"]
), "the RK part no longer matches its own derivation"

proof = vector["proof"]
signing_key = (
    mldsa.MLDSA87PrivateKey.from_seed_bytes(bytes([0x21]) * 32)
    .public_key()
    .public_bytes(RAW, RAW_PUBLIC)
)
assert len(signing_key) == 2592
challenge = bytes.fromhex(proof["challenge_hex"])
key_package = bytes.fromhex(proof["key_package_hex"])
origin = proof["origin"].encode()
message = (
    b"veritra-k0-recovery-proof-v1"
    + lp(challenge)
    + signing_key
    + hashlib.sha256(key_package).digest()
    + lp(origin)
)
proof["signing_key_hex"] = signing_key.hex()
proof["message_hex"] = message.hex()
proof["signature_hex"] = auth.sign(message).hex()
open(path, "w").write(json.dumps(vector, indent=2) + ("\n" if raw.endswith("\n") else ""))
