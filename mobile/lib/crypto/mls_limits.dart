/// Sizes of MLS handshake messages and device keys, shared by the native
/// binding and local storage.
library;

/// Largest MLS commit or Welcome (D145): the crypto core's
/// MAX_HANDSHAKE_BYTES and the server's MaxMLSHandshake. A 1,000-leaf
/// group's Welcome is about 10.6 MB with the post-quantum suite
/// (crypto/rust/tests/d145_pq_sizes.rs); it was 4 MiB before.
const int maxMlsHandshakeBytes = 16 * 1024 * 1024;

/// A device's MLS credential key, which also signs outside MLS (L1 lists,
/// C4 leave statements, C7 records, B6 join offers, invite bindings): an
/// ML-DSA-87 public key since D145 (it was a 32-byte Ed25519 key).
const int deviceSigningKeyBytes = 2592;

/// A signature by [deviceSigningKeyBytes]' key: ML-DSA-87, 4627 bytes since
/// D145 (it was a 64-byte Ed25519 signature).
const int deviceSignatureBytes = 4627;

/// The largest L1 device-list statement, as Rust's `l1::MAX_STATEMENT_BYTES`
/// (D145: 16 listed 2592-byte keys and a 4627-byte signature; it was 4096).
/// The local pin keeps a head statement of up to this size.
const int deviceListMaxStatementBytes = 56 * 1024;
