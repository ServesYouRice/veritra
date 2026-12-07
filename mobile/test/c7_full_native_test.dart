import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/core/roles/governance.dart';
import 'package:private_messenger/core/roles/posting_verdict.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/c7_channel_book.dart';
import 'package:private_messenger/crypto/c7_group_state.dart';
import 'package:private_messenger/crypto/c7_history.dart';
import 'package:private_messenger/crypto/c7_keys.dart';
import 'package:private_messenger/crypto/c7_two_part.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/crypto/native_crypto_service.dart';
import 'package:private_messenger/core/attachments.dart';
import 'package:private_messenger/crypto/c7_import.dart';
import 'package:private_messenger/storage/encrypted_database.dart'
    show C7FormerMark, LocalMessage, LocalMessageKind, LocalMessageState;
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/crypto/mls_limits.dart';

import 'l1_test_lists.dart';
import 'native_test_env.dart';
import 'private_channel_picks.dart';

// C7 full mode through real OpenMLS devices and NativeCryptoService
// (docs/designs/C7-channel-history.md, decisions 2 to 5 and Traces 1 to 4):
// records applied in sync order under C4 authority, posts sealed under the
// generation key, the rekey at a removal merge, `unsure` after a message a
// device could not apply, and the `history_sync` handover to a newcomer,
// keyless when its committer was unsure.

final _community = 'comm_${'1' * 32}';
final _channel = 'chan_${'3' * 32}';
const _conversation = 'conv_private_c7full';
const _shared = 'conv_shared_c7full';
final _channelA = 'chan_${'a' * 32}';
final _channelB = 'chan_${'b' * 32}';

/// A private channel's own group ([_conversation]) and a community's
/// shared group ([_shared], two open channels), judged by a role record in
/// which [admins] (and the owner, alice) may change the history setting.
class _Authority
    implements
        ConversationAuthority,
        ConversationCommunitySource,
        VerifiedRoleSource,
        C7ChannelListSource {
  _Authority(this.admins, {this.extra = const <String>[]});
  final Set<String> admins;

  /// Channels this device lists in the shared group besides A and B.
  final List<String> extra;

  @override
  String? conversationKind(String conversationId) =>
      conversationId == _shared ? 'community_shared' : 'community_channel';
  @override
  String? conversationChannel(String conversationId) =>
      conversationId == _shared ? null : _channel;
  @override
  List<String> c7Channels(String conversationId) => conversationId == _shared
      ? <String>[_channelA, _channelB, ...extra]
      : const <String>[];
  @override
  Set<String> memberAccounts(String conversationId) => const {};
  @override
  String? roleOf(String conversationId, String accountId) => null;
  @override
  String? conversationCommunity(String conversationId) => _community;
  @override
  String? privateGroupChannel(String conversationId) =>
      conversationId == _conversation ? _channel : null;
  @override
  GovernanceState? governanceOf(String conversationId) => GovernanceState(
        rev: 1,
        owner: 'acct_alice',
        ownerRev: 0,
        admins: {for (final admin in admins) admin: 1},
      );
  @override
  bool serverRestrictsPosting(String conversationId, String? channelId) =>
      false;
}

int _serverIds = 0;

/// How far every test client's clock runs ahead of the real one.
Duration _skew = Duration.zero;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final skip = nativeCryptoSkip();
  late NativeCryptoBindings bindings;
  setUp(() => _skew = Duration.zero);

  /// A device of account `acct_[name]`; [device] names a second device of
  /// the same account.
  Future<_Client> client(
    String name, {
    Set<String>? admins,
    String? device,
  }) async {
    bindings = NativeCryptoBindings.open(requireNativeCryptoLibrary());
    final c = await _Client.enroll(
      bindings,
      'acct_$name',
      'dev_${device ?? name}',
    );
    addTearDown(c.service.dispose);
    c.service.conversationAuthority = _Authority(admins ?? const {'acct_bob'});
    c.service.c7SealedBodies = true;
    // C3: these tests are not about who picks a private channel's readers.
    await pickForPrivateChannel(c.store, _conversation, [
      for (final n in ['alice', 'bob', 'carol', 'dave', 'erin']) 'acct_$n',
    ]);
    return c;
  }

  /// Alice makes the group with [members] and every one of them joins.
  /// What is left for [member] once its duties are settled and its join
  /// handover settled the channel only with a zero slot: the slow re-ask
  /// of review L-1, a day away.
  Future<void> expectOnlyReask(_Client member) async {
    final next = await member.service.c7NextDueAt([_conversation]);
    expect(next, isNotNull);
    expect(
      next!.difference(DateTime.now().toUtc()),
      greaterThan(c7ZeroHeadReask - const Duration(minutes: 1)),
    );
  }

  Future<void> group(_Client alice, List<_Client> members) async {
    await alice.service.initializeConversation(
      _conversation,
      <DeviceKeyPackage>[
        for (final member in members) await member.keyPackage(),
      ],
    );
    await _accept(alice, members, const []);
    // The creating commit is a membership commit too: Alice owes its
    // history_sync at once, and it settles everyone's duty for it.
    final due = await alice.service.c7DueWork([_conversation]);
    final sync = (await alice.service.c7Send(due.single))!;
    await alice.store.removePendingEnvelope(sync.idempotencyKey);
    for (final member in members) {
      await member.receive(alice, sync);
      expect(await member.service.c7DueWork([_conversation]), isEmpty);
    }
    expect(await alice.service.c7DueWork([_conversation]), isEmpty);
  }

  /// [actor] proposes a record and every client in [to] receives it; the
  /// actor's own copy comes back last, in sync order.
  Future<MessageEnvelope> propose(
    _Client actor,
    List<_Client> to, {
    required bool full,
    bool create = false,
  }) async {
    final sent = await actor.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: full,
      create: create,
    );
    await actor.store.removePendingEnvelope(sent.idempotencyKey);
    for (final member in to) {
      await member.receive(actor, sent);
    }
    await actor.receive(actor, sent);
    return sent;
  }

  test(
      'a full create applies everywhere in sync order and posts seal under '
      'the generation key', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    expect((await alice.view())!.full, isFalse);
    final sent = await alice.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: true,
      create: true,
    );
    await alice.store.removePendingEnvelope(sent.idempotencyKey);
    // Applied only when it comes back: pending until then.
    expect((await alice.view())!.pending, isTrue);
    expect((await alice.view())!.full, isFalse);
    await bob.receive(alice, sent);
    await alice.receive(alice, sent);
    for (final c in [alice, bob]) {
      final view = (await c.view())!;
      expect(view.full, isTrue, reason: c.deviceId);
      expect(view.status, 'ok');
      expect(view.pending, isFalse);
    }
    // Both hold the same generation; a post seals under it and opens on
    // the other side, which stays `ok` (the `gen` matches).
    final aliceKey = (await alice.book()).sealGenAt(await alice.epoch())!.key;
    expect((await bob.book()).sealGenAt(await bob.epoch())!.key, aliceKey);
    final post = await alice.send('in the period');
    expect(await alice.sealedUnderChannelKey(post), isTrue);
    // Generation keys never ride a history snapshot (K1 backups, K2).
    await alice.store.saveSession(
      Session(
        baseUrl: 'https://localhost:8443',
        token: 'token',
        accountId: alice.accountId,
        deviceId: alice.deviceId,
      ),
    );
    for (final omit in <bool>[false, true]) {
      final snapshot = utf8.decode(
        await alice.store.exportHistorySnapshot(omitDisappearing: omit),
      );
      expect(snapshot, isNot(contains(c7SettingPrefix)));
      expect(snapshot, isNot(contains(base64Encode(aliceKey!))));
    }
    await bob.receive(alice, post);
    expect((await bob.rows()).where((r) => r.kind == 'text'), hasLength(1));
    expect((await bob.view())!.status, 'ok');
    // A switch back to members_from_join ends the period: keys gone.
    await propose(bob, [alice], full: false);
    for (final c in [alice, bob]) {
      final book = await c.book();
      expect(book.mode, c7ModeMembersFromJoin);
      expect(book.gens, isEmpty);
    }
    final after = await alice.send('after the period');
    expect(await alice.sealedUnderChannelKey(after), isFalse);
  }, skip: skip);

  test(
      'rows record the generation their post was sealed under, and a '
      'targeted action seals under it only while its target is in the '
      'current period (decision 7)', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    final before = await alice.send('before the period');
    await bob.receive(alice, before);
    await propose(alice, [bob], full: true, create: true);
    final post = await alice.send('in the period');
    await bob.receive(alice, post);
    final key = (await alice.book()).sealGenAt(await alice.epoch())!.key!;
    String keyOf(MessageEnvelope sent) =>
        '${alice.deviceId}:${sent.idempotencyKey}';
    for (final c in [alice, bob]) {
      expect(
        (await c.store.loadMessage(keyOf(post)))!.c7Gen,
        c7GenTag(key),
        reason: c.deviceId,
      );
      expect(
        (await c.store.loadMessage(keyOf(before)))!.c7Gen,
        isNull,
        reason: c.deviceId,
      );
    }
    // An edit and a reaction to the period's post seal under the
    // generation; an edit to the earlier post never does.
    final edit = await alice.act(AppPayloadType.edit, <String, Object?>{
      'message_id': keyOf(post),
      'text': 'edited',
    });
    expect(await alice.sealedUnderChannelKey(edit), isTrue);
    final reaction = await bob.act(AppPayloadType.reaction, <String, Object?>{
      'message_id': keyOf(post),
      'reaction': '+1',
    });
    expect(await bob.sealedUnderChannelKey(reaction), isTrue);
    final oldEdit = await alice.act(AppPayloadType.edit, <String, Object?>{
      'message_id': keyOf(before),
      'text': 'edited',
    });
    expect(await alice.sealedUnderChannelKey(oldEdit), isFalse);
    // An unknown target is a random key too.
    final stray = await alice.act(AppPayloadType.delete, <String, Object?>{
      'message_id': 'dev_none:nothing',
    });
    expect(await alice.sealedUnderChannelKey(stray), isFalse);
    // Bob's row of Alice's edit is an action row: it records nothing, and
    // the edited post keeps its generation.
    await bob.receive(alice, edit);
    expect((await bob.store.loadMessage(keyOf(post)))!.body, 'edited');
    expect((await bob.store.loadMessage(keyOf(post)))!.c7Gen, c7GenTag(key));
    // Off and on again in the same epoch: a new period with a new key, so
    // the earlier post's actions go under random keys.
    await propose(bob, [alice], full: false);
    await propose(alice, [bob], full: true);
    final next = (await alice.book()).sealGenAt(await alice.epoch())!;
    expect(next.epoch, await alice.epoch());
    expect(c7GenTag(next.key!), isNot(c7GenTag(key)));
    final late = await alice.act(AppPayloadType.edit, <String, Object?>{
      'message_id': keyOf(post),
      'text': 'again',
    });
    expect(await alice.sealedUnderChannelKey(late), isFalse);
    final fresh = await alice.send('the next period');
    expect(await alice.sealedUnderChannelKey(fresh), isTrue);
    final freshEdit = await alice.act(AppPayloadType.delete, <String, Object?>{
      'message_id': keyOf(fresh),
    });
    expect(await alice.sealedUnderChannelKey(freshEdit), isTrue);
  }, skip: skip);

  test('a record from an account without authority changes nothing', () async {
    final alice = await client('alice');
    // Carol believes she is an admin; nobody else does.
    final carol = await client('carol', admins: const {'acct_carol'});
    await group(alice, [carol]);
    final sent = await carol.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: true,
      create: true,
    );
    await carol.store.removePendingEnvelope(sent.idempotencyKey);
    await alice.receive(carol, sent);
    final book = await alice.book();
    expect(book.hasHead, isFalse);
    expect(book.mode, c7ModeMembersFromJoin);
    // The record left a hidden action row and nothing else.
    final fromCarol = (await alice.rows())
        .where((row) => row.senderAccountId == 'acct_carol')
        .single;
    expect(fromCarol.kind, 'action');
    expect(fromCarol.senderHidden, isTrue);
  }, skip: skip);

  test('a removal rekeys every full channel at merge (Trace 1)', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final carol = await client('carol');
    await group(alice, [bob, carol]);
    await propose(alice, [bob, carol], full: true, create: true);
    final opened = await alice.epoch();
    final firstKey = (await alice.book()).sealGenAt(opened)!.key!;
    // Every generation key Carol holds before she is removed: what a
    // former member could keep (adversarial, brief C7).
    final carolKeys = <Uint8List>[
      for (final gen in (await carol.book()).gens)
        if (gen.key != null) Uint8List.fromList(gen.key!),
    ];
    expect(carolKeys, isNotEmpty);
    await alice.service.stageMembershipChange(
      _conversation,
      removes: [(accountId: 'acct_carol', deviceId: 'dev_carol')],
    );
    await _accept(alice, const [], [bob, carol]);
    final removal = await alice.epoch();
    expect(removal, opened + 1);
    final aliceBook = await alice.book();
    final bobBook = await bob.book();
    expect(aliceBook.gens.map((gen) => (gen.epoch, gen.close)), [
      (opened, removal),
      (removal, null),
    ]);
    expect(bobBook.gens.map((gen) => gen.epoch), [opened, removal]);
    final secondKey = aliceBook.sealGenAt(removal)!.key!;
    expect(secondKey, isNot(firstKey));
    expect(bobBook.sealGenAt(removal)!.key, secondKey);
    // The removed device keeps nothing (the re-add wipe).
    expect(
      await carol.store.loadSetting(c7GroupSetting(_conversation)),
      isNull,
    );
    expect(
      await carol.store.loadSetting(c7ChannelSetting(_conversation, _channel)),
      isNull,
    );
    // A post after the removal seals under the new generation.
    final post = await bob.send('after carol left');
    expect(await bob.sealedUnderChannelKey(post, key: secondKey), isTrue);
    await alice.receive(bob, post);
    expect((await alice.view())!.status, 'ok');
    // Carol, removed, cannot read the post with any key she kept: not the
    // channel generation (fails if the removal does not rekey), and not
    // through MLS (she is out of the group).
    for (final key in carolKeys) {
      expect(await bob.sealedUnderChannelKey(post, key: key), isFalse);
    }
    try {
      await carol.receive(bob, post);
    } on Object {
      // Refused outright is fine too; what matters is no plaintext.
    }
    expect(
      (await carol.rows()).where((row) => row.body == 'after carol left'),
      isEmpty,
    );
  }, skip: skip);

  test(
      'a newcomer drops history posts whose signature fails: zeroed, replayed '
      'under another action id, or another member\'s signed post claimed for '
      'this sender (adversarial, brief C7)', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final carol = await client('carol');
    final dave = await client('dave');
    await group(alice, [bob, carol]);
    final record = await propose(alice, [bob, carol], full: true, create: true);
    final opened = await alice.epoch();
    final chk = (await alice.book()).sealGenAt(opened)!.key!;
    final genuine = await bob.send('genuine post');
    final fromCarol = await carol.send('written by carol');
    final keys = C7Keys(bindings);

    ({Uint8List signature, Uint8List paddedVap1}) openAs(
      MessageEnvelope sent,
      String device,
    ) {
      final opened = keys.openBody(
        bodyKey: keys.postBodyKey(
          chk: chk,
          communityId: _community,
          channelId: _channel,
          senderDeviceId: device,
          actionId: sent.idempotencyKey,
        ),
        aad: C7Keys.bodyAad(
          conversationId: _conversation,
          channelId: _channel,
          senderDeviceId: device,
          actionId: sent.idempotencyKey,
        ),
        sealed: Uint8List.fromList(sent.sealedBody!),
      );
      return opened!;
    }

    // A member holding the generation key seals a body that opens for Bob's
    // device under a fresh action id: only the signature can catch it.
    Uint8List forge(String actionId, List<int> signature, List<int> vap1) =>
        keys.sealBody(
          bodyKey: keys.postBodyKey(
            chk: chk,
            communityId: _community,
            channelId: _channel,
            senderDeviceId: bob.deviceId,
            actionId: actionId,
          ),
          aad: C7Keys.bodyAad(
            conversationId: _conversation,
            channelId: _channel,
            senderDeviceId: bob.deviceId,
            actionId: actionId,
          ),
          signature: signature,
          paddedVap1: vap1,
        );
    final bobBody = openAs(genuine, bob.deviceId);
    final carolBody = openAs(fromCarol, carol.deviceId);
    // Each forgery carries a well-formed payload for its own action id and
    // Bob's device, so only the post signature can refuse it.
    Uint8List payloadFor(String actionId) => AppPayloadCodec().encode(
          type: AppPayloadType.text,
          conversationId: _conversation,
          senderDeviceId: bob.deviceId,
          actionId: actionId,
          // A private channel's own group names no channel in payloads.
          body: <String, Object?>{'text': 'forged $actionId'},
        );
    final forged = <String, Uint8List>{
      for (final (actionId, signature) in <(String, List<int>)>[
        // No signature at all (a signature's length of zero bytes).
        ('forged-zero-signature', Uint8List(deviceSignatureBytes)),
        // Bob's real signature, lifted from his genuine post.
        ('forged-replayed', bobBody.signature),
        // Carol's real signature over her own post, claimed for Bob.
        ('forged-impersonated', carolBody.signature),
      ])
        actionId: forge(actionId, signature, payloadFor(actionId)),
    };
    final epoch = (genuine.cryptoMetadata as Map)['mls_epoch'] as int;
    var ids = 0;
    C7HistoryRow row(String device, String actionId, List<int> body) =>
        C7HistoryRow(
          messageId: 'hist_${++ids}',
          senderDeviceId: device,
          actionId: actionId,
          channelId: _channel,
          createdAt: DateTime.now().toUtc(),
          epoch: epoch,
          body: Uint8List.fromList(body),
        );
    final channelRows = <C7HistoryRow>[
      row(bob.deviceId, genuine.idempotencyKey, genuine.sealedBody!),
      for (final entry in forged.entries)
        row(bob.deviceId, entry.key, entry.value),
    ];
    // Precondition: each forgery opens under the generation key, so the
    // signature, not the AEAD, is what must refuse it.
    for (final entry in forged.entries) {
      final opened = keys.openBody(
        bodyKey: keys.postBodyKey(
          chk: chk,
          communityId: _community,
          channelId: _channel,
          senderDeviceId: bob.deviceId,
          actionId: entry.key,
        ),
        aad: C7Keys.bodyAad(
          conversationId: _conversation,
          channelId: _channel,
          senderDeviceId: bob.deviceId,
          actionId: entry.key,
        ),
        sealed: entry.value,
      );
      expect(opened, isNotNull, reason: entry.key);
      expect(
        AppPayloadCodec().classify(
          opened!.paddedVap1,
          conversationId: _conversation,
          senderDeviceId: bob.deviceId,
          actionId: entry.key,
          channelId: _channel,
        ),
        isA<DecodedAppPayload>(),
        reason: entry.key,
      );
    }
    final recordMeta = record.cryptoMetadata as Map;
    final groupLevel = <C7HistoryRow>[
      C7HistoryRow(
        messageId: 'hist_record',
        senderDeviceId: alice.deviceId,
        actionId: record.idempotencyKey,
        channelId: recordMeta['channel_id'] as String?,
        createdAt: DateTime.now().toUtc(),
        epoch: recordMeta['mls_epoch'] as int,
        body: Uint8List.fromList(record.sealedBody!),
      ),
    ];
    await alice.service.stageMembershipChange(
      _conversation,
      adds: [await dave.keyPackage()],
    );
    await _accept(alice, [dave], [bob, carol]);
    final due = (await alice.service.c7DueWork([_conversation]))
        .whereType<C7DueSync>()
        .single;
    final join = (await alice.service.c7Send(due))!;
    await alice.store.removePendingEnvelope(join.idempotencyKey);
    await dave.receive(alice, join);
    expect(await dave.service.c7ImportDue([_conversation]), [_conversation]);
    final imported = await dave.service.c7ImportHistory(
      _conversation,
      groupLevel: C7HistoryPage(groupLevel, complete: true),
      channels: <String, C7HistoryPage>{
        _channel: C7HistoryPage(channelRows.reversed.toList(), complete: true),
      },
    );
    final bodies = [for (final row in await dave.rows()) row.body];
    expect(bodies, contains('genuine post'));
    expect(bodies, isNot(contains('written by carol')));
    expect(bodies.where((b) => (b ?? '').startsWith('forged')), isEmpty);
    expect(imported, 1);
    final keysSeen = {for (final row in await dave.rows()) row.key};
    for (final actionId in forged.keys) {
      expect(keysSeen, isNot(contains('${bob.deviceId}:$actionId')));
    }
  }, skip: skip);

  test(
    'a stripped body makes the group unsure; a later history_sync for the '
    "device's own head and key clears it; the newcomer takes the key",
    () async {
      final alice = await client('alice');
      final bob = await client('bob');
      final dave = await client('dave');
      await group(alice, [bob]);
      await propose(alice, [bob], full: true, create: true);
      final stripped = await alice.send('stripped');
      await bob.receive(alice, stripped, body: const <int>[]);
      expect((await bob.view())!.status, 'unsure');
      // An unsure device seals under random keys (I3).
      final random = await bob.send('while unsure');
      expect(await bob.sealedUnderChannelKey(random), isFalse);
      expect(await alice.sealedUnderChannelKey(random), isFalse);
      await alice.receive(bob, random);
      // Alice adds Dave; as the committer her history_sync is due at once.
      await alice.service.stageMembershipChange(
        _conversation,
        adds: [await dave.keyPackage()],
      );
      await _accept(alice, [dave], [bob]);
      final forEpoch = await alice.epoch();
      final due = await alice.service.c7DueWork([_conversation]);
      expect(due.whereType<C7DueSync>().single.forEpoch, forEpoch);
      // Bob's own duty waits for its jittered delay.
      expect(
        (await bob.service.c7DueWork([_conversation])).whereType<C7DueSync>(),
        isEmpty,
      );
      final sync = (await alice.service.c7Send(due.single))!;
      await alice.store.removePendingEnvelope(sync.idempotencyKey);
      expect(sync.sealedBody!.length, c7HistorySyncBodyLength(1));
      expect((sync.cryptoMetadata as Map).containsKey('channel_id'), isFalse);
      expect(await alice.service.c7DueWork([_conversation]), isEmpty);
      await bob.receive(alice, sync);
      await dave.receive(alice, sync);
      // Bob: own head and key, for an epoch above the miss: `ok` again, and
      // his duty for that commit is settled by Alice's matching slots.
      expect((await bob.view())!.status, 'ok');
      expect((await bob.group()).duties[forEpoch]!.settled, isTrue);
      // Dave: head and key from the slot; seals under the same key.
      final daveView = (await dave.view())!;
      expect(daveView.full, isTrue);
      expect(daveView.status, 'ok');
      final key = (await alice.book()).sealGenAt(forEpoch)!.key;
      expect((await dave.book()).sealGenAt(forEpoch)!.key, key);
      final fromDave = await dave.send('hello from the newcomer');
      expect(await alice.sealedUnderChannelKey(fromDave), isTrue);
      expect((await dave.group()).joinSynced, isTrue);
      expect(await dave.service.c7DueWork([_conversation]), isEmpty);
    },
    skip: skip,
  );

  test(
      'a history_sync for an epoch no membership commit produced clears '
      'nothing', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    await propose(alice, [bob], full: true, create: true);
    await bob.receive(alice, await alice.send('lost'), body: const <int>[]);
    expect((await bob.view())!.status, 'unsure');
    // A member (here Alice's device, tampered with) sends her own head and
    // key in a history_sync claiming a later commit that never happened.
    final now = await alice.epoch();
    final forged = (await alice.group()).withSnapshot(
        now + 5,
        {
          _channel: (await alice.book()).snapshot(now),
        },
        0);
    await alice.store.saveSetting(
      c7GroupSetting(_conversation),
      forged.encode(),
    );
    final sync = (await alice.service.c7Send(
      C7DueSync(_conversation, now + 5),
    ))!;
    await alice.store.removePendingEnvelope(sync.idempotencyKey);
    await bob.receive(alice, sync);
    expect((await bob.view())!.status, 'unsure');
    // The same slots for the real commit epoch do not clear it either: the
    // miss happened in that epoch, so only a later commit can (I3).
    final real = (await alice.group()).withSnapshot(
        now,
        {
          _channel: (await alice.book()).snapshot(now),
        },
        0);
    await alice.store.saveSetting(c7GroupSetting(_conversation), real.encode());
    final again = (await alice.service.c7Send(C7DueSync(_conversation, now)))!;
    await alice.store.removePendingEnvelope(again.idempotencyKey);
    await bob.receive(alice, again);
    expect((await bob.view())!.status, 'unsure');
  }, skip: skip);

  test(
      'a newcomer added by an unsure committer adopts no keyless head and '
      'keeps asking with backoff; an honest member answers and it is ok '
      '(owner answer "Newcomer keeps asking")', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final dave = await client('dave');
    await group(alice, [bob]);
    await propose(alice, [bob], full: true, create: true);
    // Bob misses one of Alice's messages, then adds Dave.
    await bob.receive(alice, await alice.send('lost'), body: const <int>[]);
    expect((await bob.view())!.status, 'unsure');
    await bob.service.stageMembershipChange(
      _conversation,
      adds: [await dave.keyPackage()],
    );
    await _accept(bob, [dave], [alice]);
    final joinEpoch = await bob.epoch();
    final due = await bob.service.c7DueWork([_conversation]);
    final sync = (await bob.service.c7Send(due.single))!;
    await bob.store.removePendingEnvelope(sync.idempotencyKey);
    await dave.receive(bob, sync);
    // Its slot gives no working key: not adopted, and the join is not
    // synced, so no import starts and the request stays armed.
    expect((await dave.book()).hasHead, isFalse);
    expect((await dave.group()).joinSynced, isFalse);
    expect(await dave.service.c7ImportDue([_conversation]), isEmpty);
    final post = await dave.send('no key yet');
    expect(await alice.sealedUnderChannelKey(post), isFalse);
    // Alice's duty is not settled by slots without her key.
    await alice.receive(bob, sync);
    expect((await alice.group()).duties[joinEpoch]!.settled, isFalse);
    // Dave asks after a minute, and again after each wait, doubling.
    expect(await dave.service.c7DueWork([_conversation]), isEmpty);
    _skew = c7RequestDelay + const Duration(seconds: 1);
    final ask = (await dave.service.c7DueWork([
      _conversation,
    ]))
        .whereType<C7DueRequest>()
        .single;
    final request = (await dave.service.c7Send(ask))!;
    await dave.store.removePendingEnvelope(request.idempotencyKey);
    expect((await dave.group()).requestsSent, 1);
    expect(await dave.service.c7DueWork([_conversation]), isEmpty);
    _skew += c7RequestDelayAfter(1) + const Duration(seconds: 1);
    final again = (await dave.service.c7DueWork([
      _conversation,
    ]))
        .whereType<C7DueRequest>()
        .single;
    final second = (await dave.service.c7Send(again))!;
    await dave.store.removePendingEnvelope(second.idempotencyKey);
    expect((await dave.group()).requestsSent, 2);
    // Alice, who holds the key, answers the request after her delay.
    await alice.receive(dave, request);
    _skew += c7FallbackCap + const Duration(seconds: 1);
    final answer = (await alice.service.c7DueWork([
      _conversation,
    ]))
        .whereType<C7DueSync>()
        .single;
    expect(answer.forEpoch, joinEpoch);
    final honest = (await alice.service.c7Send(answer))!;
    await alice.store.removePendingEnvelope(honest.idempotencyKey);
    await dave.receive(alice, honest);
    final view = (await dave.view())!;
    expect(view.full, isTrue);
    expect(view.status, 'ok');
    final group_ = await dave.group();
    expect(group_.joinSynced, isTrue);
    expect(group_.requestDueAtMs, isNull);
    expect(await dave.service.c7ImportDue([_conversation]), [_conversation]);
    expect(
      await alice.sealedUnderChannelKey(await dave.send('now with a key')),
      isTrue,
    );
  }, skip: skip);

  test(
      'an own record sequenced after a membership commit is stale and is '
      'proposed again', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final dave = await client('dave');
    await group(alice, [bob]);
    final sent = await alice.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: true,
      create: true,
    );
    await alice.store.removePendingEnvelope(sent.idempotencyKey);
    // Bob's add is sequenced before Alice's record.
    await bob.service.stageMembershipChange(
      _conversation,
      adds: [await dave.keyPackage()],
    );
    await _accept(bob, [dave], [alice]);
    await bob.receive(alice, sent);
    await alice.receive(alice, sent);
    expect((await bob.book()).hasHead, isFalse, reason: 'below the floor');
    final view = (await alice.view())!;
    expect(view.ownNotice, 'stale');
    expect(view.full, isFalse);
    final again = (await alice.service.c7DueWork([
      _conversation,
    ]))
        .whereType<C7DueRepropose>()
        .single;
    expect(again.full, isTrue);
    await propose(alice, [bob, dave], full: again.full, create: true);
    for (final c in [alice, bob, dave]) {
      expect((await c.view())!.full, isTrue, reason: c.deviceId);
    }
    expect((await alice.view())!.ownNotice, isNull);
  }, skip: skip);
  test(
      'a message passed over as expired makes the group unsure in the same '
      'commit as its tombstone', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    await propose(alice, [bob], full: true, create: true);
    expect((await bob.view())!.status, 'ok');
    final cursor = await bob.store.loadSyncCursor();
    final event = bob.nextEvent();
    await bob.service.c7CommitExpiredSkip(
      SyncEventCommit(
        eventKey: 'expired:$event:srv_gone',
        conversationId: _conversation,
        expectedCursor: cursor,
        cursor: event,
      ),
    );
    expect(await bob.store.loadSyncCursor(), event);
    expect((await bob.view())!.status, 'unsure');
    final random = await bob.send('after the gap');
    expect(await alice.sealedUnderChannelKey(random), isFalse);
    // Alice met no gap: she still seals under the generation key.
    final keyed = await alice.send('no gap here');
    expect(await bob.sealedUnderChannelKey(keyed), isTrue);
  }, skip: skip);

  test(
      "a second device of the same account applies the first's record as a "
      'live record, and its own proposal for the same seq loses', () async {
    final alice = await client('alice');
    final phone = await client('alice', device: 'alice_phone');
    final bob = await client('bob');
    await group(alice, [phone, bob]);
    // The phone creates the channel full: Alice's desktop takes it live.
    await propose(phone, [alice, bob], full: true, create: true);
    for (final device in [alice, phone, bob]) {
      final view = (await device.view())!;
      expect(view.full, isTrue);
      expect(view.status, 'ok');
      expect(view.pending, isFalse);
    }
    final post = await alice.send('from the desktop');
    expect(await phone.sealedUnderChannelKey(post), isTrue);
    await phone.receive(alice, post);
    await bob.receive(alice, post);
    // Both devices switch the setting off at once; the phone's record is
    // sequenced first. On the desktop it is a live record from another
    // device (not an own echo): it applies, and the desktop's own proposal
    // for the same seq is lost at once; its echo later changes nothing.
    final fromDesktop = await alice.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: false,
    );
    await alice.store.removePendingEnvelope(fromDesktop.idempotencyKey);
    final fromPhone = await phone.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: false,
    );
    await phone.store.removePendingEnvelope(fromPhone.idempotencyKey);
    expect((await alice.view())!.pending, isTrue);
    await alice.receive(phone, fromPhone);
    final taken = (await alice.view())!;
    expect(taken.full, isFalse);
    expect(taken.pending, isFalse);
    expect(taken.ownNotice, 'lost');
    await phone.receive(phone, fromPhone);
    await bob.receive(phone, fromPhone);
    await alice.receive(alice, fromDesktop);
    await phone.receive(alice, fromDesktop);
    await bob.receive(alice, fromDesktop);
    final desktop = (await alice.view())!;
    expect(desktop.pending, isFalse);
    expect(desktop.ownNotice, 'lost');
    final head = (await phone.book()).headBytes;
    for (final device in [alice, phone, bob]) {
      expect((await device.view())!.full, isFalse);
      expect((await device.book()).headBytes, head);
    }
    expect((await phone.view())!.ownNotice, isNull);
  }, skip: skip);

  test(
      'an own proposal that never comes back times out, and the device may '
      'propose again', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    await propose(alice, [bob], full: true, create: true);
    final lost = await alice.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: false,
    );
    await alice.store.removePendingEnvelope(lost.idempotencyKey);
    expect((await alice.view())!.pending, isTrue);
    await expectLater(
      alice.service.c7ProposeRecord(_conversation, _channel, full: false),
      throwsStateError,
    );
    _skew = c7ProposalTimeout + const Duration(seconds: 1);
    final timedOut = (await alice.view())!;
    expect(timedOut.pending, isFalse);
    expect(timedOut.ownNotice, 'timeout');
    // The first never reaches anyone; the second applies everywhere.
    await propose(alice, [bob], full: false);
    for (final device in [alice, bob]) {
      expect((await device.view())!.full, isFalse);
    }
    expect((await alice.view())!.ownNotice, isNull);
    expect((await alice.book()).late, hasLength(1));
  }, skip: skip);

  test(
      'a timed-out proposal that comes back late applies here too, and the '
      'newer one for the same seq is lost', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    await propose(alice, [bob], full: true, create: true);
    // The switch off is slow to come back; Alice proposes a new period.
    final slow = await alice.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: false,
    );
    await alice.store.removePendingEnvelope(slow.idempotencyKey);
    _skew = c7ProposalTimeout + const Duration(seconds: 1);
    final newer = await alice.service.c7ProposeRecord(
      _conversation,
      _channel,
      full: true,
    );
    await alice.store.removePendingEnvelope(newer.idempotencyKey);
    // The server sequenced the slow one first: Bob switches off, and so
    // must Alice, or she would keep sealing under a key Bob dropped.
    await bob.receive(alice, slow);
    await alice.receive(alice, slow);
    await bob.receive(alice, newer);
    await alice.receive(alice, newer);
    final view = (await alice.view())!;
    expect(view.full, isFalse);
    expect(view.pending, isFalse);
    expect(view.ownNotice, 'lost');
    expect((await alice.book()).late, isEmpty);
    expect((await bob.view())!.full, isFalse);
    expect((await alice.book()).headBytes, (await bob.book()).headBytes);
    final after = await alice.send('after the switch off');
    expect(await bob.sealedUnderChannelKey(after), isFalse);
  }, skip: skip);

  test(
      'four timed-out proposals that left the outbox fill late: a fifth is '
      'refused, and all four flushed together leave one head everywhere '
      '(review M1)', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    await propose(alice, [bob], full: true, create: true);
    final step = c7ProposalTimeout + const Duration(seconds: 1);
    final sent = <MessageEnvelope>[];
    for (var i = 1; i <= c7LateProposalLimit; i++) {
      final proposal = await alice.service.c7ProposeRecord(
        _conversation,
        _channel,
        full: false,
      );
      // Sent, but the server is slow to send it back.
      await alice.store.removePendingEnvelope(proposal.idempotencyKey);
      sent.add(proposal);
      _skew = step * i;
    }
    // A fifth would push the first out of late; should that one come back,
    // Bob would apply it and Alice would not.
    await expectLater(
      alice.service.c7ProposeRecord(_conversation, _channel, full: false),
      throwsStateError,
    );
    for (final proposal in sent) {
      await bob.receive(alice, proposal);
      await alice.receive(alice, proposal);
    }
    expect((await alice.book()).headBytes, (await bob.book()).headBytes);
    expect((await alice.view())!.full, isFalse);
    expect((await bob.view())!.full, isFalse);
    expect((await alice.book()).late, isEmpty);
    // With the echoes back, Alice may propose again.
    await propose(alice, [bob], full: true);
    expect((await alice.book()).headBytes, (await bob.book()).headBytes);
    expect((await bob.view())!.full, isTrue);
  }, skip: skip);

  test(
      'a timed-out proposal still waiting in the outbox is cancelled by the '
      'next one, so an offline admin is never blocked; one that was sent '
      'after all fails closed (review M1)', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    await propose(alice, [bob], full: true, create: true);
    final step = c7ProposalTimeout + const Duration(seconds: 1);
    final made = <MessageEnvelope>[];
    for (var i = 0; i <= c7LateProposalLimit + 1; i++) {
      _skew = step * i;
      made.add(
        await alice.service.c7ProposeRecord(
          _conversation,
          _channel,
          full: false,
        ),
      );
    }
    final queued = <String>{
      for (final record in await alice.store.pendingEnvelopeRecords())
        record.envelope.idempotencyKey,
    };
    expect(queued.intersection({for (final e in made) e.idempotencyKey}), {
      made.last.idempotencyKey,
    });
    expect((await alice.book()).late, isEmpty);
    expect((await alice.group()).released, [
      for (final e in made.take(made.length - 1)) e.idempotencyKey,
    ]);
    // The first was already on its way when it was cancelled: Bob applies
    // it, and Alice, who no longer holds it, fails closed.
    await bob.receive(alice, made.first);
    await alice.receive(alice, made.first);
    expect((await bob.view())!.full, isFalse);
    expect((await alice.view())!.status, 'unsure');
    final post = await alice.send('after the lost switch');
    expect(await alice.sealedUnderChannelKey(post), isFalse);
  }, skip: skip);

  test(
      'a record that changes the setting is a system line on every device; '
      'a create in the default mode is none', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    await group(alice, [bob]);
    final create = await propose(alice, [bob], full: true, create: true);
    final createKey = '${alice.deviceId}:${create.idempotencyKey}';
    for (final device in [alice, bob]) {
      expect(await device.service.c7HistoryLines(_conversation), <String, bool>{
        createKey: true,
      });
    }
    final off = await propose(alice, [bob], full: false);
    final offKey = '${alice.deviceId}:${off.idempotencyKey}';
    for (final device in [alice, bob]) {
      expect(await device.service.c7HistoryLines(_conversation), <String, bool>{
        createKey: true,
        offKey: false,
      });
    }
    // Off again changes nothing but the chain: no line.
    await propose(alice, [bob], full: false);
    expect(await bob.service.c7HistoryLines(_conversation), hasLength(2));
  }, skip: skip);

  test(
      "a member's duty reports when it falls due, and nothing once the "
      'committer\'s history_sync settles it', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final dave = await client('dave');
    await group(alice, [bob]);
    // The channel has no record yet, so the handover settled it with a
    // zero slot: only the slow re-ask is left (review L-1).
    await expectOnlyReask(bob);
    await alice.service.stageMembershipChange(
      _conversation,
      adds: [await dave.keyPackage()],
    );
    await _accept(alice, [dave], [bob]);
    final due = (await bob.service.c7NextDueAt([_conversation]))!;
    final wait = due.difference(DateTime.now().toUtc());
    expect(wait, greaterThan(c7FallbackBase - const Duration(seconds: 2)));
    expect(wait, lessThanOrEqualTo(c7FallbackCap));
    // Dave asks after a minute if nothing comes.
    expect(await dave.service.c7NextDueAt([_conversation]), isNotNull);
    final sync = (await alice.service.c7Send(
      (await alice.service.c7DueWork([_conversation])).single,
    ))!;
    await alice.store.removePendingEnvelope(sync.idempotencyKey);
    await bob.receive(alice, sync);
    await dave.receive(alice, sync);
    await expectOnlyReask(bob);
    await expectOnlyReask(dave);
  }, skip: skip);

  test(
      'a history_sync and its request name their epoch for the server, and '
      'a member settles its duty when the server says the newcomers have '
      'one (owner answer Q3)', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final dave = await client('dave');
    await group(alice, [bob]);
    await alice.service.stageMembershipChange(
      _conversation,
      adds: [await dave.keyPackage()],
    );
    await _accept(alice, [dave], [bob]);
    final joined = await dave.epoch();
    final sync = (await alice.service.c7Send(
      (await alice.service.c7DueWork([_conversation])).single,
    ))!;
    await alice.store.removePendingEnvelope(sync.idempotencyKey);
    expect(sync.cryptoMetadata[c7SyncForEpochKey], joined);
    expect(sync.cryptoMetadata.containsKey(c7SyncRequestForEpochKey), isFalse);
    expect(sync.cryptoMetadata.containsKey('channel_id'), isFalse);
    // Bob never receives it; the server's answer settles his duty.
    expect(await bob.service.c7NextDueAt([_conversation]), isNotNull);
    await bob.service.c7SyncDelivered(_conversation, joined);
    await expectOnlyReask(bob);
    _skew = c7FallbackCap + const Duration(seconds: 1);
    expect(await bob.service.c7DueWork([_conversation]), isEmpty);
    // An epoch without a duty, or one already settled, changes nothing.
    await bob.service.c7SyncDelivered(_conversation, joined + 5);
    await bob.service.c7SyncDelivered(_conversation, joined);
    expect(await bob.service.c7DueWork([_conversation]), isEmpty);
    // Dave's request names his own join epoch.
    final request = (await dave.service.c7Send(
      (await dave.service.c7DueWork([_conversation])).single,
    ))!;
    await dave.store.removePendingEnvelope(request.idempotencyKey);
    expect(request.cryptoMetadata[c7SyncRequestForEpochKey], joined);
    expect(request.cryptoMetadata.containsKey(c7SyncForEpochKey), isFalse);
  }, skip: skip);

  test(
    'a newcomer imports the whole period through the backward walk, with '
    'every window, signature and type check (decisions 5, 6, 8 and 10)',
    () async {
      final alice = await client('alice');
      final bob = await client('bob');
      final carol = await client('carol');
      final erin = await client('erin');
      final dave = await client('dave');
      await group(alice, [bob, carol]);
      var ids = 0;
      final rows = <C7HistoryRow>[];
      // What the history route would serve dave, newest first in the end.
      void served(MessageEnvelope sent, String device, {int? epoch}) {
        final metadata = sent.cryptoMetadata as Map;
        rows.add(
          C7HistoryRow(
            messageId: 'hist_${++ids}',
            senderDeviceId: device,
            actionId: sent.idempotencyKey,
            channelId: metadata['channel_id'] as String?,
            createdAt: DateTime.now().toUtc(),
            epoch: epoch ?? metadata['mls_epoch'] as int,
            body: Uint8List.fromList(sent.sealedBody!),
          ),
        );
      }

      Future<MessageEnvelope> syncFor(int epoch) async {
        final due = (await alice.service.c7DueWork([
          _conversation,
        ]))
            .whereType<C7DueSync>()
            .where((d) => d.forEpoch == epoch)
            .single;
        final sync = (await alice.service.c7Send(due))!;
        await alice.store.removePendingEnvelope(sync.idempotencyKey);
        return sync;
      }

      String keyOf(_Client from, MessageEnvelope sent) =>
          '${from.deviceId}:${sent.idempotencyKey}';
      final carolKey = await carol.service.currentSigningKey();
      final before = await alice.send('before the period');
      served(before, alice.deviceId);
      final record = await propose(
        alice,
        [bob, carol],
        full: true,
        create: true,
      );
      served(record, alice.deviceId);
      final opened = await alice.epoch();
      final first = await bob.send('first period');
      served(first, bob.deviceId);
      final fromCarol = await carol.send('from carol');
      served(fromCarol, carol.deviceId);
      // An add keeps the generation: its window now spans two epochs.
      await alice.service.stageMembershipChange(
        _conversation,
        adds: [await erin.keyPackage()],
      );
      await _accept(alice, [erin], [bob, carol]);
      final added = await alice.epoch();
      final addSync = await syncFor(added);
      served(addSync, alice.deviceId);
      // Erin takes the key, so her post is one a former member's key opens.
      await erin.receive(alice, addSync);
      final inWindow = await bob.send('second epoch of the window');
      served(inWindow, bob.deviceId);
      // Signed at `added`, served as the window's other epoch: dropped.
      final relabelled = await bob.send('relabelled');
      served(relabelled, bob.deviceId, epoch: opened);
      // Sealed under the first generation; served below in its closing
      // epoch.
      final closing = await bob.send('closing epoch');
      final fromErin = await erin.send('from erin');
      served(fromErin, erin.deviceId);
      final gone = await bob.send('deleted by its author');
      served(gone, bob.deviceId);
      served(
        await bob.act(AppPayloadType.delete, <String, Object?>{
          'message_id': keyOf(bob, gone),
        }),
        bob.deviceId,
      );
      // Two removals: dave's own slot wraps back one generation only.
      await alice.service.stageMembershipChange(
        _conversation,
        removes: [(accountId: 'acct_carol', deviceId: 'dev_carol')],
      );
      await _accept(alice, const [], [bob, carol, erin]);
      final removal = await alice.epoch();
      served(await syncFor(removal), alice.deviceId);
      final firstKey = (await bob.book()).genAt(_conversation, opened)!.key!;
      expect(await bob.sealedUnderChannelKey(closing, key: firstKey), isTrue);
      final attachment = await alice.act(
        AppPayloadType.attachmentManifest,
        <String, Object?>{
          'attachments': <Object?>[
            <String, Object?>{
              'id': 'blob_pre_join',
              'file_name': 'pre-join.txt',
              'media_type': 'text/plain',
              'plaintext_size': 1,
              'ciphertext_size': 21,
              'conversation_id': _conversation,
            },
          ],
        },
      );
      served(attachment, alice.deviceId);
      await alice.service.stageMembershipChange(
        _conversation,
        removes: [(accountId: 'acct_erin', deviceId: 'dev_erin')],
      );
      await _accept(alice, const [], [bob, erin]);
      final second = await alice.epoch();
      served(await syncFor(second), alice.deviceId);
      final last = await alice.send('last generation');
      served(last, alice.deviceId);
      served(
        await bob.act(AppPayloadType.edit, <String, Object?>{
          'message_id': keyOf(bob, first),
          'text': 'first, edited',
        }),
        bob.deviceId,
      );
      // Dave joins and takes his handover live.
      await alice.service.stageMembershipChange(
        _conversation,
        adds: [await dave.keyPackage()],
      );
      await _accept(alice, [dave], [bob]);
      final join = await syncFor(await alice.epoch());
      await dave.receive(alice, join);
      expect((await dave.book()).gens.map((gen) => gen.epoch), [
        removal,
        second,
      ]);
      expect(await dave.service.c7ImportDue([_conversation]), [_conversation]);
      final groupLevel = <C7HistoryRow>[
        for (final row in rows.reversed)
          if (row.channelId == null) row,
      ];
      final channel = <C7HistoryRow>[
        for (final row in rows.reversed)
          if (row.channelId == _channel) row,
      ];
      // Review L2: a post from after Dave's join, which history serves at its
      // own epoch. It opens under the current generation, but history is
      // only what came before the join, so it is refused there.
      final afterJoin = await alice.send('after the join');
      channel.insert(
        0,
        C7HistoryRow(
          messageId: 'hist_after_join',
          senderDeviceId: alice.deviceId,
          actionId: afterJoin.idempotencyKey,
          channelId: _channel,
          createdAt: DateTime.now().toUtc(),
          epoch: await alice.epoch(),
          body: Uint8List.fromList(afterJoin.sealedBody!),
        ),
      );
      // Closing-epoch body, served under the removal's epoch label: the
      // window there is the next generation's, so it never opens.
      channel.insert(
        0,
        C7HistoryRow(
          messageId: 'hist_closing',
          senderDeviceId: bob.deviceId,
          actionId: closing.idempotencyKey,
          channelId: _channel,
          createdAt: DateTime.now().toUtc(),
          epoch: removal,
          body: Uint8List.fromList(closing.sealedBody!),
        ),
      );
      // Review L-10: a former member's device list is fetched before the
      // import's serialized section; other crypto work goes through while
      // the fetch hangs.
      final fetch = Completer<void>();
      final fetching = Completer<void>();
      sharedTestDeviceLists.onFetch = () {
        if (!fetching.isCompleted) fetching.complete();
        return fetch.future;
      };
      addTearDown(() => sharedTestDeviceLists.onFetch = null);
      final importing = dave.service.c7ImportHistory(
        _conversation,
        groupLevel: C7HistoryPage(groupLevel, complete: true),
        channels: <String, C7HistoryPage>{
          _channel: C7HistoryPage(channel, complete: false),
        },
        formerKeys: <C7FormerKey>[
          // Review M2: the server names Alice as the owner of Carol's device.
          // The post verifies under that key, but no signed list of Alice's
          // has the device, so it shows with no name.
          C7FormerKey(
            deviceId: carol.deviceId,
            accountId: alice.accountId,
            signingKey: carolKey,
          ),
          // Erin's own list has her device with this key: named.
          C7FormerKey(
            deviceId: erin.deviceId,
            accountId: erin.accountId,
            signingKey: await erin.service.currentSigningKey(),
          ),
          // The server lists a key for a device in the tree: never used.
          C7FormerKey(
            deviceId: bob.deviceId,
            accountId: bob.accountId,
            signingKey: carolKey,
          ),
        ],
      );
      // Only once the fetch hangs: the import holds the lock by then if it
      // fetches inside it.
      await fetching.future.timeout(const Duration(seconds: 3));
      await dave.service
          .c7DueWork([_conversation]).timeout(const Duration(seconds: 3));
      sharedTestDeviceLists.onFetch = null;
      fetch.complete();
      final imported = await importing;
      // The walk adopted the first generation from the removal's
      // history_sync, closing where the second opens; the period's record
      // stops it there.
      expect((await dave.book()).gens.map((gen) => (gen.epoch, gen.close)), [
        (opened, removal),
        (removal, second),
        (second, null),
      ]);
      final byKey = <String, LocalMessage>{
        for (final row in await dave.rows()) row.key: row,
      };
      String text(_Client from, MessageEnvelope sent) =>
          byKey[keyOf(from, sent)]!.body!;
      expect(text(bob, first), 'first, edited');
      expect(text(bob, inWindow), 'second epoch of the window');
      expect(text(alice, last), 'last generation');
      expect(text(carol, fromCarol), 'from carol');
      expect(text(erin, fromErin), 'from erin');
      expect(imported, 6);
      for (final (from, sent) in <(_Client, MessageEnvelope)>[
        (alice, before), // before the period: no key opens it
        (bob, relabelled), // its signed epoch is not the route's
        (bob, closing), // served in its generation's closing epoch
        (bob, gone), // deleted by its author
        (alice, record), // a record is never applied from history
        (alice, afterJoin), // at or after the join: not history (review L2)
      ]) {
        expect(
          byKey.containsKey(keyOf(from, sent)),
          isFalse,
          reason: sent.idempotencyKey,
        );
      }
      // Every imported post records its generation; the attachment is a
      // placeholder whose stored row holds nothing of its manifest.
      expect(byKey[keyOf(bob, first)]!.c7Gen, c7GenTag(firstKey));
      final hidden = byKey[keyOf(alice, attachment)]!;
      expect(hidden.kind, LocalMessageKind.attachment);
      expect(hidden.body, c7HiddenAttachmentBody);
      expect(AttachmentEntry.listFromBody(hidden.body), isEmpty);
      for (final row in byKey.values) {
        expect(row.body ?? '', isNot(contains('blob_pre_join')));
        expect(row.state, LocalMessageState.received);
      }
      // The former members' posts are marked on their rows (schema 42); no
      // other row is. Erin's name is proven by her signed list; the account
      // the server named for Carol's device is not (review M2).
      expect(
        {
          for (final row in byKey.values)
            if (row.c7Former != null) row.key: row.c7Former,
        },
        {
          keyOf(carol, fromCarol): C7FormerMark.unnamed,
          keyOf(erin, fromErin): C7FormerMark.named,
        },
      );
      // Paging: the channel is full and the page was cut short.
      expect(
        await dave.service.c7EarlierCursor(_conversation, _channel),
        channel.last.messageId,
      );
      // Run again (a crash before the app saw the result): nothing doubles.
      expect(await dave.service.c7ImportDue([_conversation]), isEmpty);
      expect(
        await dave.service.c7ImportHistory(
          _conversation,
          groupLevel: C7HistoryPage(groupLevel, complete: true),
          channels: <String, C7HistoryPage>{
            _channel: C7HistoryPage(channel, complete: false),
          },
        ),
        0,
      );
      final again = await dave.service.c7ImportHistory(
        _conversation,
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        channels: <String, C7HistoryPage>{
          _channel: C7HistoryPage(channel, complete: true),
        },
        first: false,
      );
      expect(again, 6);
      expect((await dave.rows()).length, byKey.length);
      expect(
        await dave.service.c7EarlierCursor(_conversation, _channel),
        isNull,
      );
    },
    skip: skip,
  );

  test(
      'in a shared group the walk finds the channel\'s slot after another '
      'channel\'s, and imports only that channel\'s posts', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final carol = await client('carol');
    final erin = await client('erin');
    final dave = await client('dave');
    await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
      await bob.keyPackage(),
      await carol.keyPackage(),
      await erin.keyPackage(),
    ]);
    await _accept(alice, [bob, carol, erin], const [], conversation: _shared);
    // Channel B (sorted after A in every history_sync) goes full.
    final record = await alice.service.c7ProposeRecord(
      _shared,
      _channelB,
      full: true,
      create: true,
      layoutGeneration: 1,
    );
    await alice.store.removePendingEnvelope(record.idempotencyKey);
    await alice.receive(alice, record);
    for (final member in [bob, carol, erin]) {
      await member.receive(alice, record);
    }
    Future<MessageEnvelope> post(String channel, String text) async {
      final sent = await alice.service.encryptChannelPayload(
        _shared,
        AppPayloadType.text,
        <String, Object?>{'text': text},
        channelId: channel,
        layoutGeneration: 1,
      );
      await alice.store.removePendingEnvelope(sent.idempotencyKey);
      return sent;
    }

    Future<MessageEnvelope> syncFor(int epoch) async {
      final due = (await alice.service.c7DueWork([
        _shared,
      ]))
          .whereType<C7DueSync>()
          .where((d) => d.forEpoch == epoch)
          .single;
      final sync = (await alice.service.c7Send(due))!;
      await alice.store.removePendingEnvelope(sync.idempotencyKey);
      return sync;
    }

    C7HistoryRow served(MessageEnvelope sent, int id) {
      final metadata = sent.cryptoMetadata as Map;
      return C7HistoryRow(
        messageId: 'hist_$id',
        senderDeviceId: alice.deviceId,
        actionId: sent.idempotencyKey,
        channelId: metadata['channel_id'] as String?,
        createdAt: DateTime.now().toUtc(),
        epoch: metadata['mls_epoch'] as int,
        body: Uint8List.fromList(sent.sealedBody!),
      );
    }

    final inB = await post(_channelB, 'in B, first generation');
    final inA = await post(_channelA, 'in A');
    final syncs = <MessageEnvelope>[];
    final members = [bob, carol, erin];
    for (final gone in [carol, erin]) {
      await alice.service.stageMembershipChange(
        _shared,
        removes: [(accountId: gone.accountId, deviceId: gone.deviceId)],
      );
      await _accept(alice, const [], members, conversation: _shared);
      members.remove(gone);
      syncs.add(
        await syncFor((await alice.service.groupEpoch(_shared))!.epoch),
      );
    }
    expect(syncs.first.sealedBody!.length, c7HistorySyncBodyLength(2));
    await alice.service.stageMembershipChange(
      _shared,
      adds: [await dave.keyPackage()],
    );
    await _accept(alice, [dave], [bob], conversation: _shared);
    await dave.receive(
      alice,
      await syncFor((await alice.service.groupEpoch(_shared))!.epoch),
    );
    final before = C7ChannelBook.decode(
      await dave.store.loadSetting(c7ChannelSetting(_shared, _channelB)),
      _channelB,
      _shared,
    );
    expect(before.gens, hasLength(2));
    final imported = await dave.service.c7ImportHistory(
      _shared,
      groupLevel: C7HistoryPage(<C7HistoryRow>[
        served(syncs[1], 4),
        served(syncs[0], 3),
      ], complete: true),
      channels: <String, C7HistoryPage>{
        _channelA: C7HistoryPage(<C7HistoryRow>[
          served(inA, 2),
        ], complete: true),
        _channelB: C7HistoryPage(<C7HistoryRow>[
          served(inB, 1),
        ], complete: true),
      },
    );
    expect(imported, 1);
    final after = C7ChannelBook.decode(
      await dave.store.loadSetting(c7ChannelSetting(_shared, _channelB)),
      _channelB,
      _shared,
    );
    expect(after.gens, hasLength(3));
    final rows = await dave.store.loadMessages(_shared);
    final keyB = '${alice.deviceId}:${inB.idempotencyKey}';
    final keyA = '${alice.deviceId}:${inA.idempotencyKey}';
    expect(
      rows.where((row) => row.key == keyB).single.body,
      'in B, first generation',
    );
    expect(rows.where((row) => row.key == keyB).single.channelId, _channelB);
    expect(rows.where((row) => row.key == keyA), isEmpty);
  }, skip: skip);

  test(
      'in a shared group, records name their channel, one history_sync '
      'covers every channel, and a newcomer adopts each', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final dave = await client('dave');
    await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
      await bob.keyPackage(),
    ]);
    await _accept(alice, [bob], const [], conversation: _shared);
    // Channel A goes full; channel B stays members_from_join.
    final record = await alice.service.c7ProposeRecord(
      _shared,
      _channelA,
      full: true,
      create: true,
      layoutGeneration: 1,
    );
    await alice.store.removePendingEnvelope(record.idempotencyKey);
    expect((record.cryptoMetadata as Map)['channel_id'], _channelA);
    expect((record.cryptoMetadata as Map)['community_layout_generation'], 1);
    await bob.receive(alice, record);
    await alice.receive(alice, record);
    expect((await bob.view(_channelA, _shared))!.full, isTrue);
    expect((await bob.view(_channelB, _shared))!.full, isFalse);
    // A shared-group channel needs its layout generation.
    await expectLater(
      alice.service.c7ProposeRecord(_shared, _channelB, full: true),
      throwsStateError,
    );
    // A post in channel A seals under its generation and opens for Bob.
    final post = await alice.service.encryptChannelPayload(
      _shared,
      AppPayloadType.text,
      <String, Object?>{'text': 'in A'},
      channelId: _channelA,
      layoutGeneration: 1,
    );
    await alice.store.removePendingEnvelope(post.idempotencyKey);
    _Client.senders[post.idempotencyKey] = alice.deviceId;
    expect(
      await bob.sealedUnderChannelKey(
        post,
        channelId: _channelA,
        conversationId: _shared,
      ),
      isTrue,
    );
    await bob.receive(alice, post);
    expect((await bob.view(_channelA, _shared))!.status, 'ok');
    // Dave joins; Alice's history_sync names both channels.
    await alice.service.stageMembershipChange(
      _shared,
      adds: [await dave.keyPackage()],
    );
    await _accept(alice, [dave], [bob], conversation: _shared);
    final due = (await alice.service.c7DueWork([
      _shared,
    ]))
        .whereType<C7DueSync>()
        .where((d) => d.forEpoch == 2)
        .single;
    final sync = (await alice.service.c7Send(due))!;
    await alice.store.removePendingEnvelope(sync.idempotencyKey);
    expect(sync.sealedBody!.length, c7HistorySyncBodyLength(2));
    expect((sync.cryptoMetadata as Map).containsKey('channel_id'), isFalse);
    await dave.receive(alice, sync);
    await bob.receive(alice, sync);
    final daveA = (await dave.view(_channelA, _shared))!;
    expect(daveA.full, isTrue);
    expect(daveA.status, 'ok');
    expect((await dave.view(_channelB, _shared))!.full, isFalse);
    expect((await dave.group(_shared)).channels, contains(_channelA));
    // Dave's post in A seals under the key he was handed.
    final fromDave = await dave.service.encryptChannelPayload(
      _shared,
      AppPayloadType.text,
      <String, Object?>{'text': 'new here'},
      channelId: _channelA,
      layoutGeneration: 1,
    );
    await dave.store.removePendingEnvelope(fromDave.idempotencyKey);
    _Client.senders[fromDave.idempotencyKey] = dave.deviceId;
    expect(
      await alice.sealedUnderChannelKey(
        fromDave,
        channelId: _channelA,
        conversationId: _shared,
      ),
      isTrue,
    );
  }, skip: skip);

  test(
    'a newcomer whose handover settled a channel only with a zero slot '
    'keeps asking, slowly, until it holds a working key (review L-1)',
    () async {
      final alice = await client('alice');
      final bob = await client('bob');
      final carol = await client('carol');
      // The channel has no record: Alice's handover gives Bob a zero slot.
      await group(alice, [bob]);
      // A later membership commit keeps it; Alice's handover for it settles
      // Bob's duty.
      await alice.service.stageMembershipChange(
        _conversation,
        adds: [await carol.keyPackage()],
      );
      await _accept(alice, [carol], [bob]);
      final handover = (await alice.service.c7Send(
        (await alice.service.c7DueWork([_conversation])).single,
      ))!;
      await alice.store.removePendingEnvelope(handover.idempotencyKey);
      await bob.receive(alice, handover);
      final joined = await bob.group();
      expect(joined.joinSynced, isTrue);
      expect(joined.reask, isTrue);
      expect(await bob.service.c7DueWork([_conversation]), isEmpty);
      // A day later Bob asks again, and the next wait is a day too.
      _skew = c7ZeroHeadReask + const Duration(seconds: 1);
      final ask = (await bob.service.c7DueWork([
        _conversation,
      ]))
          .whereType<C7DueRequest>()
          .single;
      expect(ask.forEpoch, joined.joinEpoch);
      final request = (await bob.service.c7Send(ask))!;
      await bob.store.removePendingEnvelope(request.idempotencyKey);
      expect(await bob.service.c7DueWork([_conversation]), isEmpty);
      // A record reaches him live: he holds a working key now, so the next
      // re-ask sends nothing and stops for good.
      await propose(alice, [bob], full: true, create: true);
      expect((await bob.view())!.status, 'ok');
      _skew += c7ZeroHeadReask + const Duration(seconds: 1);
      final last = (await bob.service.c7DueWork([
        _conversation,
      ]))
          .whereType<C7DueRequest>()
          .single;
      expect(await bob.service.c7Send(last), isNull);
      expect((await bob.group()).reask, isFalse);
      expect(await bob.service.c7NextDueAt([_conversation]), isNull);
    },
    skip: skip,
  );

  test(
      'a channel still waiting for a working key no longer holds back the '
      "import of another channel's history (review L-3)", () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final dave = await client('dave');
    // Dave's layout already lists a third channel the handover cannot
    // settle, so his join stays unsynced.
    final channelC = 'chan_${'c' * 32}';
    dave.service.conversationAuthority = _Authority(
      const {'acct_bob'},
      extra: <String>[channelC],
    );
    await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
      await bob.keyPackage(),
    ]);
    await _accept(alice, [bob], const [], conversation: _shared);
    final record = await alice.service.c7ProposeRecord(
      _shared,
      _channelA,
      full: true,
      create: true,
      layoutGeneration: 1,
    );
    await alice.store.removePendingEnvelope(record.idempotencyKey);
    await bob.receive(alice, record);
    await alice.receive(alice, record);
    final inA = await alice.service.encryptChannelPayload(
      _shared,
      AppPayloadType.text,
      <String, Object?>{'text': 'in A'},
      channelId: _channelA,
      layoutGeneration: 1,
    );
    await alice.store.removePendingEnvelope(inA.idempotencyKey);
    await alice.service.stageMembershipChange(
      _shared,
      adds: [await dave.keyPackage()],
    );
    await _accept(alice, [dave], [bob], conversation: _shared);
    final joinEpoch = (await alice.service.groupEpoch(_shared))!.epoch;
    final sync = (await alice.service.c7Send(
      (await alice.service.c7DueWork([
        _shared,
      ]))
          .whereType<C7DueSync>()
          .where((d) => d.forEpoch == joinEpoch)
          .single,
    ))!;
    await alice.store.removePendingEnvelope(sync.idempotencyKey);
    await dave.receive(alice, sync);
    expect((await dave.view(_channelA, _shared))!.recorded, isTrue);
    expect((await dave.group(_shared)).joinSynced, isFalse);
    // A is due on its own.
    expect(await dave.service.c7ImportDue([_shared]), [_shared]);
    final imported = await dave.service.c7ImportHistory(
      _shared,
      groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
      channels: <String, C7HistoryPage>{
        _channelA: C7HistoryPage(<C7HistoryRow>[
          C7HistoryRow(
            messageId: 'hist_a1',
            senderDeviceId: alice.deviceId,
            actionId: inA.idempotencyKey,
            channelId: _channelA,
            createdAt: DateTime.now().toUtc(),
            epoch: (inA.cryptoMetadata as Map)['mls_epoch'] as int,
            body: Uint8List.fromList(inA.sealedBody!),
          ),
        ], complete: true),
        _channelB: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        channelC: const C7HistoryPage(<C7HistoryRow>[], complete: true),
      },
    );
    expect(imported, 1);
    expect(
      (await dave.store.loadMessages(_shared)).where((r) => r.body == 'in A'),
      hasLength(1),
    );
    // C, still without a working key, is not due: no fetch loop.
    expect(await dave.service.c7ImportDue([_shared]), isEmpty);
  }, skip: skip);
}

Future<void> _accept(
  _Client from,
  List<_Client> joiners,
  List<_Client> members, {
  String conversation = _conversation,
}) async {
  final item = (await from.store.pendingMlsMessages()).single;
  final bundle = MlsCommitBundle.decode(item.payload);
  await from.service.completeCommitBundle(item);
  for (final member in members) {
    await member.service.processMlsMessage(
      MlsMessage(
        id: 'mls_${++_serverIds}',
        conversationId: conversation,
        senderAccountId: from.accountId,
        senderDeviceId: from.deviceId,
        kind: 'commit',
        payload: bundle.commit,
        idempotencyKey: item.idempotencyKey,
        syncEventId: member.nextEvent(),
        createdAt: DateTime.now().toUtc(),
      ),
    );
  }
  for (final joiner in joiners) {
    await joiner.service.processMlsMessage(
      MlsMessage(
        id: 'mls_${++_serverIds}',
        conversationId: conversation,
        senderAccountId: from.accountId,
        senderDeviceId: from.deviceId,
        kind: 'welcome',
        payload: bundle.welcome,
        idempotencyKey: '${item.idempotencyKey}:welcome:${joiner.deviceId}',
        syncEventId: joiner.nextEvent(),
        createdAt: DateTime.now().toUtc(),
        recipientDeviceId: joiner.deviceId,
      ),
    );
  }
}

class _Client {
  _Client(
    this.bindings,
    this.service,
    this.store,
    this.accountId,
    this.deviceId,
  );

  final NativeCryptoBindings bindings;
  final NativeCryptoService service;
  final MemoryLocalStore store;
  final String accountId;
  final String deviceId;
  int events = 0;

  static Future<_Client> enroll(
    NativeCryptoBindings bindings,
    String accountId,
    String deviceId,
  ) async {
    final local = MemoryLocalStore();
    final service = TestNativeCryptoService(
      bindings: bindings,
      localStore: local,
      clock: () => DateTime.now().add(_skew),
    );
    await service.createEnrollmentCredential(
      EnrollmentReservation(
        id: 'res_$deviceId',
        accountId: accountId,
        deviceId: deviceId,
        challenge: const <int>[1, 2, 3],
      ),
    );
    await service.activateSession(
      Session(
        baseUrl: 'https://localhost:8443',
        token: 'token',
        accountId: accountId,
        deviceId: deviceId,
      ),
    );
    return _Client(bindings, service, local, accountId, deviceId);
  }

  int nextEvent() => ++events;

  Future<DeviceKeyPackage> keyPackage() async => DeviceKeyPackage(
        id: 'kp_$deviceId${++_serverIds}',
        deviceId: deviceId,
        accountId: accountId,
        keyPackage:
            (await service.createReplenishmentKeyPackages(count: 1)).single,
        ciphersuite: 'MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      );

  Future<MessageEnvelope> send(String text) async {
    final envelope = await service.encryptPayload(
      _conversation,
      AppPayloadType.text,
      <String, Object?>{'text': text},
    );
    senders[envelope.idempotencyKey] = deviceId;
    await store.removePendingEnvelope(envelope.idempotencyKey);
    return envelope;
  }

  Future<MessageEnvelope> act(
    AppPayloadType type,
    Map<String, Object?> body,
  ) async {
    final envelope = await service.encryptPayload(_conversation, type, body);
    senders[envelope.idempotencyKey] = deviceId;
    await store.removePendingEnvelope(envelope.idempotencyKey);
    return envelope;
  }

  Future<void> receive(
    _Client from,
    MessageEnvelope sent, {
    List<int>? body,
  }) async {
    await service.processApplicationMessage(
      ReceivedMessageEnvelope(
        id: 'srv_${++_serverIds}',
        conversationId: sent.conversationId,
        senderAccountId: from.accountId,
        senderDeviceId: from.deviceId,
        idempotencyKey: sent.idempotencyKey,
        ciphertext: sent.ciphertext,
        cryptoProtocol: sent.cryptoProtocol,
        cryptoMetadata: sent.cryptoMetadata,
        frankCommit: sent.frankCommit,
        sealedBody: body ?? sent.sealedBody,
        createdAt: DateTime.now().toUtc(),
      ),
      nextEvent(),
    );
  }

  Future<int> epoch() async => (await service.groupEpoch(_conversation))!.epoch;

  Future<C7ChannelView?> view([
    String? channelId,
    String conversation = _conversation,
  ]) =>
      service.c7ChannelView(conversation, channelId ?? _channel);

  Future<C7ChannelBook> book() async => C7ChannelBook.decode(
        await store.loadSetting(c7ChannelSetting(_conversation, _channel)),
        _channel,
        _conversation,
      );

  Future<C7GroupState> group([String conversation = _conversation]) async =>
      C7GroupState.decode(
        await store.loadSetting(c7GroupSetting(conversation)),
      );

  Future<List<LocalMessage>> rows() => store.loadMessages(_conversation);

  /// Whether [sent]'s body opens under the post key of [key], or of any
  /// generation this device holds.
  Future<bool> sealedUnderChannelKey(
    MessageEnvelope sent, {
    Uint8List? key,
    String? channelId,
    String conversationId = _conversation,
  }) async {
    final channel = channelId ?? _channel;
    final keys = C7Keys(bindings);
    final candidates = key != null
        ? <Uint8List>[key]
        : <Uint8List>[
            for (final gen in C7ChannelBook.decode(
              await store.loadSetting(
                c7ChannelSetting(conversationId, channel),
              ),
              channel,
              conversationId,
            ).gens)
              if (gen.key != null) gen.key!,
          ];
    final aad = C7Keys.bodyAad(
      conversationId: conversationId,
      channelId: channel,
      senderDeviceId: _senderOf(sent),
      actionId: sent.idempotencyKey,
    );
    for (final chk in candidates) {
      final bodyKey = keys.postBodyKey(
        chk: chk,
        communityId: _community,
        channelId: channel,
        senderDeviceId: _senderOf(sent),
        actionId: sent.idempotencyKey,
      );
      if (keys.openBody(
            bodyKey: bodyKey,
            aad: aad,
            sealed: Uint8List.fromList(sent.sealedBody!),
          ) !=
          null) {
        return true;
      }
    }
    return false;
  }

  static final Map<String, String> senders = <String, String>{};
  String _senderOf(MessageEnvelope sent) => senders[sent.idempotencyKey]!;
}
