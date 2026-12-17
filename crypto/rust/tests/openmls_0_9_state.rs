//! State, wire messages and a key package written by the OpenMLS 0.9.2
//! build (`tests/fixtures/openmls-0.9`, README there), all in the classical
//! suite `MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519`. Since D145 this
//! build has one suite, `MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87`, and no
//! switch: the 0.9 messages still parse, but the 0.9 key package, records and
//! groups are refused.

use openmls::prelude::{Ciphersuite, KeyPackageIn, MlsMessageIn, ProtocolVersion};
use openmls_rust_crypto::OpenMlsRustCrypto;
use openmls_traits::OpenMlsProvider as _;
use private_messenger_crypto::mls::{MemberAdd, MlsDevice, MlsError, RestoreLoader};
use sha2::{Digest, Sha256};
use tls_codec::{Deserialize as _, Serialize as _};

macro_rules! fixture {
    ($name:literal) => {
        include_bytes!(concat!("fixtures/openmls-0.9/", $name)).as_slice()
    };
}

const MANIFEST: &str = include_str!("fixtures/openmls-0.9/manifest.json");
const S_RECORDS: &[u8] = fixture!("s-records.bin");
const Q_RECORDS: &[u8] = fixture!("q-records.bin");
const P_PENDING: &[u8] = fixture!("alpha-p-pending.bin");
const REMOVAL: &[u8] = fixture!("alpha-q-removes-p.bin");
const Q_AFTER: &[u8] = fixture!("alpha-q-after.bin");
const BETA_UPDATE: &[u8] = fixture!("beta-s-staged-update.bin");
const UNCLAIMED: &[u8] = fixture!("s-unclaimed-key-package.bin");

const S: (&[u8], &[u8]) = (b"acct_fx09s", b"dev_s");
const Q: (&[u8], &[u8]) = (b"acct_fx09q", b"dev_q");
const N: (&[u8], &[u8]) = (b"acct_fx10n", b"dev_n");

fn manifest() -> serde_json::Value {
    serde_json::from_str(MANIFEST).unwrap()
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Splits `u32 BE length || bytes` items.
fn items(mut bytes: &[u8]) -> Vec<&[u8]> {
    let mut out = Vec::new();
    while !bytes.is_empty() {
        let len = u32::from_be_bytes(bytes[..4].try_into().unwrap()) as usize;
        out.push(&bytes[4..4 + len]);
        bytes = &bytes[4 + len..];
    }
    out
}

fn add<'a>(package: &'a [u8], identity: (&'a [u8], &'a [u8])) -> MemberAdd<'a> {
    MemberAdd {
        key_package: package,
        account_id: identity.0,
        device_id: identity.1,
    }
}

#[test]
fn the_fixture_files_are_the_ones_generated() {
    let manifest = manifest();
    for (name, digest) in manifest["files"].as_object().unwrap() {
        let path = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/fixtures/openmls-0.9/");
        let bytes = std::fs::read(format!("{path}{name}")).unwrap();
        assert_eq!(
            &hex(&Sha256::digest(&bytes)),
            digest.as_str().unwrap(),
            "{name}"
        );
    }
}

#[test]
fn wire_messages_from_0_9_parse_and_reserialize_unchanged() {
    for bytes in [P_PENDING, REMOVAL, Q_AFTER, BETA_UPDATE] {
        let message = MlsMessageIn::tls_deserialize_exact(bytes).unwrap();
        assert_eq!(message.tls_serialize_detached().unwrap(), bytes);
    }
    let package = KeyPackageIn::tls_deserialize_exact(UNCLAIMED).unwrap();
    assert_eq!(package.tls_serialize_detached().unwrap(), UNCLAIMED);
}

#[test]
fn a_0_9_key_package_is_refused() {
    let crypto = OpenMlsRustCrypto::default();
    let old = KeyPackageIn::tls_deserialize_exact(UNCLAIMED)
        .unwrap()
        .validate(crypto.crypto(), ProtocolVersion::Mls10)
        .unwrap();
    assert_eq!(
        old.ciphersuite(),
        Ciphersuite::MLS_128_DHKEMX25519_AES128GCM_SHA256_Ed25519
    );
    // A valid key package of the classical suite is never added.
    let device = MlsDevice::new(N.0, N.1).unwrap();
    let mut group = device.create_group(b"conv_fx10").unwrap();
    assert_eq!(
        device
            .stage_membership_commit(&mut group, &[add(UNCLAIMED, S)], &[])
            .err(),
        Some(MlsError::InvalidKeyPackage)
    );
    assert!(!device.has_pending_commit(&group));
    // This build's own key package names the one post-quantum suite.
    let new = KeyPackageIn::tls_deserialize_exact(device.create_key_package().unwrap())
        .unwrap()
        .validate(crypto.crypto(), ProtocolVersion::Mls10)
        .unwrap();
    assert_eq!(
        new.ciphersuite(),
        Ciphersuite::MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87
    );
    assert_eq!(
        new.leaf_node().capabilities().ciphersuites(),
        &[Ciphersuite::MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87.into()]
    );
}

#[test]
fn records_sealed_by_0_9_are_refused() {
    let manifest = manifest();
    for (identity, key, records, name) in [(S, 0x75, S_RECORDS, "s"), (Q, 0x76, Q_RECORDS, "q")] {
        // Genuine: the root authenticates under its key and generation, and
        // the signer the 0.9 build sealed is a 32-byte Ed25519 key.
        assert_eq!(
            manifest[name]["signing_public_key"].as_str().unwrap().len(),
            64
        );
        let items = items(records);
        let mut loader =
            RestoreLoader::begin(identity.0, identity.1, &[key; 32], 1, items[0]).unwrap();
        assert_eq!(loader.generation(), 1);
        let mut refused = None;
        for record in &items[1..] {
            if let Err(error) = loader.add(record) {
                refused = Some(error);
                break;
            }
        }
        let refused = match refused {
            Some(error) => error,
            None => loader.finish().map(|_| ()).unwrap_err(),
        };
        assert_eq!(refused, MlsError::InvalidState, "{name}");
    }
}
