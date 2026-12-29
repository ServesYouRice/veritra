//! The owner key of a bot's list and its retirement (change 8, ABI 30).

use super::*;
use ed25519_dalek::{Signer as _, SigningKey};
use openmls_traits::signatures::Signer as _;
use serde_json::{json, Value};

/// `testing/vectors/l1-owner-key-v1.json`: the owner key and change 8. Rust
/// writes it (`cargo test --lib l1::owner_tests::print_vector -- --ignored
/// --nocapture`) and checks it; the Go server (`internal/devicelist`) and
/// the app's native checks (`mobile/test/l1_owner_key_test.dart`) read it.
const VECTOR: &str = include_str!("../../../testing/vectors/l1-owner-key-v1.json");

const ACCOUNT: &[u8] = b"acct_00112233445566778899aabbccddeeff";
const OWNER: [u8; 32] = [0x71; 32];
const OTHER_OWNER: [u8; 32] = [0x72; 32];
const T0: u64 = 1_796_000_000_000;

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|byte| format!("{byte:02x}")).collect()
}

fn unhex(value: &Value) -> Vec<u8> {
    let text = value.as_str().expect("hex string");
    (0..text.len())
        .step_by(2)
        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).expect("hex"))
        .collect()
}

fn pair(id: &[u8], seed: u8) -> Pair {
    Pair {
        device_id: id.to_vec(),
        signing_key: crate::device_sig::signer_from_seed(&[seed; 32])
            .public()
            .try_into()
            .unwrap(),
    }
}

const BOT: (&[u8], u8) = (b"dev_a0a0a0a0a0a0a0a0", 0x11);
const SECOND: (&[u8], u8) = (b"dev_b1b1b1b1b1b1b1b1", 0x22);

fn body(
    change: Change,
    prev: Option<&Statement>,
    entries: Vec<Pair>,
    owner: Option<[u8; 32]>,
) -> Body {
    let version = prev.map_or(1, |prev| prev.body.version + 1);
    Body {
        account_id: ACCOUNT.to_vec(),
        version,
        prev_hash: prev.map_or([0; 32], Statement::list_hash),
        created_at_ms: T0 + version,
        change,
        entries,
        recovery_key: None,
        owner_key: owner,
        frank_keys: Vec::new(),
    }
}

fn by_device(body: &Body, device: (&[u8], u8)) -> Statement {
    let bytes = encode_body(body).unwrap();
    let signer = Signer::Device(device.0.to_vec());
    let signature = crate::device_sig::signer_from_seed(&[device.1; 32])
        .sign(&signed_message(&bytes, &signer).unwrap())
        .unwrap();
    parse_statement(&assemble_statement(&bytes, &signer, &signature).unwrap()).unwrap()
}

fn by_seed(body: &Body, signer: &Signer, seed: &[u8; 32]) -> Statement {
    let bytes = encode_body(body).unwrap();
    let signature = SigningKey::from_bytes(seed).sign(&signed_message(&bytes, signer).unwrap());
    parse_statement(&assemble_statement(&bytes, signer, &signature.to_bytes()).unwrap()).unwrap()
}

fn genesis(owner: Option<[u8; 32]>) -> Statement {
    by_device(
        &body(Change::Genesis, None, vec![pair(BOT.0, BOT.1)], owner),
        BOT,
    )
}

fn retired(prev: &[Statement]) -> Statement {
    let bytes = sign_retirement(ACCOUNT, prev, &OWNER, T0 + prev.len() as u64 + 1).unwrap();
    parse_statement(&bytes).unwrap()
}

struct Refused {
    name: &'static str,
    prev: Option<Vec<u8>>,
    statement: Vec<u8>,
    error: L1Error,
}

fn refused() -> Vec<Refused> {
    let owner = Some(owner_public(&OWNER));
    let v1 = genesis(owner);
    let end = retired(std::slice::from_ref(&v1));
    let mut out = Vec::new();
    let mut case = |name, prev: Option<&Statement>, statement: &[u8], error| {
        out.push(Refused {
            name,
            prev: prev.map(|prev| prev.raw().to_vec()),
            statement: statement.to_vec(),
            error,
        });
    };
    let retire = body(Change::Retire, Some(&v1), vec![], owner);
    let bad = by_seed(&retire, &Signer::Owner, &OTHER_OWNER);
    case(
        "retire_by_another_owner_key",
        Some(&v1),
        bad.raw(),
        L1Error::Signature,
    );
    let bad = by_device(&retire, BOT);
    case("retire_by_the_bot", Some(&v1), bad.raw(), L1Error::Rule);
    let bad = by_seed(&retire, &Signer::Recovery, &OWNER);
    case(
        "retire_as_recovery_signer",
        Some(&v1),
        bad.raw(),
        L1Error::Rule,
    );

    let plain = genesis(None);
    let bad = by_seed(
        &body(Change::Retire, Some(&plain), vec![], owner),
        &Signer::Owner,
        &OWNER,
    );
    case(
        "retire_a_list_with_no_owner_key",
        Some(&plain),
        bad.raw(),
        L1Error::Rule,
    );
    let bad = by_seed(
        &body(Change::Retire, Some(&v1), vec![], None),
        &Signer::Owner,
        &OWNER,
    );
    case(
        "retire_that_drops_the_owner_key",
        Some(&v1),
        bad.raw(),
        L1Error::Rule,
    );

    // The bot's own key can neither replace nor drop the owner key, nor put
    // a recovery key in its place.
    let two = vec![pair(BOT.0, BOT.1), pair(SECOND.0, SECOND.1)];
    let bad = by_device(&body(Change::Add, Some(&v1), two.clone(), None), BOT);
    case(
        "add_that_drops_the_owner_key",
        Some(&v1),
        bad.raw(),
        L1Error::Rule,
    );
    let other = Some(owner_public(&OTHER_OWNER));
    let bad = by_device(&body(Change::Add, Some(&v1), two.clone(), other), BOT);
    case(
        "add_that_replaces_the_owner_key",
        Some(&v1),
        bad.raw(),
        L1Error::Rule,
    );
    let mut swap = body(
        Change::RecoveryKey,
        Some(&v1),
        vec![pair(BOT.0, BOT.1)],
        None,
    );
    swap.recovery_key = other;
    let bad = by_device(&swap, BOT);
    case(
        "recovery_key_in_place_of_the_owner_key",
        Some(&v1),
        bad.raw(),
        L1Error::Rule,
    );
    let bad = by_device(
        &body(
            Change::RecoveryKey,
            Some(&v1),
            vec![pair(BOT.0, BOT.1)],
            other,
        ),
        BOT,
    );
    case(
        "owner_key_change_as_change_5",
        Some(&v1),
        bad.raw(),
        L1Error::Rule,
    );
    let bad = by_seed(
        &body(
            Change::Recovery,
            Some(&v1),
            vec![pair(SECOND.0, SECOND.1)],
            owner,
        ),
        &Signer::Owner,
        &OWNER,
    );
    case(
        "recovery_by_the_owner_key",
        Some(&v1),
        bad.raw(),
        L1Error::Rule,
    );

    // Nothing follows a retirement, whoever signs.
    let bad = by_device(
        &body(Change::Add, Some(&end), vec![pair(BOT.0, BOT.1)], owner),
        BOT,
    );
    case(
        "the_bot_returns_after_retirement",
        Some(&end),
        bad.raw(),
        L1Error::Rule,
    );
    let bad = by_seed(
        &body(Change::Retire, Some(&end), vec![], owner),
        &Signer::Owner,
        &OWNER,
    );
    case("a_second_retirement", Some(&end), bad.raw(), L1Error::Rule);
    let bad = by_seed(
        &body(
            Change::Recovery,
            Some(&end),
            vec![pair(SECOND.0, SECOND.1)],
            owner,
        ),
        &Signer::Recovery,
        &OWNER,
    );
    case(
        "recovery_after_retirement",
        Some(&end),
        bad.raw(),
        L1Error::Rule,
    );

    let bad = by_device(
        &body(
            Change::MigrationGenesis,
            None,
            vec![pair(BOT.0, BOT.1)],
            owner,
        ),
        BOT,
    );
    case(
        "migration_genesis_with_an_owner_key",
        None,
        bad.raw(),
        L1Error::Rule,
    );

    // Shapes. The change byte follows magic, format, account, version, hash
    // and time; the entry count follows it.
    let change_at = 4 + 1 + 2 + ACCOUNT.len() + 8 + 32 + 8;
    let mut bytes = v1.raw().to_vec();
    let kind_at = v1.body_bytes().len() - 1 - 32 - 1;
    assert_eq!(bytes[kind_at], KEY_KIND_OWNER);
    bytes[kind_at] = KEY_KIND_OWNER + 1;
    case("unknown_key_kind", None, &bytes, L1Error::Malformed);
    let mut bytes = end.raw().to_vec();
    bytes[change_at] = Change::Remove as u8;
    case(
        "no_entries_in_another_change",
        Some(&v1),
        &bytes,
        L1Error::Malformed,
    );
    let mut bytes = by_device(&body(Change::Add, Some(&v1), two, owner), BOT)
        .raw()
        .to_vec();
    bytes[change_at] = Change::Retire as u8;
    case("retire_with_entries", Some(&v1), &bytes, L1Error::Malformed);
    let mut bytes = end.body_bytes().to_vec();
    bytes.extend_from_slice(&[SIGNER_OWNER, 0, 1, b'x']);
    bytes.extend_from_slice(&end.signature);
    case(
        "owner_signer_with_an_id",
        Some(&v1),
        &bytes,
        L1Error::Malformed,
    );
    out
}

fn compute() -> Value {
    let v1 = genesis(Some(owner_public(&OWNER)));
    let v2 = by_device(
        &body(
            Change::Add,
            Some(&v1),
            vec![pair(BOT.0, BOT.1), pair(SECOND.0, SECOND.1)],
            Some(owner_public(&OWNER)),
        ),
        BOT,
    );
    let early = retired(std::slice::from_ref(&v1));
    let late = retired(&[v1.clone(), v2.clone()]);
    json!({
        "description": "L1 owner key and retirement (change 8), docs/designs/L1-bot-retirement.md. Generated by crypto/rust/src/l1_owner_tests.rs.",
        "account_id": String::from_utf8(ACCOUNT.to_vec()).unwrap(),
        "owner_seed_hex": hex(&OWNER),
        "owner_public_hex": hex(&owner_public(&OWNER)),
        "genesis_hex": hex(v1.raw()),
        "add_hex": hex(v2.raw()),
        "retire_after_genesis_hex": hex(early.raw()),
        "retire_after_genesis_hash_hex": hex(&early.list_hash()),
        "retire_after_add_hex": hex(late.raw()),
        "refused": refused().iter().map(|case| json!({
            "name": case.name,
            "prev_hex": case.prev.as_deref().map(hex),
            "statement_hex": hex(&case.statement),
            "error": case.error.name(),
        })).collect::<Vec<_>>(),
    })
}

#[test]
#[ignore = "prints the vector file"]
fn print_vector() {
    println!("{}", serde_json::to_string_pretty(&compute()).unwrap());
}

#[test]
fn the_vector_file_is_what_the_code_produces() {
    let file: Value = serde_json::from_str(VECTOR).unwrap();
    assert_eq!(file, compute());
}

#[test]
fn a_retired_chain_verifies_and_lists_nothing() {
    let file: Value = serde_json::from_str(VECTOR).unwrap();
    for chain in [
        vec!["genesis_hex", "retire_after_genesis_hex"],
        vec!["genesis_hex", "add_hex", "retire_after_add_hex"],
    ] {
        let statements: Vec<Statement> = chain
            .iter()
            .map(|name| parse_statement(&unhex(&file[*name])).unwrap())
            .collect();
        let result = check_chain(ACCOUNT, &statements).unwrap();
        assert!(is_retirement(&result.head));
        assert!(result.head.body.entries.is_empty());
        assert!(result
            .pairs
            .iter()
            .all(|listed| listed.removed_version == statements.len() as u64));
        // The summary the app reads: no entries, the owner key kind.
        let summary = encode_summary(&result.head).unwrap();
        let tail = &summary[summary.len() - 35..];
        assert_eq!((tail[0], tail[1], tail[34]), (0, 3, 0));
        assert_eq!(tail[2..34], owner_public(&OWNER));
    }
}

#[test]
fn every_refusal_is_refused_for_its_one_reason() {
    let file: Value = serde_json::from_str(VECTOR).unwrap();
    let cases = file["refused"].as_array().unwrap();
    assert_eq!(cases.len(), 18);
    for case in cases {
        let prev = (!case["prev_hex"].is_null())
            .then(|| parse_statement(&unhex(&case["prev_hex"])).unwrap());
        let got = parse_statement(&unhex(&case["statement_hex"]))
            .and_then(|next| check_step(ACCOUNT, prev.as_ref(), &next, &[]))
            .unwrap_err();
        assert_eq!(got.name(), case["error"], "{}", case["name"]);
    }
}

#[test]
fn the_owner_tool_signs_only_its_own_live_list() {
    let v1 = genesis(Some(owner_public(&OWNER)));
    let chain = std::slice::from_ref(&v1);
    assert_eq!(
        sign_retirement(ACCOUNT, chain, &OTHER_OWNER, T0),
        Err(L1Error::Rule)
    );
    assert_eq!(
        sign_retirement(b"acct_other", chain, &OWNER, T0),
        Err(L1Error::Chain)
    );
    assert_eq!(
        sign_retirement(ACCOUNT, &[genesis(None)], &OWNER, T0),
        Err(L1Error::Rule)
    );
    let end = retired(chain);
    assert_eq!(
        sign_retirement(ACCOUNT, &[v1, end], &OWNER, T0),
        Err(L1Error::Rule)
    );
}
