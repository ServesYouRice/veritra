import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/core/roles/governance.dart';
import 'package:private_messenger/core/roles/posting_verdict.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/c7_channel_book.dart' show C7Gen;
import 'package:private_messenger/crypto/c7_move.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/crypto/native_crypto_service.dart';
import 'package:private_messenger/storage/encrypted_database.dart'
    show
        C7FormerMark,
        DeleteMessageEffect,
        InsertMessageEffect,
        LocalMessage,
        LocalMessageKind,
        LocalMessageState,
        MessageEffect;
import 'package:private_messenger/storage/history_snapshot.dart'
    show DeferredJournal;
import 'package:private_messenger/storage/local_store.dart';

import 'l1_test_lists.dart';
import 'native_test_env.dart';
import 'private_channel_picks.dart';

// C3 channel conversion (C7 decision 11, owner answers 2026-11-12) through
// real OpenMLS devices: the `move` record continues the channel's chain in
// its new group, its wrap hands the old group's generation over, and a
// member who never held the channel's earlier posts imports them from the
// old conversation, checked against the old group's ids and epochs. Both
// directions, live and through a later newcomer's own import (option A).

final _community = 'comm_${'1' * 32}';
final _channel = 'chan_${'c' * 32}';
const _private = 'conv_private_c3move';
const _shared = 'conv_shared_c3move';
const _newPrivate = 'conv_new_private_c3move';

/// Where the channel lives now: the private conversation that is its own
/// group, or the shared group. The test moves it as the server would.
class _Authority
    implements
        ConversationAuthority,
        ConversationCommunitySource,
        VerifiedRoleSource,
        C7ChannelListSource {
  _Authority(this.home);
  final Map<String, String> home;

  String? get _where => home[_channel];

  @override
  String? conversationKind(String conversationId) =>
      conversationId == _shared ? 'community_shared' : 'community_channel';
  @override
  String? conversationChannel(String conversationId) =>
      conversationId != _shared && _where == conversationId ? _channel : null;
  @override
  List<String> c7Channels(String conversationId) =>
      conversationId == _shared && _where == _shared
          ? <String>[_channel]
          : const <String>[];
  @override
  Set<String> memberAccounts(String conversationId) => const {};
  @override
  String? roleOf(String conversationId, String accountId) => null;
  @override
  String? conversationCommunity(String conversationId) => _community;
  @override
  String? privateGroupChannel(String conversationId) =>
      conversationId != _shared && _where == conversationId ? _channel : null;
  @override
  GovernanceState? governanceOf(String conversationId) => GovernanceState(
        rev: 1,
        owner: 'acct_alice',
        ownerRev: 0,
        admins: {for (final admin in _admins) admin: 1},
      );
  @override
  bool serverRestrictsPosting(String conversationId, String? channelId) =>
      false;
}

int _serverIds = 0;

/// Every account these tests enroll.
const _accounts = ['alice', 'bob', 'carol', 'dave', 'erin', 'frank'];

/// Accounts besides the owner (alice) that may record and commit.
final _admins = <String>{};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final skip = nativeCryptoSkip();
  late NativeCryptoBindings bindings;
  final home = <String, String>{};
  setUp(() {
    home.clear();
    _admins.clear();
  });

  /// [where]: this client's own view of the channel's home (default: the
  /// shared one the test moves).
  Future<_Client> client(String name, {Map<String, String>? where}) async {
    bindings = NativeCryptoBindings.open(requireNativeCryptoLibrary());
    final c = await _Client.enroll(bindings, 'acct_$name', 'dev_$name');
    addTearDown(c.service.dispose);
    c.service.conversationAuthority = _Authority(where ?? home);
    c.service.c7SealedBodies = true;
    // C3: these tests are not about who picks a private channel's readers.
    for (final conversation in [_private, _newPrivate]) {
      await pickForPrivateChannel(c.store, conversation, [
        for (final n in _accounts) 'acct_$n',
      ]);
    }
    return c;
  }

  Future<MessageEnvelope> syncFor(_Client alice, String conversation) async {
    final epoch = (await alice.service.groupEpoch(conversation))!.epoch;
    final due = (await alice.service.c7DueWork([
      conversation,
    ]))
        .whereType<C7DueSync>()
        .where((d) => d.forEpoch == epoch)
        .single;
    final sync = (await alice.service.c7Send(due))!;
    await alice.store.removePendingEnvelope(sync.idempotencyKey);
    return sync;
  }

  /// Alice's own record, received by [to] and then by her, in sync order.
  Future<MessageEnvelope> deliver(
    _Client alice,
    MessageEnvelope sent,
    List<_Client> to,
  ) async {
    await alice.store.removePendingEnvelope(sent.idempotencyKey);
    for (final member in to) {
      await member.receive(alice, sent);
    }
    await alice.receive(alice, sent);
    return sent;
  }

  /// Alice's move into [to], once it is owed.
  Future<MessageEnvelope> move(
    _Client alice,
    String to,
    List<_Client> members, {
    int? layoutGeneration,
  }) async {
    final due = (await alice.service.c7DueWork([
      to,
    ]))
        .whereType<C7DueMove>()
        .single;
    final sent = (await alice.service.c7ProposeMove(
      due,
      layoutGeneration: layoutGeneration,
    ))!;
    return deliver(alice, sent, members);
  }

  test(
      'private to open: the move record wraps the private group\'s key, and '
      'a shared-group member who was never in the channel imports its '
      'earlier posts, live and as a later newcomer (option A)', () async {
    final alice = await client('alice');
    // Bob never learns of the move: he keeps posting in the old group, as
    // a server that ignored its own route check would serve.
    final bob = await client('bob', where: {_channel: _private});
    final carol = await client('carol');
    final dave = await client('dave');
    final erin = await client('erin');
    final frank = await client('frank');
    home[_channel] = _private;
    // The private channel: alice, bob and frank, `full`.
    await alice.service.initializeConversation(_private, <DeviceKeyPackage>[
      await bob.keyPackage(),
      await frank.keyPackage(),
    ]);
    await _accept(alice, [bob, frank], const [], conversation: _private);
    await deliver(
      alice,
      await alice.service.c7ProposeRecord(
        _private,
        _channel,
        full: true,
        create: true,
      ),
      [bob, frank],
    );
    final secret = await bob.send(_private, 'said in the private channel');
    await alice.receive(bob, secret);
    // Frank's removal rekeys the old group: the wrap names the newer
    // generation, and only the removal's stored slot leads back to the
    // one `secret` was sealed under.
    await alice.service.stageMembershipChange(
      _private,
      removes: [(accountId: frank.accountId, deviceId: frank.deviceId)],
    );
    await _accept(alice, const [], [bob, frank], conversation: _private);
    final removal = await syncFor(alice, _private);
    await bob.receive(alice, removal);
    final slots = C7HistoryPage(<C7HistoryRow>[
      _served(removal, alice, 'g1', groupLevel: true),
    ], complete: true);
    final mine = await alice.send(_private, 'alice in private');
    await bob.receive(alice, mine);
    final oldEpoch = await alice.epoch(_private);
    // The shared group: alice and carol.
    await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
      await carol.keyPackage(),
    ]);
    await _accept(alice, [carol], const [], conversation: _shared);

    // The server moves the channel; alice owes the record.
    home[_channel] = _shared;
    await alice.service.c7NoteMove(
      channelId: _channel,
      fromConversationId: _private,
      toConversationId: _shared,
      own: true,
    );
    final record = await move(alice, _shared, [carol], layoutGeneration: 1);
    // Owed once: the own echo settles it.
    expect(
      (await alice.service.c7DueWork([_shared])).whereType<C7DueMove>(),
      isEmpty,
    );
    expect(await alice.service.c7MovedImportsDue(), isEmpty);
    final view = await carol.service.c7ChannelView(_shared, _channel);
    expect(view!.full, isTrue);
    expect(view.status, 'ok');

    // Carol takes the wrap and imports from the old conversation.
    final due = await carol.service.c7MovedImportsDue();
    expect(due, hasLength(1));
    expect(due.single.fromConversationId, _private);
    expect(due.single.wrapClose, oldEpoch);
    // After the move's close epoch: an add keeps the old generation, so
    // this post opens under the wrapped key and its signature checks, but
    // it is past the window and never taken.
    await alice.service.stageMembershipChange(
      _private,
      adds: [await erin.keyPackage()],
    );
    await _accept(alice, [erin], [bob], conversation: _private);
    final late = await bob.send(_private, 'after the move, refused');
    expect(late.cryptoMetadata['mls_epoch'], oldEpoch + 1);
    final channel = C7HistoryPage(<C7HistoryRow>[
      // A body labelled past the move's close epoch is never taken.
      _served(late, bob, 'h4'),
      _served(mine, alice, 'h3'),
      _served(secret, bob, 'h2'),
    ], complete: true);
    final bobKey = await bob.service.currentSigningKey();
    final keys = <C7FormerKey>[
      C7FormerKey(
        deviceId: bob.deviceId,
        accountId: bob.accountId,
        signingKey: Uint8List.fromList(bobKey),
      ),
    ];
    expect(
      await carol.service.c7ImportMoved(
        due.single,
        channel: channel,
        groupLevel: slots,
        keys: keys,
      ),
      2,
    );
    final rows = await carol.store.loadMessages(_shared);
    LocalMessage row(_Client from, MessageEnvelope sent) => rows
        .where((r) => r.key == '${from.deviceId}:${sent.idempotencyKey}')
        .single;
    expect(row(bob, secret).body, 'said in the private channel');
    expect(row(bob, secret).channelId, _channel);
    expect(row(bob, secret).conversationId, _shared);
    // Bob holds no leaf in the shared group: marked as the server named.
    expect(row(bob, secret).c7Former, isNotNull);
    expect(row(alice, mine).c7Former, isNull);
    expect(rows.where((r) => r.key.endsWith(late.idempotencyKey)), isEmpty);
    expect(await carol.service.c7MovedImportsDue(), isEmpty);
    // Done once: a second import takes nothing.
    expect(
      await carol.service.c7ImportMoved(
        due.single,
        channel: channel,
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        keys: keys,
      ),
      0,
    );

    // Dave joins the shared group later. The move message in the channel's
    // own stream hands him the wrap during his import (option A).
    await alice.service.stageMembershipChange(
      _shared,
      adds: [await dave.keyPackage()],
    );
    await _accept(alice, [dave], [carol], conversation: _shared);
    final join = await syncFor(alice, _shared);
    await dave.receive(alice, join);
    await carol.receive(alice, join);
    expect(await dave.service.c7ImportDue([_shared]), [_shared]);
    expect(await dave.service.c7MovedImportsDue(), isEmpty);
    await dave.service.c7ImportHistory(
      _shared,
      groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
      channels: <String, C7HistoryPage>{
        _channel: C7HistoryPage(<C7HistoryRow>[
          _served(record, alice, 'h5'),
        ], complete: true),
      },
    );
    final daveDue = await dave.service.c7MovedImportsDue();
    expect(daveDue, hasLength(1));
    expect(
      await dave.service.c7ImportMoved(
        daveDue.single,
        channel: channel,
        groupLevel: slots,
        keys: keys,
      ),
      2,
    );
    expect(
      (await dave.store.loadMessages(
        _shared,
      ))
          .where((r) => r.body == 'said in the private channel'),
      hasLength(1),
    );
  }, skip: skip);

  test(
      'option A trusts a move only from its actor\'s key in the current tree: '
      'once the mover has left, a newcomer takes no wrap from it, even '
      'with the server listing the mover\'s key', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final carol = await client('carol');
    final dave = await client('dave');
    _admins.add(carol.accountId);
    home[_channel] = _private;
    await alice.service.initializeConversation(_private, <DeviceKeyPackage>[
      await bob.keyPackage(),
    ]);
    await _accept(alice, [bob], const [], conversation: _private);
    await deliver(
      alice,
      await alice.service.c7ProposeRecord(
        _private,
        _channel,
        full: true,
        create: true,
      ),
      [bob],
    );
    await alice.receive(bob, await bob.send(_private, 'private'));
    await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
      await carol.keyPackage(),
    ]);
    await _accept(alice, [carol], const [], conversation: _shared);
    home[_channel] = _shared;
    await alice.service.c7NoteMove(
      channelId: _channel,
      fromConversationId: _private,
      toConversationId: _shared,
      own: true,
    );
    final record = await move(alice, _shared, [carol], layoutGeneration: 1);
    // Carol, an admin, removes alice and then adds dave.
    await carol.service.stageMembershipChange(
      _shared,
      removes: [(accountId: alice.accountId, deviceId: alice.deviceId)],
    );
    await _accept(carol, const [], [alice], conversation: _shared);
    await carol.service.stageMembershipChange(
      _shared,
      adds: [await dave.keyPackage()],
    );
    await _accept(carol, [dave], const [], conversation: _shared);
    await dave.receive(carol, await syncFor(carol, _shared));
    expect(await dave.service.c7ImportDue([_shared]), [_shared]);
    final aliceKey = await alice.service.currentSigningKey();
    await dave.service.c7ImportHistory(
      _shared,
      groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
      channels: <String, C7HistoryPage>{
        _channel: C7HistoryPage(<C7HistoryRow>[
          _served(record, alice, 'h1'),
        ], complete: true),
      },
      formerKeys: <C7FormerKey>[
        C7FormerKey(
          deviceId: alice.deviceId,
          accountId: alice.accountId,
          signingKey: Uint8List.fromList(aliceKey),
        ),
      ],
    );
    expect(await dave.service.c7MovedImportsDue(), isEmpty);
  }, skip: skip);

  test(
      'open to private: the move waits for the first add, then the readers '
      'the admin left ticked, added in one commit, take its wrap live and '
      'import the open channel\'s earlier posts, and only that channel\'s; '
      'an unticked reader gets neither (owner answer 2026-11-12)', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final carol = await client('carol');
    final erin = await client('erin');
    // Dave reads the open channel but is unticked: never added.
    final dave = await client('dave', where: {_channel: _newPrivate});
    home[_channel] = _shared;
    await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
      await bob.keyPackage(),
      await dave.keyPackage(),
    ]);
    await _accept(alice, [bob, dave], const [], conversation: _shared);
    await deliver(
      alice,
      await alice.service.c7ProposeRecord(
        _shared,
        _channel,
        full: true,
        create: true,
        layoutGeneration: 1,
      ),
      [bob, dave],
    );
    final open = await bob.sendIn(_shared, 'said in the open channel');
    await alice.receive(bob, open);
    await dave.receive(bob, open);

    // The server moves it to a new conversation with alice alone.
    await alice.service.initializeConversation(
      _newPrivate,
      const <DeviceKeyPackage>[],
    );
    await _accept(alice, const [], const [], conversation: _newPrivate);
    home[_channel] = _newPrivate;
    await alice.service.c7NoteMove(
      channelId: _channel,
      fromConversationId: _shared,
      toConversationId: _newPrivate,
      own: true,
    );
    // Epoch 0: a group of one, so the record waits.
    expect(
      (await alice.service.c7DueWork([_newPrivate])).whereType<C7DueMove>(),
      isEmpty,
    );
    // The ticked readers, carol and erin, join in one commit.
    await alice.service.stageMembershipChange(
      _newPrivate,
      adds: [await carol.keyPackage(), await erin.keyPackage()],
    );
    await _accept(alice, [carol, erin], const [], conversation: _newPrivate);
    final sync = await syncFor(alice, _newPrivate);
    await carol.receive(alice, sync);
    await erin.receive(alice, sync);
    final record = await move(alice, _newPrivate, [carol, erin]);
    expect(
      (await carol.service.c7ChannelView(_newPrivate, _channel))!.full,
      isTrue,
    );
    final due = await carol.service.c7MovedImportsDue();
    expect(due, hasLength(1));
    expect(due.single.fromConversationId, _shared);
    final erinDue = await erin.service.c7MovedImportsDue();
    expect(erinDue, hasLength(1));
    // Dave follows the move as every shared member does, but holds no leaf
    // in the new group: the record never opens for him, so no wrap is
    // his and nothing is owed.
    await dave.service.c7NoteMove(
      channelId: _channel,
      fromConversationId: _shared,
      toConversationId: _newPrivate,
      own: false,
    );
    try {
      await dave.receive(alice, record);
    } catch (_) {
      // Not a member: refused, or dropped as undecryptable.
    }
    expect(await dave.service.c7MovedImportsDue(), isEmpty);
    final bobKey = await bob.service.currentSigningKey();
    final keys = <C7FormerKey>[
      C7FormerKey(
        deviceId: bob.deviceId,
        accountId: bob.accountId,
        signingKey: Uint8List.fromList(bobKey),
      ),
    ];
    // A post of another channel of the old group, served in this channel's
    // stream: its body key and AAD name the other channel, so it never
    // opens.
    final elsewhere = await bob.service.encryptChannelPayload(
      _shared,
      AppPayloadType.text,
      <String, Object?>{'text': 'another channel'},
      channelId: 'chan_${'d' * 32}',
      layoutGeneration: 1,
    );
    await bob.store.removePendingEnvelope(elsewhere.idempotencyKey);
    final page = C7HistoryPage(<C7HistoryRow>[
      _served(elsewhere, bob, 'o2', channelId: _channel),
      _served(open, bob, 'o1'),
    ], complete: true);
    expect(
      await carol.service.c7ImportMoved(
        due.single,
        channel: page,
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        keys: keys,
      ),
      1,
    );
    final rows = await carol.store.loadMessages(_newPrivate);
    final imported =
        rows.where((r) => r.body == 'said in the open channel').single;
    // A private channel's own conversation names no channel on its rows.
    expect(imported.channelId, isNull);
    expect(imported.conversationId, _newPrivate);
    expect(
      await erin.service.c7ImportMoved(
        erinDue.single,
        channel: page,
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        keys: keys,
      ),
      1,
    );
    // Dave holds only the record's undecryptable placeholder there.
    final daves = await dave.store.loadMessages(_newPrivate);
    expect(daves.where((r) => r.body != null), isEmpty);
    expect(daves.every((r) => r.key.startsWith('undecryptable:')), isTrue);
  }, skip: skip);

  /// The private channel (alice and bob, `full`, one post by bob), the
  /// shared group (alice and carol) and the move, with carol holding its
  /// wrap. Returns bob's post and the moved page and keys. [more] adds to
  /// the private channel before it moves.
  Future<
      ({
        _Client alice,
        _Client bob,
        _Client carol,
        C7HistoryPage page,
        List<C7FormerKey> keys,
      })> movedToOpen({
    Future<void> Function(_Client alice, _Client bob, MessageEnvelope first)?
        more,
  }) async {
    final alice = await client('alice');
    final bob = await client('bob', where: {_channel: _private});
    final carol = await client('carol');
    home[_channel] = _private;
    await alice.service.initializeConversation(_private, <DeviceKeyPackage>[
      await bob.keyPackage(),
    ]);
    await _accept(alice, [bob], const [], conversation: _private);
    await deliver(
      alice,
      await alice.service.c7ProposeRecord(
        _private,
        _channel,
        full: true,
        create: true,
      ),
      [bob],
    );
    final secret = await bob.send(_private, 'said in the private channel');
    await alice.receive(bob, secret);
    await more?.call(alice, bob, secret);
    await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
      await carol.keyPackage(),
    ]);
    await _accept(alice, [carol], const [], conversation: _shared);
    home[_channel] = _shared;
    await alice.service.c7NoteMove(
      channelId: _channel,
      fromConversationId: _private,
      toConversationId: _shared,
      own: true,
    );
    await move(alice, _shared, [carol], layoutGeneration: 1);
    expect(await carol.service.c7MovedImportsDue(), hasLength(1));
    final bobKey = await bob.service.currentSigningKey();
    return (
      alice: alice,
      bob: bob,
      carol: carol,
      page: C7HistoryPage(<C7HistoryRow>[
        _served(secret, bob, 's1'),
      ], complete: true),
      keys: <C7FormerKey>[
        C7FormerKey(
          deviceId: bob.deviceId,
          accountId: bob.accountId,
          signingKey: Uint8List.fromList(bobKey),
        ),
      ],
    );
  }

  test(
      'earlier posts of a move come over page by page: the place is kept '
      'with the posts, older keys reach later pages, an overlap is not '
      'stored twice, and a page out of turn is not taken', () async {
    final rows = <C7HistoryRow>[];
    late final C7HistoryPage slots;
    late final MessageEnvelope first;
    late final MessageEnvelope second;
    late final MessageEnvelope third;
    final m = await movedToOpen(
      more: (alice, bob, secret) async {
        first = secret;
        // Frank comes and goes: his removal changes the key, and only the
        // stored slot leads back to the one the first post was sealed under.
        final frank = await client('frank', where: {_channel: _private});
        await alice.service.stageMembershipChange(
          _private,
          adds: [await frank.keyPackage()],
        );
        await _accept(alice, [frank], [bob], conversation: _private);
        await alice.service.stageMembershipChange(
          _private,
          removes: [(accountId: frank.accountId, deviceId: frank.deviceId)],
        );
        await _accept(alice, const [], [bob, frank], conversation: _private);
        final removal = await syncFor(alice, _private);
        await bob.receive(alice, removal);
        slots = C7HistoryPage(<C7HistoryRow>[
          _served(removal, alice, 'g1', groupLevel: true),
        ], complete: true);
        // An edit of the first post, newer than the key change.
        final edit = await bob.service.encryptPayload(
          _private,
          AppPayloadType.edit,
          <String, Object?>{
            'message_id': '${bob.deviceId}:${secret.idempotencyKey}',
            'text': 'edited before the move',
          },
        );
        await bob.store.removePendingEnvelope(edit.idempotencyKey);
        await alice.receive(bob, edit);
        second = await bob.send(_private, 'second');
        await alice.receive(bob, second);
        third = await bob.send(_private, 'third');
        await alice.receive(bob, third);
        rows.addAll(<C7HistoryRow>[
          _served(third, bob, 'p4'),
          _served(second, bob, 'p3'),
          _served(edit, bob, 'p2'),
          _served(secret, bob, 'p1'),
        ]);
      },
    );
    final service = m.carol.service;
    // What waits for an older page is kept for the signed-in account.
    await m.carol.store.saveSession(
      Session(
        baseUrl: 'https://localhost:8443',
        token: 'token',
        accountId: m.carol.accountId,
        deviceId: m.carol.deviceId,
      ),
    );
    const none = C7HistoryPage(<C7HistoryRow>[], complete: true);
    Future<C7Move> stored() async => C7Move.decodeAll(
          await m.carol.store.loadSetting(c7MovesSetting),
        ).single;
    Future<Map<String, String?>> texts() async => <String, String?>{
          for (final row in await m.carol.store.loadMessages(_shared))
            if (row.body != null) row.key: row.body,
        };
    String key(MessageEnvelope sent) =>
        '${m.bob.deviceId}:${sent.idempotencyKey}';

    final start = (await service.c7MovedImportsDue()).single;
    expect(start.progress, isNull);
    expect(
      await service.c7ImportMoved(
        start,
        channel: C7HistoryPage(
          rows.sublist(0, 2),
          complete: false,
          cursors: const <String>['hist_p3', 'hist_p4'],
        ),
        groupLevel: slots,
        keys: m.keys,
      ),
      2,
    );
    expect(await texts(), <String, String?>{
      key(third): 'third',
      key(second): 'second',
    });
    // The move stays due and its place is in the stored state, which is all
    // the next pass, or the next start of the app, reads.
    final next = (await service.c7MovedImportsDue()).single;
    expect(next.progress!.pages, 1);
    expect(next.progress!.cursors, <String>['hist_p3', 'hist_p4']);
    expect(next.progress!.gens, hasLength(2));
    expect((await stored()).toJson(), next.toJson());

    // A page fetched for the state before (a second pass at the same time)
    // is refused whole: it would move the place back.
    expect(
      await service.c7ImportMoved(
        start,
        channel: C7HistoryPage(rows, complete: true),
        groupLevel: slots,
        keys: m.keys,
      ),
      0,
    );
    expect((await stored()).importDue, isTrue);

    // The next page, overlapping by one row, without the slots: the edit
    // waits for its post, which an older key opens.
    await service.c7ImportMoved(
      next,
      channel: C7HistoryPage(
        rows.sublist(1, 3),
        complete: false,
        cursors: const <String>['hist_p2'],
      ),
      groupLevel: none,
      keys: m.keys,
    );
    expect(await texts(), hasLength(2));
    final last = (await service.c7MovedImportsDue()).single;
    expect(last.progress!.pages, 2);
    await service.c7ImportMoved(
      last,
      channel: C7HistoryPage(rows.sublist(3), complete: true),
      groupLevel: none,
      keys: m.keys,
    );
    expect(await texts(), <String, String?>{
      key(third): 'third',
      key(second): 'second',
      key(first): 'edited before the move',
    });
    expect(await service.c7MovedImportsDue(), isEmpty);
    final done = await stored();
    expect(done.imported, isTrue);
    expect(done.progress, isNull, reason: 'no old key is kept longer');
  }, skip: skip);

  test('a full journal of waiting edits and deletes costs a move no posts',
      () async {
    final m = await movedToOpen();
    await m.carol.store.saveSession(
      Session(
        baseUrl: 'https://localhost:8443',
        token: 'token',
        accountId: m.carol.accountId,
        deviceId: m.carol.deviceId,
      ),
    );
    // As many as the journal takes, all of another conversation.
    m.carol.store.applyLiveEffectsForTesting(<MessageEffect>[
      for (var i = 0; i < DeferredJournal.entryLimit; i++)
        DeleteMessageEffect(
          targetKey: 'dev_x:$i',
          deleterAccountId: 'acct_x',
          conversationId: 'conv_other',
          at: 1,
        ),
    ]);
    final due = (await m.carol.service.c7MovedImportsDue()).single;
    expect(
      await m.carol.service.c7ImportMoved(
        due,
        channel: m.page,
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        keys: m.keys,
      ),
      1,
    );
    expect(await m.carol.service.c7MovedImportsDue(), isEmpty);
    expect(
      (await m.carol.store.loadHistoryNamespace()).deferred,
      hasLength(DeferredJournal.entryLimit),
    );
  }, skip: skip);

  test(
      'a full journal of waiting edits and deletes does not stop receiving: '
      'the sender who fills it makes the room', () async {
    final m = await movedToOpen();
    await m.carol.store.saveSession(
      Session(
        baseUrl: 'https://localhost:8443',
        token: 'token',
        accountId: m.carol.accountId,
        deviceId: m.carol.deviceId,
      ),
    );
    m.carol.store.applyLiveEffectsForTesting(<MessageEffect>[
      for (var i = 0; i < DeferredJournal.entryLimit; i++)
        DeleteMessageEffect(
          targetKey: 'dev_x:$i',
          deleterAccountId: 'acct_x',
          conversationId: 'conv_other',
          at: i,
        ),
    ]);
    // A real delete of a post this device does not hold, then a message.
    Future<void> send(AppPayloadType type, Map<String, Object?> body) async {
      final sent = await m.alice.service.encryptChannelPayload(
        _shared,
        type,
        body,
        channelId: _channel,
        layoutGeneration: 1,
      );
      await m.alice.store.removePendingEnvelope(sent.idempotencyKey);
      await m.carol.receive(m.alice, sent);
    }

    await send(
      AppPayloadType.delete,
      <String, Object?>{'message_id': '${m.alice.deviceId}:unknown'},
    );
    await send(AppPayloadType.text, <String, Object?>{'text': 'after it'});
    expect(
      (await m.carol.store.loadMessages(_shared)).map((r) => r.body),
      contains('after it'),
    );
    final journal = (await m.carol.store.loadHistoryNamespace()).deferred;
    expect(journal, hasLength(DeferredJournal.entryLimit));
    final targets = {for (final e in journal.values) e.targetKey};
    expect(targets, contains('${m.alice.deviceId}:unknown'));
    expect(targets, isNot(contains('dev_x:0')));
  }, skip: skip);

  for (final removed in [true, false]) {
    test(
        'a group this device ${removed ? 'was removed from' : 'left'} takes '
        'the move into it along, with what was read of its earlier posts',
        () async {
      late final MessageEnvelope edit;
      final m = await movedToOpen(
        more: (alice, bob, secret) async {
          edit = await bob.service.encryptPayload(
            _private,
            AppPayloadType.edit,
            <String, Object?>{
              'message_id': '${bob.deviceId}:${secret.idempotencyKey}',
              'text': 'waits for its post',
            },
          );
          await bob.store.removePendingEnvelope(edit.idempotencyKey);
          await alice.receive(bob, edit);
        },
      );
      final service = m.carol.service;
      await service.c7ImportMoved(
        (await service.c7MovedImportsDue()).single,
        channel: C7HistoryPage(
          <C7HistoryRow>[_served(edit, m.bob, 'p2')],
          complete: false,
          cursors: const <String>['hist_p2'],
        ),
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        keys: m.keys,
      );
      expect(m.carol.store.historyActionsForTesting(), hasLength(1));
      if (removed) {
        await m.alice.service.stageMembershipChange(
          _shared,
          removes: [
            (accountId: m.carol.accountId, deviceId: m.carol.deviceId),
          ],
        );
        await _accept(m.alice, const [], [m.carol], conversation: _shared);
      } else {
        expect(await service.deleteConversationState(_shared), isTrue);
      }
      expect(m.carol.store.historyActionsForTesting(), isEmpty);
      expect(
        C7Move.decodeAll(await m.carol.store.loadSetting(c7MovesSetting)),
        isEmpty,
      );
    }, skip: skip);
  }

  test(
      'a reaction and an edit of a device no longer in the group are marked '
      'as its posts are, also over two pages', () async {
    final rows = <C7HistoryRow>[];
    late final String target;
    final m = await movedToOpen(
      more: (alice, bob, secret) async {
        target = '${bob.deviceId}:${secret.idempotencyKey}';
        Future<MessageEnvelope> act(
          _Client from,
          _Client to,
          AppPayloadType type,
          Map<String, Object?> body,
        ) async {
          final sent = await from.service.encryptPayload(
            _private,
            type,
            <String, Object?>{'message_id': target, ...body},
          );
          await from.store.removePendingEnvelope(sent.idempotencyKey);
          await to.receive(from, sent);
          return sent;
        }

        final edit =
            await act(bob, alice, AppPayloadType.edit, {'text': 'edited'});
        final his =
            await act(bob, alice, AppPayloadType.reaction, {'reaction': 'B'});
        final hers =
            await act(alice, bob, AppPayloadType.reaction, {'reaction': 'A'});
        rows.addAll(<C7HistoryRow>[
          _served(hers, alice, 'p4'),
          _served(his, bob, 'p3'),
          _served(edit, bob, 'p2'),
          _served(secret, bob, 'p1'),
        ]);
      },
    );
    const none = C7HistoryPage(<C7HistoryRow>[], complete: true);
    for (final page in <C7HistoryPage>[
      C7HistoryPage(
        rows.sublist(0, 2),
        complete: false,
        cursors: const <String>['hist_p3'],
      ),
      C7HistoryPage(rows.sublist(2), complete: true),
    ]) {
      await m.carol.service.c7ImportMoved(
        (await m.carol.service.c7MovedImportsDue()).single,
        channel: page,
        groupLevel: none,
        keys: m.keys,
      );
    }
    final post = (await m.carol.store.loadMessages(_shared))
        .singleWhere((row) => row.key == target);
    expect((post.body, post.c7Former), ('edited', C7FormerMark.named));
    expect(
      {
        for (final r in await m.carol.store.loadReactions(_shared))
          r.reactorAccountId: (r.reaction, r.c7Former),
      },
      {
        m.bob.accountId: ('B', C7FormerMark.named),
        'acct_alice': ('A', null),
      },
    );
    expect(await m.carol.service.c7MovedImportsDue(), isEmpty);
  }, skip: skip);

  test(
      'a copy of a post is deleted by the page that holds the post and its '
      'delete', () async {
    final rows = <C7HistoryRow>[];
    late final String target;
    final m = await movedToOpen(
      more: (alice, bob, secret) async {
        target = '${bob.deviceId}:${secret.idempotencyKey}';
        final delete = await bob.service.encryptPayload(
          _private,
          AppPayloadType.delete,
          <String, Object?>{'message_id': target},
        );
        await bob.store.removePendingEnvelope(delete.idempotencyKey);
        rows.addAll(<C7HistoryRow>[
          _served(delete, bob, 'p2'),
          _served(secret, bob, 'p1'),
        ]);
      },
    );
    m.carol.store.applyLiveEffectsForTesting(<MessageEffect>[
      InsertMessageEffect(
        key: target,
        conversationId: _shared,
        channelId: _channel,
        senderAccountId: m.bob.accountId,
        senderDeviceId: m.bob.deviceId,
        kind: LocalMessageKind.text,
        body: 'restored from a backup',
        createdAt: 1,
        state: LocalMessageState.restored,
      ),
    ]);
    await m.carol.service.c7ImportMoved(
      (await m.carol.service.c7MovedImportsDue()).single,
      channel: C7HistoryPage(rows, complete: true),
      groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
      keys: m.keys,
    );
    final post = (await m.carol.store.loadMessages(_shared))
        .singleWhere((row) => row.key == target);
    expect(post.body, isNull);
    expect(post.deletedAt, isNotNull);
  }, skip: skip);

  test('a stream that never ends stops at the page limit', () async {
    final m = await movedToOpen();
    final due = (await m.carol.service.c7MovedImportsDue()).single;
    await m.carol.store.saveSetting(
      c7MovesSetting,
      C7Move.encodeAll(<C7Move>[
        due.copyWith(
          progress: C7MoveProgress(
            pages: c7MovedPageLimit - 1,
            cursors: const <String>['hist_x'],
            gens: <C7Gen>[
              C7Gen(
                epoch: due.wrapEpoch!,
                groupId: _private,
                key: due.wrapKey,
                close: due.wrapClose! + 1,
              ),
            ],
            candidates: const <C7Gen>[],
          ),
        ),
      ]),
    );
    final at = (await m.carol.service.c7MovedImportsDue()).single;
    expect(
      await m.carol.service.c7ImportMoved(
        at,
        channel: C7HistoryPage(
          m.page.rows,
          complete: false,
          cursors: const <String>['hist_s1'],
        ),
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        keys: m.keys,
      ),
      1,
    );
    expect(await m.carol.service.c7MovedImportsDue(), isEmpty);
  }, skip: skip);

  test(
      'a move whose new home left `full` is not due, and its import marks '
      'it done, so nothing is fetched again (review M-B)', () async {
    final m = await movedToOpen();
    final due = (await m.carol.service.c7MovedImportsDue()).single;
    // Alice switches the channel to members_from_join in its new home.
    await deliver(
      m.alice,
      await m.alice.service.c7ProposeRecord(
        _shared,
        _channel,
        full: false,
        layoutGeneration: 1,
      ),
      [m.carol],
    );
    expect(
      (await m.carol.service.c7ChannelView(_shared, _channel))!.full,
      isFalse,
    );
    expect(await m.carol.service.c7MovedImportsDue(), isEmpty);
    expect(
      await m.carol.service.c7ImportMoved(
        due,
        channel: m.page,
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        keys: m.keys,
      ),
      0,
    );
    final stored = C7Move.decodeAll(
      await m.carol.store.loadSetting(c7MovesSetting),
    ).where(due.same).single;
    expect(stored.imported, isTrue);
  }, skip: skip);

  test(
    'a device that holds no old group owes no move record, and proposing '
    'one is a no-op instead of a failure on every pass (review L-6)',
    () async {
      final alice = await client('alice');
      final carol = await client('carol');
      _admins.add(carol.accountId);
      home[_channel] = _shared;
      await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
        await carol.keyPackage(),
      ]);
      await _accept(alice, [carol], const [], conversation: _shared);
      // Carol, an admin who was never in the private channel, converts it.
      await carol.service.c7NoteMove(
        channelId: _channel,
        fromConversationId: _private,
        toConversationId: _shared,
        own: true,
      );
      Future<List<C7Move>> noted() async =>
          C7Move.decodeAll(await carol.store.loadSetting(c7MovesSetting));
      expect((await noted()).single.owed, isFalse);
      expect(
        (await carol.service.c7DueWork([_shared])).whereType<C7DueMove>(),
        isEmpty,
      );
      // A note from before this rule still says owed: it is never due, and
      // proposing it stops owing it instead of failing.
      await carol.store.saveSetting(
        c7MovesSetting,
        C7Move.encodeAll(<C7Move>[(await noted()).single.copyWith(owed: true)]),
      );
      expect(
        (await carol.service.c7DueWork([_shared])).whereType<C7DueMove>(),
        isEmpty,
      );
      expect(
        await carol.service.c7ProposeMove(
          C7DueMove(_shared, _channel, _private),
          layoutGeneration: 1,
        ),
        isNull,
      );
      expect((await noted()).single.owed, isFalse);
    },
    skip: skip,
  );

  test(
      "a former member's device list is fetched before the import's "
      'serialized section, so other crypto work does not wait on it '
      '(review L-10)', () async {
    final m = await movedToOpen();
    final due = (await m.carol.service.c7MovedImportsDue()).single;
    final fetch = Completer<void>();
    final fetching = Completer<void>();
    sharedTestDeviceLists.onFetch = () {
      if (!fetching.isCompleted) fetching.complete();
      return fetch.future;
    };
    addTearDown(() => sharedTestDeviceLists.onFetch = null);
    final importing = m.carol.service.c7ImportMoved(
      due,
      channel: m.page,
      groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
      keys: m.keys,
    );
    // A serialized operation goes through while the fetch hangs.
    // Only once the fetch hangs: the import holds the lock by then if it
    // fetches inside it.
    await fetching.future.timeout(const Duration(seconds: 3));
    await m.carol.service
        .c7DueWork([_shared]).timeout(const Duration(seconds: 3));
    sharedTestDeviceLists.onFetch = null;
    fetch.complete();
    expect(await importing, 1);
    final row = (await m.carol.store.loadMessages(
      _shared,
    ))
        .where((r) => r.body == 'said in the private channel')
        .single;
    // Proven from the list fetched outside: named.
    expect(row.c7Former, 1);
  }, skip: skip);

  test(
      'a member of the open channel removed between the move and the first '
      'add to the new private group changes nothing: the readers added '
      'then, and a later newcomer, still get the earlier posts', () async {
    final alice = await client('alice');
    final bob = await client('bob');
    final dave = await client('dave');
    final carol = await client('carol');
    final erin = await client('erin');
    home[_channel] = _shared;
    await alice.service.initializeConversation(_shared, <DeviceKeyPackage>[
      await bob.keyPackage(),
      await dave.keyPackage(),
    ]);
    await _accept(alice, [bob, dave], const [], conversation: _shared);
    await deliver(
      alice,
      await alice.service.c7ProposeRecord(
        _shared,
        _channel,
        full: true,
        create: true,
        layoutGeneration: 1,
      ),
      [bob, dave],
    );
    final open = await bob.sendIn(_shared, 'said in the open channel');
    await alice.receive(bob, open);
    // The server moves it; alice is alone in the new group.
    await alice.service.initializeConversation(
      _newPrivate,
      const <DeviceKeyPackage>[],
    );
    await _accept(alice, const [], const [], conversation: _newPrivate);
    home[_channel] = _newPrivate;
    await alice.service.c7NoteMove(
      channelId: _channel,
      fromConversationId: _shared,
      toConversationId: _newPrivate,
      own: true,
    );
    // Before the first add, dave is removed from the shared group: a rekey
    // there, whose history_sync lies past the move's cutoff (the server
    // never serves it on the moved routes).
    await alice.service.stageMembershipChange(
      _shared,
      removes: [(accountId: dave.accountId, deviceId: dave.deviceId)],
    );
    await _accept(alice, const [], [bob, dave], conversation: _shared);
    await syncFor(alice, _shared);
    // Now carol is added, and the record goes out.
    await alice.service.stageMembershipChange(
      _newPrivate,
      adds: [await carol.keyPackage()],
    );
    await _accept(alice, [carol], const [], conversation: _newPrivate);
    await carol.receive(alice, await syncFor(alice, _newPrivate));
    final record = await move(alice, _newPrivate, [carol]);
    // The conversion replayed (its answer lost, review L-6) notes the same
    // move again: it is not owed a second time.
    await alice.service.c7NoteMove(
      channelId: _channel,
      fromConversationId: _shared,
      toConversationId: _newPrivate,
      own: true,
    );
    expect(
      (await alice.service.c7DueWork([_newPrivate])).whereType<C7DueMove>(),
      isEmpty,
    );
    final bobKey = await bob.service.currentSigningKey();
    final keys = <C7FormerKey>[
      C7FormerKey(
        deviceId: bob.deviceId,
        accountId: bob.accountId,
        signingKey: Uint8List.fromList(bobKey),
      ),
    ];
    final page = C7HistoryPage(<C7HistoryRow>[
      _served(open, bob, 'o1'),
    ], complete: true);
    const none = C7HistoryPage(<C7HistoryRow>[], complete: true);
    final due = (await carol.service.c7MovedImportsDue()).single;
    expect(
      await carol.service.c7ImportMoved(
        due,
        channel: page,
        groupLevel: none,
        keys: keys,
      ),
      1,
    );
    // A later newcomer to the private group, through the move message in
    // the channel's own stream (option A).
    await alice.service.stageMembershipChange(
      _newPrivate,
      adds: [await erin.keyPackage()],
    );
    await _accept(alice, [erin], [carol], conversation: _newPrivate);
    await erin.receive(alice, await syncFor(alice, _newPrivate));
    await erin.service.c7ImportHistory(
      _newPrivate,
      groupLevel: none,
      channels: <String, C7HistoryPage>{
        _channel: C7HistoryPage(<C7HistoryRow>[
          _served(record, alice, 'r1'),
        ], complete: true),
      },
    );
    final erinDue = (await erin.service.c7MovedImportsDue()).single;
    expect(
      await erin.service.c7ImportMoved(
        erinDue,
        channel: page,
        groupLevel: none,
        keys: keys,
      ),
      1,
    );
  }, skip: skip);
}

C7HistoryRow _served(
  MessageEnvelope sent,
  _Client from,
  String id, {
  int? epoch,
  String? channelId,
  bool groupLevel = false,
}) {
  final metadata = sent.cryptoMetadata as Map;
  return C7HistoryRow(
    messageId: 'hist_$id',
    senderDeviceId: from.deviceId,
    actionId: sent.idempotencyKey,
    channelId: groupLevel
        ? null
        : channelId ?? metadata['channel_id'] as String? ?? _channel,
    createdAt: DateTime.now().toUtc(),
    epoch: epoch ?? metadata['mls_epoch'] as int,
    body: Uint8List.fromList(sent.sealedBody!),
  );
}

Future<void> _accept(
  _Client from,
  List<_Client> joiners,
  List<_Client> members, {
  required String conversation,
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

  /// A post in a private channel's own group.
  Future<MessageEnvelope> send(String conversation, String text) async {
    final envelope = await service.encryptPayload(
      conversation,
      AppPayloadType.text,
      <String, Object?>{'text': text},
    );
    await store.removePendingEnvelope(envelope.idempotencyKey);
    return envelope;
  }

  /// A post in the shared group's channel.
  Future<MessageEnvelope> sendIn(String conversation, String text) async {
    final envelope = await service.encryptChannelPayload(
      conversation,
      AppPayloadType.text,
      <String, Object?>{'text': text},
      channelId: _channel,
      layoutGeneration: 1,
    );
    await store.removePendingEnvelope(envelope.idempotencyKey);
    return envelope;
  }

  Future<void> receive(_Client from, MessageEnvelope sent) async {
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
        sealedBody: sent.sealedBody,
        createdAt: DateTime.now().toUtc(),
      ),
      nextEvent(),
    );
  }

  Future<int> epoch(String conversation) async =>
      (await service.groupEpoch(conversation))!.epoch;
}
