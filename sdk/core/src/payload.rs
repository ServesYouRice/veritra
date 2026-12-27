//! The `VAP1` application payload, as `AppPayloadCodec` in
//! `mobile/lib/crypto/app_payload.dart` frames, writes and classifies it.
//!
//! ```text
//! "VAP1" inner_length:u32be inner_json[inner_length] random padding
//! ```
//!
//! The framed value is a multiple of 256 bytes and at most 64 KiB. Senders pad
//! it to at least 1024 bytes, then to the Padmé length ([`framed_length`]). The inner JSON repeats the routing context (conversation, sender
//! device, action ID), which the receiver compares with the envelope after
//! decryption so ciphertext cannot be replayed into another row.
//!
//! Scope (D139): the SDK writes and fully validates the text family (`text`,
//! `reply`, `edit`, `delete`, `reaction`). Every other type the app knows is
//! classified [`Outcome::Unhandled`]: authentic, recognised, and not acted on.
//! The SDK never writes a `frank` member; a receiver accepts an unfranked
//! payload (`FrankingPolicy.acceptUnfranked`, D95), and a franked one from the
//! app still classifies here because v2 ignores additive keys.

use serde_json::{Map, Value};

use crate::SdkError;

/// The highest inner version this codec reads.
pub const MAX_VERSION: i64 = 2;
/// Longest message text, in UTF-16 code units, as `maxAppTextLength`.
pub const MAX_TEXT_UTF16: usize = 16384;
/// Largest framed payload.
pub const MAX_PAYLOAD_BYTES: usize = 64 * 1024;
const HEADER: usize = 8;
const BUCKET: usize = 256;
/// The shortest value a sender writes, so ordinary messages share one size.
const MIN_PADDED: usize = 1024;
const MAGIC: [u8; 4] = *b"VAP1";
const MAX_ID: usize = 128;
/// Year 9999 in epoch milliseconds: a later sender expiry reads as absent.
const MAX_EXPIRY_MS: i64 = 253_402_300_799_000;

/// The text-family types the SDK writes and validates.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum TextType {
    Text,
    Reply,
    Edit,
    Delete,
    Reaction,
}

impl TextType {
    pub fn wire_name(self) -> &'static str {
        match self {
            Self::Text => "text",
            Self::Reply => "reply",
            Self::Edit => "edit",
            Self::Delete => "delete",
            Self::Reaction => "reaction",
        }
    }

    fn from_wire(name: &str) -> Option<Self> {
        Some(match name {
            "text" => Self::Text,
            "reply" => Self::Reply,
            "edit" => Self::Edit,
            "delete" => Self::Delete,
            "reaction" => Self::Reaction,
            _ => return None,
        })
    }
}

/// Every other wire type the app knows today (`AppPayloadTypeWire.wireName`).
const OTHER_KNOWN_TYPES: [&str; 19] = [
    "attachmentManifest",
    "pin",
    "poll",
    "poll_vote",
    "poll_close",
    "callSignal",
    "info_key",
    "info_key_request",
    "info_update",
    "profile_key",
    "group_profile_key",
    "member_leave",
    "member_leave_signed",
    "history_change",
    "history_sync",
    "history_sync_request",
    "report_key",
    "report_key_request",
    "device_list_alert",
];

const GROUP_LEVEL_TYPES: [&str; 2] = ["history_sync", "history_sync_request"];
const V1_KEYS: [&str; 6] = [
    "v",
    "type",
    "conversation_id",
    "sender_device_id",
    "action_id",
    "body",
];

/// The routing context an envelope supplies and the payload repeats.
#[derive(Debug, Clone, Copy)]
pub struct Context<'a> {
    pub conversation_id: &'a str,
    pub sender_device_id: &'a str,
    pub action_id: &'a str,
}

impl Context<'_> {
    /// `AppPayloadCodec.validateContext`: each ID 1 to 128 UTF-16 units.
    pub fn validate(&self) -> Result<(), SdkError> {
        for id in [self.conversation_id, self.sender_device_id, self.action_id] {
            let units = id.encode_utf16().count();
            if units == 0 || units > MAX_ID {
                return Err(SdkError::InvalidArgument(
                    "invalid application payload context",
                ));
            }
        }
        Ok(())
    }
}

/// A validated text-family payload.
#[derive(Debug, Clone, PartialEq)]
pub struct Decoded {
    pub kind: TextType,
    pub body: Map<String, Value>,
    pub channel_id: Option<String>,
    /// The sender's signed expiry (v2 only), epoch milliseconds.
    pub expires_at_ms: Option<i64>,
    pub hidden: bool,
}

impl Decoded {
    /// The message text of a `text`, `reply` or `edit`.
    pub fn text(&self) -> Option<&str> {
        self.body.get("text").and_then(Value::as_str)
    }
}

/// What a decrypted payload is. Classification is total: it never fails.
#[derive(Debug, Clone, PartialEq)]
pub enum Outcome {
    /// A text-family payload, fully validated.
    Decoded(Decoded),
    /// A type the app knows and this SDK does not handle (D139 scope). Its
    /// context matched; its body was not validated.
    Unhandled { wire_type: String, hidden: bool },
    /// Authentic but newer than, or unknown to, this codec. Kept as the
    /// inner JSON for a later version, like the app's unsupported rows.
    Unsupported { raw_json: String, hidden: bool },
    /// Broken framing, JSON or context, or a text-family body that fails
    /// validation.
    Invalid,
}

/// The length a sender pads an inner JSON of `inner` bytes to
/// (`vapPaddedLength`, D146): at least 1024 bytes, and above that the Padmé
/// length of header and JSON, rounded up to 256. The app follows the same
/// rule; both read `testing/vectors/vap-padding-v1.json`.
pub fn framed_length(inner: usize) -> Result<usize, SdkError> {
    if inner > MAX_PAYLOAD_BYTES - HEADER {
        return Err(SdkError::InvalidArgument(
            "application payload is too large",
        ));
    }
    let unpadded = HEADER + inner;
    if unpadded <= MIN_PADDED {
        return Ok(MIN_PADDED);
    }
    let exponent = unpadded.ilog2();
    let mask = (1usize << (exponent - exponent.ilog2() - 1)) - 1;
    Ok(((unpadded + mask) & !mask).div_ceil(BUCKET) * BUCKET)
}

/// Frames `inner` and fills the padding with `fill` (random bytes in
/// production; fixed bytes in vector tests).
pub fn frame(inner: &[u8], fill: impl FnOnce(&mut [u8])) -> Result<Vec<u8>, SdkError> {
    let length = framed_length(inner.len())?;
    let mut out = Vec::with_capacity(length);
    out.extend_from_slice(&MAGIC);
    out.extend_from_slice(&(inner.len() as u32).to_be_bytes());
    out.extend_from_slice(inner);
    let unpadded = out.len();
    out.resize(length, 0);
    fill(&mut out[unpadded..]);
    Ok(out)
}

/// Fills `out` from the operating system's random source.
/// Panics if the OS source fails, as `rand_core`'s `OsRng` did: a payload
/// must never go out with predictable padding or nonces.
pub fn random_fill(out: &mut [u8]) {
    getrandom::fill(out).expect("operating system random source failed");
}

/// The inner JSON of a text-family payload, byte for byte what
/// `AppPayloadCodec.encode` writes for the same input: version 1 unless a v2
/// field (`hidden`, `channel_id`, `expires_at`) is set.
pub fn inner_json(
    kind: TextType,
    context: Context<'_>,
    body: &TextBody<'_>,
    expires_at_ms: Option<i64>,
) -> Result<Vec<u8>, SdkError> {
    context.validate()?;
    body.validate(kind)?;
    let version = if expires_at_ms.is_some() { 2 } else { 1 };
    if let Some(ms) = expires_at_ms {
        if ms <= 0 || ms > MAX_EXPIRY_MS {
            return Err(SdkError::InvalidArgument("invalid sender expiry"));
        }
    }
    let s = |text: &str| Value::from(text).to_string();
    let mut out = format!(
        "{{\"v\":{version},\"type\":{},\"conversation_id\":{},\"sender_device_id\":{},\"action_id\":{}",
        s(kind.wire_name()),
        s(context.conversation_id),
        s(context.sender_device_id),
        s(context.action_id),
    );
    if let Some(ms) = expires_at_ms {
        out.push_str(&format!(",\"expires_at\":{ms}"));
    }
    out.push_str(",\"body\":{");
    let fields = body.fields(kind);
    for (index, (key, value)) in fields.iter().enumerate() {
        if index > 0 {
            out.push(',');
        }
        out.push_str(&s(key));
        out.push(':');
        out.push_str(&s(value));
    }
    out.push_str("}}");
    Ok(out.into_bytes())
}

/// Encodes and frames a text-family payload with random padding.
pub fn encode(
    kind: TextType,
    context: Context<'_>,
    body: &TextBody<'_>,
    expires_at_ms: Option<i64>,
) -> Result<Vec<u8>, SdkError> {
    frame(
        &inner_json(kind, context, body, expires_at_ms)?,
        random_fill,
    )
}

/// The fields of a text-family body. Unused fields are ignored for a type.
#[derive(Debug, Clone, Copy, Default)]
pub struct TextBody<'a> {
    pub text: &'a str,
    /// `reply_to_id` of a reply; `message_id` of an edit, delete or reaction.
    pub target: &'a str,
    pub reaction: &'a str,
}

impl TextBody<'_> {
    fn fields(&self, kind: TextType) -> Vec<(&'static str, &str)> {
        match kind {
            TextType::Text => vec![("text", self.text)],
            TextType::Reply => vec![("text", self.text), ("reply_to_id", self.target)],
            TextType::Edit => vec![("message_id", self.target), ("text", self.text)],
            TextType::Delete => vec![("message_id", self.target)],
            TextType::Reaction => vec![("message_id", self.target), ("reaction", self.reaction)],
        }
    }

    fn validate(&self, kind: TextType) -> Result<(), SdkError> {
        let mut body = Map::new();
        for (key, value) in self.fields(kind) {
            body.insert(key.into(), value.into());
        }
        if valid_body(kind, &body, 1) {
            Ok(())
        } else {
            Err(SdkError::InvalidArgument(
                "invalid application payload body",
            ))
        }
    }
}

fn valid_body(kind: TextType, body: &Map<String, Value>, version: i64) -> bool {
    let field = |name: &str, max: usize| {
        body.get(name)
            .and_then(Value::as_str)
            .is_some_and(|text| text.encode_utf16().count() <= max)
    };
    let exact = |n: usize| version >= 2 || body.len() == n;
    match kind {
        TextType::Text => field("text", MAX_TEXT_UTF16) && exact(1),
        TextType::Reply => {
            field("text", MAX_TEXT_UTF16) && field("reply_to_id", MAX_ID) && exact(2)
        }
        TextType::Edit => field("message_id", MAX_ID) && field("text", MAX_TEXT_UTF16) && exact(2),
        TextType::Delete => field("message_id", MAX_ID) && exact(1),
        TextType::Reaction => field("message_id", MAX_ID) && field("reaction", 32) && exact(2),
    }
}

/// `AppPayloadCodec.classify`. `channel_id` and `community_shared` follow the
/// app: channel context is required only in a community's shared group.
pub fn classify(
    padded: &[u8],
    context: Context<'_>,
    channel_id: Option<&str>,
    community_shared: bool,
) -> Outcome {
    if context.validate().is_err()
        || padded.len() < BUCKET
        || padded.len() > MAX_PAYLOAD_BYTES
        || !padded.len().is_multiple_of(BUCKET)
        || padded[..4] != MAGIC
    {
        return Outcome::Invalid;
    }
    let length = u32::from_be_bytes([padded[4], padded[5], padded[6], padded[7]]) as usize;
    if length == 0 || length > padded.len() - HEADER {
        return Outcome::Invalid;
    }
    let Ok(raw_json) = std::str::from_utf8(&padded[HEADER..HEADER + length]) else {
        return Outcome::Invalid;
    };
    let Ok(Value::Object(map)) = serde_json::from_str::<Value>(raw_json) else {
        return Outcome::Invalid;
    };
    // Dart's `is int`: a JSON integer within 64 bits, never `1.0`.
    let Some(version) = map
        .get("v")
        .and_then(|v| v.as_i64().filter(|_| !v.is_f64()))
    else {
        return Outcome::Invalid;
    };
    let type_name = map.get("type").and_then(Value::as_str);
    let channel = map.get("channel_id");
    let channel_ok = if community_shared {
        match channel_id {
            None => channel.is_none() && type_name.is_some_and(|t| GROUP_LEVEL_TYPES.contains(&t)),
            Some(expected) => channel.and_then(Value::as_str) == Some(expected),
        }
    } else {
        channel.is_none()
    };
    if version < 1
        || map.get("conversation_id").and_then(Value::as_str) != Some(context.conversation_id)
        || map.get("sender_device_id").and_then(Value::as_str) != Some(context.sender_device_id)
        || map.get("action_id").and_then(Value::as_str) != Some(context.action_id)
        || type_name.is_none()
        || !map.get("body").is_some_and(Value::is_object)
        || !channel_ok
    {
        return Outcome::Invalid;
    }
    let hidden = map.get("hidden") == Some(&Value::Bool(true));
    if version > MAX_VERSION {
        return Outcome::Unsupported {
            raw_json: raw_json.to_owned(),
            hidden,
        };
    }
    if version == 1
        && (map.len() != V1_KEYS.len() || !map.keys().all(|k| V1_KEYS.contains(&k.as_str())))
    {
        return Outcome::Invalid;
    }
    let type_name = type_name.unwrap_or_default();
    let Some(kind) = TextType::from_wire(type_name) else {
        if OTHER_KNOWN_TYPES.contains(&type_name) {
            return Outcome::Unhandled {
                wire_type: type_name.to_owned(),
                hidden,
            };
        }
        return Outcome::Unsupported {
            raw_json: raw_json.to_owned(),
            hidden,
        };
    };
    let Some(Value::Object(body)) = map.get("body") else {
        return Outcome::Invalid;
    };
    if !valid_body(kind, body, version) {
        return Outcome::Invalid;
    }
    let expires_at_ms = if version >= 2 {
        map.get("expires_at")
            .and_then(|v| v.as_i64().filter(|_| !v.is_f64()))
            .filter(|ms| *ms > 0 && *ms <= MAX_EXPIRY_MS)
    } else {
        None
    };
    Outcome::Decoded(Decoded {
        kind,
        body: body.clone(),
        channel_id: channel.and_then(Value::as_str).map(str::to_owned),
        expires_at_ms,
        hidden,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const CTX: Context<'static> = Context {
        conversation_id: "c",
        sender_device_id: "d",
        action_id: "a",
    };

    #[test]
    fn text_round_trips() {
        let body = TextBody {
            text: "héllo \"x\"\n",
            ..TextBody::default()
        };
        let padded = encode(TextType::Text, CTX, &body, None).unwrap();
        assert_eq!(padded.len(), 1024);
        match classify(&padded, CTX, None, false) {
            Outcome::Decoded(d) => {
                assert_eq!(d.kind, TextType::Text);
                assert_eq!(d.text(), Some(body.text));
            }
            other => panic!("{other:?}"),
        }
    }

    #[test]
    fn context_mismatch_is_invalid() {
        let padded = encode(
            TextType::Text,
            CTX,
            &TextBody {
                text: "x",
                ..Default::default()
            },
            None,
        )
        .unwrap();
        let other = Context {
            conversation_id: "other",
            ..CTX
        };
        assert_eq!(classify(&padded, other, None, false), Outcome::Invalid);
    }

    #[test]
    fn too_long_text_is_refused() {
        let long = "x".repeat(MAX_TEXT_UTF16 + 1);
        let body = TextBody {
            text: &long,
            ..Default::default()
        };
        assert!(inner_json(TextType::Text, CTX, &body, None).is_err());
    }
}
