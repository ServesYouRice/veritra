//! The owner's side of a bot's device list (crypto ABI 30,
//! `docs/designs/L1-bot-retirement.md`): the key a bot's genesis names, and
//! the retirement that key signs. Everything here is offline: it reads and
//! makes bytes, and the owner sends them.

use base64::{engine::general_purpose::STANDARD, Engine as _};
use private_messenger_crypto::l1;
use serde_json::Value;

use crate::{payload, SdkError};

/// An owner key. The secret belongs in the owner's password manager, never
/// on the bot's host: whoever holds it can end the bot.
pub struct OwnerKey {
    seed: [u8; 32],
}

impl OwnerKey {
    pub fn generate() -> Self {
        let mut seed = [0u8; 32];
        payload::random_fill(&mut seed);
        Self { seed }
    }

    /// Reads the secret as [`OwnerKey::secret_hex`] writes it.
    pub fn from_secret_hex(text: &str) -> Result<Self, SdkError> {
        Ok(Self {
            seed: decode_hex(text)?,
        })
    }

    pub fn secret_hex(&self) -> String {
        encode_hex(&self.seed)
    }

    pub fn public(&self) -> [u8; 32] {
        l1::owner_public(&self.seed)
    }

    pub fn public_hex(&self) -> String {
        encode_hex(&self.public())
    }

    /// Signs the retirement of `account_id`'s list. `page` is the answer of
    /// `GET /api/v1/accounts/{id}/device-list?after=0`; the whole chain in
    /// it is checked first, so a list that is another account's, broken, or
    /// names another owner key is refused.
    pub fn retire(&self, account_id: &str, page: &Value, now_ms: u64) -> Result<Vec<u8>, SdkError> {
        if page.get("more").and_then(Value::as_bool) != Some(false) {
            return Err(SdkError::InvalidArgument(
                "the device list is not whole: ask for it with after=0",
            ));
        }
        let mut statements = Vec::new();
        for item in page
            .get("statements")
            .and_then(Value::as_array)
            .into_iter()
            .flatten()
        {
            let raw = item
                .get("statement")
                .and_then(Value::as_str)
                .and_then(|text| STANDARD.decode(text).ok())
                .ok_or(SdkError::InvalidArgument("not a device-list answer"))?;
            statements.push(l1::parse_statement(&raw).map_err(|_| SdkError::Crypto)?);
        }
        l1::sign_retirement(account_id.as_bytes(), &statements, &self.seed, now_ms).map_err(
            |error| match error {
                l1::L1Error::Rule => SdkError::InvalidArgument(
                    "this key does not own that list, or the list is retired already",
                ),
                _ => SdkError::Crypto,
            },
        )
    }
}

/// A statement as the server's JSON carries it (base64).
pub fn encode(statement: &[u8]) -> String {
    STANDARD.encode(statement)
}

/// Reads an owner public key and refuses one that could never sign.
pub fn parse_public_hex(text: &str) -> Result<[u8; 32], SdkError> {
    let key = decode_hex(text)?;
    if !l1::is_owner_public(&key) {
        return Err(SdkError::InvalidArgument("not an owner public key"));
    }
    Ok(key)
}

fn encode_hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn decode_hex(text: &str) -> Result<[u8; 32], SdkError> {
    let bad = SdkError::InvalidArgument("a key is 64 hex characters");
    if text.len() != 64 || !text.bytes().all(|b| b.is_ascii_hexdigit()) {
        return Err(bad);
    }
    let mut out = [0u8; 32];
    for (i, byte) in out.iter_mut().enumerate() {
        *byte = u8::from_str_radix(&text[2 * i..2 * i + 2], 16).map_err(|_| bad.clone())?;
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    /// The shared vector's bot: `testing/vectors/l1-owner-key-v1.json`.
    const VECTOR: &str = include_str!("../../../testing/vectors/l1-owner-key-v1.json");

    fn page(vector: &Value, names: &[&str]) -> Value {
        let statements: Vec<Value> = names
            .iter()
            .map(|name| {
                let text = vector[*name].as_str().unwrap();
                let raw: Vec<u8> = (0..text.len())
                    .step_by(2)
                    .map(|i| u8::from_str_radix(&text[i..i + 2], 16).unwrap())
                    .collect();
                json!({ "statement": STANDARD.encode(raw) })
            })
            .collect();
        json!({ "statements": statements, "more": false })
    }

    #[test]
    fn the_owner_signs_the_vectors_retirement_and_only_its_own_bots() {
        let vector: Value = serde_json::from_str(VECTOR).unwrap();
        let account = vector["account_id"].as_str().unwrap();
        let key = OwnerKey::from_secret_hex(vector["owner_seed_hex"].as_str().unwrap()).unwrap();
        assert_eq!(key.public_hex(), vector["owner_public_hex"]);
        assert_eq!(parse_public_hex(&key.public_hex()), Ok(key.public()));

        let live = page(&vector, &["genesis_hex", "add_hex"]);
        let signed = key.retire(account, &live, 1_796_000_000_003).unwrap();
        assert_eq!(encode_hex(&signed), vector["retire_after_add_hex"]);

        let refused = |key: &OwnerKey, account: &str, page: &Value| {
            assert!(key.retire(account, page, 1).is_err());
        };
        refused(&OwnerKey::generate(), account, &live);
        refused(&key, "acct_other", &live);
        refused(&key, account, &json!({ "statements": [], "more": false }));
        let mut partial = live.clone();
        partial["more"] = json!(true);
        refused(&key, account, &partial);
        let retired = page(&vector, &["genesis_hex", "retire_after_genesis_hex"]);
        refused(&key, account, &retired);
    }

    #[test]
    fn a_key_that_cannot_sign_is_refused() {
        assert!(parse_public_hex(&"00".repeat(32)).is_err());
        assert!(parse_public_hex("abc").is_err());
        assert!(parse_public_hex(&"zz".repeat(32)).is_err());
    }
}
