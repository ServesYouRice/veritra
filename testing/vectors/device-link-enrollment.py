"""Independent reference for the K2 device-link enrollment proof message.

Run: python3 -I testing/vectors/device-link-enrollment.py
Prints the length and SHA-256 of the message that the new device signs
(`veritra-device-link-enrollment-v3`, crypto/rust/src/mls/link_v3.rs,
server/internal/storage/device_link_v3_store.go) for the fixed proof used by
the Rust test `signed_proof_encoding_matches_shared_server_vector` and the Go
test `TestDeviceLinkV3ProofIndependentVector`. Standard library only.

D145: the signing key is the ML-DSA-87 MLS key, 2592 bytes, appended raw.
"""

import hashlib

SIGNING_KEY_BYTES = 2592


def lp(value: bytes) -> bytes:
    assert len(value) < 65536
    return len(value).to_bytes(2, "big") + value


message = b"veritra-device-link-enrollment-v3"
for field in [
    b"https://example.test",
    b"a" * 64,
    bytes([0x11]) * 32,
    b"link_vector",
    b"acct_vector",
    b"dev_vector",
    b"Vector phone",
    b"vector-challenge",
]:
    message += lp(field)
message += bytes([0x22]) * SIGNING_KEY_BYTES
message += hashlib.sha256(bytes([0x33]) * 64).digest()
for byte in [0x44, 0x55, 0x66, 0x77, 0x88, 0x99]:
    message += bytes([byte]) * 32
print(len(message), hashlib.sha256(message).hexdigest())
