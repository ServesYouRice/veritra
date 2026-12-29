// Periodic MLS self-update in AppState: a due conversation gets one staged
// update-only commit in a foreground pass, through the D28 staged-commit
// path; a pending revocation or removal holds it back; a refusal drops it
// and backs off instead of pausing the conversation.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/mls_self_update_policy.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';

const _session = Session(
  baseUrl: 'https://localhost:8080',
  token: 'token',
  accountId: 'acct_me',
  deviceId: 'dev_me',
  deviceSecret: 'secret',
);
const _setting = '${MlsSelfUpdatePolicy.settingName}:dev_me';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('100 sent messages stage one update that the server accepts', () async {
    final store = await _storeWith(_countDue('conv_a'));
    final api = _Api();
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);

    await _waitFor(() => crypto.completed.contains('conv_a'));
    expect(crypto.staged, ['conv_a']);
    final sent = api.bundles.single;
    expect(sent.isUpdateOnly, isTrue);
    expect(sent.added, isEmpty);
    expect(sent.removed, isEmpty);
    expect(await store.pendingMlsMessages(), isEmpty);
    // The count starts over from the accepted update.
    await _waitFor(() async => !(await _saved(store)).contains('"sent"'));
    final record = _record(await _saved(store), 'conv_a');
    expect(
      DateTime.now().toUtc().difference(_at(record['last'])).inMinutes.abs(),
      lessThan(2),
    );
    state.dispose();
  });

  test('a conversation with a pending revocation is not updated', () async {
    final store = await _storeWith(_countDue('conv_a'));
    final api = _Api()
      ..revocations = <MlsRevocation>[
        MlsRevocation(
          conversationId: 'conv_a',
          revokedDeviceId: 'dev_gone',
          revokedAccountId: 'acct_other',
          coordinatorDeviceId: 'dev_other',
          state: 'pending',
          requestedAt: DateTime.now().toUtc(),
        ),
      ];
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);
    await _waitFor(() => api.revocationReads >= 1 && api.pendingReads >= 1);
    await _settle();
    expect(crypto.staged, isEmpty);
    state.dispose();
  });

  test('a conversation with a pending removal is not updated', () async {
    final store = await _storeWith(_countDue('conv_a'));
    final api = _Api()
      ..pending = <MlsPendingChange>[
        const MlsPendingChange(
          conversationId: 'conv_a',
          epoch: 3,
          add: <MlsDeviceRef>[],
          remove: <MlsDeviceRef>[(accountId: 'acct_x', deviceId: 'dev_x')],
          coordinatorDeviceId: 'dev_other',
        ),
      ];
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);
    await _waitFor(() => api.pendingReads >= 2);
    await _settle();
    expect(crypto.staged, isEmpty);
    state.dispose();
  });

  test(
    'a lost epoch race drops the update and retries after a back-off',
    () async {
      final store = await _storeWith(_countDue('conv_a'));
      final api = _Api()
        ..failures.add(ApiException(409, '{"error":"mls_epoch_conflict"}'));
      final crypto = _Crypto(store);
      final state = await _start(api, store, crypto);

      await _waitFor(() => crypto.abandoned.contains('conv_a'));
      expect(await store.pendingMlsMessages(), isEmpty);
      expect(state.mlsConversationFailed('conv_a'), isFalse);
      await _waitFor(() async => (await _saved(store)).contains('not_before'));
      final wait = _at(
        _record(await _saved(store), 'conv_a')['not_before'],
      ).difference(DateTime.now().toUtc());
      expect(wait, greaterThan(const Duration(minutes: 9)));
      expect(wait, lessThanOrEqualTo(const Duration(minutes: 15)));
      // Nothing more within the back-off, however many passes run.
      state.handleAppLifecycleState(AppLifecycleState.paused);
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await _waitFor(() => api.revocationReads >= 2);
      await _settle();
      expect(crypto.staged, ['conv_a']);
      state.dispose();

      // Once the back-off has passed, the next run updates and lands.
      await _rewrite(store, (record) => record.remove('not_before'));
      final again = _Crypto(store);
      final restarted = await _start(_Api(), store, again);
      await _waitFor(() => again.completed.contains('conv_a'));
      restarted.dispose();
    },
  );

  for (final (name, error, minimum) in <(String, ApiException, Duration)>[
    (
      'the self-update budget',
      ApiException(429, '{"error":"mls_self_update_limit"}'),
      MlsSelfUpdatePolicy.minInterval,
    ),
    (
      'a budget set above the default',
      ApiException(
        429,
        '{"error":"mls_self_update_limit"}',
        const Duration(days: 3),
      ),
      const Duration(days: 3),
    ),
    (
      'an older server',
      ApiException(400, '{"error":"invalid_input"}'),
      MlsSelfUpdatePolicy.refusedBackoff,
    ),
  ]) {
    test(
      'a refusal by $name drops the update without pausing the chat',
      () async {
        final store = await _storeWith(_countDue('conv_a'));
        final api = _Api()..failures.add(error);
        final crypto = _Crypto(store);
        final state = await _start(api, store, crypto);
        await _waitFor(() => crypto.abandoned.contains('conv_a'));
        expect(await store.pendingMlsMessages(), isEmpty);
        expect(state.mlsConversationFailed('conv_a'), isFalse);
        await _waitFor(
          () async => (await _saved(store)).contains('not_before'),
        );
        final wait = _at(
          _record(await _saved(store), 'conv_a')['not_before'],
        ).difference(DateTime.now().toUtc());
        expect(wait, greaterThan(minimum - const Duration(minutes: 1)));
        expect(wait, lessThanOrEqualTo(minimum * 1.5));
        state.dispose();
      },
    );
  }

  test('D134: a discarded stuck update backs off and reconciles nothing',
      () async {
    // A local failure makes the update terminal and pauses the chat.
    final store = await _storeWith(_countDue('conv_a'));
    final api = _Api()..failures.add(ArgumentError('bad bundle'));
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);
    await _waitFor(() => state.mlsConversationFailed('conv_a'));
    expect(state.pausedMlsUpdate('conv_a'),
        (idempotencyKey: 'update_1', discardable: true));
    expect(await _saved(store), isNot(contains('not_before')));
    await _settle();
    final pendingReads = api.pendingReads;
    final revocationReads = api.revocationReads;

    expect(await state.discardMlsUpdate('conv_a', 'update_1'),
        MlsUpdateDiscard.discarded);
    expect(crypto.abandoned, ['conv_a']);
    expect(await store.pendingMlsMessages(), isEmpty);
    expect(state.mlsConversationFailed('conv_a'), isFalse);
    // The self-update's own back-off, as after a refusal.
    await _waitFor(() async => (await _saved(store)).contains('not_before'));
    final wait = _at(_record(await _saved(store), 'conv_a')['not_before'])
        .difference(DateTime.now().toUtc());
    expect(
        wait,
        greaterThan(
            MlsSelfUpdatePolicy.refusedBackoff - const Duration(minutes: 1)));
    expect(wait, lessThanOrEqualTo(MlsSelfUpdatePolicy.refusedBackoff * 1.5));
    // An update changes no membership: no catch-up or reconcile follows.
    await _settle();
    expect(api.pendingReads, pendingReads);
    expect(api.revocationReads, revocationReads);
    expect(crypto.staged, ['conv_a']);
    state.dispose();
  });

  test('a retry refused before the duplicate check keeps the update', () async {
    // The first POST may have been accepted with its answer lost; the write
    // budget's 429 comes before the server's duplicate check, so it says
    // nothing about the bundle. Dropping the staged commit here would leave
    // this device an epoch behind its own accepted commit.
    final store = await _storeWith(_countDue('conv_a'));
    final api = _Api()
      ..failures.addAll(<Object>[
        const SocketException('connection reset'),
        ApiException(429, '{"error":"write_rate_limited"}'),
      ]);
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);
    await _waitFor(
      () => crypto.completed.contains('conv_a'),
      timeout: const Duration(seconds: 30),
    );
    expect(crypto.abandoned, isEmpty);
    expect(state.mlsConversationFailed('conv_a'), isFalse);
    // The same bundle each time, so the server can answer the duplicate.
    expect(api.sentKeys, hasLength(3));
    expect(api.sentKeys.toSet(), hasLength(1));
    expect(api.bundles.single.isUpdateOnly, isTrue);
    expect(await store.pendingMlsMessages(), isEmpty);
    state.dispose();
  });

  test('an accepted update merged by sync resets the counters', () async {
    // The update was staged and accepted, but its answer never arrived
    // (crash, lost connection); sync brings the device's own commit.
    final store = await _storeWith(_countDue('conv_a'));
    final crypto = _Crypto(store);
    await crypto.stageSelfUpdate('conv_a');
    crypto.staged.clear();
    final api = _Api()
      ..failures.addAll(<Object>[
        for (var i = 0; i < 5; i++) ApiException(503, '{"error":"busy"}'),
      ])
      ..events = <SyncEvent>[
        SyncEvent(
          id: 1,
          type: 'mls.message.created',
          conversationId: 'conv_a',
          payload: const <String, Object?>{
            'mls_message_id': 'mls_own',
            'kind': 'commit',
            'idempotency_key': 'update_1',
          },
          createdAt: DateTime.now().toUtc(),
        ),
      ];
    final state = await _start(api, store, crypto);
    await _waitFor(() => crypto.processed.contains('mls_own'));
    await _waitFor(() async => !(await _saved(store)).contains('"sent"'));
    final record = _record(await _saved(store), 'conv_a');
    expect(
      DateTime.now().toUtc().difference(_at(record['last'])).inMinutes.abs(),
      lessThan(2),
    );
    expect(await store.pendingMlsMessages(), isEmpty);
    expect(crypto.staged, isEmpty);
    state.dispose();
  });

  test('a Welcome records the join; the update waits for its delay', () async {
    final store = await _storeWith(null);
    final api = _Api()
      ..events = <SyncEvent>[
        SyncEvent(
          id: 1,
          type: 'mls.message.created',
          conversationId: 'conv_a',
          payload: const <String, Object?>{
            'mls_message_id': 'mls_welcome',
            'kind': 'welcome',
          },
          createdAt: DateTime.now().toUtc(),
        ),
      ];
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);
    await _waitFor(() => crypto.processed.contains('mls_welcome'));
    await _waitFor(
      () async =>
          (await _saved(store)).contains('"joined"') &&
          !_record(await _saved(store), 'conv_a').containsKey('last'),
    );
    // Not at once: at least the join delay passes first.
    expect(crypto.staged, isEmpty);
    state.dispose();

    // After the delay the next pass updates the newly joined group.
    await _rewrite(
      store,
      (record) => record['joined'] = DateTime.now()
          .toUtc()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch,
    );
    final again = _Crypto(store);
    final restarted = await _start(_Api(), store, again);
    await _waitFor(() => again.completed.contains('conv_a'));
    restarted.dispose();
  });

  test('a group request gets no update until it is accepted', () async {
    final store = await _storeWith(_countDue('conv_a'));
    // A fresh device: a group a stranger created is a request (D48).
    final api = _Api()
      ..convA = () => Conversation(
            id: 'conv_a',
            kind: 'group',
            createdBy: 'acct_stranger',
            lastMessageAt: DateTime.now().toUtc(),
          );
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);
    expect(state.isMessageRequestId('conv_a'), isTrue);
    await _waitFor(() => api.revocationReads >= 1 && api.pendingReads >= 1);
    await _settle();
    expect(crypto.staged, isEmpty);
    // The count is kept for when the request is accepted.
    expect(
      _record(await _saved(store), 'conv_a')['sent'],
      MlsSelfUpdatePolicy.messageThreshold,
    );
    state.dispose();
  });

  test('a DM with a blocked peer gets no update', () async {
    final store = await _storeWith(_countDue('conv_a'));
    final api = _Api()
      ..convA = () => Conversation(
            id: 'conv_a',
            kind: 'dm',
            createdBy: 'acct_me',
            peerAccountId: 'acct_peer',
            lastMessageAt: DateTime.now().toUtc(),
          );
    api.blocks = <BlockedAccount>[BlockedAccount(accountId: 'acct_peer')];
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);
    await _waitFor(() => api.blockReads >= 1 && api.pendingReads >= 1);
    await _settle();
    expect(state.isBlocked('acct_peer'), isTrue);
    expect(crypto.staged, isEmpty);
    state.dispose();

    // The same DM with the peer not blocked is updated.
    final again = _Crypto(store);
    final restarted = await _start(_Api()..convA = api.convA, store, again);
    await _waitFor(() => again.completed.contains('conv_a'));
    restarted.dispose();
  });

  test('a block list that could not be read at first is read again', () async {
    final store = await _storeWith(_countDue('conv_a'));
    final api = _Api()
      ..failedBlockReads = 1
      ..convA = () => Conversation(
            id: 'conv_a',
            kind: 'dm',
            createdBy: 'acct_me',
            peerAccountId: 'acct_peer',
            lastMessageAt: DateTime.now().toUtc(),
          );
    final crypto = _Crypto(store);
    final state = await _start(api, store, crypto);
    await _waitFor(() => api.blockReads >= 1);
    await _settle();
    // Any later pass will do; nobody opened the blocked-accounts page.
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    await _waitFor(() => crypto.completed.contains('conv_a'));
    expect(state.blocksLoaded, isTrue);
    expect(api.blockReads, 2);
    state.dispose();

    // Not read at all, but known from the last session: enough to decide.
    final offline = _Api()
      ..failedBlockReads = 1000
      ..convA = api.convA;
    final known = await _storeWith(_countDue('conv_a'));
    await known.saveSetting(
      blockedIdsSetting,
      '{"account":"${_session.accountId}","blocked":[]}',
    );
    final again = _Crypto(known);
    final restarted = await _start(offline, known, again);
    await _waitFor(() => again.completed.contains('conv_a'));
    expect(restarted.blocksLoaded, isFalse);
    restarted.dispose();

    // Known, and the peer is blocked: none.
    final blocked = await _storeWith(_countDue('conv_a'));
    await blocked.saveSetting(
      blockedIdsSetting,
      '{"account":"${_session.accountId}","blocked":["acct_peer"]}',
    );
    final none = _Crypto(blocked);
    final last = await _start(offline, blocked, none);
    await _waitFor(() => offline.pendingReads >= 2);
    await _settle();
    expect(none.staged, isEmpty);
    last.dispose();
  });

  test('a crypto service without self-update is never asked', () async {
    final store = await _storeWith(_countDue('conv_a'));
    final api = _Api();
    final state = AppState(
      apiClientFactory: (_) => api,
      cryptoService: _PlainCrypto(),
      localStore: store,
      syncServiceFactory: (_, __) => _QuietSync(),
    );
    await state.tryRestoreSession();
    await _waitFor(() => api.revocationReads >= 1);
    await _settle();
    expect(api.bundles, isEmpty);
    state.dispose();
  });
}

/// A saved policy in which [conversationId] reached the count trigger.
String _countDue(String conversationId) {
  final policy = MlsSelfUpdatePolicy(accountId: 'acct_me', deviceId: 'dev_me')
    ..recordPathCommit(
      conversationId,
      DateTime.now().toUtc().subtract(const Duration(hours: 2)),
    )
    ..recordPathCommit('conv_b', DateTime.now().toUtc());
  for (var i = 0; i < MlsSelfUpdatePolicy.messageThreshold; i++) {
    policy.recordSent(conversationId);
  }
  return policy.encode();
}

Future<MemoryLocalStore> _storeWith(String? policy) async {
  final store = MemoryLocalStore();
  await store.saveSession(_session);
  await store.saveCryptoState(
    StoredCryptoState(
      counter: 1,
      stateKey: List<int>.filled(32, 1),
      sealedState: [1],
    ),
    0,
  );
  if (policy != null) await store.saveSetting(_setting, policy);
  return store;
}

Future<String> _saved(LocalStore store) async =>
    await store.loadSetting(_setting) ?? '';

Map<String, Object?> _record(String raw, String conversationId) =>
    Map<String, Object?>.from(
      ((jsonDecode(raw) as Map)['groups'] as Map)[conversationId] as Map,
    );

DateTime _at(Object? millis) =>
    DateTime.fromMillisecondsSinceEpoch(millis! as int, isUtc: true);

/// Edits the saved record of conv_a, as the passing of time would.
Future<void> _rewrite(
  LocalStore store,
  void Function(Map<String, Object?> record) edit,
) async {
  final json = jsonDecode(await _saved(store)) as Map<String, Object?>;
  final groups = Map<String, Object?>.from(json['groups'] as Map);
  final record = Map<String, Object?>.from(groups['conv_a'] as Map);
  edit(record);
  groups['conv_a'] = record;
  json['groups'] = groups;
  await store.saveSetting(_setting, jsonEncode(json));
}

Future<AppState> _start(
  _Api api,
  MemoryLocalStore store,
  _Crypto crypto,
) async {
  final state = AppState(
    apiClientFactory: (_) => api,
    cryptoService: crypto,
    localStore: store,
    syncServiceFactory: (_, __) => _QuietSync(),
  );
  state.handleAppLifecycleState(AppLifecycleState.resumed);
  await state.tryRestoreSession();
  return state;
}

Future<void> _settle() async {
  for (var i = 0; i < 30; i++) {
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

Future<void> _waitFor(
  FutureOr<bool> Function() condition, {
  Duration timeout = const Duration(seconds: 15),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (DateTime.now().isBefore(deadline)) {
    if (await condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
  fail('condition not reached');
}

class _Api extends ApiClient with LegacySyncPageFake {
  _Api() : super(baseUrl: 'https://localhost:8080');

  final List<MlsCommitBundle> bundles = <MlsCommitBundle>[];
  final List<Object> failures = <Object>[];
  final List<String> sentKeys = <String>[];
  List<MlsRevocation> revocations = <MlsRevocation>[];
  List<MlsPendingChange> pending = <MlsPendingChange>[];
  List<SyncEvent> events = <SyncEvent>[];
  int revocationReads = 0;
  int pendingReads = 0;

  @override
  void close() {}

  /// conv_a as returned by the server; the default has no creator, so it
  /// is never a request.
  Conversation Function() convA = () => Conversation(
        id: 'conv_a',
        kind: 'group',
        lastMessageAt: DateTime.now().toUtc(),
      );
  List<BlockedAccount> blocks = <BlockedAccount>[];
  int blockReads = 0;

  @override
  Future<List<Conversation>> conversations(String token) async =>
      <Conversation>[convA(), Conversation(id: 'conv_b', kind: 'group')];

  int failedBlockReads = 0;

  @override
  Future<List<BlockedAccount>> listBlocks(String token) async {
    blockReads++;
    if (blockReads <= failedBlockReads) {
      throw const SocketException('offline');
    }
    return blocks;
  }

  @override
  Future<List<ConversationMember>> conversationMembers(
    String token,
    String conversationId,
  ) async =>
      const <ConversationMember>[];

  @override
  Future<List<Device>> devices(String token) async => const <Device>[];

  @override
  Future<List<SyncEvent>> syncEvents(
    String token, {
    int after = 0,
    int limit = 100,
  }) async {
    final page = events.where((event) => event.id > after).toList();
    return page;
  }

  @override
  Future<List<MlsMessage>> mlsMessages(
    String token, {
    int after = 0,
    int limit = 100,
  }) async =>
      <MlsMessage>[
        for (final event in events)
          if (event.id > after)
            (event.payload! as Map)['kind'] == 'commit'
                // This device's own commit, as the server relays it.
                ? MlsMessage(
                    id: (event.payload! as Map)['mls_message_id'] as String,
                    conversationId: 'conv_a',
                    senderAccountId: 'acct_me',
                    senderDeviceId: 'dev_me',
                    kind: 'commit',
                    payload: const <int>[9],
                    idempotencyKey:
                        (event.payload! as Map)['idempotency_key'] as String,
                    syncEventId: event.id,
                    createdAt: event.createdAt,
                  )
                : MlsMessage(
                    id: 'mls_welcome',
                    conversationId: 'conv_a',
                    senderAccountId: 'acct_other',
                    senderDeviceId: 'dev_other',
                    recipientDeviceId: 'dev_me',
                    kind: 'welcome',
                    payload: const <int>[7],
                    idempotencyKey: 'welcome',
                    syncEventId: event.id,
                    createdAt: event.createdAt,
                  ),
      ];

  @override
  Future<List<MlsRevocation>> mlsRevocations(String token) async {
    revocationReads++;
    return revocations;
  }

  @override
  Future<List<MlsPendingChange>> mlsPendingChanges(String token) async {
    pendingReads++;
    return pending;
  }

  @override
  Future<void> publishDeviceKeyPackages(
    String token,
    List<List<int>> packages, {
    Duration lifetime = const Duration(days: 30),
  }) async {}

  @override
  Future<Map<String, Object?>> pushConfig(String token) async =>
      const <String, Object?>{'enabled': false};

  @override
  Future<int> sendMlsCommitBundle(
    String token,
    String conversationId, {
    required String idempotencyKey,
    required MlsCommitBundle bundle,
  }) async {
    sentKeys.add(idempotencyKey);
    if (failures.isNotEmpty) throw failures.removeAt(0);
    bundles.add(bundle);
    return bundle.epoch + 1;
  }
}

class _Crypto
    implements MlsConversationCryptoService, MlsSelfUpdateCryptoService {
  _Crypto(this.store);

  final MemoryLocalStore store;
  final List<String> staged = <String>[];
  final List<String> completed = <String>[];
  final List<String> abandoned = <String>[];
  final List<String> processed = <String>[];

  @override
  Future<void> activateSession(Session session) async {}

  @override
  Future<({int epoch, bool pending})?> groupEpoch(
    String conversationId,
  ) async =>
      (epoch: 3, pending: false);

  @override
  Future<void> stageSelfUpdate(String conversationId) async {
    staged.add(conversationId);
    final counter = (await store.loadCryptoState())!.counter;
    await store.commitOutgoingMlsTransition(
      OutgoingMlsStateTransition(
        expectedCounter: counter,
        expectedCursor: await store.loadSyncCursor(),
        state: StoredCryptoState(
          counter: counter + 1,
          stateKey: List<int>.filled(32, 1),
          sealedState: const <int>[1],
        ),
        messages: <PendingMlsMessage>[
          PendingMlsMessage(
            idempotencyKey: 'update_${staged.length}',
            conversationId: conversationId,
            kind: MlsCommitBundle.kind,
            payload: const MlsCommitBundle(epoch: 3, commit: <int>[9]).encode(),
          ),
        ],
      ),
    );
  }

  @override
  Future<void> completeCommitBundle(PendingMlsMessage bundle) async {
    completed.add(bundle.conversationId);
    await store.removePendingMlsMessage(bundle.idempotencyKey);
  }

  @override
  Future<void> abandonCommitBundle(PendingMlsMessage bundle) async {
    abandoned.add(bundle.conversationId);
    await store.removePendingMlsMessage(bundle.idempotencyKey);
  }

  @override
  Future<void> processMlsMessage(MlsMessage message) async {
    processed.add(message.id);
    if (message.senderDeviceId == 'dev_me') {
      // Accepted on the server: merged, and its bundle resolved.
      completed.add(message.conversationId);
      await store.removePendingMlsMessage(message.idempotencyKey);
    }
    await store.commitSyncEvent(
      SyncEventCommit(
        eventKey: 'mls:${message.syncEventId}:${message.id}',
        conversationId: message.conversationId,
        expectedCursor: await store.loadSyncCursor(),
        cursor: message.syncEventId,
      ),
    );
  }

  @override
  Future<List<List<int>>> createReplenishmentKeyPackages({
    int count = 5,
  }) async =>
      <List<int>>[
        for (var i = 0; i < count; i++) <int>[i],
      ];

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

/// An MLS service from before self-update: it has no stageSelfUpdate.
class _PlainCrypto implements MlsConversationCryptoService {
  @override
  Future<void> activateSession(Session session) async {}

  @override
  Future<({int epoch, bool pending})?> groupEpoch(
    String conversationId,
  ) async =>
      (epoch: 3, pending: false);

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _QuietSync implements SyncService {
  @override
  Stream<Map<String, Object?>> get events => const Stream.empty();
  @override
  Future<void> connect() async {}
  @override
  Future<void> dispose() async {}
}
