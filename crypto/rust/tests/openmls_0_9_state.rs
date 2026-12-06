//! State, wire messages and exporter outputs written by the OpenMLS 0.9.2
//! build keep working under this build (`tests/fixtures/openmls-0.9`,
//! README there). Two devices restore their format-4 records, read the
//! 0.9 messages they had not read yet, merge a 0.9 staged commit, derive
//! the same C7 and B6 exporter outputs 0.9 derived, and then go on
//! exchanging messages and commits with each other and with a new device.

use openmls::prelude::{KeyPackageIn, MlsGroup, MlsMessageIn, ProtocolVersion};
use openmls_rust_crypto::OpenMlsRustCrypto;
use openmls_traits::OpenMlsProvider as _;
use private_messenger_crypto::mls::{MemberAdd, MemberIdentity, MlsDevice, RestoreLoader};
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
const P: (&[u8], &[u8]) = (b"acct_fx09p", b"dev_p");
const N: (&[u8], &[u8]) = (b"acct_fx10n", b"dev_n");
const CALL: &[u8] = b"call_fx09";

fn manifest() -> serde_json::Value {
    serde_json::from_str(MANIFEST).unwrap()
}

fn expected(key: &str) -> String {
    manifest()["expected"][key].as_str().unwrap().to_owned()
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

fn restore(identity: (&[u8], &[u8]), key: u8, records: &[u8]) -> MlsDevice {
    let items = items(records);
    let mut loader = RestoreLoader::begin(identity.0, identity.1, &[key; 32], 1, items[0]).unwrap();
    assert_eq!(loader.generation(), 1);
    for record in &items[1..] {
        loader.add(record).unwrap();
    }
    let (device, generation) = loader.finish().unwrap();
    assert_eq!(generation, 1);
    device
}

fn send(
    from: &MlsDevice,
    from_identity: (&[u8], &[u8]),
    group: &mut MlsGroup,
    to: &mut [(&MlsDevice, &mut MlsGroup)],
    text: &[u8],
) {
    let message = from.encrypt(group, text).unwrap();
    for (device, group) in to.iter_mut() {
        assert_eq!(
            device
                .decrypt(group, &message, from_identity.0, from_identity.1)
                .unwrap(),
            text
        );
    }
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
fn key_packages_advertise_what_0_9_advertised() {
    let crypto = OpenMlsRustCrypto::default();
    let old = KeyPackageIn::tls_deserialize_exact(UNCLAIMED)
        .unwrap()
        .validate(crypto.crypto(), ProtocolVersion::Mls10)
        .unwrap();
    let device = MlsDevice::new(N.0, N.1).unwrap();
    let new = KeyPackageIn::tls_deserialize_exact(device.create_key_package().unwrap())
        .unwrap()
        .validate(crypto.crypto(), ProtocolVersion::Mls10)
        .unwrap();
    // The capabilities are byte-identical; so is the padded size (L2-1).
    assert_eq!(
        new.leaf_node()
            .capabilities()
            .tls_serialize_detached()
            .unwrap(),
        old.leaf_node()
            .capabilities()
            .tls_serialize_detached()
            .unwrap()
    );
    assert_eq!(new.tls_serialize_detached().unwrap().len(), UNCLAIMED.len());
}

#[test]
fn state_sealed_by_0_9_restores_and_keeps_working() {
    let manifest = manifest();
    let s = restore(S, 0x75, S_RECORDS);
    let q = restore(Q, 0x76, Q_RECORDS);
    assert_eq!(
        hex(s.signing_public_key()),
        manifest["s"]["signing_public_key"]
    );
    assert_eq!(
        hex(q.signing_public_key()),
        manifest["q"]["signing_public_key"]
    );
    assert_eq!(
        hex(&s.l2_frank_public_key()),
        manifest["s"]["frank_public_key"]
    );
    assert_eq!(
        hex(&q.l2_frank_public_key()),
        manifest["q"]["frank_public_key"]
    );

    // conv_alpha: S reads P's pending message, then Q's removal of P. The C7
    // root S derives under 0.10 is the one Q derived under 0.9.
    let mut s_alpha = s.load_group(b"conv_alpha").unwrap();
    let mut q_alpha = q.load_group(b"conv_alpha").unwrap();
    assert_eq!(s_alpha.epoch().as_u64(), 1);
    assert_eq!(
        s.decrypt(&mut s_alpha, P_PENDING, P.0, P.1).unwrap(),
        b"fx09-alpha-pending"
    );
    let outcome = s
        .process_commit_with_outcome(&mut s_alpha, REMOVAL)
        .unwrap();
    assert!(outcome.removed_any && !outcome.removed_self);
    assert_eq!(outcome.new_epoch, 2);
    assert_eq!(
        hex(outcome.root.as_ref().unwrap().as_slice()),
        expected("alpha_c7_root_after_removal")
    );
    assert_eq!(
        s.decrypt(&mut s_alpha, Q_AFTER, Q.0, Q.1).unwrap(),
        b"fx09-alpha-after-removal"
    );
    send(
        &s,
        S,
        &mut s_alpha,
        &mut [(&q, &mut q_alpha)],
        b"fx10-alpha-1",
    );
    send(
        &q,
        Q,
        &mut q_alpha,
        &mut [(&s, &mut s_alpha)],
        b"fx10-alpha-2",
    );
    // A self-update under 0.10 in the restored group.
    s.stage_self_update(&mut s_alpha)
        .map(|staged| {
            s.merge_pending_commit(&mut s_alpha).unwrap();
            q.process_commit(&mut q_alpha, &staged.commit).unwrap();
        })
        .unwrap();
    send(
        &q,
        Q,
        &mut q_alpha,
        &mut [(&s, &mut s_alpha)],
        b"fx10-alpha-3",
    );

    // A device made under 0.10 joins the 0.9 group: its Welcome carries the
    // 0.9 leaves, which it validates.
    let n = MlsDevice::new(N.0, N.1).unwrap();
    let staged = q
        .stage_membership_commit(
            &mut q_alpha,
            &[add(&n.create_key_package().unwrap(), N)],
            &[],
        )
        .unwrap();
    q.merge_pending_commit(&mut q_alpha).unwrap();
    s.process_commit(&mut s_alpha, &staged.commit).unwrap();
    let mut n_alpha = n.join_group(b"conv_alpha", &staged.welcome).unwrap();
    send(
        &n,
        N,
        &mut n_alpha,
        &mut [(&s, &mut s_alpha), (&q, &mut q_alpha)],
        b"fx10-alpha-from-n",
    );
    // A removal under 0.10: the committer and the receiver agree on the root.
    let staged = s
        .stage_membership_commit(
            &mut s_alpha,
            &[],
            &[MemberIdentity {
                account_id: N.0,
                device_id: N.1,
            }],
        )
        .unwrap();
    let mine = s.merge_pending_commit_with_outcome(&mut s_alpha).unwrap();
    let theirs = q
        .process_commit_with_outcome(&mut q_alpha, &staged.commit)
        .unwrap();
    assert_eq!(
        mine.root.as_ref().unwrap().as_slice(),
        theirs.root.as_ref().unwrap().as_slice()
    );

    // conv_beta: S merges the commit it staged under 0.9; Q applies it.
    let mut s_beta = s.load_group(b"conv_beta").unwrap();
    let mut q_beta = q.load_group(b"conv_beta").unwrap();
    assert!(s.has_pending_commit(&s_beta));
    s.merge_pending_commit(&mut s_beta).unwrap();
    q.process_commit(&mut q_beta, BETA_UPDATE).unwrap();
    send(&s, S, &mut s_beta, &mut [(&q, &mut q_beta)], b"fx10-beta-1");
    send(&q, Q, &mut q_beta, &mut [(&s, &mut s_beta)], b"fx10-beta-2");

    // conv_delta: the C4 record and roster read as 0.9 wrote them.
    let s_delta = s.load_group(b"conv_delta").unwrap();
    let q_delta = q.load_group(b"conv_delta").unwrap();
    for (device, group) in [(&s, &s_delta), (&q, &q_delta)] {
        let (record, roster) = device.role_state(group).unwrap();
        assert_eq!(hex(&record.unwrap()), expected("delta_record_hex"));
        let roster: Vec<String> = roster
            .into_iter()
            .map(|account| String::from_utf8(account).unwrap())
            .collect();
        assert_eq!(roster, ["acct_fx09q", "acct_fx09s"]);
    }

    // The B6 call group: the media keys are the ones 0.9 derived.
    let s_call = s.load_group(b"grp_call_fx09").unwrap();
    let q_call = q.load_group(b"grp_call_fx09").unwrap();
    assert_eq!(s_call.epoch().as_u64(), 1);
    for (device, group) in [(&s, &s_call), (&q, &q_call)] {
        let s0 = device.b6_media_key(group, CALL, S.0, S.1, 0).unwrap();
        let q1 = device.b6_media_key(group, CALL, Q.0, Q.1, 1).unwrap();
        assert_eq!(hex(s0.as_slice()), expected("b6_key_s_stream0"));
        assert_eq!(hex(q1.as_slice()), expected("b6_key_q_stream1"));
    }

    // S's unclaimed 0.9 key package: the new device adds S with it, and S
    // opens the Welcome with the private key it stored under 0.9.
    let mut n_gamma = n.create_group(b"conv_gamma").unwrap();
    let staged = n
        .stage_membership_commit(&mut n_gamma, &[add(UNCLAIMED, S)], &[])
        .unwrap();
    n.merge_pending_commit(&mut n_gamma).unwrap();
    let mut s_gamma = s.join_group(b"conv_gamma", &staged.welcome).unwrap();
    send(
        &s,
        S,
        &mut s_gamma,
        &mut [(&n, &mut n_gamma)],
        b"fx10-gamma-1",
    );
    send(
        &n,
        N,
        &mut n_gamma,
        &mut [(&s, &mut s_gamma)],
        b"fx10-gamma-2",
    );

    // Sealed again under 0.10 and restored, the groups still work.
    let mut s = s;
    let set = s.seal_changes(&[0x75; 32], 2).unwrap();
    let mut loader = RestoreLoader::begin(S.0, S.1, &[0x75; 32], 2, &set.root).unwrap();
    let mut stored: Vec<Vec<u8>> = items(S_RECORDS)[1..].iter().map(|r| r.to_vec()).collect();
    // Unchanged records keep their 0.9 bytes; changed ones replace them.
    for change in &set.changes {
        stored.retain(|record| !same_owner(record, change.kind, &change.id));
        if let Some(sealed) = &change.sealed {
            stored.push(sealed.clone());
        }
    }
    for record in &stored {
        loader.add(record).unwrap();
    }
    let (again, _) = loader.finish().unwrap();
    let mut again_alpha = again.load_group(b"conv_alpha").unwrap();
    send(
        &q,
        Q,
        &mut q_alpha,
        &mut [(&again, &mut again_alpha)],
        b"fx10-after-reseal",
    );
    send(
        &again,
        S,
        &mut again_alpha,
        &mut [(&q, &mut q_alpha)],
        b"fx10-after-reseal-2",
    );
}

/// Whether a sealed format-4 record belongs to `(kind, id)`: the header is
/// `magic(8) || u16 version || u8 kind || u64 generation || lp16 account
/// || lp16 device || lp16 id || nonce`.
fn same_owner(record: &[u8], kind: u8, id: &[u8]) -> bool {
    let mut at = 8 + 2;
    let record_kind = record[at];
    at += 1 + 8;
    for _ in 0..2 {
        let len = u16::from_be_bytes([record[at], record[at + 1]]) as usize;
        at += 2 + len;
    }
    let len = u16::from_be_bytes([record[at], record[at + 1]]) as usize;
    record_kind == kind && &record[at + 2..at + 2 + len] == id
}
