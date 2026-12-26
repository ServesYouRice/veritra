//! M1: the shared vectors in `sdk/vectors/`. The Dart side checks the same
//! files in `mobile/test/sdk_vectors_test.dart`, so both clients write and
//! read the same bytes.
//!
//! The files are written by this test with `VERITRA_WRITE_SDK_VECTORS=1` and
//! checked by it otherwise. A change to a vector is a wire change: it needs
//! the Dart test to pass on the new file too, and a `docs/crypto.md` entry.

use std::path::PathBuf;

use serde_json::{json, Value};
use veritra_sdk::bundle::{CommitBundle, DeviceRef};
use veritra_sdk::membership::{self, Add, Remove};
use veritra_sdk::payload::{self, Context, Outcome, TextBody, TextType};

fn dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../vectors")
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(text: &str) -> Vec<u8> {
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).unwrap())
        .collect()
}

fn check_or_write(name: &str, generated: Value) {
    let path = dir().join(name);
    let text = serde_json::to_string_pretty(&generated).unwrap() + "\n";
    if std::env::var_os("VERITRA_WRITE_SDK_VECTORS").is_some() {
        std::fs::write(&path, text).unwrap();
        return;
    }
    let stored =
        std::fs::read_to_string(&path).unwrap_or_else(|_| panic!("{} is missing", path.display()));
    assert_eq!(
        serde_json::from_str::<Value>(&stored).unwrap(),
        generated,
        "{name} differs from what this code produces"
    );
}

const CTX: Context<'static> = Context {
    conversation_id: "conv-1",
    sender_device_id: "dev-a",
    action_id: "act-1",
};

/// Frames `inner` with a fixed padding byte, so the vector is stable.
fn framed(inner: &str) -> Vec<u8> {
    payload::frame(inner.as_bytes(), |pad| pad.fill(0xa5)).unwrap()
}

/// The sender's padding rule, shared with the app (D146).
#[test]
fn vap_padding_vector() {
    let path =
        PathBuf::from(env!("CARGO_MANIFEST_DIR")).join("../../testing/vectors/vap-padding-v1.json");
    let vector: Value = serde_json::from_str(&std::fs::read_to_string(path).unwrap()).unwrap();
    for case in vector["cases"].as_array().unwrap() {
        let inner = case["inner_bytes"].as_u64().unwrap() as usize;
        assert_eq!(
            payload::framed_length(inner).unwrap() as u64,
            case["framed_bytes"].as_u64().unwrap(),
            "{inner}"
        );
    }
    let too_large = vector["too_large_inner_bytes"].as_u64().unwrap() as usize;
    assert!(payload::framed_length(too_large).is_err());
    let lengths: std::collections::BTreeSet<_> = (1..too_large)
        .map(|inner| {
            let length = payload::framed_length(inner).unwrap();
            assert!(length >= inner + 8 && length.is_multiple_of(256) && length <= 65536);
            length
        })
        .collect();
    assert_eq!(
        lengths.len() as u64,
        vector["distinct_lengths"].as_u64().unwrap()
    );
}

/// A payload padded by the older rule (the next 256-byte step) still reads.
#[test]
fn older_padding_still_reads() {
    let inner = payload::inner_json(
        TextType::Text,
        CTX,
        &TextBody {
            text: "hello",
            ..Default::default()
        },
        None,
    )
    .unwrap();
    let mut old = payload::frame(&inner, |pad| pad.fill(0)).unwrap();
    old.truncate((8 + inner.len()).div_ceil(256) * 256);
    assert_eq!(old.len(), 256);
    assert!(matches!(
        payload::classify(&old, CTX, None, false),
        Outcome::Decoded(_)
    ));
}

#[test]
fn vap1_vectors() {
    let long_text = "x".repeat(300);
    let encode_cases = [
        (
            "text",
            TextType::Text,
            TextBody {
                text: "hello",
                ..Default::default()
            },
        ),
        (
            "text_escapes",
            TextType::Text,
            TextBody {
                text: "a\"b\\c\n\t\u{1}/é😀",
                ..Default::default()
            },
        ),
        (
            "text_two_buckets",
            TextType::Text,
            TextBody {
                text: &long_text,
                ..Default::default()
            },
        ),
        (
            "reply",
            TextType::Reply,
            TextBody {
                text: "re",
                target: "dev-b:act-0",
                ..Default::default()
            },
        ),
        (
            "edit",
            TextType::Edit,
            TextBody {
                text: "new",
                target: "dev-a:act-0",
                ..Default::default()
            },
        ),
        (
            "delete",
            TextType::Delete,
            TextBody {
                target: "dev-a:act-0",
                ..Default::default()
            },
        ),
        (
            "reaction",
            TextType::Reaction,
            TextBody {
                target: "dev-b:act-0",
                reaction: "👍",
                ..Default::default()
            },
        ),
    ];
    let mut encode = Vec::new();
    for (name, kind, body) in encode_cases {
        let inner = payload::inner_json(kind, CTX, &body, None).unwrap();
        encode.push(json!({
            "name": name,
            "type": kind.wire_name(),
            "text": body.text,
            "target": body.target,
            "reaction": body.reaction,
            "inner_json": String::from_utf8(inner.clone()).unwrap(),
            "framed_length": payload::framed_length(inner.len()).unwrap(),
        }));
        // What this side writes, it reads back.
        let padded = payload::frame(&inner, |pad| pad.fill(0)).unwrap();
        assert!(matches!(
            payload::classify(&padded, CTX, None, false),
            Outcome::Decoded(_)
        ));
    }

    let ctx_json = |c: &str, d: &str, a: &str| json!({"conversation_id": c, "sender_device_id": d, "action_id": a});
    let base = r#"{"v":1,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","body":{"text":"hi"}}"#;
    let mut short_length = framed(base);
    short_length[4..8].copy_from_slice(&0u32.to_be_bytes());
    let mut over_length = framed(base);
    over_length[4..8].copy_from_slice(&1100u32.to_be_bytes());
    let mut bad_magic = framed(base);
    bad_magic[3] = b'2';
    let mut bad_utf8 = framed(base);
    bad_utf8[8 + 60] = 0xff;
    let mut unpadded = framed(base);
    unpadded.truncate(255);

    let classify_cases: Vec<(&str, Vec<u8>, Value)> = vec![
        (
            "v1_text",
            framed(base),
            json!({"outcome": "decoded", "type": "text", "text": "hi"}),
        ),
        (
            "v2_text_with_expiry_and_frank",
            framed(
                r#"{"v":2,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","expires_at":1893456000000,"body":{"text":"hi","entities":[]},"frank":{"k":"AAAA"}}"#,
            ),
            json!({"outcome": "decoded", "type": "text", "text": "hi", "expires_at_ms": 1893456000000i64}),
        ),
        (
            "v2_expiry_out_of_range_is_absent",
            framed(
                r#"{"v":2,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","expires_at":253402300799001,"body":{"text":"hi"}}"#,
            ),
            json!({"outcome": "decoded", "type": "text", "text": "hi"}),
        ),
        (
            "v2_reply",
            framed(
                r#"{"v":2,"type":"reply","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","body":{"text":"re","reply_to_id":"dev-b:act-0"}}"#,
            ),
            json!({"outcome": "decoded", "type": "reply", "text": "re"}),
        ),
        (
            "v1_extra_key",
            framed(
                r#"{"v":1,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","body":{"text":"hi"},"x":1}"#,
            ),
            json!({"outcome": "invalid"}),
        ),
        (
            "v1_extra_body_key",
            framed(
                r#"{"v":1,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","body":{"text":"hi","x":1}}"#,
            ),
            json!({"outcome": "invalid"}),
        ),
        (
            "v1_float_version",
            framed(
                r#"{"v":1.0,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","body":{"text":"hi"}}"#,
            ),
            json!({"outcome": "invalid"}),
        ),
        (
            "text_not_a_string",
            framed(
                r#"{"v":1,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","body":{"text":5}}"#,
            ),
            json!({"outcome": "invalid"}),
        ),
        (
            "v3_unsupported",
            framed(
                r#"{"v":3,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","hidden":true,"body":{}}"#,
            ),
            json!({"outcome": "unsupported", "hidden": true}),
        ),
        (
            "unknown_type_unsupported",
            framed(
                r#"{"v":2,"type":"sticker","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","body":{}}"#,
            ),
            json!({"outcome": "unsupported", "hidden": false}),
        ),
        (
            "channel_outside_community",
            framed(
                r#"{"v":2,"type":"text","conversation_id":"conv-1","sender_device_id":"dev-a","action_id":"act-1","channel_id":"ch","body":{"text":"hi"}}"#,
            ),
            json!({"outcome": "invalid"}),
        ),
        (
            "wrong_conversation",
            framed(base),
            json!({"outcome": "invalid", "context": ctx_json("conv-2", "dev-a", "act-1")}),
        ),
        (
            "wrong_sender",
            framed(base),
            json!({"outcome": "invalid", "context": ctx_json("conv-1", "dev-b", "act-1")}),
        ),
        (
            "wrong_action",
            framed(base),
            json!({"outcome": "invalid", "context": ctx_json("conv-1", "dev-a", "act-2")}),
        ),
        ("zero_length", short_length, json!({"outcome": "invalid"})),
        (
            "length_past_end",
            over_length,
            json!({"outcome": "invalid"}),
        ),
        ("bad_magic", bad_magic, json!({"outcome": "invalid"})),
        ("bad_utf8", bad_utf8, json!({"outcome": "invalid"})),
        ("not_a_bucket", unpadded, json!({"outcome": "invalid"})),
    ];
    let mut classify = Vec::new();
    for (name, padded, mut expected) in classify_cases {
        let context = expected
            .as_object_mut()
            .unwrap()
            .remove("context")
            .unwrap_or_else(|| ctx_json("conv-1", "dev-a", "act-1"));
        let ctx = Context {
            conversation_id: context["conversation_id"].as_str().unwrap(),
            sender_device_id: context["sender_device_id"].as_str().unwrap(),
            action_id: context["action_id"].as_str().unwrap(),
        };
        let got = match payload::classify(&padded, ctx, None, false) {
            Outcome::Decoded(d) => {
                let mut v =
                    json!({"outcome": "decoded", "type": d.kind.wire_name(), "text": d.text()});
                if let Some(ms) = d.expires_at_ms {
                    v["expires_at_ms"] = ms.into();
                }
                v
            }
            Outcome::Unsupported { hidden, .. } => {
                json!({"outcome": "unsupported", "hidden": hidden})
            }
            Outcome::Unhandled { .. } => json!({"outcome": "unhandled"}),
            Outcome::Invalid => json!({"outcome": "invalid"}),
        };
        assert_eq!(got, expected, "classify case {name}");
        classify.push(json!({"name": name, "context": context, "padded_hex": hex(&padded), "expected": expected}));
    }

    check_or_write(
        "vap1-v1.json",
        json!({
            "description": "VAP1 application payloads (docs/sdk.md M1). encode: inner JSON and framed length for each text-family input; the padding is random and not part of the vector. classify: framed bytes and the outcome both clients must reach (decoded, unsupported or invalid; no channel, not a community group).",
            "context": ctx_json("conv-1", "dev-a", "act-1"),
            "encode": encode,
            "classify": classify,
        }),
    );
}

#[test]
fn commit_bundle_vectors() {
    let alice = DeviceRef {
        account_id: "acct-a".into(),
        device_id: "dev-a".into(),
    };
    let bob = DeviceRef {
        account_id: "acct-b".into(),
        device_id: "dev-b".into(),
    };
    let cases = [
        (
            "new_group_alone",
            CommitBundle {
                epoch: 0,
                ..Default::default()
            },
        ),
        (
            "add_one",
            CommitBundle {
                epoch: 1,
                commit: vec![1, 2, 3, 250],
                welcome: vec![9, 8, 7],
                added: vec![bob.clone()],
                ..Default::default()
            },
        ),
        (
            "remove_revoked",
            CommitBundle {
                epoch: 7,
                commit: vec![0xff; 5],
                removed: vec![alice.clone()],
                revocation_device_id: Some("dev-a".into()),
                ..Default::default()
            },
        ),
        (
            "self_update",
            CommitBundle {
                epoch: 12,
                commit: vec![42],
                ..Default::default()
            },
        ),
        (
            "role_change",
            CommitBundle {
                epoch: 3,
                commit: vec![1],
                role_change: true,
                ..Default::default()
            },
        ),
        (
            "add_and_remove",
            CommitBundle {
                epoch: 2,
                commit: vec![5; 4],
                welcome: vec![6; 2],
                added: vec![bob],
                removed: vec![alice],
                ..Default::default()
            },
        ),
    ];
    let mut out = Vec::new();
    for (name, bundle) in cases {
        let encoded = bundle.encode();
        assert_eq!(CommitBundle::decode(&encoded).unwrap(), bundle, "{name}");
        out.push(json!({
            "name": name,
            "encoded": String::from_utf8(encoded).unwrap(),
            "request_json": bundle.to_request_json("idem-1"),
            "update_only": bundle.is_update_only(),
        }));
    }
    let rejects = [
        r#"[]"#,
        r#"{"version":2,"epoch":1}"#,
        r#"{"version":1}"#,
        r#"{"version":1,"epoch":1.5}"#,
        r#"{"version":1,"epoch":"1"}"#,
    ];
    for reject in rejects {
        assert!(CommitBundle::decode(reject.as_bytes()).is_err(), "{reject}");
    }
    check_or_write(
        "commit-bundle-v1.json",
        json!({
            "description": "D28 commit bundles (docs/sdk.md M1): the outbox encoding byte for byte, the request JSON for idempotency key idem-1, and inputs both decoders refuse.",
            "bundles": out,
            "rejects": rejects,
        }),
    );
}

#[test]
fn membership_change_vectors() {
    let add = |kp: &[u8], account: &str, device: &str, key: Option<[u8; 2592]>| Add {
        key_package: kp.to_vec(),
        account_id: account.into(),
        device_id: device.into(),
        signing_key: key,
    };
    let remove = |account: &str, device: &str| Remove {
        account_id: account.into(),
        device_id: device.into(),
    };
    let cases: Vec<(&str, u8, Vec<Add>, Vec<Remove>)> = vec![
        (
            "one_add_v1",
            1,
            vec![add(&[1, 2, 3], "acct-b", "dev-b", None)],
            vec![],
        ),
        ("one_remove_v1", 1, vec![], vec![remove("acct-a", "dev-a")]),
        (
            "adds_and_removes_v1",
            1,
            vec![
                add(&[1], "acct-b", "dev-b", None),
                add(&[2, 2], "acct-c", "dev-c", None),
            ],
            vec![remove("acct-a", "dev-a")],
        ),
        (
            "keyed_add_v3",
            3,
            vec![add(&[1, 2, 3], "acct-b", "dev-b", Some([0x11; 2592]))],
            vec![remove("acct-a", "dev-a")],
        ),
        (
            "remove_only_v3",
            3,
            vec![],
            vec![remove("acct-a", "dev-a"), remove("acct-c", "dev-c")],
        ),
    ];
    let mut out = Vec::new();
    for (name, version, adds, removes) in cases {
        let bytes = if version == 1 {
            membership::encode(&adds, &removes).unwrap()
        } else {
            membership::encode_keyed(&adds, &removes, false).unwrap()
        };
        out.push(json!({
            "name": name,
            "version": version,
            "adds": adds.iter().map(|a| json!({
                "key_package_hex": hex(&a.key_package),
                "account_id": a.account_id,
                "device_id": a.device_id,
                "signing_key_hex": a.signing_key.map(|k| hex(&k)),
            })).collect::<Vec<_>>(),
            "removes": removes.iter().map(|r| json!({"account_id": r.account_id, "device_id": r.device_id})).collect::<Vec<_>>(),
            "encoded_hex": hex(&bytes),
        }));
        assert_eq!(unhex(&hex(&bytes)), bytes);
    }
    check_or_write(
        "membership-changes-v2.json",
        json!({
            "description": "Membership change lists of pm_crypto_group_stage_commit (docs/sdk.md M1): version 1 without signing keys, version 3 (L1 keyed list, D145) with a 2592-byte ML-DSA-87 key per add. empty_hex is the self-update list.",
            "empty_hex": hex(&membership::EMPTY_CHANGES),
            "cases": out,
        }),
    );
}
