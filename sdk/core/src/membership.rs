//! The membership change list of `pm_crypto_group_stage_commit`, as
//! `encodeMembershipChanges` (version 1) and `stageCommitKeyed` (version 2,
//! L1, ABI 14) write it in `mobile/lib/crypto/native_crypto_bindings.dart`,
//! and as `parse_membership_changes` in `crypto/rust/src/ffi.rs` reads it:
//!
//! ```text
//! version:u8 (=1 or 2) add_count:u16 { kp_len:u32 kp account_len:u16 account
//!   device_len:u16 device [signing_key:32, version 2 only] }*
//!   remove_count:u16 { account_len:u16 account device_len:u16 device }*
//! ```
//!
//! All integers big-endian. The SDK links the core as a library and calls
//! `MlsDevice` directly, so it does not need these bytes to stage a commit;
//! the encoder exists so the shared vectors pin one format for every client.

use crate::SdkError;

/// The self-update change list: version 1, no adds, no removes.
pub const EMPTY_CHANGES: [u8; 5] = [1, 0, 0, 0, 0];

const MAX_CHANGES: usize = 256;
const MAX_KEY_PACKAGE_BYTES: usize = 48 * 1024;
const MAX_ID_BYTES: usize = 128;

/// One device to add.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Add {
    pub key_package: Vec<u8>,
    pub account_id: String,
    pub device_id: String,
    /// The leaf signature key the key package must hold (version 2 only).
    pub signing_key: Option<[u8; 32]>,
}

/// One device to remove.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Remove {
    pub account_id: String,
    pub device_id: String,
}

/// Encodes a version 1 list, as `encodeMembershipChanges`. No add may name
/// a signing key, and an empty list is refused: use [`EMPTY_CHANGES`] for a
/// self-update.
pub fn encode(adds: &[Add], removes: &[Remove]) -> Result<Vec<u8>, SdkError> {
    if adds.iter().any(|add| add.signing_key.is_some()) {
        return Err(SdkError::InvalidArgument(
            "a version 1 change list names no signing key",
        ));
    }
    write(1, adds, removes, false)
}

/// Encodes a version 2 list (L1, ABI 14), as `encodeKeyedMembershipChanges`:
/// every add names its signing key. The version is 2 even with no adds.
/// `allow_empty` is for a commit that carries a role record (C4) only.
pub fn encode_keyed(
    adds: &[Add],
    removes: &[Remove],
    allow_empty: bool,
) -> Result<Vec<u8>, SdkError> {
    if adds.iter().any(|add| add.signing_key.is_none()) {
        return Err(SdkError::InvalidArgument(
            "an expected signing key is 32 bytes",
        ));
    }
    write(2, adds, removes, allow_empty)
}

fn write(
    version: u8,
    adds: &[Add],
    removes: &[Remove],
    allow_empty: bool,
) -> Result<Vec<u8>, SdkError> {
    if adds.is_empty() && removes.is_empty() && !allow_empty {
        return Err(SdkError::InvalidArgument(
            "a commit needs at least one change",
        ));
    }
    if adds.len() > MAX_CHANGES || removes.len() > MAX_CHANGES {
        return Err(SdkError::InvalidArgument("too many membership changes"));
    }
    let mut out = vec![version];
    out.extend_from_slice(&(adds.len() as u16).to_be_bytes());
    for add in adds {
        let length = add.key_package.len();
        if length == 0 || length > MAX_KEY_PACKAGE_BYTES {
            return Err(SdkError::InvalidArgument(
                "invalid key package in membership change",
            ));
        }
        out.extend_from_slice(&(length as u32).to_be_bytes());
        out.extend_from_slice(&add.key_package);
        id(&mut out, &add.account_id)?;
        id(&mut out, &add.device_id)?;
        if let Some(key) = &add.signing_key {
            out.extend_from_slice(key);
        }
    }
    out.extend_from_slice(&(removes.len() as u16).to_be_bytes());
    for remove in removes {
        id(&mut out, &remove.account_id)?;
        id(&mut out, &remove.device_id)?;
    }
    Ok(out)
}

fn id(out: &mut Vec<u8>, value: &str) -> Result<(), SdkError> {
    let bytes = value.as_bytes();
    if bytes.is_empty() || bytes.len() > MAX_ID_BYTES {
        return Err(SdkError::InvalidArgument(
            "invalid identity in membership change",
        ));
    }
    out.extend_from_slice(&(bytes.len() as u16).to_be_bytes());
    out.extend_from_slice(bytes);
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn add(keyed: bool) -> Add {
        Add {
            key_package: vec![7; 3],
            account_id: "a".into(),
            device_id: "d".into(),
            signing_key: keyed.then_some([9; 32]),
        }
    }

    #[test]
    fn refuses_what_the_dart_encoder_refuses() {
        assert!(encode(&[], &[]).is_err());
        let mut long = add(false);
        long.account_id = "x".repeat(129);
        assert!(encode(&[long], &[]).is_err());
        let mut empty_kp = add(false);
        empty_kp.key_package.clear();
        assert!(encode(&[empty_kp], &[]).is_err());
        let too_many = vec![
            Remove {
                account_id: "a".into(),
                device_id: "d".into()
            };
            257
        ];
        assert!(encode(&[], &too_many).is_err());
        assert!(encode(&[add(true)], &[]).is_err());
        assert!(encode_keyed(&[add(true), add(false)], &[], false).is_err());
        assert!(encode_keyed(&[], &[], false).is_err());
    }

    #[test]
    fn version_is_explicit() {
        assert_eq!(encode(&[add(false)], &[]).unwrap()[0], 1);
        assert_eq!(encode_keyed(&[add(true)], &[], false).unwrap()[0], 2);
        let only_remove = [Remove {
            account_id: "a".into(),
            device_id: "d".into(),
        }];
        assert_eq!(encode_keyed(&[], &only_remove, false).unwrap()[0], 2);
        assert_eq!(encode_keyed(&[], &[], true).unwrap(), vec![2, 0, 0, 0, 0]);
    }
}
