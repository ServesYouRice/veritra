//! The device's MLS credential signature outside MLS (D145).
//!
//! Since D145 every Veritra MLS group uses one suite,
//! `MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87` (0x0906), so the credential
//! key a device signs MLS objects with is an ML-DSA-87 key. The same key
//! signs the device's statements outside MLS: enrollment proofs, L1 device
//! lists, C7 posts and history records, invitation bindings, device-link
//! challenges, the K2 handoff and C4 leave statements. This module holds
//! their one verification rule; signing goes through the device's OpenMLS
//! signer (`openmls_basic_credential`), which makes the same signatures.
//!
//! The rule is FIPS 204 ML-DSA-87 ("pure", empty context string) over the
//! exact message bytes, which is what OpenMLS signs and verifies with for
//! this suite. Signing is the deterministic variant, so a signature is a
//! function of the key and the message. A key is any 2592-byte encoding
//! (ML-DSA has no invalid public-key encodings), and a signature must be
//! exactly 4627 bytes and decode canonically.

use ml_dsa::{EncodedSignature, EncodedVerifyingKey, MlDsa87, Signature, VerifyingKey};

/// ML-DSA-87 public key length.
pub const PUBLIC_KEY_BYTES: usize = 2592;
/// ML-DSA-87 signature length.
pub const SIGNATURE_BYTES: usize = 4627;

/// Whether `signature` is a valid ML-DSA-87 signature of `message` under
/// `public_key`. `false` for every failure, a wrong length included.
pub fn verify(public_key: &[u8], message: &[u8], signature: &[u8]) -> bool {
    let Ok(key) = <&EncodedVerifyingKey<MlDsa87>>::try_from(public_key) else {
        return false;
    };
    let Ok(signature) = <&EncodedSignature<MlDsa87>>::try_from(signature) else {
        return false;
    };
    let Some(signature) = Signature::<MlDsa87>::decode(signature) else {
        return false;
    };
    VerifyingKey::<MlDsa87>::decode(key).verify_with_context(message, &[], &signature)
}

/// A device signer from a fixed 32-byte ML-DSA-87 seed, for known-answer
/// vectors: the same seed always gives the same key and, since signing is
/// deterministic, the same signatures.
#[cfg(test)]
pub(crate) fn signer_from_seed(seed: &[u8; 32]) -> openmls_basic_credential::SignatureKeyPair {
    use ml_dsa::{Keypair as _, SigningKey};
    let public = SigningKey::<MlDsa87>::from_seed(&(*seed).into())
        .verifying_key()
        .encode()
        .to_vec();
    openmls_basic_credential::SignatureKeyPair::from_raw(
        openmls_traits::types::SignatureScheme::MLDSA87,
        seed.to_vec(),
        public,
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use openmls_basic_credential::SignatureKeyPair;
    use openmls_traits::{signatures::Signer, types::SignatureScheme};

    #[test]
    fn the_openmls_signer_and_this_rule_agree() {
        let signer = SignatureKeyPair::new(SignatureScheme::MLDSA87).unwrap();
        assert_eq!(signer.public().len(), PUBLIC_KEY_BYTES);
        let signature = signer.sign(b"veritra-test message").unwrap();
        assert_eq!(signature.len(), SIGNATURE_BYTES);
        assert!(verify(signer.public(), b"veritra-test message", &signature));
        // Deterministic: the same key and message give the same signature.
        assert_eq!(signer.sign(b"veritra-test message").unwrap(), signature);
        assert!(!verify(
            signer.public(),
            b"veritra-test messagf",
            &signature
        ));
        let mut flipped = signature.clone();
        flipped[100] ^= 1;
        assert!(!verify(signer.public(), b"veritra-test message", &flipped));
        assert!(!verify(
            &signer.public()[1..],
            b"veritra-test message",
            &signature
        ));
        assert!(!verify(
            signer.public(),
            b"veritra-test message",
            &signature[1..]
        ));
        let other = SignatureKeyPair::new(SignatureScheme::MLDSA87).unwrap();
        assert!(!verify(other.public(), b"veritra-test message", &signature));
    }

    #[test]
    fn openmls_verifies_what_this_rule_accepts() {
        use openmls_traits::crypto::OpenMlsCrypto;
        let signer = SignatureKeyPair::new(SignatureScheme::MLDSA87).unwrap();
        let signature = signer.sign(b"m").unwrap();
        let crypto = openmls_rust_crypto::RustCrypto::default();
        assert!(crypto
            .verify_signature(SignatureScheme::MLDSA87, b"m", signer.public(), &signature)
            .is_ok());
    }
}
