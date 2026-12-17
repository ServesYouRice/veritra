//! M6 (docs/sdk.md §5, D139): the message a service-account device signs to
//! answer a server's sign-in challenge.
//!
//! ```text
//! "veritra-service-auth-v2" || u16be len(challenge) || challenge
//!   || u16be len(account_id) || account_id || u16be len(device_id) || device_id
//! ```
//!
//! It is signed with the device's MLS credential key, the key the server
//! already holds for the device from its enrollment proof. Since D145 that
//! key is ML-DSA-87, and the signature follows the rule of every other
//! device signature outside MLS ([`crate::device_sig`]): pure ML-DSA-87,
//! empty context, deterministic, 4627 bytes. Version 1 (the same layout
//! under `veritra-service-auth-v1`, Ed25519) is gone: a v1 message is never
//! built here, and a v1 signature never verifies (another label, and an
//! Ed25519 signature has the wrong length).
//!
//! Like the enrollment proof, the fixed ASCII prefix cannot start an RFC 9420
//! SignContent (a varint length, then "MLS 1.0 "), nor the enrollment proof
//! (`veritra-enrollment-proof-v1`), nor any C7 or L1 signing input, so a
//! server cannot turn a challenge into an MLS, enrollment or list signature.
//! The account and device are bound so a signature for one device can never
//! be replayed as another's, even if a challenge were shared.
//!
//! There is still no raw signing entry point: [`crate::mls::MlsDevice`]
//! signs only this message.

use crate::device_sig;

/// Domain label; also the first bytes of every signed message.
pub const LABEL: &[u8] = b"veritra-service-auth-v2";
/// Shortest challenge the signer accepts.
pub const MIN_CHALLENGE_BYTES: usize = 16;
/// Longest challenge the signer accepts.
pub const MAX_CHALLENGE_BYTES: usize = 256;
const MAX_ID_BYTES: usize = 128;

/// Why a message could not be built.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ServiceAuthError {
    InvalidChallenge,
    InvalidIdentity,
    BadSignature,
}

/// The exact bytes a device signs for `challenge`.
pub fn message(
    challenge: &[u8],
    account_id: &[u8],
    device_id: &[u8],
) -> Result<Vec<u8>, ServiceAuthError> {
    framed(LABEL, challenge, account_id, device_id)
}

fn framed(
    label: &[u8],
    challenge: &[u8],
    account_id: &[u8],
    device_id: &[u8],
) -> Result<Vec<u8>, ServiceAuthError> {
    if !(MIN_CHALLENGE_BYTES..=MAX_CHALLENGE_BYTES).contains(&challenge.len()) {
        return Err(ServiceAuthError::InvalidChallenge);
    }
    for id in [account_id, device_id] {
        if id.is_empty() || id.len() > MAX_ID_BYTES {
            return Err(ServiceAuthError::InvalidIdentity);
        }
    }
    let mut out =
        Vec::with_capacity(label.len() + 6 + challenge.len() + account_id.len() + device_id.len());
    out.extend_from_slice(label);
    for part in [challenge, account_id, device_id] {
        out.extend_from_slice(&(part.len() as u16).to_be_bytes());
        out.extend_from_slice(part);
    }
    Ok(out)
}

/// Checks a signature as the server does (`server/internal/serviceauth`):
/// a 2592-byte ML-DSA-87 key and a 4627-byte signature over [`message`],
/// verified by [`device_sig::verify`].
pub fn verify(
    public_key: &[u8],
    challenge: &[u8],
    account_id: &[u8],
    device_id: &[u8],
    signature: &[u8],
) -> Result<(), ServiceAuthError> {
    if public_key.len() != device_sig::PUBLIC_KEY_BYTES
        || signature.len() != device_sig::SIGNATURE_BYTES
    {
        return Err(ServiceAuthError::BadSignature);
    }
    let input = message(challenge, account_id, device_id)?;
    if device_sig::verify(public_key, &input, signature) {
        Ok(())
    } else {
        Err(ServiceAuthError::BadSignature)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mls::MlsDevice;
    use openmls_traits::signatures::Signer;
    use serde_json::{json, Value};

    const VECTOR: &str = include_str!("../../../testing/vectors/service-auth-v2.json");
    /// The retired v1 label, kept only to show it no longer verifies.
    const LABEL_V1: &[u8] = b"veritra-service-auth-v1";

    fn unhex(text: &str) -> Vec<u8> {
        (0..text.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&text[i..i + 2], 16).unwrap())
            .collect()
    }

    fn hex(bytes: &[u8]) -> String {
        bytes.iter().map(|b| format!("{b:02x}")).collect()
    }

    /// Every value of the vector from its inputs (seed, challenge, ids),
    /// through the device signer OpenMLS uses for the credential key.
    fn compute(seed: &[u8; 32], challenge: &[u8], account: &str, device: &str) -> Value {
        let signer = device_sig::signer_from_seed(seed);
        let input = message(challenge, account.as_bytes(), device.as_bytes()).unwrap();
        let v1_input = framed(LABEL_V1, challenge, account.as_bytes(), device.as_bytes()).unwrap();
        json!({
            "message_hex": hex(&input),
            "public_key_hex": hex(signer.public()),
            "signature_hex": hex(&signer.sign(&input).unwrap()),
            "v1_message_hex": hex(&v1_input),
            "v1_signature_hex": hex(&signer.sign(&v1_input).unwrap()),
        })
    }

    fn inputs(v: &Value) -> ([u8; 32], Vec<u8>, String, String) {
        (
            unhex(v["seed_hex"].as_str().unwrap()).try_into().unwrap(),
            unhex(v["challenge_hex"].as_str().unwrap()),
            v["account_id"].as_str().unwrap().to_owned(),
            v["device_id"].as_str().unwrap().to_owned(),
        )
    }

    #[test]
    fn shared_vector_matches() {
        let v: Value = serde_json::from_str(VECTOR).unwrap();
        assert_eq!(v["version"], 2);
        assert_eq!(v["label"].as_str().unwrap().as_bytes(), LABEL);
        let (seed, challenge, account, device) = inputs(&v);
        let computed = compute(&seed, &challenge, &account, &device);
        for (name, value) in computed.as_object().unwrap() {
            assert_eq!(&v[name], value, "{name} differs from the vector");
        }
        let key = unhex(v["public_key_hex"].as_str().unwrap());
        let signature = unhex(v["signature_hex"].as_str().unwrap());
        assert_eq!(key.len(), device_sig::PUBLIC_KEY_BYTES);
        assert_eq!(signature.len(), device_sig::SIGNATURE_BYTES);
        let (account, device) = (account.as_bytes(), device.as_bytes());
        verify(&key, &challenge, account, device, &signature).unwrap();
        // Another device, account or challenge never verifies.
        assert!(verify(&key, &challenge, account, b"dev_other", &signature).is_err());
        assert!(verify(&key, &challenge, b"acct_other", device, &signature).is_err());
        let mut other_challenge = challenge.clone();
        other_challenge[0] ^= 1;
        assert!(verify(&key, &other_challenge, account, device, &signature).is_err());
        // The same key's signature over the v1 message is refused.
        let v1_signature = unhex(v["v1_signature_hex"].as_str().unwrap());
        assert!(device_sig::verify(
            &key,
            &unhex(v["v1_message_hex"].as_str().unwrap()),
            &v1_signature
        ));
        assert_eq!(
            verify(&key, &challenge, account, device, &v1_signature),
            Err(ServiceAuthError::BadSignature)
        );
    }

    #[test]
    fn refuses_classical_sizes_and_bad_encodings() {
        let v: Value = serde_json::from_str(VECTOR).unwrap();
        let (_, challenge, account, device) = inputs(&v);
        let (account, device) = (account.as_bytes(), device.as_bytes());
        let key = unhex(v["public_key_hex"].as_str().unwrap());
        let signature = unhex(v["signature_hex"].as_str().unwrap());
        let mut flipped = signature.clone();
        flipped[10] ^= 1;
        let mut long_signature = signature.clone();
        long_signature.push(0);
        let mut long_key = key.clone();
        long_key.push(0);
        for (key, signature) in [
            (&key[..32], &signature[..64]),
            (&key[..], &signature[..64]),
            (&key[..32], &signature[..]),
            (&key[..key.len() - 1], &signature[..]),
            (&long_key[..], &signature[..]),
            (&key[..], &signature[..signature.len() - 1]),
            (&key[..], &long_signature[..]),
            (&key[..], &flipped[..]),
            (&key[..], &[][..]),
        ] {
            assert_eq!(
                verify(key, &challenge, account, device, signature),
                Err(ServiceAuthError::BadSignature)
            );
        }
    }

    #[test]
    fn refuses_bad_lengths() {
        assert_eq!(
            message(&[0; 15], b"a", b"d"),
            Err(ServiceAuthError::InvalidChallenge)
        );
        assert_eq!(
            message(&[0; 257], b"a", b"d"),
            Err(ServiceAuthError::InvalidChallenge)
        );
        assert_eq!(
            message(&[0; 16], b"", b"d"),
            Err(ServiceAuthError::InvalidIdentity)
        );
        assert_eq!(
            message(&[0; 16], b"a", &[b'x'; 129]),
            Err(ServiceAuthError::InvalidIdentity)
        );
    }

    #[test]
    fn device_signs_with_its_credential_key() {
        let device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        let challenge = [7u8; 32];
        let signature = device.sign_service_challenge(&challenge).unwrap();
        assert_eq!(signature.len(), device_sig::SIGNATURE_BYTES);
        let key = device.signing_public_key();
        assert_eq!(key.len(), device_sig::PUBLIC_KEY_BYTES);
        verify(key, &challenge, b"acct_1", b"dev_1", &signature).unwrap();
        assert!(verify(key, &challenge, b"acct_1", b"dev_2", &signature).is_err());
        assert!(device.sign_service_challenge(&[0; 8]).is_err());
    }

    #[test]
    fn the_label_is_distinct_from_every_other_signed_prefix() {
        for other in [
            &b"veritra-enrollment-proof-v1"[..],
            b"veritra-l1-",
            b"veritra-c7-",
            LABEL_V1,
        ] {
            assert!(!LABEL.starts_with(other) && !other.starts_with(LABEL));
        }
        // An RFC 9420 SignContent starts with a varint length of a label
        // beginning "MLS 1.0 "; 'v' (0x76) as a varint prefix is a 2-byte
        // length, after which the label would have to start "MLS".
        assert_ne!(&LABEL[2..5], b"MLS");
    }

    /// The generator of `testing/vectors/service-auth-v2.json`: prints the
    /// whole vector from the fixed inputs below. Run by hand only when the
    /// encoding changes on purpose, and log it in docs/crypto.md:
    /// `cargo test --locked --lib service_auth::tests::print_vector -- --ignored --nocapture`
    /// and keep the printed JSON object (from its first `{` line to its
    /// last `}` line).
    #[test]
    #[ignore]
    fn print_vector() {
        let seed: [u8; 32] = core::array::from_fn(|i| 0x40 + i as u8);
        let challenge: Vec<u8> = (0u8..32).collect();
        let account = "acct_0123456789abcdef0123456789abcdef";
        let device = "dev_fedcba9876543210fedcba9876543210";
        let mut document = json!({
            "description": "M6 service sign-in v2 (docs/sdk.md §5, D139; ML-DSA-87 since D145): the message a service device signs for a server challenge, and the deterministic ML-DSA-87 signature (FIPS 204, pure, empty context) over it by the key from seed_hex. v1_message_hex is the same input under the retired v1 label and v1_signature_hex the same key's signature over it: verifiers must refuse it.",
            "version": 2,
            "label": std::str::from_utf8(LABEL).unwrap(),
            "seed_hex": hex(&seed),
            "challenge_hex": hex(&challenge),
            "account_id": account,
            "device_id": device,
        });
        for (name, value) in compute(&seed, &challenge, account, device)
            .as_object()
            .unwrap()
        {
            document[name] = value.clone();
        }
        println!("{}", serde_json::to_string_pretty(&document).unwrap());
    }
}
