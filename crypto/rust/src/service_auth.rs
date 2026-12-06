//! M6 (docs/sdk.md §5, D139): the message a service-account device signs to
//! answer a server's sign-in challenge.
//!
//! ```text
//! "veritra-service-auth-v1" || u16be len(challenge) || challenge
//!   || u16be len(account_id) || account_id || u16be len(device_id) || device_id
//! ```
//!
//! It is signed with the Ed25519 key of the device's MLS credential, the key
//! the server already holds for the device from its enrollment proof. Like
//! the enrollment proof, the fixed ASCII prefix cannot start an RFC 9420
//! SignContent (a varint length, then "MLS 1.0 "), nor the enrollment proof
//! (`veritra-enrollment-proof-v1`), nor any C7 or L1 signing input, so a
//! server cannot turn a challenge into an MLS, enrollment or list signature.
//! The account and device are bound so a signature for one device can never
//! be replayed as another's, even if a challenge were shared.
//!
//! There is still no raw signing entry point: [`crate::mls::MlsDevice`]
//! signs only this message.

use ed25519_dalek::{Signature, VerifyingKey};

/// Domain label; also the first bytes of every signed message.
pub const LABEL: &[u8] = b"veritra-service-auth-v1";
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
    if !(MIN_CHALLENGE_BYTES..=MAX_CHALLENGE_BYTES).contains(&challenge.len()) {
        return Err(ServiceAuthError::InvalidChallenge);
    }
    for id in [account_id, device_id] {
        if id.is_empty() || id.len() > MAX_ID_BYTES {
            return Err(ServiceAuthError::InvalidIdentity);
        }
    }
    let mut out =
        Vec::with_capacity(LABEL.len() + 6 + challenge.len() + account_id.len() + device_id.len());
    out.extend_from_slice(LABEL);
    for part in [challenge, account_id, device_id] {
        out.extend_from_slice(&(part.len() as u16).to_be_bytes());
        out.extend_from_slice(part);
    }
    Ok(out)
}

/// Checks a signature as the server does (strict Ed25519).
pub fn verify(
    public_key: &[u8; 32],
    challenge: &[u8],
    account_id: &[u8],
    device_id: &[u8],
    signature: &[u8],
) -> Result<(), ServiceAuthError> {
    let input = message(challenge, account_id, device_id)?;
    let key = VerifyingKey::from_bytes(public_key).map_err(|_| ServiceAuthError::BadSignature)?;
    let signature = Signature::from_slice(signature).map_err(|_| ServiceAuthError::BadSignature)?;
    key.verify_strict(&input, &signature)
        .map_err(|_| ServiceAuthError::BadSignature)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::mls::MlsDevice;
    use ed25519_dalek::{Signer, SigningKey};
    use serde_json::Value;

    fn vector() -> Value {
        serde_json::from_str(include_str!(
            "../../../testing/vectors/service-auth-v1.json"
        ))
        .unwrap()
    }

    fn unhex(text: &str) -> Vec<u8> {
        (0..text.len())
            .step_by(2)
            .map(|i| u8::from_str_radix(&text[i..i + 2], 16).unwrap())
            .collect()
    }

    #[test]
    fn shared_vector_matches() {
        let v = vector();
        let seed: [u8; 32] = unhex(v["seed_hex"].as_str().unwrap()).try_into().unwrap();
        let key = SigningKey::from_bytes(&seed);
        let challenge = unhex(v["challenge_hex"].as_str().unwrap());
        let account = v["account_id"].as_str().unwrap().as_bytes();
        let device = v["device_id"].as_str().unwrap().as_bytes();
        let input = message(&challenge, account, device).unwrap();
        assert_eq!(input, unhex(v["message_hex"].as_str().unwrap()));
        assert_eq!(
            key.verifying_key().to_bytes().to_vec(),
            unhex(v["public_key_hex"].as_str().unwrap())
        );
        let signature = key.sign(&input).to_bytes();
        assert_eq!(
            signature.to_vec(),
            unhex(v["signature_hex"].as_str().unwrap())
        );
        verify(
            &key.verifying_key().to_bytes(),
            &challenge,
            account,
            device,
            &signature,
        )
        .unwrap();
        // Another device or account never verifies.
        assert!(verify(
            &key.verifying_key().to_bytes(),
            &challenge,
            account,
            b"dev_other",
            &signature
        )
        .is_err());
        assert!(verify(
            &key.verifying_key().to_bytes(),
            &challenge,
            b"acct_other",
            device,
            &signature
        )
        .is_err());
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
        let key: [u8; 32] = device.signing_public_key().try_into().unwrap();
        verify(&key, &challenge, b"acct_1", b"dev_1", &signature).unwrap();
        assert!(device.sign_service_challenge(&[0; 8]).is_err());
    }

    #[test]
    fn the_label_is_distinct_from_every_other_signed_prefix() {
        for other in [
            &b"veritra-enrollment-proof-v1"[..],
            b"veritra-l1-",
            b"veritra-c7-",
        ] {
            assert!(!LABEL.starts_with(other) && !other.starts_with(LABEL));
        }
        // An RFC 9420 SignContent starts with a varint length of a label
        // beginning "MLS 1.0 "; 'v' (0x76) as a varint prefix is a 2-byte
        // length, after which the label would have to start "MLS".
        assert_ne!(&LABEL[2..5], b"MLS");
    }
}
