//! Sealed on-disk state for an SDK session (D141).
//!
//! The MLS provider state is one sealed record per owner (the device, each
//! group, each key package: D70 format 4, as in the app), so a step writes
//! only what it changed. The root lists every record with its generation and
//! digest, and is sealed in one file with the SDK's own state (identity,
//! cursor, outbox, markers): replacing that file is the commit point, so a
//! transition (MLS change, cursor, outbox) is atomic.
//!
//! ```text
//! state.root = "VSDK" | u8 version=2 | u64be generation
//!            | u32be len | core root (MlsDevice::seal_changes)
//!            | [12] nonce | AES-256-GCM(sdk_key, nonce, state JSON,
//!              aad = header || SHA-256(core root))
//! records/<name>.<generation> = [12] nonce | AES-256-GCM(record_key, nonce,
//!              one sealed core record, aad = the file's name)
//! name       = hex SHA-256("veritra-sdk-record-name-v1" || key || kind || id)
//! sdk_key    = SHA-256("veritra-sdk-state-key-v1" || key)
//! record_key = SHA-256("veritra-sdk-record-key-v1" || key)
//! state.counter = u64be generation  (written after state.root)
//! ```
//!
//! A core record is sealed already, but its header names the group in the
//! clear: the second layer keeps the conversation IDs from whoever has the
//! files and not the key, as the one file of format 1 did.
//!
//! Write order: the new record files (synced, then their directory),
//! `state.root` by rename, `state.counter`, and last the removal of record
//! files the root no longer lists. A crash before the rename leaves the old
//! root and all its records in place, plus files nothing lists; a crash
//! after it leaves old files over. [`Store::load`] removes both kinds.
//!
//! Rollback: every write increments the generation. `state.counter` is
//! written after the root, so after a crash the root may be one write ahead
//! of it, never behind. On open, a root below `state.counter` is refused
//! ([`SdkError::StateRollback`]). A record that is missing, or is not the
//! exact one the root lists, is refused too, and so is a missing root next
//! to an existing counter: lost state is never re-created silently. This
//! detects files restored or replaced on their own; a rollback of the whole
//! directory is not detectable locally and shows instead as the server
//! refusing the cursor or MLS epochs the device no longer has
//! (`docs/notify-bot.md`, "Lost or rolled-back state").
//!
//! Format 1 kept everything in one file, `state.sealed`, where one MLS value
//! over 4 MiB (a group of about 130 devices) made every save fail. It is
//! read once: checked as before, written in the format above at the next
//! generation, and only then removed. An older SDK refuses the new format
//! (a counter without `state.sealed`).
//!
//! One instance: the directory holds `state.lock`, locked exclusively with
//! the OS file lock for as long as the [`Store`] lives. A second process gets
//! [`SdkError::Locked`].

use std::collections::{BTreeMap, BTreeSet};
use std::fs::{self, File, OpenOptions};
use std::io::Write as _;
use std::path::{Path, PathBuf};

use aes_gcm::aead::{Aead, KeyInit, Payload};
use aes_gcm::{Aes256Gcm, Nonce};
use private_messenger_crypto::mls::{MlsDevice, RestoreLoader, SealError};
use sha2::{Digest, Sha256};

use crate::SdkError;

const MAGIC: &[u8; 4] = b"VSDK";
const VERSION: u8 = 2;
/// The one-file format, read for the migration only.
const VERSION_ONE_FILE: u8 = 1;
const ROOT: &str = "state.root";
const RECORDS: &str = "records";
const SEALED: &str = "state.sealed";
const COUNTER: &str = "state.counter";
const LOCK: &str = "state.lock";
/// Largest `state.root` (or `state.sealed`) written and read back.
const MAX_FILE_BYTES: u64 = 40 * 1024 * 1024;
/// Largest record file read back: the core's cap on a group record
/// (128 MiB), its header and the layer around it.
const MAX_RECORD_BYTES: u64 = (128 * 1024 + 64) * 1024;
/// The record kind of a group in the core's format 4; its ID is the raw
/// group ID.
const KIND_GROUP: u8 = 2;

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

    fn derive(&self, label: &[u8]) -> [u8; 32] {
        let mut hasher = Sha256::new();
        hasher.update(label);
        hasher.update(self.0);
        hasher.finalize().into()
    }

    fn sdk_key(&self) -> [u8; 32] {
        self.derive(b"veritra-sdk-state-key-v1")
    }

    /// The file `name` holding the core record `record`.
    fn wrap_record(&self, name: &str, record: &[u8]) -> Result<Vec<u8>, SdkError> {
        let key = self.derive(b"veritra-sdk-record-key-v1");
        let cipher = Aes256Gcm::new_from_slice(&key).map_err(|_| SdkError::Crypto)?;
        let mut nonce = [0u8; 12];
        crate::payload::random_fill(&mut nonce);
        let mut out = nonce.to_vec();
        let nonce = Nonce::try_from(nonce.as_slice()).map_err(|_| SdkError::Crypto)?;
        let payload = Payload {
            msg: record,
            aad: name.as_bytes(),
        };
        out.extend_from_slice(
            &cipher
                .encrypt(&nonce, payload)
                .map_err(|_| SdkError::Crypto)?,
        );
        Ok(out)
    }

    /// The core record in the file `name`. One that is not the file written
    /// under that name counts as replaced.
    fn unwrap_record(&self, name: &str, file: &[u8]) -> Result<Vec<u8>, SdkError> {
        const REPLACED: SdkError = SdkError::StateRollback;
        let (nonce, msg) = file.split_at_checked(12).ok_or(REPLACED)?;
        let key = self.derive(b"veritra-sdk-record-key-v1");
        let cipher = Aes256Gcm::new_from_slice(&key).map_err(|_| SdkError::Crypto)?;
        let nonce = Nonce::try_from(nonce).map_err(|_| REPLACED)?;
        let payload = Payload {
            msg,
            aad: name.as_bytes(),
        };
        cipher.decrypt(&nonce, payload).map_err(|_| REPLACED)
    }

    /// A record's file name without its generation. Keyed, so the directory
    /// listing names no conversation, and of one length for every ID.
    fn record_name(&self, kind: u8, id: &[u8]) -> String {
        let mut hasher = Sha256::new();
        hasher.update(b"veritra-sdk-record-name-v1");
        hasher.update(self.0);
        hasher.update([kind]);
        hasher.update(id);
        hasher
            .finalize()
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect()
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

/// Why [`Store::save`] wrote nothing it counts on.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SaveError {
    /// This group is over the core's limit for one record. Nothing was
    /// written: the last saved state is whole and [`Store::load`] returns it.
    GroupTooLarge(Vec<u8>),
    /// Anything else. What the disk holds is only known after a load.
    Failed(SdkError),
}

impl From<SdkError> for SaveError {
    fn from(error: SdkError) -> Self {
        Self::Failed(error)
    }
}

/// The state directory of one session, locked for its lifetime.
pub struct Store {
    dir: PathBuf,
    key: StateKey,
    counter: u64,
    /// The generation of every record the last root lists, by record name.
    records: BTreeMap<String, u64>,
    /// A group record over this many bytes counts as over the core's limit.
    #[cfg(test)]
    pub(crate) max_group_bytes: usize,
    /// Every write fails from this many write steps on, as after a crash.
    #[cfg(test)]
    steps_left: Option<usize>,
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
        let records = dir.join(RECORDS);
        if !records.exists() {
            fs::create_dir(&records).map_err(|_| SdkError::Storage)?;
            sync_dir(dir)?;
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
            records: BTreeMap::new(),
            #[cfg(test)]
            max_group_bytes: usize::MAX,
            #[cfg(test)]
            steps_left: None,
            _lock: lock,
        })
    }

    /// Whether this directory has never held state (no root, no file of the
    /// old format and no counter). Only then may a new identity be created
    /// here.
    pub fn is_empty(&self) -> bool {
        [ROOT, SEALED, COUNTER]
            .iter()
            .all(|name| !self.dir.join(name).exists())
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

    /// Reads the state, moving a directory of the old format to the new one
    /// first. `ids` returns the account and device IDs from the decrypted
    /// SDK state, which the MLS restore needs.
    pub fn load(
        &mut self,
        ids: impl FnOnce(&[u8]) -> Result<(String, String), SdkError>,
    ) -> Result<Loaded, SdkError> {
        let minimum = self.stored_counter()?;
        if let Some(raw) = self.read_optional(ROOT)? {
            let loaded = self.load_records(&raw, minimum, ids)?;
            self.sweep();
            return Ok(loaded);
        }
        match self.read_optional(SEALED)? {
            Some(raw) => self.migrate(&raw, minimum, ids),
            // A counter without its state: the state was lost. Refused.
            None if minimum.is_some() => Err(SdkError::StateRollback),
            None => Err(SdkError::Storage),
        }
    }

    fn read_optional(&self, name: &str) -> Result<Option<Vec<u8>>, SdkError> {
        read_capped(&self.dir.join(name), MAX_FILE_BYTES)
    }

    fn load_records(
        &mut self,
        raw: &[u8],
        minimum: Option<u64>,
        ids: impl FnOnce(&[u8]) -> Result<(String, String), SdkError>,
    ) -> Result<Loaded, SdkError> {
        let (counter, root, state) = self.open_file(raw, VERSION)?;
        if minimum.is_some_and(|minimum| counter < minimum) {
            return Err(SdkError::StateRollback);
        }
        let (account, device) = ids(&state)?;
        let mut loader = RestoreLoader::begin(
            account.as_bytes(),
            device.as_bytes(),
            &self.key.0,
            minimum.unwrap_or(1).max(1),
            root,
        )
        .map_err(|_| SdkError::Crypto)?;
        if loader.generation() != counter {
            return Err(SdkError::StateRollback);
        }
        let records: BTreeMap<String, u64> = loader
            .listed()
            .map(|(kind, id, generation)| (self.key.record_name(kind, id), generation))
            .collect();
        for (name, generation) in &records {
            let file = read_capped(&self.record_path(name, *generation), MAX_RECORD_BYTES)?
                .ok_or(SdkError::StateRollback)?;
            let sealed = self
                .key
                .unwrap_record(&record_file(name, *generation), &file)?;
            // The root names the digest: an older or foreign record under
            // this name is refused.
            loader.add(&sealed).map_err(|_| SdkError::StateRollback)?;
        }
        let (device, _) = loader.finish().map_err(|_| SdkError::Crypto)?;
        self.counter = counter;
        self.records = records;
        Ok(Loaded {
            device,
            state,
            counter,
        })
    }

    /// Reads `state.sealed` (format 1), writes it as the current format at
    /// the next generation and then removes it. A crash before the new root
    /// is in place leaves the old file, and this runs again.
    fn migrate(
        &mut self,
        raw: &[u8],
        minimum: Option<u64>,
        ids: impl FnOnce(&[u8]) -> Result<(String, String), SdkError>,
    ) -> Result<Loaded, SdkError> {
        let (counter, mls, state) = self.open_file(raw, VERSION_ONE_FILE)?;
        if minimum.is_some_and(|minimum| counter < minimum) {
            return Err(SdkError::StateRollback);
        }
        let (account, device) = ids(&state)?;
        // Also refuses MLS state sealed under another counter.
        let (mut device, _) = MlsDevice::migrate_v3(
            account.as_bytes(),
            device.as_bytes(),
            &self.key.0,
            counter,
            mls,
        )
        .map_err(|_| SdkError::Crypto)?;
        self.counter = counter;
        self.records.clear();
        self.save(&mut device, &state)
            .map_err(|error| match error {
                // Nothing in the old format can be over the new limits.
                SaveError::GroupTooLarge(_) => SdkError::Storage,
                SaveError::Failed(error) => error,
            })?;
        self.sweep();
        Ok(Loaded {
            device,
            state,
            counter: self.counter,
        })
    }

    fn open_file<'a>(
        &self,
        raw: &'a [u8],
        version: u8,
    ) -> Result<(u64, &'a [u8], Vec<u8>), SdkError> {
        const BAD: SdkError = SdkError::Storage;
        let header_len = MAGIC.len() + 1 + 8;
        if raw.len() < header_len + 4 + 12 + 16 || &raw[..4] != MAGIC || raw[4] != version {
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

    /// `state.root` for `mls` (the core's root) and the SDK's `state`.
    fn seal_file(&self, counter: u64, mls: &[u8], state: &[u8]) -> Result<Vec<u8>, SdkError> {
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
        out.extend_from_slice(mls);
        let mut nonce = [0u8; 12];
        crate::payload::random_fill(&mut nonce);
        out.extend_from_slice(&nonce);
        let aad = aad(&out[..header_len], mls);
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
        Ok(out)
    }

    /// Seals what changed in `device` and `state` under the next generation
    /// and commits it (see the module text for the order of the writes).
    /// After an error `device` may hold what the disk does not: load again.
    pub fn save(&mut self, device: &mut MlsDevice, state: &[u8]) -> Result<(), SaveError> {
        let counter = self.counter.checked_add(1).ok_or(SdkError::Storage)?;
        let set = match device.seal_changes(&self.key.0, counter) {
            Ok(set) => set,
            Err(SealError::RecordLimit {
                kind: KIND_GROUP,
                id,
            }) => return Err(SaveError::GroupTooLarge(id)),
            Err(_) => return Err(SdkError::Crypto.into()),
        };
        #[cfg(test)]
        for change in &set.changes {
            let size = change.sealed.as_ref().map_or(0, Vec::len);
            if change.kind == KIND_GROUP && size > self.max_group_bytes {
                return Err(SaveError::GroupTooLarge(change.id.clone()));
            }
        }
        let root = self.seal_file(counter, &set.root, state)?;
        let mut old = Vec::new();
        let mut records = self.records.clone();
        let mut wrote = false;
        for change in &set.changes {
            let name = self.key.record_name(change.kind, &change.id);
            let replaced = match &change.sealed {
                Some(sealed) => {
                    self.step()?;
                    let file = self.key.wrap_record(&record_file(&name, counter), sealed)?;
                    write_synced(&self.record_path(&name, counter), &file)?;
                    wrote = true;
                    records.insert(name.clone(), counter)
                }
                None => records.remove(&name),
            };
            if let Some(generation) = replaced {
                old.push(self.record_path(&name, generation));
            }
        }
        if wrote {
            self.step()?;
            sync_dir(&self.dir.join(RECORDS))?;
        }
        self.step()?;
        write_atomic(&self.dir, ROOT, &root)?;
        // The root now holds this generation: never reuse it, even if the
        // counter file below fails to write.
        self.counter = counter;
        self.records = records;
        self.step()?;
        write_atomic(&self.dir, COUNTER, &counter.to_be_bytes())?;
        // Nothing lists these any more; one left behind goes at the next load.
        for path in old {
            self.step()?;
            let _ = fs::remove_file(path);
        }
        Ok(())
    }

    fn record_path(&self, name: &str, generation: u64) -> PathBuf {
        self.dir.join(RECORDS).join(record_file(name, generation))
    }

    /// Removes what a crash or the migration left behind: record files the
    /// loaded root does not list, and the file of the old format. Best
    /// effort: none of it is ever read again.
    fn sweep(&self) {
        let _ = fs::remove_file(self.dir.join(SEALED));
        let _ = fs::remove_file(self.dir.join(format!("{SEALED}.tmp")));
        let listed: BTreeSet<PathBuf> = self
            .records
            .iter()
            .map(|(name, generation)| self.record_path(name, *generation))
            .collect();
        let Ok(entries) = fs::read_dir(self.dir.join(RECORDS)) else {
            return;
        };
        for entry in entries.flatten() {
            if !listed.contains(&entry.path()) {
                let _ = fs::remove_file(entry.path());
            }
        }
    }

    /// One write step; the crash tests stop between any two.
    #[cfg(not(test))]
    fn step(&mut self) -> Result<(), SdkError> {
        Ok(())
    }

    #[cfg(test)]
    fn step(&mut self) -> Result<(), SdkError> {
        match &mut self.steps_left {
            Some(0) => Err(SdkError::Storage),
            Some(left) => {
                *left -= 1;
                Ok(())
            }
            None => Ok(()),
        }
    }

    pub fn counter(&self) -> u64 {
        self.counter
    }
}

/// The file name of generation `generation` of the record `name`.
fn record_file(name: &str, generation: u64) -> String {
    format!("{name}.{generation}")
}

fn aad(header: &[u8], mls: &[u8]) -> Vec<u8> {
    let mut aad = header.to_vec();
    aad.extend_from_slice(&Sha256::digest(mls));
    aad
}

/// Reads a file of at most `cap` bytes; `None` when there is none.
fn read_capped(path: &Path, cap: u64) -> Result<Option<Vec<u8>>, SdkError> {
    match fs::metadata(path) {
        Ok(meta) if meta.len() > cap => Err(SdkError::Storage),
        Ok(_) => fs::read(path).map(Some).map_err(|_| SdkError::Storage),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(None),
        Err(_) => Err(SdkError::Storage),
    }
}

fn write_synced(path: &Path, bytes: &[u8]) -> Result<(), SdkError> {
    let mut options = OpenOptions::new();
    options.create(true).write(true).truncate(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt as _;
        options.mode(0o600);
    }
    let mut file = options.open(path).map_err(|_| SdkError::Storage)?;
    file.write_all(bytes).map_err(|_| SdkError::Storage)?;
    file.sync_all().map_err(|_| SdkError::Storage)
}

fn sync_dir(dir: &Path) -> Result<(), SdkError> {
    #[cfg(unix)]
    File::open(dir)
        .and_then(|d| d.sync_all())
        .map_err(|_| SdkError::Storage)?;
    #[cfg(not(unix))]
    let _ = dir;
    Ok(())
}

fn write_atomic(dir: &Path, name: &str, bytes: &[u8]) -> Result<(), SdkError> {
    let tmp = dir.join(format!("{name}.tmp"));
    write_synced(&tmp, bytes)?;
    fs::rename(&tmp, dir.join(name)).map_err(|_| SdkError::Storage)?;
    sync_dir(dir)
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

    fn key_bytes() -> [u8; 32] {
        std::array::from_fn(|i| i as u8 + 1)
    }

    fn key() -> StateKey {
        StateKey::from_bytes(&key_bytes()).unwrap()
    }

    fn ids(_: &[u8]) -> Result<(String, String), SdkError> {
        Ok(("acct_1".into(), "dev_1".into()))
    }

    fn open(dir: &Path) -> Store {
        Store::open(dir, key()).unwrap()
    }

    /// Every file of the directory but the lock, by path below it.
    fn files(dir: &Path) -> BTreeMap<PathBuf, Vec<u8>> {
        let mut out = BTreeMap::new();
        for sub in [dir.to_path_buf(), dir.join(RECORDS)] {
            // A directory of the old format has no `records` yet.
            for entry in fs::read_dir(&sub).into_iter().flatten().flatten() {
                let path = entry.path();
                if path.is_file() && !path.ends_with(LOCK) {
                    let name = path.strip_prefix(dir).unwrap().to_path_buf();
                    out.insert(name, fs::read(&path).unwrap());
                }
            }
        }
        out
    }

    fn restore(dir: &Path, files: &BTreeMap<PathBuf, Vec<u8>>) {
        for name in self::files(dir).keys() {
            fs::remove_file(dir.join(name)).unwrap();
        }
        for (name, bytes) in files {
            fs::write(dir.join(name), bytes).unwrap();
        }
    }

    fn has_group(device: &MlsDevice, id: &[u8]) -> bool {
        device.load_group(id).is_ok()
    }

    /// What `Store::save` wrote before format 2.
    fn write_one_file(dir: &Path, device: &MlsDevice, counter: u64, state: &[u8]) {
        fs::create_dir_all(dir).unwrap();
        let mls = device.seal_state(&key_bytes(), counter).unwrap();
        let mut out = MAGIC.to_vec();
        out.push(VERSION_ONE_FILE);
        out.extend_from_slice(&counter.to_be_bytes());
        let aad = aad(&out, &mls);
        out.extend_from_slice(&(mls.len() as u32).to_be_bytes());
        out.extend_from_slice(&mls);
        let nonce = [9u8; 12];
        out.extend_from_slice(&nonce);
        let sealed = Aes256Gcm::new_from_slice(&key().sdk_key())
            .unwrap()
            .encrypt(
                &Nonce::try_from(nonce.as_slice()).unwrap(),
                Payload {
                    msg: state,
                    aad: &aad,
                },
            )
            .unwrap();
        out.extend_from_slice(&sealed);
        fs::write(dir.join(SEALED), out).unwrap();
        fs::write(dir.join(COUNTER), counter.to_be_bytes()).unwrap();
    }

    #[test]
    fn round_trip_lock_and_rollback() {
        let dir = temp_dir("roundtrip");
        let mut device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        {
            let mut store = open(&dir);
            assert!(store.is_empty());
            // One instance only.
            assert_eq!(Store::open(&dir, key()).err(), Some(SdkError::Locked));
            store.save(&mut device, b"first").unwrap();
            store.save(&mut device, b"second").unwrap();
        }
        let old = fs::read(dir.join(ROOT)).unwrap();
        {
            let mut store = open(&dir);
            let mut loaded = store.load(ids).unwrap();
            assert_eq!(loaded.state, b"second");
            assert_eq!(loaded.counter, 2);
            store.save(&mut loaded.device, b"third").unwrap();
        }
        // An older root put back on its own is refused.
        fs::write(dir.join(ROOT), &old).unwrap();
        assert_eq!(open(&dir).load(ids).err(), Some(SdkError::StateRollback));
        // A lost root is refused, never silently re-created.
        fs::remove_file(dir.join(ROOT)).unwrap();
        {
            let mut store = open(&dir);
            assert!(!store.is_empty());
            assert_eq!(store.load(ids).err(), Some(SdkError::StateRollback));
        }
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn a_save_writes_only_the_records_that_changed() {
        let dir = temp_dir("records");
        let mut device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        device.create_group(b"conv_a").unwrap();
        device.create_group(b"conv_b").unwrap();
        let mut store = open(&dir);
        store.save(&mut device, b"one").unwrap();
        let first = files(&dir);
        // Neither a name nor a file gives away the conversation.
        for (path, bytes) in &first {
            let clear = bytes.windows(6).any(|w| w == b"conv_a" || w == b"conv_b");
            assert!(!clear, "{} names a conversation", path.display());
        }
        assert_eq!(first.len(), 2 + 3);
        let mut group = device.load_group(b"conv_a").unwrap();
        device.encrypt(&mut group, b"hello").unwrap();
        store.save(&mut device, b"two").unwrap();
        let second = files(&dir);
        let name_a = store.key.record_name(KIND_GROUP, b"conv_a");
        let name_b = store.key.record_name(KIND_GROUP, b"conv_b");
        let path =
            |name: &str, generation: u64| Path::new(RECORDS).join(format!("{name}.{generation}"));
        assert!(second.contains_key(&path(&name_a, 2)));
        assert!(!second.contains_key(&path(&name_a, 1)));
        assert_eq!(second[&path(&name_b, 1)], first[&path(&name_b, 1)]);
        assert_eq!(second.len(), first.len());
        // A dropped group leaves no record behind.
        device.delete_group(b"conv_a").unwrap();
        store.save(&mut device, b"three").unwrap();
        assert_eq!(files(&dir).len(), first.len() - 1);
        drop(store);
        let loaded = open(&dir).load(ids).unwrap();
        assert!(!has_group(&loaded.device, b"conv_a"));
        assert!(has_group(&loaded.device, b"conv_b"));
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn an_older_missing_or_swapped_record_is_refused() {
        let dir = temp_dir("oldrecord");
        let mut device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        device.create_group(b"conv_a").unwrap();
        device.create_group(b"conv_b").unwrap();
        let mut store = open(&dir);
        store.save(&mut device, b"one").unwrap();
        let name = |id: &[u8], generation| {
            Path::new(RECORDS).join(format!(
                "{}.{generation}",
                key().record_name(KIND_GROUP, id)
            ))
        };
        let old = fs::read(dir.join(name(b"conv_a", 1))).unwrap();
        let mut group = device.load_group(b"conv_a").unwrap();
        device.encrypt(&mut group, b"hello").unwrap();
        store.save(&mut device, b"two").unwrap();
        drop(store);
        let good = files(&dir);
        let refused = |change: &dyn Fn()| {
            restore(&dir, &good);
            change();
            assert_eq!(open(&dir).load(ids).err(), Some(SdkError::StateRollback));
        };
        // The record as it was one step earlier: that ratchet step was used.
        refused(&|| fs::write(dir.join(name(b"conv_a", 2)), &old).unwrap());
        // The same with its outer layer made for the new name: the root's
        // digest refuses it.
        let file = |generation| record_file(&key().record_name(KIND_GROUP, b"conv_a"), generation);
        let older = key().unwrap_record(&file(1), &old).unwrap();
        let older = key().wrap_record(&file(2), &older).unwrap();
        refused(&|| fs::write(dir.join(name(b"conv_a", 2)), &older).unwrap());
        refused(&|| fs::remove_file(dir.join(name(b"conv_a", 2))).unwrap());
        refused(&|| fs::write(dir.join(name(b"conv_a", 2)), &good[&name(b"conv_b", 1)]).unwrap());
        restore(&dir, &good);
        assert_eq!(open(&dir).load(ids).unwrap().state, b"two");
        fs::remove_dir_all(&dir).unwrap();
    }

    /// Stops `save` before each of its writes in turn: the directory then
    /// opens as the old state or the new one, whole, and saves again.
    #[test]
    fn a_crash_at_any_write_leaves_the_old_or_the_new_state() {
        let dir = temp_dir("crash");
        let mut device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        device.create_group(b"conv_a").unwrap();
        device.create_group(b"conv_gone").unwrap();
        open(&dir).save(&mut device, b"old").unwrap();
        let start = files(&dir);
        let mut seen = BTreeSet::new();
        for steps in 0.. {
            restore(&dir, &start);
            let mut store = open(&dir);
            let mut loaded = store.load(ids).unwrap();
            let mut group = loaded.device.load_group(b"conv_a").unwrap();
            loaded.device.encrypt(&mut group, b"hello").unwrap();
            loaded.device.create_group(b"conv_new").unwrap();
            loaded.device.delete_group(b"conv_gone").unwrap();
            store.steps_left = Some(steps);
            let result = store.save(&mut loaded.device, b"new");
            drop(store);
            let mut store = open(&dir);
            let mut loaded = store.load(ids).unwrap();
            let new = loaded.state == b"new";
            assert!(new || loaded.state == b"old");
            assert_eq!(loaded.counter, if new { 2 } else { 1 });
            assert!(has_group(&loaded.device, b"conv_a"));
            assert_eq!(has_group(&loaded.device, b"conv_new"), new);
            assert_eq!(has_group(&loaded.device, b"conv_gone"), !new);
            // Nothing of the crash is left over, and work goes on.
            assert_eq!(
                files(&dir)
                    .keys()
                    .filter(|p| p.starts_with(RECORDS))
                    .count(),
                store.records.len()
            );
            store.save(&mut loaded.device, b"next").unwrap();
            seen.insert(new);
            if result.is_ok() {
                assert!(new);
                break;
            }
        }
        assert_eq!(seen.len(), 2);
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn the_one_file_format_is_moved_once_and_then_refused() {
        let dir = temp_dir("migrate");
        let device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        device.create_group(b"conv_a").unwrap();
        device.create_key_package().unwrap();
        write_one_file(&dir, &device, 41, b"state");
        let start = files(&dir);
        let one_file = start[Path::new(SEALED)].clone();
        // A crash at any write of the move: the old file is still there, or
        // the new root already is.
        for steps in 0.. {
            restore(&dir, &start);
            let mut store = open(&dir);
            assert!(!store.is_empty());
            store.steps_left = Some(steps);
            let done = store.load(ids).is_ok();
            drop(store);
            let mut store = open(&dir);
            let mut loaded = store.load(ids).unwrap();
            assert_eq!(loaded.state, b"state");
            assert_eq!(loaded.counter, 42);
            assert!(has_group(&loaded.device, b"conv_a"));
            assert_eq!(loaded.device.key_package_count().unwrap(), 1);
            assert!(!dir.join(SEALED).exists());
            store.save(&mut loaded.device, b"after").unwrap();
            if done {
                break;
            }
        }
        // It opens again without the move, and the old file put back next to
        // the new state is not read.
        fs::write(dir.join(SEALED), &one_file).unwrap();
        assert_eq!(open(&dir).load(ids).unwrap().state, b"after");
        assert!(!dir.join(SEALED).exists());
        // Put back instead of the new state, it is a rollback.
        fs::write(dir.join(SEALED), &one_file).unwrap();
        fs::remove_file(dir.join(ROOT)).unwrap();
        assert_eq!(open(&dir).load(ids).err(), Some(SdkError::StateRollback));
        fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn wrong_key_and_tampering_are_refused() {
        let dir = temp_dir("tamper");
        let mut device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        open(&dir).save(&mut device, b"state").unwrap();
        {
            let mut store = Store::open(&dir, StateKey::from_bytes(&[8u8; 32]).unwrap()).unwrap();
            assert!(store.load(ids).is_err());
        }
        // One bit anywhere in the root file or in a record.
        let good = files(&dir);
        for (name, bytes) in good.iter().filter(|(name, _)| !name.ends_with(COUNTER)) {
            for at in [0, 4, 12, 20, bytes.len() / 2, bytes.len() - 1] {
                let mut bad = bytes.clone();
                bad[at] ^= 1;
                fs::write(dir.join(name), &bad).unwrap();
                assert!(open(&dir).load(ids).is_err(), "{name:?} at {at}");
            }
            fs::write(dir.join(name), bytes).unwrap();
        }
        assert!(open(&dir).load(ids).is_ok());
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
