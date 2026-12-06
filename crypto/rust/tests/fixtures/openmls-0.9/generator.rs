// Archived generator for `tests/fixtures/openmls-0.9`. It ran once, as an
// integration test of the OpenMLS 0.9.2 build (commit 2f7b1082: origin/main
// plus the curve25519-dalek 5.1.0 bump), before the move to OpenMLS
// 0.10.0-rc.1, and is not part of the crate. Do not regenerate the fixture
// with a later build: the check needs state, wire messages and exporter
// outputs written by OpenMLS 0.9.
//
// Historic run (from crypto/rust of that build):
//   VERITRA_OPENMLS_09_FIXTURE=<dir> cargo test --locked --test gen_openmls_09 -- --ignored
use private_messenger_crypto::mls::{MemberAdd, MemberIdentity, MlsDevice};
use sha2::{Digest, Sha256};
use std::{fs, path::PathBuf};

const S_ACCOUNT: &[u8] = b"acct_fx09s";
const S_DEVICE: &[u8] = b"dev_s";
const Q_ACCOUNT: &[u8] = b"acct_fx09q";
const Q_DEVICE: &[u8] = b"dev_q";
const P_ACCOUNT: &[u8] = b"acct_fx09p";
const P_DEVICE: &[u8] = b"dev_p";
const S_KEY: [u8; 32] = [0x75; 32];
const Q_KEY: [u8; 32] = [0x76; 32];
const CALL: &[u8] = b"call_fx09";

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// `root || records`, each as `u32 BE length || bytes`.
fn records(device: &mut MlsDevice, key: &[u8]) -> Vec<u8> {
    let set = device.seal_changes(key, 1).unwrap();
    let mut out = Vec::new();
    for item in std::iter::once(&set.root).chain(set.changes.iter().map(|c| c.sealed.as_ref().unwrap())) {
        out.extend_from_slice(&(item.len() as u32).to_be_bytes());
        out.extend_from_slice(item);
    }
    out
}

fn add<'a>(package: &'a [u8], account: &'a [u8], device: &'a [u8]) -> MemberAdd<'a> {
    MemberAdd {
        key_package: package,
        account_id: account,
        device_id: device,
    }
}

#[test]
#[ignore]
fn generate() {
    let Some(dir) = std::env::var_os("VERITRA_OPENMLS_09_FIXTURE") else {
        return;
    };
    let dir = PathBuf::from(dir);
    fs::create_dir_all(&dir).unwrap();
    let mut s = MlsDevice::new(S_ACCOUNT, S_DEVICE).unwrap();
    let mut q = MlsDevice::new(Q_ACCOUNT, Q_DEVICE).unwrap();
    let p = MlsDevice::new(P_ACCOUNT, P_DEVICE).unwrap();

    // conv_alpha: S creates it and adds P and Q in one commit; one message
    // each way.
    let mut s_alpha = s.create_group(b"conv_alpha").unwrap();
    let (p_kp, q_kp) = (p.create_key_package().unwrap(), q.create_key_package().unwrap());
    let staged = s
        .stage_membership_commit(
            &mut s_alpha,
            &[add(&p_kp, P_ACCOUNT, P_DEVICE), add(&q_kp, Q_ACCOUNT, Q_DEVICE)],
            &[],
        )
        .unwrap();
    s.merge_pending_commit(&mut s_alpha).unwrap();
    let mut p_alpha = p.join_group(b"conv_alpha", &staged.welcome).unwrap();
    let mut q_alpha = q.join_group(b"conv_alpha", &staged.welcome).unwrap();
    let m = s.encrypt(&mut s_alpha, b"fx09-alpha-1").unwrap();
    assert_eq!(p.decrypt(&mut p_alpha, &m, S_ACCOUNT, S_DEVICE).unwrap(), b"fx09-alpha-1");
    assert_eq!(q.decrypt(&mut q_alpha, &m, S_ACCOUNT, S_DEVICE).unwrap(), b"fx09-alpha-1");
    let m = q.encrypt(&mut q_alpha, b"fx09-alpha-2").unwrap();
    assert_eq!(s.decrypt(&mut s_alpha, &m, Q_ACCOUNT, Q_DEVICE).unwrap(), b"fx09-alpha-2");
    assert_eq!(p.decrypt(&mut p_alpha, &m, Q_ACCOUNT, Q_DEVICE).unwrap(), b"fx09-alpha-2");

    // P sends one more; S has not read it when it seals.
    let p_pending = p.encrypt(&mut p_alpha, b"fx09-alpha-pending").unwrap();
    assert_eq!(
        q.decrypt(&mut q_alpha, &p_pending, P_ACCOUNT, P_DEVICE).unwrap(),
        b"fx09-alpha-pending"
    );
    // Q removes P; Q's own C7 root is the expected exporter output.
    let removal = q
        .stage_membership_commit(
            &mut q_alpha,
            &[],
            &[MemberIdentity {
                account_id: P_ACCOUNT,
                device_id: P_DEVICE,
            }],
        )
        .unwrap();
    let outcome = q.merge_pending_commit_with_outcome(&mut q_alpha).unwrap();
    let c7_root = outcome.root.as_ref().unwrap().as_slice().to_vec();
    let q_after = q.encrypt(&mut q_alpha, b"fx09-alpha-after-removal").unwrap();

    // conv_beta: Q creates it and adds S; S stages a self-update that is
    // never merged before sealing.
    let mut q_beta = q.create_group(b"conv_beta").unwrap();
    let s_kp = s.create_key_package().unwrap();
    let staged = q
        .stage_membership_commit(&mut q_beta, &[add(&s_kp, S_ACCOUNT, S_DEVICE)], &[])
        .unwrap();
    q.merge_pending_commit(&mut q_beta).unwrap();
    let mut s_beta = s.join_group(b"conv_beta", &staged.welcome).unwrap();
    let m = s.encrypt(&mut s_beta, b"fx09-beta-1").unwrap();
    assert_eq!(q.decrypt(&mut q_beta, &m, S_ACCOUNT, S_DEVICE).unwrap(), b"fx09-beta-1");
    let beta_update = s.stage_self_update(&mut s_beta).unwrap();
    assert!(s.has_pending_commit(&s_beta));

    // conv_delta: a C4 record group S creates and adds Q to.
    let mut s_delta = s.create_group_with_record(b"conv_delta", b"fx09-genesis-record").unwrap();
    let q_kp = q.create_key_package().unwrap();
    let staged = s
        .stage_membership_commit(&mut s_delta, &[add(&q_kp, Q_ACCOUNT, Q_DEVICE)], &[])
        .unwrap();
    s.merge_pending_commit(&mut s_delta).unwrap();
    let q_delta = q.join_group(b"conv_delta", &staged.welcome).unwrap();
    assert_eq!(s.role_state(&s_delta).unwrap(), q.role_state(&q_delta).unwrap());

    // A B6 call group with S and Q; both media keys of each sender.
    let mut s_call = s.create_call_group(b"grp_call_fx09", CALL, b"conv_alpha").unwrap();
    let q_kp = q.create_key_package().unwrap();
    let staged = s
        .stage_membership_commit(&mut s_call, &[add(&q_kp, Q_ACCOUNT, Q_DEVICE)], &[])
        .unwrap();
    s.merge_pending_commit(&mut s_call).unwrap();
    let q_call = q
        .join_call_group(b"grp_call_fx09", &staged.welcome, CALL, b"conv_alpha")
        .unwrap();
    let b6_s0 = s.b6_media_key(&s_call, CALL, S_ACCOUNT, S_DEVICE, 0).unwrap();
    let b6_q1 = s.b6_media_key(&s_call, CALL, Q_ACCOUNT, Q_DEVICE, 1).unwrap();
    assert_eq!(
        b6_s0.as_slice(),
        q.b6_media_key(&q_call, CALL, S_ACCOUNT, S_DEVICE, 0).unwrap().as_slice()
    );

    // One key package of S nobody has used yet.
    let unclaimed = s.create_key_package().unwrap();

    let s_frank = s.l2_frank_public_key();
    let q_frank = q.l2_frank_public_key();
    let s_signing = s.signing_public_key().to_vec();
    let q_signing = q.signing_public_key().to_vec();
    let s_records = records(&mut s, &S_KEY);
    let q_records = records(&mut q, &Q_KEY);

    let files: Vec<(&str, Vec<u8>)> = vec![
        ("s-records.bin", s_records),
        ("q-records.bin", q_records),
        ("alpha-p-pending.bin", p_pending),
        ("alpha-q-removes-p.bin", removal.commit),
        ("alpha-q-after.bin", q_after),
        ("beta-s-staged-update.bin", beta_update.commit),
        ("s-unclaimed-key-package.bin", unclaimed),
    ];
    let mut digests = serde_json::Map::new();
    for (name, bytes) in &files {
        fs::write(dir.join(name), bytes).unwrap();
        digests.insert(name.to_string(), hex(&Sha256::digest(bytes)).into());
    }
    let (record, roster) = s.role_state(&s_delta).unwrap();
    let manifest = serde_json::json!({
        "generated_by": "openmls 0.9.2, openmls_rust_crypto 0.6.0, commit 2f7b1082",
        "format": 4,
        "generation": 1,
        "s": {"account": "acct_fx09s", "device": "dev_s", "state_key_hex": hex(&S_KEY),
              "signing_public_key": hex(&s_signing), "frank_public_key": hex(&s_frank)},
        "q": {"account": "acct_fx09q", "device": "dev_q", "state_key_hex": hex(&Q_KEY),
              "signing_public_key": hex(&q_signing), "frank_public_key": hex(&q_frank)},
        "expected": {
            "alpha_epoch_before_removal": 1,
            "alpha_c7_root_after_removal": hex(&c7_root),
            "alpha_epoch_after_removal": outcome.new_epoch,
            "call_id": "call_fx09",
            "call_group_epoch": s_call.epoch().as_u64(),
            "b6_key_s_stream0": hex(b6_s0.as_slice()),
            "b6_key_q_stream1": hex(b6_q1.as_slice()),
            "delta_record_hex": hex(record.as_deref().unwrap()),
            "delta_roster": roster.iter().map(|a| String::from_utf8(a.clone()).unwrap()).collect::<Vec<_>>(),
        },
        "files": digests,
    });
    fs::write(
        dir.join("manifest.json"),
        serde_json::to_string_pretty(&manifest).unwrap() + "\n",
    )
    .unwrap();
    let _ = (p_alpha, q_alpha, q_beta, s_alpha, s_beta);
}
