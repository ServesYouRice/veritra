//! Sealed on-disk state for an SDK session (D141).
//!
//! Everything a session must keep — the MLS provider state and the SDK's own
//! state (identity, cursor, outbox, markers) — is written as **one** sealed
//! file, so a transition (MLS change, cursor, outbox) is atomic: it is
//! written to a temporary file, synced, and renamed over the old one.
//!
//! ```text
//! state.sealed = "VSDK" | u8 version=1 | u64be counter
//!              | u32be len | MlsDevice::seal_state(key, counter)
//!              | [12] nonce | AES-256-GCM(sdk_key, nonce, state JSON,
//!                aad = header || SHA-256(mls blob))
//! sdk_key      = SHA-256("veritra-sdk-state-key-v1" || key)
//! state.counter = u64be counter  (written after state.sealed)
//! ```
//!
//! Rollback: every write increments the counter. `state.counter` is written
//! after the sealed file, so after a crash the sealed file may be one write
//! ahead of it, never behind. On open, a sealed file whose counter is below
//! `state.counter` is refused ([`SdkError::StateRollback`]), and the MLS
//! state is restored with that counter as its minimum. A missing sealed file
//! next to an existing counter is refused too: lost state is never
//! re-created silently. This detects a state file restored or replaced on
//! its own; a rollback of the whole directory is not detectable locally and
//! shows instead as the server refusing the cursor or MLS epochs the device
//! no longer has (`docs/notify-bot.md`, "Lost or rolled-back state").
//!
//! One instance: the directory holds `state.lock`, locked exclusively with
//! the OS file lock for as long as the [`Store`] lives. A second process gets
//! [`SdkError::Locked`].

use std::fs::{self, File, OpenOptions};
use std::io::Write as _;
use std::path::{Path, PathBuf};

use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use private_messenger_crypto::mls::MlsDevice;
use sha2::{Digest, Sha256};

use crate::SdkError;

const MAGIC: &[u8; 4] = b"VSDK";
const VERSION: u8 = 1;
const SEALED: &str = "state.sealed";
const COUNTER: &str = "state.counter";
const LOCK: &str = "state.lock";
/// Largest sealed file read back (the core caps its own state at 32 MiB).
const MAX_FILE_BYTES: u64 = 40 * 1024 * 1024;

/// A 32-byte state key, zeroed on drop.
pub struct StateKey([u8; 32]);

impl StateKey {
    pub fn from_bytes(bytes: &[u8]) -> Result<Self, SdkError> {
        let key: [u8; 32] = bytes
            .try_into()
            .map_err(|_| SdkError::InvalidArgument("the state key must be 32 bytes"))?;
        if key.iter().all(|b| *b == 0) {
            return Err(SdkError::InvalidArgument(
                "the state key must not be all zero",
            ));
        }
        Ok(Self(key))
    }

    /// Reads a key file: exactly 32 raw bytes, or 64 hex characters (an
    /// optional trailing newline is allowed).
    pub fn read_file(path: &Path) -> Result<Self, SdkError> {
        let raw = fs::read(path).map_err(|_| SdkError::Storage)?;
        if raw.len() == 32 {
            return Self::from_bytes(&raw);
        }
        let text = std::str::from_utf8(&raw)
            .map_err(|_| SdkError::InvalidArgument("the state key file is not 32 bytes or 64 hex"))?
            .trim_end_matches(['\n', '\r']);
        if text.len() != 64 {
            return Err(SdkError::InvalidArgument(
                "the state key file is not 32 bytes or 64 hex",
            ));
        }
        let mut key = [0u8; 32];
        for (i, out) in key.iter_mut().enumerate() {
            *out = u8::from_str_radix(&text[2 * i..2 * i + 2], 16).map_err(|_| {
                SdkError::InvalidArgument("the state key file is not 32 bytes or 64 hex")
            })?;
        }
        let result = Self::from_bytes(&key);
        key.fill(0);
        result
    }

    fn sdk_key(&self) -> [u8; 32] {
        let mut hasher = Sha256::new();
        hasher.update(b"veritra-sdk-state-key-v1");
        hasher.update(self.0);
        hasher.finalize().into()
    }
}

impl Drop for StateKey {
    fn drop(&mut self) {
        self.0.fill(0);
    }
}

/// What was read back from disk.
pub struct Loaded {
    pub device: MlsDevice,
    pub state: Vec<u8>,
    pub counter: u64,
}

/// The state directory of one session, locked for its lifetime.
pub struct Store {
    dir: PathBuf,
    key: StateKey,
    counter: u64,
    _lock: File,
}

impl Store {
    /// Opens and locks `dir` (created with mode 0700 when missing).
    pub fn open(dir: &Path, key: StateKey) -> Result<Self, SdkError> {
        fs::create_dir_all(dir).map_err(|_| SdkError::Storage)?;
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt as _;
            fs::set_permissions(dir, fs::Permissions::from_mode(0o700))
                .map_err(|_| SdkError::Storage)?;
        }
        let lock = OpenOptions::new()
            .create(true)
            .truncate(false)
            .write(true)
            .open(dir.join(LOCK))
            .map_err(|_| SdkError::Storage)?;
        match lock.try_lock() {
            Ok(()) => {}
            Err(fs::TryLockError::WouldBlock) => return Err(SdkError::Locked),
            Err(fs::TryLockError::Error(_)) => return Err(SdkError::Storage),
        }
        Ok(Self {
            dir: dir.to_path_buf(),
            key,
            counter: 0,
            _lock: lock,
        })
    }

    /// Whether this directory has never held state (no sealed file and no
    /// counter). Only then may a new identity be created here.
    pub fn is_empty(&self) -> bool {
        !self.dir.join(SEALED).exists() && !self.dir.join(COUNTER).exists()
    }

    fn stored_counter(&self) -> Result<Option<u64>, SdkError> {
        match fs::read(self.dir.join(COUNTER)) {
            Ok(bytes) => {
                let bytes: [u8; 8] = bytes.try_into().map_err(|_| SdkError::Storage)?;
                Ok(Some(u64::from_be_bytes(bytes)))
            }
            Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
            Err(_) => Err(SdkError::Storage),
        }
    }

    /// Reads the state. `ids` returns the account and device IDs from the
    /// decrypted SDK state, which the MLS restore needs.
    pub fn load(
        &mut self,
        ids: impl FnOnce(&[u8]) -> Result<(String, String), SdkError>,
    ) -> Result<Loaded, SdkError> {
        let minimum = self.stored_counter()?;
        let path = self.dir.join(SEALED);
        let raw = match fs::metadata(&path) {
            Ok(meta) if meta.len() > MAX_FILE_BYTES => return Err(SdkError::Storage),
            Ok(_) => fs::read(&path).map_err(|_| SdkError::Storage)?,
            // A counter without its state: the state was lost. Refused.
            Err(e) if e.kind() == std::io::ErrorKind::NotFound && minimum.is_some() => {
                return Err(SdkError::StateRollback)
            }
            Err(_) => return Err(SdkError::Storage),
        };
        let (counter, mls, state) = self.open_file(&raw)?;
        if let Some(minimum) = minimum {
            if counter < minimum {
                return Err(SdkError::StateRollback);
            }
        }
        let (account, device) = ids(&state)?;
        let (device, mls_counter) = MlsDevice::restore_state(
            account.as_bytes(),
            device.as_bytes(),
            &self.key.0,
            minimum.unwrap_or(1).max(1),
            mls,
        )
        .map_err(|_| SdkError::Crypto)?;
        if mls_counter != counter {
            return Err(SdkError::StateRollback);
        }
        self.counter = counter;
        Ok(Loaded {
            device,
            state,
            counter,
        })
    }

    fn open_file<'a>(&self, raw: &'a [u8]) -> Result<(u64, &'a [u8], Vec<u8>), SdkError> {
        const BAD: SdkError = SdkError::Storage;
        let header_len = MAGIC.len() + 1 + 8;
        if raw.len() < header_len + 4 + 12 + 16 || &raw[..4] != MAGIC || raw[4] != VERSION {
            return Err(BAD);
        }
        let counter = u64::from_be_bytes(raw[5..13].try_into().map_err(|_| BAD)?);
        let len = u32::from_be_bytes(raw[13..17].try_into().map_err(|_| BAD)?) as usize;
        let mls_end = 17usize.checked_add(len).ok_or(BAD)?;
        if raw.len() < mls_end + 12 + 16 {
            return Err(BAD);
        }
        let mls = &raw[17..mls_end];
        let nonce = &raw[mls_end..mls_end + 12];
        let aad = aad(&raw[..header_len], mls);
        let sdk_key = self.key.sdk_key();
        let cipher = Aes256Gcm::new_from_slice(&sdk_key).map_err(|_| BAD)?;
        let nonce = Nonce::try_from(nonce).map_err(|_| BAD)?;
        let state = cipher
            .decrypt(
                &nonce,
                Payload {
                    msg: &raw[mls_end + 12..],
                    aad: &aad,
                },
            )
            .map_err(|_| SdkError::Crypto)?;
        Ok((counter, mls, state))
    }

    /// Seals `device` and `state` under the next counter and replaces the
    /// file atomically, then advances `state.counter`.
    pub fn save(&mut self, device: &MlsDevice, state: &[u8]) -> Result<(), SdkError> {
        let counter = self.counter.checked_add(1).ok_or(SdkError::Storage)?;
        let mls = device
            .seal_state(&self.key.0, counter)
            .map_err(|_| SdkError::Crypto)?;
        let mut out = Vec::with_capacity(17 + mls.len() + 12 + state.len() + 16);
        out.extend_from_slice(MAGIC);
        out.push(VERSION);
        out.extend_from_slice(&counter.to_be_bytes());
        let header_len = out.len();
        out.extend_from_slice(
            &u32::try_from(mls.len())
                .map_err(|_| SdkError::Storage)?
                .to_be_bytes(),
        );
        out.extend_from_slice(&mls);
        let mut nonce = [0u8; 12];
        crate::payload::random_fill(&mut nonce);
        out.extend_from_slice(&nonce);
        let aad = aad(&out[..header_len], &mls);
        let sdk_key = self.key.sdk_key();
        let cipher = Aes256Gcm::new_from_slice(&sdk_key).map_err(|_| SdkError::Crypto)?;
        let nonce = Nonce::try_from(nonce.as_slice()).map_err(|_| SdkError::Crypto)?;
        let sealed = cipher
            .encrypt(
                &nonce,
                Payload {
                    msg: state,
                    aad: &aad,
                },
            )
            .map_err(|_| SdkError::Crypto)?;
        out.extend_from_slice(&sealed);
        // Never write what load would refuse to read back.
        if out.len() as u64 > MAX_FILE_BYTES {
            return Err(SdkError::Storage);
        }
        write_atomic(&self.dir, SEALED, &out)?;
        // The sealed file now holds this counter: never reuse it, even if
        // the counter file below fails to write.
        self.counter = counter;
        write_atomic(&self.dir, COUNTER, &counter.to_be_bytes())?;
        Ok(())
    }

    pub fn counter(&self) -> u64 {
        self.counter
    }
}

fn aad(header: &[u8], mls: &[u8]) -> Vec<u8> {
    let mut aad = header.to_vec();
    aad.extend_from_slice(&Sha256::digest(mls));
    aad
}

fn write_atomic(dir: &Path, name: &str, bytes: &[u8]) -> Result<(), SdkError> {
    let tmp = dir.join(format!("{name}.tmp"));
    let mut options = OpenOptions::new();
    options.create(true).write(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    let mut file = options.open(&tmp).map_err(|_| SdkError::Storage)?;
    file.write_all(bytes).map_err(|_| SdkError::Storage)?;
    file.sync_all().map_err(|_| SdkError::Storage)?;
    drop(file);
    fs::rename(&tmp, dir.join(name)).map_err(|_| SdkError::Storage)?;
    #[cfg(unix)]
    File::open(dir)
        .and_then(|d| d.sync_all())
        .map_err(|_| SdkError::Storage)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir(name: &str) -> PathBuf {
        let dir =
            std::env::temp_dir().join(format!("veritra-sdk-store-{name}-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        dir
    }

    fn key() -> StateKey {
        StateKey::from_bytes(&[7u8; 32]).unwrap()
    }

    fn ids(_: &[u8]) -> Result<(String, String), SdkError> {
        Ok(("acct_1".into(), "dev_1".into()))
    }

    #[test]
    fn round_trip_lock_and_rollback() {
        let dir = temp_dir("roundtrip");
        let device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        {
            let mut store = Store::open(&dir, key()).unwrap();
            assert!(store.is_empty());
            // One instance only.
            assert_eq!(Store::open(&dir, key()).err(), Some(SdkError::Locked));
            store.save(&device, b"first").unwrap();
            store.save(&device, b"second").unwrap();
        }
        let old = fs::read(dir.join(SEALED)).unwrap();
        {
            let mut store = Store::open(&dir, key()).unwrap();
            let loaded = store.load(ids).unwrap();
            assert_eq!(loaded.state, b"second");
            assert_eq!(loaded.counter, 2);
            store.save(&loaded.device, b"third").unwrap();
        }
        // An older sealed file put back on its own is refused.
        fs::write(dir.join(SEALED), &old).unwrap();
        {
            let mut store = Store::open(&dir, key()).unwrap();
            assert_eq!(store.load(ids).err(), Some(SdkError::StateRollback));
        }
        // A lost sealed file is refused, never silently re-created.
        fs::remove_file(dir.join(SEALED)).unwrap();
        {
            let mut store = Store::open(&dir, key()).unwrap();
            assert!(!store.is_empty());
            assert_eq!(store.load(ids).err(), Some(SdkError::StateRollback));
        }
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn wrong_key_and_tampering_are_refused() {
        let dir = temp_dir("tamper");
        let device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        {
            let mut store = Store::open(&dir, key()).unwrap();
            store.save(&device, b"state").unwrap();
        }
        {
            let mut store = Store::open(&dir, StateKey::from_bytes(&[8u8; 32]).unwrap()).unwrap();
            assert!(store.load(ids).is_err());
        }
        let mut raw = fs::read(dir.join(SEALED)).unwrap();
        let last = raw.len() - 1;
        raw[last] ^= 1;
        fs::write(dir.join(SEALED), &raw).unwrap();
        {
            let mut store = Store::open(&dir, key()).unwrap();
            assert!(store.load(ids).is_err());
        }
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn key_file_forms() {
        let dir = temp_dir("keyfile");
        fs::create_dir_all(&dir).unwrap();
        let raw = dir.join("raw");
        fs::write(&raw, [3u8; 32]).unwrap();
        assert!(StateKey::read_file(&raw).is_ok());
        let hex = dir.join("hex");
        fs::write(&hex, format!("{}\n", "ab".repeat(32))).unwrap();
        assert!(StateKey::read_file(&hex).is_ok());
        let short = dir.join("short");
        fs::write(&short, [3u8; 31]).unwrap();
        assert!(StateKey::read_file(&short).is_err());
        let zero = dir.join("zero");
        fs::write(&zero, [0u8; 32]).unwrap();
        assert!(StateKey::read_file(&zero).is_err());
        fs::remove_dir_all(&dir).unwrap();
    }
}
