//! D145: what the one post-quantum suite
//! (`MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87`) costs in bytes and CPU.
//!
//! For groups of 2, 10 and 100 devices built the way the app builds them
//! (the creator adds everyone in one staged commit, so the tree is "cold",
//! see `c0_join_cost.rs`), it measures the key package, the bulk add and its
//! Welcome, one more add and its Welcome, a self-update, a removal and
//! application messages, and the CPU time to create, join and commit. The
//! caps in the server and the app are set from these numbers
//! (`docs/crypto.md`, D145).
//!
//! The quick case runs in `cargo test`. The measurement is ignored there and
//! runs in release, with output:
//!
//! ```text
//! cargo test --locked --release --test d145_pq_sizes -- --ignored --nocapture --test-threads 1
//! ```

use std::time::{Duration, Instant};

use private_messenger_crypto::mls::{MemberAdd, MemberIdentity, MlsDevice};

const GROUP_ID: &[u8] = b"conv_d145_sizes";

struct Member {
    device: MlsDevice,
    account: Vec<u8>,
    device_id: Vec<u8>,
}

impl Member {
    fn new(label: &str, index: usize) -> Self {
        let account = format!("acct_{label}_{index}").into_bytes();
        let device_id = format!("dev_{label}_{index}").into_bytes();
        let device = MlsDevice::new(&account, &device_id).unwrap();
        Self {
            device,
            account,
            device_id,
        }
    }

    fn identity(&self) -> MemberIdentity<'_> {
        MemberIdentity {
            account_id: &self.account,
            device_id: &self.device_id,
        }
    }
}

#[derive(Debug)]
struct Report {
    members: usize,
    key_package: usize,
    create: Duration,
    bulk_add_commit: usize,
    bulk_add_welcome: usize,
    bulk_add_stage: Duration,
    bulk_join: Duration,
    add_commit: usize,
    add_welcome: usize,
    add_stage: Duration,
    add_join: Duration,
    add_process: Duration,
    update_commit: usize,
    update_stage: Duration,
    update_process: Duration,
    remove_commit: usize,
    remove_stage: Duration,
    remove_process: Duration,
    /// (plaintext bytes, ciphertext bytes)
    messages: Vec<(usize, usize)>,
    encrypt: Duration,
    decrypt: Duration,
    /// The creator's sealed state (D70 records): the largest record and
    /// the root, or the error sealing returned.
    sealed: Result<(usize, usize), String>,
}

fn measure(members: usize) -> Report {
    assert!(members >= 2);
    let mut report = Report {
        members,
        key_package: 0,
        create: Duration::ZERO,
        bulk_add_commit: 0,
        bulk_add_welcome: 0,
        bulk_add_stage: Duration::ZERO,
        bulk_join: Duration::ZERO,
        add_commit: 0,
        add_welcome: 0,
        add_stage: Duration::ZERO,
        add_join: Duration::ZERO,
        add_process: Duration::ZERO,
        update_commit: 0,
        update_stage: Duration::ZERO,
        update_process: Duration::ZERO,
        remove_commit: 0,
        remove_stage: Duration::ZERO,
        remove_process: Duration::ZERO,
        messages: Vec::new(),
        encrypt: Duration::ZERO,
        decrypt: Duration::ZERO,
        sealed: Err("not sealed".into()),
    };
    let mut creator = Member::new("creator", 0);
    let started = Instant::now();
    let mut creator_group = creator.device.create_group(GROUP_ID).unwrap();
    report.create = started.elapsed();
    let observer = Member::new("observer", 0);
    let others: Vec<_> = (0..members - 2)
        .map(|index| Member::new("member", index))
        .collect();
    let packages: Vec<_> = std::iter::once(&observer)
        .chain(&others)
        .map(|member| member.device.create_key_package().unwrap())
        .collect();
    report.key_package = packages[0].len();
    let adds: Vec<_> = std::iter::once(&observer)
        .chain(&others)
        .zip(&packages)
        .map(|(member, key_package)| MemberAdd {
            key_package,
            account_id: &member.account,
            device_id: &member.device_id,
        })
        .collect();
    let started = Instant::now();
    let staged = creator
        .device
        .stage_membership_commit(&mut creator_group, &adds, &[])
        .unwrap();
    creator
        .device
        .merge_pending_commit(&mut creator_group)
        .unwrap();
    report.bulk_add_stage = started.elapsed();
    report.bulk_add_commit = staged.commit.len();
    report.bulk_add_welcome = staged.welcome.len();
    let started = Instant::now();
    let mut observer_group = observer
        .device
        .join_group(GROUP_ID, &staged.welcome)
        .unwrap();
    report.bulk_join = started.elapsed();
    assert_eq!(creator_group.members().count(), members);

    // One more device joins.
    let joiner = Member::new("joiner", 0);
    let package = joiner.device.create_key_package().unwrap();
    let started = Instant::now();
    let staged = creator
        .device
        .stage_membership_commit(
            &mut creator_group,
            &[MemberAdd {
                key_package: &package,
                account_id: &joiner.account,
                device_id: &joiner.device_id,
            }],
            &[],
        )
        .unwrap();
    creator
        .device
        .merge_pending_commit(&mut creator_group)
        .unwrap();
    report.add_stage = started.elapsed();
    report.add_commit = staged.commit.len();
    report.add_welcome = staged.welcome.len();
    let started = Instant::now();
    let mut joiner_group = joiner.device.join_group(GROUP_ID, &staged.welcome).unwrap();
    report.add_join = started.elapsed();
    let started = Instant::now();
    observer
        .device
        .process_commit(&mut observer_group, &staged.commit)
        .unwrap();
    report.add_process = started.elapsed();

    // The creator updates its own leaf (a commit with a path).
    let started = Instant::now();
    let update = creator
        .device
        .stage_self_update(&mut creator_group)
        .unwrap();
    creator
        .device
        .merge_pending_commit(&mut creator_group)
        .unwrap();
    report.update_stage = started.elapsed();
    report.update_commit = update.commit.len();
    let started = Instant::now();
    observer
        .device
        .process_commit(&mut observer_group, &update.commit)
        .unwrap();
    report.update_process = started.elapsed();
    joiner
        .device
        .process_commit(&mut joiner_group, &update.commit)
        .unwrap();

    // Application messages, creator to observer and joiner.
    for size in [1usize, 1024, 16 * 1024] {
        let text = vec![0x61; size];
        let started = Instant::now();
        let ciphertext = creator.device.encrypt(&mut creator_group, &text).unwrap();
        report.encrypt += started.elapsed();
        let started = Instant::now();
        let plaintext = observer
            .device
            .decrypt(
                &mut observer_group,
                &ciphertext,
                &creator.account,
                &creator.device_id,
            )
            .unwrap();
        report.decrypt += started.elapsed();
        assert_eq!(plaintext, text);
        assert_eq!(
            joiner
                .device
                .decrypt(
                    &mut joiner_group,
                    &ciphertext,
                    &creator.account,
                    &creator.device_id
                )
                .unwrap(),
            text
        );
        report.messages.push((size, ciphertext.len()));
    }
    report.encrypt /= 3;
    report.decrypt /= 3;

    // The creator removes the joiner.
    let started = Instant::now();
    let staged = creator
        .device
        .stage_membership_commit(&mut creator_group, &[], &[joiner.identity()])
        .unwrap();
    creator
        .device
        .merge_pending_commit(&mut creator_group)
        .unwrap();
    report.remove_stage = started.elapsed();
    report.remove_commit = staged.commit.len();
    let started = Instant::now();
    observer
        .device
        .process_commit(&mut observer_group, &staged.commit)
        .unwrap();
    report.remove_process = started.elapsed();
    report.sealed = creator
        .device
        .seal_changes(&[0x55; 32], 1)
        .map(|set| {
            let largest = set
                .changes
                .iter()
                .filter_map(|change| change.sealed.as_ref())
                .map(Vec::len)
                .max()
                .unwrap_or(0);
            (largest, set.root.len())
        })
        .map_err(|error| format!("{error:?}"));
    report
}

fn ms(value: Duration) -> String {
    format!("{:.1}", value.as_secs_f64() * 1000.0)
}

fn print(report: &Report) {
    println!("members {}", report.members);
    println!("  key package bytes         {}", report.key_package);
    println!("  create group ms           {}", ms(report.create));
    println!(
        "  bulk add of {:>3}: commit {} bytes, Welcome {} bytes, stage+merge {} ms, join {} ms",
        report.members - 1,
        report.bulk_add_commit,
        report.bulk_add_welcome,
        ms(report.bulk_add_stage),
        ms(report.bulk_join)
    );
    println!(
        "  add one:   commit {} bytes, Welcome {} bytes, stage+merge {} ms, join {} ms, member process {} ms",
        report.add_commit,
        report.add_welcome,
        ms(report.add_stage),
        ms(report.add_join),
        ms(report.add_process)
    );
    println!(
        "  update:    commit {} bytes, stage+merge {} ms, member process {} ms",
        report.update_commit,
        ms(report.update_stage),
        ms(report.update_process)
    );
    println!(
        "  remove:    commit {} bytes, stage+merge {} ms, member process {} ms",
        report.remove_commit,
        ms(report.remove_stage),
        ms(report.remove_process)
    );
    for (plaintext, ciphertext) in &report.messages {
        println!(
            "  message:   plaintext {plaintext} -> ciphertext {ciphertext} bytes (overhead {})",
            ciphertext - plaintext
        );
    }
    println!(
        "  encrypt {} ms, decrypt {} ms (mean of the three)",
        ms(report.encrypt),
        ms(report.decrypt)
    );
    match &report.sealed {
        Ok((largest, root)) => {
            println!("  sealed state: largest record {largest} bytes, root {root} bytes")
        }
        Err(error) => println!("  sealed state: refused, {error}"),
    }
}

/// Every size the quick case sees stays under the caps that admit it.
#[test]
fn pq_sizes_quick_case_fits_the_caps() {
    let report = measure(2);
    assert!(report.sealed.is_ok());
    assert!(report.key_package <= private_messenger_crypto::MAX_KEY_PACKAGE_BYTES);
    // A key package is padded to a bucket (L2-1): ML-DSA-87 ones to 16 KiB.
    assert_eq!(report.key_package, 16 * 1024);
    for (plaintext, ciphertext) in &report.messages {
        // An application message carries one ML-DSA-87 signature (4627
        // bytes) and MLS framing; the FFI allows 8 KiB over the plaintext.
        assert!(ciphertext - plaintext > 4627, "{ciphertext}");
        assert!(ciphertext - plaintext <= 8 * 1024, "{ciphertext}");
    }
}

#[test]
#[ignore]
fn pq_sizes_by_group_size() {
    for members in [2, 10, 100] {
        print(&measure(members));
    }
}

/// The sizes the server's commit and Welcome caps must admit: 50 leaves
/// (a B6 call room's most devices, server `RoomMaxDevices`), 256 leaves
/// (the most changes one commit bundle may carry, server
/// `maxMLSBundleChanges`) and 1,000 leaves (the largest C0 measured).
#[test]
#[ignore]
fn pq_sizes_for_the_caps() {
    for members in [50, 256, 1000] {
        print(&measure(members));
    }
}
