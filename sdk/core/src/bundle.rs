//! The D28 commit bundle, as `MlsCommitBundle` in
//! `mobile/lib/crypto/mls_commit_bundle.dart` writes it: the request JSON for
//! `POST` of a staged commit, and the versioned form kept in the MLS outbox.

use base64::engine::general_purpose::STANDARD;
use base64::Engine as _;
use serde_json::{Map, Value};

use crate::SdkError;

/// One device in a membership change.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DeviceRef {
    pub account_id: String,
    pub device_id: String,
}

/// A staged MLS commit with its Welcome and roster change. The server accepts
/// it only on [`CommitBundle::epoch`]; the device merges the commit only after
/// that.
#[derive(Debug, Clone, PartialEq, Eq, Default)]
pub struct CommitBundle {
    pub epoch: i64,
    /// Empty only for a new group with nobody else to add yet.
    pub commit: Vec<u8>,
    pub welcome: Vec<u8>,
    pub added: Vec<DeviceRef>,
    pub removed: Vec<DeviceRef>,
    pub revocation_device_id: Option<String>,
    /// C4: the commit carries a role-record change.
    pub role_change: bool,
}

impl CommitBundle {
    /// The MLS outbox kind of an item that holds a bundle.
    pub const KIND: &'static str = "bundle";

    /// A commit that adds and removes no one: a periodic self-update.
    pub fn is_update_only(&self) -> bool {
        !self.commit.is_empty()
            && self.added.is_empty()
            && self.removed.is_empty()
            && self.welcome.is_empty()
            && self.revocation_device_id.is_none()
            && !self.role_change
    }

    /// The request body, with keys in the Dart order.
    pub fn to_request_json(&self, idempotency_key: &str) -> Value {
        let mut map = Map::new();
        map.insert("epoch".into(), Value::from(self.epoch));
        map.insert("idempotency_key".into(), Value::from(idempotency_key));
        self.fields(&mut map);
        Value::Object(map)
    }

    /// The outbox form: `{"version":1, ...}` without the idempotency key,
    /// byte for byte what `MlsCommitBundle.encode` writes.
    pub fn encode(&self) -> Vec<u8> {
        // serde_json's Map keeps insertion order only with `preserve_order`,
        // which this crate does not enable, so the JSON is written by hand in
        // the Dart key order.
        let mut out = String::from("{\"version\":1,\"epoch\":");
        out.push_str(&self.epoch.to_string());
        let mut map = Map::new();
        self.fields(&mut map);
        for key in [
            "commit",
            "welcome",
            "added",
            "removed",
            "revocation_device_id",
            "role_change",
        ] {
            if let Some(value) = map.get(key) {
                out.push(',');
                out.push_str(&Value::from(key).to_string());
                out.push(':');
                out.push_str(&value.to_string());
            }
        }
        out.push('}');
        out.into_bytes()
    }

    fn fields(&self, map: &mut Map<String, Value>) {
        if !self.commit.is_empty() {
            map.insert("commit".into(), STANDARD.encode(&self.commit).into());
        }
        if !self.welcome.is_empty() {
            map.insert("welcome".into(), STANDARD.encode(&self.welcome).into());
        }
        if !self.added.is_empty() {
            map.insert("added".into(), refs_json(&self.added));
        }
        if !self.removed.is_empty() {
            map.insert("removed".into(), refs_json(&self.removed));
        }
        if let Some(device) = &self.revocation_device_id {
            map.insert("revocation_device_id".into(), device.clone().into());
        }
        if self.role_change {
            map.insert("role_change".into(), true.into());
        }
    }

    /// Reads the outbox form. Refuses what `MlsCommitBundle.decode` refuses.
    pub fn decode(bytes: &[u8]) -> Result<Self, SdkError> {
        const BAD: SdkError = SdkError::InvalidArgument("invalid MLS commit bundle");
        let value: Value = serde_json::from_slice(bytes).map_err(|_| BAD)?;
        let map = value.as_object().ok_or(BAD)?;
        // Dart compares with `!= 1`, which a JSON `1.0` also passes.
        if map.get("version").and_then(Value::as_f64) != Some(1.0) {
            return Err(BAD);
        }
        let epoch = match map.get("epoch") {
            Some(Value::Number(n)) if n.is_i64() => n.as_i64().ok_or(BAD)?,
            _ => return Err(BAD),
        };
        let bytes_field = |key: &str| -> Result<Vec<u8>, SdkError> {
            match map.get(key) {
                Some(Value::String(text)) => STANDARD.decode(text).map_err(|_| BAD),
                _ => Ok(Vec::new()),
            }
        };
        let refs = |key: &str| -> Result<Vec<DeviceRef>, SdkError> {
            match map.get(key) {
                None | Some(Value::Null) => Ok(Vec::new()),
                Some(Value::Array(items)) => items
                    .iter()
                    .map(|item| {
                        let item = item.as_object().ok_or(BAD)?;
                        Ok(DeviceRef {
                            account_id: item
                                .get("account_id")
                                .and_then(Value::as_str)
                                .ok_or(BAD)?
                                .to_owned(),
                            device_id: item
                                .get("device_id")
                                .and_then(Value::as_str)
                                .ok_or(BAD)?
                                .to_owned(),
                        })
                    })
                    .collect(),
                Some(_) => Err(BAD),
            }
        };
        let revocation_device_id = match map.get("revocation_device_id") {
            None | Some(Value::Null) => None,
            Some(Value::String(device)) => Some(device.clone()),
            Some(_) => return Err(BAD),
        };
        Ok(Self {
            epoch,
            commit: bytes_field("commit")?,
            welcome: bytes_field("welcome")?,
            added: refs("added")?,
            removed: refs("removed")?,
            revocation_device_id,
            role_change: map.get("role_change") == Some(&Value::Bool(true)),
        })
    }
}

fn refs_json(refs: &[DeviceRef]) -> Value {
    // serde_json's sorted Map writes account_id before device_id, the Dart
    // order.
    Value::Array(
        refs.iter()
            .map(|r| {
                let mut map = Map::new();
                map.insert("account_id".into(), r.account_id.clone().into());
                map.insert("device_id".into(), r.device_id.clone().into());
                Value::Object(map)
            })
            .collect(),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn round_trips_and_refuses_bad_input() {
        let bundle = CommitBundle {
            epoch: 4,
            commit: vec![1, 2, 3],
            welcome: vec![],
            added: vec![],
            removed: vec![DeviceRef {
                account_id: "acc".into(),
                device_id: "dev".into(),
            }],
            revocation_device_id: Some("dev".into()),
            role_change: false,
        };
        assert_eq!(CommitBundle::decode(&bundle.encode()).unwrap(), bundle);
        for bad in [
            &b"[]"[..],
            b"{\"version\":2,\"epoch\":1}",
            b"{\"version\":1}",
            b"{\"version\":1,\"epoch\":1.5}",
            b"not json",
        ] {
            assert!(CommitBundle::decode(bad).is_err());
        }
    }
}
