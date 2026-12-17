use super::{
    encode_device_identity,
    storage::{PartitionedStorage, VeritraProvider},
    transfer, MlsDevice, MlsError, CIPHERSUITE,
};
use aes_gcm::{
    aead::{Aead, KeyInit, Payload},
    Aes256Gcm, Nonce,
};
use openmls::prelude::{BasicCredential, CredentialWithKey};
use openmls_basic_credential::SignatureKeyPair;
use openmls_traits::{random::OpenMlsRand, OpenMlsProvider};
use std::collections::HashMap;
use tls_codec::SecretVLBytes;

const MAGIC: &[u8; 8] = b"PMMLSST1";
// V2 provider-only state remains readable. V3 adds typed durable transfer
// records. V1 (OpenMLS 0.8.1) and unknown future formats still fail closed.
const FORMAT_VERSION: u16 = 3;
const LEGACY_FORMAT_VERSION: u16 = 2;
const PLAINTEXT_MAGIC: &[u8; 8] = b"PMMLSPL3";
const NONCE_BYTES: usize = 12;
const KEY_BYTES: usize = 32;
const MAX_STATE_BYTES: usize = 32 * 1024 * 1024;
const MAX_RECORDS: usize = 100_000;
const MAX_RECORD_BYTES: usize = 4 * 1024 * 1024;

impl MlsDevice {
    /// Encrypts all MLS provider state under a platform-unwrapped state key.
    /// The monotonically increasing counter must be atomically committed by
    /// the platform together with this blob and its sync cursor.
    pub fn seal_state(&self, state_key: &[u8], counter: u64) -> Result<Vec<u8>, MlsError> {
        if state_key.len() != KEY_BYTES || counter == 0 {
            return Err(MlsError::InvalidState);
        }
        // Format 3 has no place for the L1 recovery seed: refuse rather than drop it.
        if self.held_list_seed.is_some() {
            return Err(MlsError::InvalidState);
        }
        // The union of every owner's store: format 3 is the flat map.
        let records: SecretVLBytes = self.provider.storage().with_records(encode_records)?.into();
        let transfers = transfer::encode(
            &self.pending_transfers,
            &self.account_id,
            &self.device_id,
            self.signer.public(),
            &self.provider,
        )?;
        let plaintext_size = PLAINTEXT_MAGIC
            .len()
            .checked_add(4)
            .and_then(|len| len.checked_add(records.as_slice().len()))
            .and_then(|len| len.checked_add(transfers.as_slice().len()))
            .ok_or(MlsError::InvalidState)?;
        if plaintext_size > MAX_STATE_BYTES {
            return Err(MlsError::InvalidState);
        }
        // Reserve once: growing a Vec after copying secrets would leave an
        // old allocation outside the zero-on-drop wrapper's final buffer.
        let mut plaintext = SecretVLBytes::new(Vec::with_capacity(plaintext_size));
        for byte in PLAINTEXT_MAGIC
            .iter()
            .chain((records.as_slice().len() as u32).to_be_bytes().iter())
            .chain(records.as_slice())
            .chain(transfers.as_slice())
        {
            plaintext.push(*byte);
        }
        if plaintext.as_slice().len() > MAX_STATE_BYTES {
            return Err(MlsError::InvalidState);
        }
        let nonce = self
            .provider
            .rand()
            .random_vec(NONCE_BYTES)
            .map_err(|_| MlsError::KeyGeneration)?;
        let mut header = Vec::new();
        header.extend_from_slice(MAGIC);
        header.extend_from_slice(&FORMAT_VERSION.to_be_bytes());
        header.extend_from_slice(&counter.to_be_bytes());
        push_u16_bytes(&mut header, &self.account_id)?;
        push_u16_bytes(&mut header, &self.device_id)?;
        push_u16_bytes(&mut header, self.signer.public())?;
        header.extend_from_slice(&nonce);
        let cipher = Aes256Gcm::new_from_slice(state_key).map_err(|_| MlsError::InvalidState)?;
        let nonce = Nonce::try_from(nonce.as_slice()).map_err(|_| MlsError::InvalidState)?;
        let ciphertext = cipher
            .encrypt(
                &nonce,
                Payload {
                    msg: plaintext.as_slice(),
                    aad: &header,
                },
            )
            .map_err(|_| MlsError::Storage)?;
        if header.len() + 4 + ciphertext.len() > MAX_STATE_BYTES {
            return Err(MlsError::InvalidState);
        }
        header.extend_from_slice(&(ciphertext.len() as u32).to_be_bytes());
        header.extend_from_slice(&ciphertext);
        Ok(header)
    }

    /// Restores a state only when its identity and rollback counter match the
    /// platform-protected record. Authentication failure is deliberately
    /// indistinguishable from corrupt state. The one exception is a sealed
    /// blob with the right magic and a format version this build does not
    /// read, reported as [`MlsError::UnsupportedFormat`] (still refused).
    pub fn restore_state(
        account_id: &[u8],
        device_id: &[u8],
        state_key: &[u8],
        minimum_counter: u64,
        sealed: &[u8],
    ) -> Result<(Self, u64), MlsError> {
        encode_device_identity(account_id, device_id)?;
        if state_key.len() != KEY_BYTES || sealed.len() > MAX_STATE_BYTES {
            return Err(MlsError::InvalidState);
        }
        let mut reader = Reader::new(sealed);
        if reader.take(MAGIC.len())? != MAGIC {
            return Err(MlsError::InvalidState);
        }
        let version = reader.u16()?;
        if version != FORMAT_VERSION && version != LEGACY_FORMAT_VERSION {
            // Unauthenticated, like the rest of the header at this point: a
            // hint that sends the app to re-linking, never a weaker check.
            return Err(MlsError::UnsupportedFormat);
        }
        let counter = reader.u64()?;
        if counter < minimum_counter || counter == 0 {
            return Err(MlsError::Rollback);
        }
        if reader.u16_bytes()? != account_id || reader.u16_bytes()? != device_id {
            return Err(MlsError::InvalidState);
        }
        let public_key = reader.u16_bytes()?.to_vec();
        let nonce = reader.take(NONCE_BYTES)?.to_vec();
        let aad_end = reader.offset;
        let ciphertext_len = reader.u32()? as usize;
        let ciphertext = reader.take(ciphertext_len)?;
        if !reader.finished() {
            return Err(MlsError::InvalidState);
        }
        let cipher = Aes256Gcm::new_from_slice(state_key).map_err(|_| MlsError::InvalidState)?;
        let nonce = Nonce::try_from(nonce.as_slice()).map_err(|_| MlsError::InvalidState)?;
        let plaintext: SecretVLBytes = cipher
            .decrypt(
                &nonce,
                Payload {
                    msg: ciphertext,
                    aad: &sealed[..aad_end],
                },
            )
            .map_err(|_| MlsError::InvalidState)?
            .into();
        // Every restore splits the flat map by owner (D70 S1), so the
        // classifier runs on real state before any format depends on it.
        let (records, transfers) = if version == LEGACY_FORMAT_VERSION {
            (decode_records(plaintext.as_slice())?, None)
        } else {
            let mut payload = Reader::new(plaintext.as_slice());
            if payload.take(PLAINTEXT_MAGIC.len())? != PLAINTEXT_MAGIC {
                return Err(MlsError::InvalidState);
            }
            let record_bytes = payload.u32()? as usize;
            if record_bytes > MAX_STATE_BYTES {
                return Err(MlsError::InvalidState);
            }
            let records = decode_records(payload.take(record_bytes)?)?;
            (records, Some(&plaintext.as_slice()[payload.offset..]))
        };
        let provider = VeritraProvider::with_storage(PartitionedStorage::from_records(records)?);
        let pending_transfers = match transfers {
            Some(bytes) => transfer::decode(bytes, account_id, device_id, &public_key, &provider)?,
            None => Default::default(),
        };
        let signer = SignatureKeyPair::read(
            provider.storage(),
            &public_key,
            CIPHERSUITE.signature_algorithm(),
        )
        .ok_or(MlsError::InvalidState)?;
        let identity = encode_device_identity(account_id, device_id)?;
        let credential = CredentialWithKey {
            credential: BasicCredential::new(identity).into(),
            signature_key: signer.public().into(),
        };
        Ok((
            Self {
                provider,
                signer,
                credential,
                account_id: account_id.to_vec(),
                device_id: device_id.to_vec(),
                pending_transfers,
                sealed: Default::default(),
                held_list_seed: None,
                // Format 3 never held one: the device makes its franking key
                // now (the L1 entry lists none yet, so nothing is lost).
                frank_secret: crate::l2_frank::generate_secret()
                    .map_err(|_| MlsError::KeyGeneration)?,
                held: Default::default(),
            },
            counter,
        ))
    }
}

/// `records` must be sorted by key and unique (`with_records` ensures it).
pub(super) fn encode_records(records: &[(&[u8], &[u8])]) -> Result<Vec<u8>, MlsError> {
    if records.len() > MAX_RECORDS {
        return Err(MlsError::InvalidState);
    }
    let mut output_size = 4usize;
    for (key, value) in records {
        if key.len() > MAX_RECORD_BYTES || value.len() > MAX_RECORD_BYTES {
            return Err(MlsError::InvalidState);
        }
        output_size = output_size
            .checked_add(8)
            .and_then(|len| len.checked_add(key.len()))
            .and_then(|len| len.checked_add(value.len()))
            .ok_or(MlsError::InvalidState)?;
        if output_size > MAX_STATE_BYTES {
            return Err(MlsError::InvalidState);
        }
    }
    let mut output = Vec::with_capacity(output_size);
    output.extend_from_slice(&(records.len() as u32).to_be_bytes());
    for (key, value) in records {
        if key.len() > MAX_RECORD_BYTES || value.len() > MAX_RECORD_BYTES {
            return Err(MlsError::InvalidState);
        }
        output.extend_from_slice(&(key.len() as u32).to_be_bytes());
        output.extend_from_slice(&(value.len() as u32).to_be_bytes());
        output.extend_from_slice(key);
        output.extend_from_slice(value);
        if output.len() > MAX_STATE_BYTES {
            return Err(MlsError::InvalidState);
        }
    }
    Ok(output)
}

pub(super) fn decode_records(bytes: &[u8]) -> Result<HashMap<Vec<u8>, Vec<u8>>, MlsError> {
    let mut reader = Reader::new(bytes);
    let count = reader.u32()? as usize;
    if count > MAX_RECORDS {
        return Err(MlsError::InvalidState);
    }
    let mut records = HashMap::with_capacity(count);
    for _ in 0..count {
        let key_len = reader.u32()? as usize;
        let value_len = reader.u32()? as usize;
        if key_len > MAX_RECORD_BYTES || value_len > MAX_RECORD_BYTES {
            return Err(MlsError::InvalidState);
        }
        let key = reader.take(key_len)?.to_vec();
        let value = reader.take(value_len)?.to_vec();
        if records.insert(key, value).is_some() {
            return Err(MlsError::InvalidState);
        }
    }
    if !reader.finished() {
        return Err(MlsError::InvalidState);
    }
    Ok(records)
}

pub(super) fn push_u16_bytes(output: &mut Vec<u8>, bytes: &[u8]) -> Result<(), MlsError> {
    let len = u16::try_from(bytes.len()).map_err(|_| MlsError::InvalidState)?;
    output.extend_from_slice(&len.to_be_bytes());
    output.extend_from_slice(bytes);
    Ok(())
}

pub(super) struct Reader<'a> {
    bytes: &'a [u8],
    pub(super) offset: usize,
}

impl<'a> Reader<'a> {
    pub(super) fn new(bytes: &'a [u8]) -> Self {
        Self { bytes, offset: 0 }
    }

    pub(super) fn take(&mut self, len: usize) -> Result<&'a [u8], MlsError> {
        let end = self.offset.checked_add(len).ok_or(MlsError::InvalidState)?;
        let value = self
            .bytes
            .get(self.offset..end)
            .ok_or(MlsError::InvalidState)?;
        self.offset = end;
        Ok(value)
    }

    pub(super) fn u16(&mut self) -> Result<u16, MlsError> {
        Ok(u16::from_be_bytes(
            self.take(2)?
                .try_into()
                .map_err(|_| MlsError::InvalidState)?,
        ))
    }

    pub(super) fn u32(&mut self) -> Result<u32, MlsError> {
        Ok(u32::from_be_bytes(
            self.take(4)?
                .try_into()
                .map_err(|_| MlsError::InvalidState)?,
        ))
    }

    pub(super) fn u64(&mut self) -> Result<u64, MlsError> {
        Ok(u64::from_be_bytes(
            self.take(8)?
                .try_into()
                .map_err(|_| MlsError::InvalidState)?,
        ))
    }

    pub(super) fn u16_bytes(&mut self) -> Result<&'a [u8], MlsError> {
        let len = self.u16()? as usize;
        self.take(len)
    }

    pub(super) fn finished(&self) -> bool {
        self.offset == self.bytes.len()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const KEY: [u8; KEY_BYTES] = [7; KEY_BYTES];

    /// A sealed fixture: (blob, format, account, device, key, counter).
    type Fixture = (
        &'static [u8],
        u16,
        &'static [u8],
        &'static [u8],
        [u8; 32],
        u64,
    );

    /// D145: the genuine format-2 and format-3 fixtures were sealed by the
    /// classical (Ed25519) build. They still authenticate under their keys,
    /// but a state whose signer is not ML-DSA-87 is refused, so nothing in
    /// them (signer, groups, key packages, transfers) is ever used again.
    #[test]
    fn genuine_classical_fixtures_authenticate_but_are_refused() {
        let fixtures: [Fixture; 2] = [
            (
                include_bytes!("../../tests/fixtures/state-v2/source.bin"),
                2,
                b"acct_fixture",
                b"dev_old",
                [0x71; 32],
                41,
            ),
            (
                include_bytes!("../../tests/fixtures/state-v3/source.bin"),
                3,
                b"acct_fixture3",
                b"dev_src",
                [0x73; 32],
                51,
            ),
        ];
        for (sealed, version, account, device, key, counter) in fixtures {
            assert_eq!(&sealed[8..10], &version.to_be_bytes());
            // Genuine and intact: the envelope opens under its key, and its
            // signer is a 32-byte Ed25519 key.
            assert!(!open_plaintext(sealed, &key).is_empty());
            let mut reader = Reader::new(sealed);
            reader.take(18).unwrap();
            reader.u16_bytes().unwrap();
            reader.u16_bytes().unwrap();
            assert_eq!(reader.u16_bytes().unwrap().len(), 32);
            assert_eq!(
                MlsDevice::restore_state(account, device, &key, counter, sealed).err(),
                Some(MlsError::InvalidState)
            );
        }
    }

    /// The authenticated plaintext of a sealed format-2/3 blob.
    fn open_plaintext(sealed: &[u8], key: &[u8]) -> Vec<u8> {
        let mut reader = Reader::new(sealed);
        reader.take(8).unwrap();
        reader.u16().unwrap();
        reader.u64().unwrap();
        for _ in 0..3 {
            reader.u16_bytes().unwrap();
        }
        let nonce = reader.take(NONCE_BYTES).unwrap().to_vec();
        let aad_end = reader.offset;
        let length = reader.u32().unwrap() as usize;
        let ciphertext = reader.take(length).unwrap();
        Aes256Gcm::new_from_slice(key)
            .unwrap()
            .decrypt(
                &Nonce::try_from(nonce.as_slice()).unwrap(),
                Payload {
                    msg: ciphertext,
                    aad: &sealed[..aad_end],
                },
            )
            .unwrap()
    }

    #[test]
    fn authenticated_v3_wrapper_must_be_exact_and_keep_provider_record_checks() {
        let device = MlsDevice::new(b"acct_wrapper", b"dev_wrapper").unwrap();
        let sealed = device.seal_state(&KEY, 3).unwrap();
        let mut reader = Reader::new(&sealed);
        reader.take(8).unwrap();
        reader.u16().unwrap();
        reader.u64().unwrap();
        reader.u16_bytes().unwrap();
        reader.u16_bytes().unwrap();
        reader.u16_bytes().unwrap();
        let nonce = reader.take(12).unwrap().to_vec();
        let aad_end = reader.offset;
        let length = reader.u32().unwrap() as usize;
        let ciphertext = reader.take(length).unwrap();
        let cipher = Aes256Gcm::new_from_slice(&KEY).unwrap();
        let nonce = Nonce::try_from(nonce.as_slice()).unwrap();
        let original = cipher
            .decrypt(
                &nonce,
                Payload {
                    msg: ciphertext,
                    aad: &sealed[..aad_end],
                },
            )
            .unwrap();
        for change in 0..4 {
            let mut payload = original.clone();
            match change {
                0 => payload[0] ^= 1,
                1 => payload[8..12].copy_from_slice(&u32::MAX.to_be_bytes()),
                2 => payload.push(0),
                _ => {
                    let duplicate = [
                        0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 1, b'k', 1, 0, 0, 0, 1, 0, 0, 0, 1, b'k',
                        2,
                    ];
                    payload = PLAINTEXT_MAGIC.to_vec();
                    payload.extend_from_slice(&(duplicate.len() as u32).to_be_bytes());
                    payload.extend_from_slice(&duplicate);
                    payload.extend_from_slice(&0u16.to_be_bytes());
                }
            }
            let encrypted = cipher
                .encrypt(
                    &nonce,
                    Payload {
                        msg: &payload,
                        aad: &sealed[..aad_end],
                    },
                )
                .unwrap();
            let mut malformed = sealed[..aad_end].to_vec();
            malformed.extend_from_slice(&(encrypted.len() as u32).to_be_bytes());
            malformed.extend_from_slice(&encrypted);
            assert!(matches!(
                MlsDevice::restore_state(b"acct_wrapper", b"dev_wrapper", &KEY, 3, &malformed),
                Err(MlsError::InvalidState)
            ));
        }
    }

    #[test]
    fn sealed_state_restores_groups_and_signing_identity() {
        let alice = MlsDevice::new(b"acct_alice", b"dev_alice").unwrap();
        let mut group = alice.create_group(b"conv_restart").unwrap();
        alice.encrypt(&mut group, b"advance state").unwrap();
        let sealed = alice.seal_state(&KEY, 9).unwrap();

        let (restored, counter) =
            MlsDevice::restore_state(b"acct_alice", b"dev_alice", &KEY, 9, &sealed).unwrap();
        let mut restored_group = restored.load_group(b"conv_restart").unwrap();

        assert_eq!(counter, 9);
        assert!(restored.create_key_package().is_ok());
        assert!(restored
            .encrypt(&mut restored_group, b"after restart")
            .is_ok());
    }

    #[test]
    fn corruption_identity_mismatch_and_rollback_fail_closed() {
        let alice = MlsDevice::new(b"acct_alice", b"dev_alice").unwrap();
        let sealed = alice.seal_state(&KEY, 4).unwrap();
        assert!(matches!(
            MlsDevice::restore_state(b"acct_alice", b"dev_alice", &KEY, 5, &sealed),
            Err(MlsError::Rollback)
        ));
        assert!(matches!(
            MlsDevice::restore_state(b"acct_alice", b"dev_other", &KEY, 4, &sealed),
            Err(MlsError::InvalidState)
        ));
        let mut corrupt = sealed.clone();
        let last = corrupt.len() - 1;
        corrupt[last] ^= 1;
        assert!(matches!(
            MlsDevice::restore_state(b"acct_alice", b"dev_alice", &KEY, 4, &corrupt),
            Err(MlsError::InvalidState)
        ));
        assert!(matches!(
            MlsDevice::restore_state(b"acct_alice", b"dev_alice", &[8; KEY_BYTES], 4, &sealed),
            Err(MlsError::InvalidState)
        ));
    }

    #[test]
    fn older_format_version_fails_closed() {
        let alice = MlsDevice::new(b"acct_alice", b"dev_alice").unwrap();
        let sealed = alice.seal_state(&KEY, 3).unwrap();
        let version = MAGIC.len();
        // Format 1 (OpenMLS 0.8.1) and an unknown newer format are refused
        // with their own error, so the app can offer a re-link, not a
        // "corrupt or attacked" message.
        for unsupported in [0u16, 1, 4, u16::MAX] {
            let mut blob = sealed.clone();
            blob[version..version + 2].copy_from_slice(&unsupported.to_be_bytes());
            assert!(matches!(
                MlsDevice::restore_state(b"acct_alice", b"dev_alice", &KEY, 3, &blob),
                Err(MlsError::UnsupportedFormat)
            ));
        }
        // Everything else stays indistinguishable from corruption.
        let mut magic = sealed.clone();
        magic[0] ^= 1;
        let mut tampered = sealed.clone();
        *tampered.last_mut().unwrap() ^= 1;
        let mut trailing = sealed.clone();
        trailing.push(0);
        for blob in [
            &magic,
            &tampered,
            &trailing,
            &sealed[..version + 1].to_vec(),
        ] {
            assert!(matches!(
                MlsDevice::restore_state(b"acct_alice", b"dev_alice", &KEY, 3, blob),
                Err(MlsError::InvalidState)
            ));
        }
        assert!(matches!(
            MlsDevice::restore_state(b"acct_alice", b"dev_alice", &[8; 32], 3, &sealed),
            Err(MlsError::InvalidState)
        ));
        assert!(matches!(
            MlsDevice::restore_state(b"acct_mallory", b"dev_alice", &KEY, 3, &sealed),
            Err(MlsError::InvalidState)
        ));
    }

    #[test]
    fn skipped_epoch_fails_without_advancing_group_state() {
        let alice = MlsDevice::new(b"acct_alice", b"dev_alice").unwrap();
        let bob = MlsDevice::new(b"acct_bob", b"dev_bob").unwrap();
        let mut alice_group = alice.create_group(b"conv_epoch_gap").unwrap();
        let add = alice
            .add_member(
                &mut alice_group,
                &bob.create_key_package().unwrap(),
                b"acct_bob",
                b"dev_bob",
            )
            .unwrap();
        alice.merge_pending_commit(&mut alice_group).unwrap();
        let mut bob_group = bob.join_group(b"conv_epoch_gap", &add.welcome).unwrap();

        let first = alice.self_update(&mut alice_group).unwrap();
        alice.merge_pending_commit(&mut alice_group).unwrap();
        let second = alice.self_update(&mut alice_group).unwrap();
        alice.merge_pending_commit(&mut alice_group).unwrap();

        assert_eq!(
            bob.process_commit(&mut bob_group, &second),
            Err(MlsError::InvalidMessage)
        );
        bob.process_commit(&mut bob_group, &first).unwrap();
        bob.process_commit(&mut bob_group, &second).unwrap();
    }
}
