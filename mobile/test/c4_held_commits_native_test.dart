import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/core/roles/governance.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/crypto/native_crypto_service.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/local_store.dart';

import 'l1_test_lists.dart';
import 'native_test_env.dart';

/// C4 review fixes with real OpenMLS devices (docs/crypto.md, "C4 app
/// wiring", held commits): a newcomer that cannot prove a governing
/// member's leave holds the removal instead of refusing it for good; a
/// commit from a leaf its list does not approve yet is held and merges once
/// the list approves it; and the C4 leave-notice mark carries nothing but a
/// member_leave.
void main() {
  final skip = nativeCryptoSkip();
  late NativeCryptoBindings bindings;

  setUp(() {
    bindings = NativeCryptoBindings.open(requireNativeCryptoLibrary());
  });

  Future<List<_Client>> clients(List<String> names) async {
    final all = <_Client>[
      for (final name in names) await _Client.enroll(bindings, name),
    ];
    for (final a in all) {
      for (final b in all) {
        if (!identical(a, b)) await a.trust(b);
      }
    }
    return all;
  }

  test(
    'a newcomer holds an honest leave it cannot prove, never refuses it',
    () async {
      final [alice, bob, carol, dave] = await clients([
        'alice',
        'bob',
        'carol',
        'dave',
      ]);
      await alice.service.initializeConversation('conv_1', [
        await bob.keyPackage(),
        await carol.keyPackage(),
      ]);
      await _deliver(alice, joiners: [bob, carol]);
      // Bob becomes an admin: his leave then needs a proof.
      await alice.service.stageRoleChange(
        'conv_1',
        (c, _, __) => c.setRole(bob.account, BuiltInRole.admin),
      );
      await _deliver(alice, members: [bob, carol]);
      expect(
        (await carol.service.governanceView('conv_1'))!.record.admins,
        contains(bob.account),
      );

      // Bob's own leave reaches the members of today.
      final leave = await bob.service.encryptPayload(
        'conv_1',
        AppPayloadType.memberLeave,
        const {},
      );
      await bob.store.removePendingEnvelope(leave.idempotencyKey);
      expect((leave.cryptoMetadata as Map)[leaveNoticeMetadataKey], isTrue);
      for (final member in [alice, carol]) {
        await member.receive(bob, leave);
        expect(
          await member.store.loadSetting(
            governanceLeaveSetting('conv_1', bob.account),
          ),
          isNotNull,
        );
      }
      // Dave joins after it: his Welcome carries no proof.
      await alice.service.stageMembershipChange(
        'conv_1',
        adds: [await dave.keyPackage()],
      );
      await _deliver(alice, joiners: [dave], members: [bob, carol]);
      expect(
        await dave.store.loadSetting(
          governanceLeaveSetting('conv_1', bob.account),
        ),
        isNull,
      );

      // Carol (a plain member) commits Bob's removal with her proof.
      await carol.service.stageMembershipChange(
        'conv_1',
        removes: [(accountId: bob.account, deviceId: bob.device)],
      );
      final removal = await _complete(carol);
      await alice.applyCommit(carol, removal);
      expect(
        (await alice.service.governanceView('conv_1'))!.record.admins,
        isNot(contains(bob.account)),
      );

      // Dave holds it (retried by sync), and again on every retry; nothing
      // merges, and his group stays at the epoch before it.
      final before = (await dave.service.governanceView('conv_1'))!.record;
      for (var attempt = 0; attempt < 2; attempt++) {
        await expectLater(
          dave.applyCommit(carol, removal),
          throwsA(
            isA<GovernanceHeldException>().having(
              (e) => e.reason,
              'reason',
              'removal_unproven',
            ),
          ),
        );
        expect((await dave.service.governanceView('conv_1'))!.record, before);
      }
    },
    skip: skip,
  );

  // Review M1 (owner decision B): a stolen or replaced phone its account's
  // list removed is still in the tree and can post a valid member_leave;
  // it must not prove the governing account's leave.
  test('a leave proof from a removed leaf proves nothing', () async {
    final [alice, bob, carol] = await clients(['alice', 'bob', 'carol']);
    await alice.service.initializeConversation('conv_1', [
      await bob.keyPackage(),
      await carol.keyPackage(),
    ]);
    await _deliver(alice, joiners: [bob, carol]);
    await alice.service.stageRoleChange(
      'conv_1',
      (c, _, __) => c.setRole(bob.account, BuiltInRole.admin),
    );
    await _deliver(alice, members: [bob, carol]);
    // Carol's pin shows Bob's phone removed; Alice's does not yet.
    carol.lists.markRemoved(bob.account, bob.device);
    final leave = await bob.service.encryptPayload(
      'conv_1',
      AppPayloadType.memberLeave,
      const {},
    );
    await bob.store.removePendingEnvelope(leave.idempotencyKey);
    await carol.receive(bob, leave);
    await alice.receive(bob, leave);
    expect(
      await carol.store.loadSetting(
        governanceLeaveSetting('conv_1', bob.account),
      ),
      isNull,
    );
    expect(
      await alice.store.loadSetting(
        governanceLeaveSetting('conv_1', bob.account),
      ),
      isNotNull,
    );
  }, skip: skip);

  test(
    'a role commit from a leaf not approved yet is held, then merges',
    () async {
      final [alice, bob, carol] = await clients(['alice', 'bob', 'carol']);
      await alice.service.initializeConversation('conv_1', [
        await bob.keyPackage(),
        await carol.keyPackage(),
      ]);
      await _deliver(alice, joiners: [bob, carol]);
      // Bob's pin of Alice's list is stale: her leaf is unknown to it.
      bob.lists.remove(alice.account, alice.device);
      await alice.service.stageRoleChange(
        'conv_1',
        (c, _, __) => c.setRole(carol.account, BuiltInRole.moderator),
      );
      final commit = await _complete(alice);
      await carol.applyCommit(alice, commit);
      await expectLater(
        bob.applyCommit(alice, commit),
        throwsA(
          isA<GovernanceHeldException>().having(
            (e) => e.reason,
            'reason',
            'committer_unapproved',
          ),
        ),
      );
      expect(
        (await bob.service.governanceView('conv_1'))!.record.moderators,
        isEmpty,
      );
      // A later read of the list approves the leaf: the retry merges.
      await bob.trust(alice);
      await bob.applyCommit(alice, commit);
      expect((await bob.service.governanceView('conv_1'))!.record.moderators, {
        carol.account,
      });
    },
    skip: skip,
  );

  // Only the sender of a message is judged by the stored list after the wait
  // (2026-12-29). A change of the group is asked for again later instead.
  test('a role change and a removal wait for a list that is slow', () async {
    final [alice, bob, carol] = await clients(['alice', 'bob', 'carol']);
    await alice.service.initializeConversation('conv_1', [
      await bob.keyPackage(),
      await carol.keyPackage(),
    ]);
    await _deliver(alice, joiners: [bob, carol]);
    Future<GovernanceState> record() async =>
        (await carol.service.governanceView('conv_1'))!.record;

    Future<void> waits(_Client from, ({String key, List<int> commit}) c) async {
      final before = await record();
      carol.lists.onFetch = () => Completer<void>().future;
      await withShortListWait(
        () => expectLater(
          carol.applyCommit(from, c),
          throwsA(isA<TimeoutException>()),
        ),
      );
      expect(await record(), before);
      carol.lists.onFetch = null;
      await carol.applyCommit(from, c);
      expect(await record(), isNot(before));
    }

    await alice.service.stageRoleChange(
      'conv_1',
      (c, _, __) => c.setRole(bob.account, BuiltInRole.admin),
    );
    await waits(alice, await _complete(alice));
    expect((await record()).admins, contains(bob.account));

    // Bob's own list removed his phone, which proves the removal.
    alice.lists.markRemoved(bob.account, bob.device);
    carol.lists.markRemoved(bob.account, bob.device);
    await alice.service.stageMembershipChange(
      'conv_1',
      removes: [(accountId: bob.account, deviceId: bob.device)],
    );
    await waits(alice, await _complete(alice));
    expect((await record()).admins, isNot(contains(bob.account)));
  }, skip: skip);

  test('after the wait only the sender is judged by the stored list', () async {
    final [alice, bob, carol] = await clients(['alice', 'bob', 'carol']);
    await alice.service.initializeConversation('conv_1', [
      await bob.keyPackage(),
      await carol.keyPackage(),
    ]);
    await _deliver(alice, joiners: [bob, carol]);
    final sent = await bob.service.encryptPayload(
      'conv_1',
      AppPayloadType.text,
      const {'text': 'words'},
    );
    carol.lists.onFetch = () => Completer<void>().future;
    await withShortListWait(() => carol.receive(bob, sent));
    expect((await carol.store.loadMessages('conv_1')).single.body, 'words');
    expect(
      {
        for (final leaf in await carol.store.loadApprovalLeaves('conv_1'))
          String.fromCharCodes(leaf.accountId): leaf.verdict,
      },
      {
        alice.account: LeafVerdict.checking,
        bob.account: LeafVerdict.approved,
        carol.account: LeafVerdict.approved,
      },
    );
  }, skip: skip);

  test('the leave-notice mark carries only a member_leave', () async {
    final [alice, bob] = await clients(['alice', 'bob']);
    await alice.service.initializeConversation('conv_1', [
      await bob.keyPackage(),
    ]);
    await _deliver(alice, joiners: [bob]);
    final text = await alice.service.encryptPayload(
      'conv_1',
      AppPayloadType.text,
      const {'text': 'past the rules'},
    );
    await alice.store.removePendingEnvelope(text.idempotencyKey);
    expect(
      (text.cryptoMetadata as Map).containsKey(leaveNoticeMetadataKey),
      isFalse,
    );
    // A server (or a sender) that marks a post to get it past the posting
    // rules gets an invalid row, never the text.
    await bob.receive(
      alice,
      text,
      metadata: <String, Object?>{
        ...text.cryptoMetadata,
        leaveNoticeMetadataKey: true,
      },
    );
    final rows = await bob.store.loadMessages('conv_1');
    expect(rows.single.kind, LocalMessageKind.invalid);
    expect(rows.single.body, isNull);
  }, skip: skip);

  // C4 leave proof in the commit (ABI 24): the leaver's signed statement
  // rides in the removal's authenticated data, so a member that joined
  // after the leave merges an honest removal instead of holding it.
  Future<({_Client alice, _Client bob, _Client carol, _Client dave})>
      adminLeaves({bool signed = true, bool cancel = false}) async {
    final [alice, bob, carol, dave] = await clients([
      'alice',
      'bob',
      'carol',
      'dave',
    ]);
    await alice.service.initializeConversation('conv_1', [
      await bob.keyPackage(),
      await carol.keyPackage(),
    ]);
    await _deliver(alice, joiners: [bob, carol]);
    await alice.service.stageRoleChange(
      'conv_1',
      (c, _, __) => c.setRole(bob.account, BuiltInRole.admin),
    );
    await _deliver(alice, members: [bob, carol]);
    final notices = <MessageEnvelope>[
      await bob.service.encryptPayload(
        'conv_1',
        AppPayloadType.memberLeave,
        const {},
      ),
      if (signed)
        await bob.service.encryptPayload(
          'conv_1',
          AppPayloadType.memberLeaveSigned,
          const {},
        ),
    ];
    for (final notice in notices) {
      await bob.store.removePendingEnvelope(notice.idempotencyKey);
      expect((notice.cryptoMetadata as Map)[leaveNoticeMetadataKey], isTrue);
      for (final member in [alice, carol]) {
        await member.receive(bob, notice);
      }
    }
    for (final member in [alice, carol]) {
      expect(
        await member.store.loadSetting(
          governanceLeaveSignedSetting('conv_1', bob.account),
        ),
        signed ? isNotNull : isNull,
      );
    }
    // The plain member_leave sets the marker too (round 7): it is a proof on
    // its own, and the signed statement after it is best effort.
    expect(
      await bob.store.loadSetting(governanceLeaveSignedOutSetting('conv_1')),
      '1',
    );
    for (final member in [alice, carol]) {
      expect(
        await member.store.loadSetting(
          governanceLeaveSetting('conv_1', bob.account),
        ),
        isNotNull,
      );
    }
    if (cancel) {
      // The server refused Bob's leave: his self-update voids the statement
      // and, once merged, clears his marker.
      await bob.service.stageSelfUpdate('conv_1');
      await _deliver(bob, members: [alice, carol]);
      expect(
        await bob.store.loadSetting(governanceLeaveSignedOutSetting('conv_1')),
        isNull,
      );
    }
    await alice.service.stageMembershipChange(
      'conv_1',
      adds: [await dave.keyPackage()],
    );
    await _deliver(alice, joiners: [dave], members: [bob, carol]);
    expect(
      await dave.store.loadSetting(
        governanceLeaveSignedSetting('conv_1', bob.account),
      ),
      isNull,
    );
    return (alice: alice, bob: bob, carol: carol, dave: dave);
  }

  test('a newcomer merges a leave proven in the commit itself', () async {
    final (:alice, :bob, :carol, :dave) = await adminLeaves();
    await carol.service.stageMembershipChange(
      'conv_1',
      removes: [(accountId: bob.account, deviceId: bob.device)],
    );
    final removal = await _complete(carol);
    await dave.applyCommit(carol, removal);
    expect(
      (await dave.service.governanceView('conv_1'))!.record.admins,
      isNot(contains(bob.account)),
    );
    await alice.applyCommit(carol, removal);
    // Spent by the removal it proved.
    for (final member in [alice, carol]) {
      expect(
        await member.store.loadSetting(
          governanceLeaveSignedSetting('conv_1', bob.account),
        ),
        isNull,
      );
    }
  }, skip: skip);

  test(
    'an in-commit proof counts only from a leaf its list approves',
    () async {
      final (:alice, :bob, :carol, :dave) = await adminLeaves();
      // Dave's pin does not list Bob's leaf yet (owner decision B).
      dave.lists.remove(bob.account, bob.device);
      await carol.service.stageMembershipChange(
        'conv_1',
        removes: [(accountId: bob.account, deviceId: bob.device)],
      );
      final removal = await _complete(carol);
      await expectLater(
        dave.applyCommit(carol, removal),
        throwsA(
          isA<GovernanceHeldException>().having(
            (e) => e.reason,
            'reason',
            'removal_unproven',
          ),
        ),
      );
      // A later read approves it: the retry merges.
      await dave.trust(bob);
      await dave.applyCommit(carol, removal);
      expect(
        (await dave.service.governanceView('conv_1'))!.record.admins,
        isNot(contains(bob.account)),
      );
      expect(alice, isNotNull);
    },
    skip: skip,
  );

  // Review MEDIUM (round 7): a leave proof was kept until a removal, a
  // re-add or a Welcome, so a cancelled leave left every member holding
  // the leaver's consent to be removed for as long as it stayed. Now the
  // leaver's next commit (the void self-update) drops both proofs.
  test('leaver commits after member_leave: proof gone', () async {
    final (:alice, :bob, :carol, :dave) = await adminLeaves(cancel: true);
    for (final member in [alice, carol, dave]) {
      expect(
        await member.store.loadSetting(
          governanceLeaveSetting('conv_1', bob.account),
        ),
        isNull,
        reason: 'the member_leave is void',
      );
      expect(
        await member.store.loadSetting(
          governanceLeaveSignedSetting('conv_1', bob.account),
        ),
        isNull,
        reason: 'the signed statement is void',
      );
    }
    // So no plain member can remove Bob on it any more: the removal stays
    // pending for a device that can prove it (or the owner, who may kick).
    await expectLater(
      carol.service.stageMembershipChange(
        'conv_1',
        removes: [(accountId: bob.account, deviceId: bob.device)],
      ),
      throwsA(isA<GovernanceRemovalUnprovenException>()),
    );
    expect(await carol.store.pendingMlsMessages(), isEmpty);
  }, skip: skip);

  // A commit of the leaver's other device between the proof and the leave
  // voids the proof too. The server refuses such a leave, and the app sends
  // the proof again (`_leaveWithProof`): that is enough for every member,
  // and for a newcomer.
  test('a proof sent again after the other device\'s commit holds', () async {
    final (:alice, :bob, :carol, :dave) = await adminLeaves();
    final tablet = await _Client.enroll(
      bindings,
      'bob',
      deviceName: 'bobtablet',
    );
    addTearDown(tablet.service.dispose);
    for (final a in [alice, bob, carol, dave]) {
      await a.trust(tablet);
      await tablet.trust(a);
    }
    await alice.service.stageMembershipChange(
      'conv_1',
      adds: [await tablet.keyPackage()],
    );
    await _deliver(alice, joiners: [tablet], members: [bob, carol, dave]);
    Future<List<bool>> proofs() async => <bool>[
          for (final member in [alice, carol])
            await member.store.loadSetting(
                  governanceLeaveSetting('conv_1', bob.account),
                ) !=
                null,
        ];
    expect(await proofs(), <bool>[true, true]);
    await tablet.service.stageSelfUpdate('conv_1');
    await _deliver(tablet, members: [alice, bob, carol, dave]);
    expect(await proofs(), <bool>[false, false]);

    // The repeat, as the app sends it. Received twice, it changes nothing.
    for (final type in [
      AppPayloadType.memberLeave,
      AppPayloadType.memberLeaveSigned,
    ]) {
      final sent = await bob.service.encryptPayload('conv_1', type, const {});
      await bob.store.removePendingEnvelope(sent.idempotencyKey);
      for (final member in [alice, carol, dave]) {
        await member.receive(bob, sent);
      }
    }
    expect(await proofs(), <bool>[true, true]);
    await carol.service.stageMembershipChange(
      'conv_1',
      removes: [
        for (final gone in [bob, tablet])
          (accountId: gone.account, deviceId: gone.device),
      ],
    );
    final removal = await _complete(carol);
    for (final member in [alice, dave]) {
      await member.applyCommit(carol, removal);
      expect(
        (await member.service.governanceView('conv_1'))!.roster,
        isNot(contains(bob.account)),
      );
    }
  }, skip: skip);

  test(
    'a commit from a leaf its list does not approve voids nothing',
    () async {
      final (:alice, :bob, :carol, :dave) = await adminLeaves();
      // Carol's pin no longer lists Bob's leaf: a leaf under Bob's id that
      // her list does not approve may be anyone's, so its commit must not
      // void Bob's honest leave on her device. (Alice's list approves it.)
      carol.lists.remove(bob.account, bob.device);
      await bob.service.stageSelfUpdate('conv_1');
      await _deliver(bob, members: [alice, carol, dave]);
      expect(
        await alice.store.loadSetting(
          governanceLeaveSetting('conv_1', bob.account),
        ),
        isNull,
      );
      expect(
        await carol.store.loadSetting(
          governanceLeaveSetting('conv_1', bob.account),
        ),
        isNotNull,
      );
      expect(
        await carol.store.loadSetting(
          governanceLeaveSignedSetting('conv_1', bob.account),
        ),
        isNotNull,
      );
    },
    skip: skip,
  );

  test(
    'a leaver on an older build sends no statement: newcomers hold',
    () async {
      final (:alice, :bob, :carol, :dave) = await adminLeaves(signed: false);
      await carol.service.stageMembershipChange(
        'conv_1',
        removes: [(accountId: bob.account, deviceId: bob.device)],
      );
      final removal = await _complete(carol);
      await expectLater(
        dave.applyCommit(carol, removal),
        throwsA(
          isA<GovernanceHeldException>().having(
            (e) => e.reason,
            'reason',
            'removal_unproven',
          ),
        ),
      );
      await alice.applyCommit(carol, removal);
      expect(bob, isNotNull);
    },
    skip: skip,
  );

  test('a signed statement arrives as a framed, hidden row', () async {
    final [alice, bob] = await clients(['alice', 'bob']);
    await alice.service.initializeConversation('conv_1', [
      await bob.keyPackage(),
    ]);
    await _deliver(alice, joiners: [bob]);
    final sent = await bob.service.encryptPayload(
      'conv_1',
      AppPayloadType.memberLeaveSigned,
      const {},
    );
    await bob.store.removePendingEnvelope(sent.idempotencyKey);
    await alice.receive(bob, sent);
    final stored = await alice.store.loadSetting(
      governanceLeaveSignedSetting('conv_1', bob.account),
    );
    expect(isValidLeaveSignedBody({'statement': stored}), isTrue);
    final rows = await alice.store.loadMessages('conv_1');
    expect(rows.single.kind, LocalMessageKind.action);
  }, skip: skip);
}

int _serverIds = 0;

class _Group implements ConversationAuthority {
  @override
  Set<String> memberAccounts(String conversationId) => const {};
  @override
  String? roleOf(String conversationId, String accountId) => null;
  @override
  String? conversationKind(String conversationId) => 'group';
  @override
  String? conversationChannel(String conversationId) => null;
}

class _Client {
  _Client(this.service, this.store, this.account, this.device, this.lists);

  final NativeCryptoService service;
  final MemoryLocalStore store;
  final String account;
  final String device;
  final TestDeviceLists lists;
  int _events = 0;

  static Future<_Client> enroll(
    NativeCryptoBindings bindings,
    String name, {
    String? deviceName,
  }) async {
    final account = 'acct_$name';
    final device = 'dev_${deviceName ?? name}';
    final local = MemoryLocalStore();
    final service = NativeCryptoService(bindings: bindings, localStore: local);
    final lists = TestDeviceLists();
    service.deviceListPins = lists;
    service.conversationAuthority = _Group();
    await service.createEnrollmentCredential(
      EnrollmentReservation(
        id: 'res_$device',
        accountId: account,
        deviceId: device,
        challenge: const <int>[1, 2, 3],
      ),
    );
    await service.activateSession(
      Session(
        baseUrl: 'https://localhost:8443',
        token: 'token',
        accountId: account,
        deviceId: device,
      ),
    );
    final client = _Client(service, local, account, device, lists);
    lists.approve(account, device, await service.currentSigningKey());
    return client;
  }

  Future<void> trust(_Client other) async => lists.approve(
        other.account,
        other.device,
        await other.service.currentSigningKey(),
      );

  int nextEvent() => ++_events;

  Future<DeviceKeyPackage> keyPackage() async => DeviceKeyPackage(
        id: 'kp_$device${++_serverIds}',
        deviceId: device,
        accountId: account,
        keyPackage:
            (await service.createReplenishmentKeyPackages(count: 1)).single,
        ciphersuite: 'MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      );

  Future<void> applyCommit(
    _Client from,
    ({String key, List<int> commit}) staged,
  ) =>
      service.processMlsMessage(
        MlsMessage(
          id: 'mls_${staged.key}',
          conversationId: 'conv_1',
          senderAccountId: from.account,
          senderDeviceId: from.device,
          kind: 'commit',
          payload: staged.commit,
          idempotencyKey: staged.key,
          syncEventId: nextEvent(),
          createdAt: DateTime.now().toUtc(),
        ),
      );

  Future<List<int>?> receive(
    _Client from,
    MessageEnvelope sent, {
    Map<String, Object?>? metadata,
  }) =>
      service.processApplicationMessage(
        ReceivedMessageEnvelope(
          id: 'srv_${++_serverIds}',
          conversationId: sent.conversationId,
          senderAccountId: from.account,
          senderDeviceId: from.device,
          idempotencyKey: sent.idempotencyKey,
          ciphertext: sent.ciphertext,
          cryptoProtocol: sent.cryptoProtocol,
          cryptoMetadata: metadata ?? sent.cryptoMetadata,
          createdAt: DateTime.now().toUtc(),
          frankCommit: sent.frankCommit,
        ),
        nextEvent(),
      );
}

/// Completes [from]'s one pending commit bundle as the server accepting it.
Future<({String key, List<int> commit})> _complete(_Client from) async {
  final item = (await from.store.pendingMlsMessages()).single;
  final bundle = MlsCommitBundle.decode(item.payload);
  await from.service.completeCommitBundle(item);
  return (key: item.idempotencyKey, commit: bundle.commit);
}

/// Completes [from]'s pending bundle and delivers it: the commit to
/// [members], the Welcome to [joiners].
Future<void> _deliver(
  _Client from, {
  List<_Client> joiners = const [],
  List<_Client> members = const [],
}) async {
  final item = (await from.store.pendingMlsMessages()).single;
  final bundle = MlsCommitBundle.decode(item.payload);
  await from.service.completeCommitBundle(item);
  for (final member in members) {
    await member.applyCommit(from, (
      key: item.idempotencyKey,
      commit: bundle.commit,
    ));
  }
  for (final joiner in joiners) {
    await joiner.service.processMlsMessage(
      MlsMessage(
        id: 'mls_${++_serverIds}',
        conversationId: 'conv_1',
        senderAccountId: from.account,
        senderDeviceId: from.device,
        kind: 'welcome',
        payload: bundle.welcome,
        idempotencyKey: '${item.idempotencyKey}:welcome:${joiner.device}',
        syncEventId: joiner.nextEvent(),
        createdAt: DateTime.now().toUtc(),
        recipientDeviceId: joiner.device,
      ),
    );
  }
}
