//! How large one group's sealed record gets, and where the old one-file
//! state stopped (docs/designs/PQ-research-padding-sdk-state.md, part B;
//! numbers in testing/evidence/2026-12-31-sdk-per-group-state.md).
//!
//! Format 3 (`seal_state`) stores no value over 4 MiB, and OpenMLS keeps a
//! group's whole ratchet tree as one value: a group of about 130 devices
//! made every save of an SDK session fail. Format 4 (`seal_changes`) seals
//! each group as its own record with far higher limits.
//!
//! The quick case runs in `cargo test`. The full one runs in release:
//!
//! ```text
//! cargo test --locked --release --test sdk_state_sizes -- --ignored --nocapture
//! ```

use private_messenger_crypto::mls::{MemberAdd, MlsDevice};

const GROUP_ID: &[u8] = b"conv_sdk_state_sizes";

/// Any key does: only sizes are measured.
fn key() -> [u8; 32] {
    std::array::from_fn(|i| i as u8 + 1)
}

/// Bytes of a group record: 48 KB and 63 KB for each device, with a tenth
/// to spare.
fn expected(leaves: usize) -> usize {
    (48_000 + 63_000 * leaves) * 11 / 10
}

/// The sealed record of a joined group with `leaves` devices once both past
/// epochs are kept, and whether format 3 still seals that state.
fn measure(leaves: usize) -> (usize, bool) {
    let creator = MlsDevice::new(b"acct_creator", b"dev_creator").unwrap();
    let mut joined = MlsDevice::new(b"acct_joined", b"dev_joined").unwrap();
    let others: Vec<(MlsDevice, String, String)> = (0..leaves - 2)
        .map(|i| {
            let (account, device) = (format!("acct_{i}"), format!("dev_{i}"));
            let mls = MlsDevice::new(account.as_bytes(), device.as_bytes()).unwrap();
            (mls, account, device)
        })
        .collect();
    let mut packages = vec![(
        joined.create_key_package().unwrap(),
        "acct_joined",
        "dev_joined",
    )];
    for (mls, account, device) in &others {
        packages.push((mls.create_key_package().unwrap(), account, device));
    }
    let adds: Vec<MemberAdd<'_>> = packages
        .iter()
        .map(|(key_package, account, device)| MemberAdd {
            key_package,
            account_id: account.as_bytes(),
            device_id: device.as_bytes(),
        })
        .collect();
    let mut group = creator.create_group(GROUP_ID).unwrap();
    let staged = creator
        .stage_membership_commit(&mut group, &adds, &[])
        .unwrap();
    creator.merge_pending_commit(&mut group).unwrap();
    let mut joined_group = joined.join_group(GROUP_ID, &staged.welcome).unwrap();
    for _ in 0..2 {
        let update = creator.stage_self_update(&mut group).unwrap();
        creator.merge_pending_commit(&mut group).unwrap();
        joined
            .process_commit(&mut joined_group, &update.commit)
            .unwrap();
    }
    let one_file = joined.seal_state(&key(), 1).is_ok();
    let set = joined.seal_changes(&key(), 1).unwrap();
    let record = set
        .changes
        .iter()
        .filter(|change| change.id == GROUP_ID)
        .filter_map(|change| change.sealed.as_ref())
        .map(Vec::len)
        .max()
        .unwrap();
    println!("{leaves:>4} devices: group record {record} bytes, one file: {one_file}");
    (record, one_file)
}

#[test]
fn small_groups_follow_the_formula() {
    for leaves in [2, 10] {
        let (record, one_file) = measure(leaves);
        assert!(record <= expected(leaves), "{leaves}: {record}");
        assert!(one_file);
    }
}

#[test]
#[ignore = "slow in debug; run in release"]
fn large_groups_follow_the_formula_and_pass_the_old_limit() {
    for (leaves, fits_one_file) in [(100, true), (128, true), (132, false), (256, false)] {
        let (record, one_file) = measure(leaves);
        assert!(record <= expected(leaves), "{leaves}: {record}");
        assert_eq!(one_file, fits_one_file, "{leaves}");
    }
}
