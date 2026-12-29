// Membership reconcile (I51): a device that is not a change's coordinator
// commits it itself once the fallback has passed, with no sync event arriving
// to start a pass. Before this, nothing woke the device at that moment, so a
// change whose coordinator never ran a pass (a co-member linked a device, say,
// which sends the coordinator no event) stayed pending until something else
// happened to start a catch-up (the demo e2e's sync timeout).
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';

const _origin = 'https://example.test';
const _session = Session(
  baseUrl: _origin,
  token: 'token',
  accountId: 'alice',
  deviceId: 'dev_alice',
  deviceSecret: 'secret',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<({AppState state, _Api api, _Crypto crypto})> start({
    required double spread,
    Duration fallback = const Duration(milliseconds: 500),
    List<MlsDeviceRef> removes = const [],
    bool changes = true,
  }) async {
    FlutterSecureStorage.setMockInitialValues({});
    final store = MemoryLocalStore();
    await store.saveSession(_session);
    await store.saveCryptoState(
      StoredCryptoState(
        counter: 1,
        stateKey: List.filled(32, 1),
        sealedState: [1],
      ),
      0,
    );
    final api = _Api()
      ..removes = removes
      ..changes = changes;
    final crypto = _Crypto();
    final state = AppState(
      apiClientFactory: (_) => api,
      cryptoService: crypto,
      localStore: store,
      syncServiceFactory: (_, __) => _QuietSync(),
    );
    addTearDown(state.dispose);
    state
      ..reconcileFallback = fallback
      ..reconcileSpread = spread
      ..handleAppLifecycleState(AppLifecycleState.resumed);
    await state.tryRestoreSession();
    return (state: state, api: api, crypto: crypto);
  }

  test('each run picks its own wait of three to five minutes', () {
    final spreads = <double>{};
    for (var i = 0; i < 20; i++) {
      final state = AppState(
        apiClientFactory: (_) => _Api(),
        cryptoService: _Crypto(),
        localStore: MemoryLocalStore(),
        syncServiceFactory: (_, __) => _QuietSync(),
      );
      addTearDown(state.dispose);
      expect(state.reconcileFallback, const Duration(minutes: 3));
      expect(state.reconcileSpread, inInclusiveRange(0, 2 / 3));
      spreads.add(state.reconcileSpread);
    }
    expect(spreads.length, greaterThan(1));
  });

  test('members do not all claim a key package at the same moment', () async {
    final early = await start(spread: 0);
    final late = await start(spread: 4);
    await _until(() => early.crypto.staged.contains('conv-a'));
    expect(late.api.claims, isEmpty, reason: 'its own wait is not over');
    await _until(() => late.crypto.staged.contains('conv-a'));
    expect(late.api.claims, contains('conv-a'));
  });

  test('a removal does not wait for the spread', () async {
    final (state: _, :api, :crypto) = await start(
      spread: 1000,
      removes: const [(accountId: 'carol', deviceId: 'dev_carol')],
    );
    await _until(() => crypto.staged.contains('conv-a'));
    expect(crypto.removed, ['dev_carol']);
    expect(api.claims, isEmpty, reason: 'the addition still waits');
  });

  test('additions keep their first time when the removals go first', () async {
    final clock = Stopwatch()..start();
    final (:state, :api, :crypto) = await start(
      fallback: const Duration(seconds: 2),
      spread: 1,
      removes: const [(accountId: 'carol', deviceId: 'dev_carol')],
    );
    await _until(() => crypto.removed.isNotEmpty);
    expect(api.claims, isEmpty);
    // The removal is accepted: the server lists the addition at a new epoch.
    api
      ..epoch = 4
      ..removes = const [];
    crypto.epoch = 4;
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    await _until(() => api.claims.isNotEmpty);
    // 4 seconds after it was first seen, not after the removal.
    expect(clock.elapsed, lessThan(const Duration(milliseconds: 6500)));
  });

  test('a non-coordinator commits a change after the fallback', () async {
    final (state: _, :api, :crypto) = await start(spread: 0);

    // The first pass reads the change and leaves it to its coordinator.
    await _until(() => api.reads >= 1);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(api.claims, isEmpty);
    expect(crypto.staged, isEmpty, reason: 'the coordinator goes first');

    // No event arrives, yet the fallback starts a pass of its own.
    await _until(() => crypto.staged.contains('conv-a'));
    expect(api.claims, contains('conv-a'));
  });

  test('a revocation its coordinator leaves is asked for again', () async {
    // No pending change, whose own fallback would start the pass.
    final (state: _, :api, :crypto) = await start(spread: 0, changes: false);
    await _until(() => api.revocationReads >= 1);
    await Future<void>.delayed(const Duration(milliseconds: 150));
    expect(crypto.revoked, isEmpty, reason: 'the coordinator goes first');
    // The server now names every device that asks.
    api.revocationCoordinator = 'dev_alice';
    await _until(() => crypto.revoked.contains('dev_bob_tablet'));
  });
}

Future<void> _until(bool Function() condition) async {
  for (var i = 0; i < 500; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('condition not reached');
}

class _Api extends ApiClient with LegacySyncPageFake {
  _Api() : super(baseUrl: _origin);
  final List<String> claims = [];
  int reads = 0;
  bool changes = true;
  int revocationReads = 0;
  String revocationCoordinator = 'dev_other';
  int epoch = 3;
  List<MlsDeviceRef> removes = const [];

  @override
  void close() {}
  @override
  Future<List<SyncEvent>> syncEvents(
    String token, {
    int after = 0,
    int limit = 100,
  }) async =>
      const [];
  @override
  Future<List<MlsRevocation>> mlsRevocations(String token) async {
    revocationReads++;
    return [
      MlsRevocation(
        conversationId: 'conv-b',
        revokedDeviceId: 'dev_bob_tablet',
        revokedAccountId: 'bob',
        coordinatorDeviceId: revocationCoordinator,
        state: 'pending',
        requestedAt: DateTime.utc(2026, 12, 28),
      ),
    ];
  }

  @override
  Future<List<MlsPendingChange>> mlsPendingChanges(String token) async {
    reads++;
    if (!changes) return const [];
    return [
      MlsPendingChange(
        conversationId: 'conv-a',
        epoch: epoch,
        add: const [(accountId: 'bob', deviceId: 'dev_bob')],
        remove: removes,
        coordinatorDeviceId: 'dev_other',
      ),
    ];
  }

  @override
  Future<List<DeviceKeyPackage>> claimDeviceKeyPackages(
    String token,
    String conversationId,
    List<String> deviceIds,
  ) async {
    claims.add(conversationId);
    return [
      DeviceKeyPackage(
        id: 'kp-$conversationId',
        deviceId: 'dev_bob',
        accountId: 'bob',
        keyPackage: const [1],
        ciphersuite: 'MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87',
        expiresAt: DateTime.now().toUtc().add(const Duration(days: 1)),
      ),
    ];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw const SocketException('not available in this test');
}

class _Crypto implements MlsConversationCryptoService {
  final List<String> staged = [];
  final List<String> removed = [];
  final List<String> revoked = [];

  @override
  Future<void> createRevocationCommit(MlsRevocation revocation) async =>
      revoked.add(revocation.revokedDeviceId);

  int epoch = 3;
  @override
  Future<({int epoch, bool pending})?> groupEpoch(
    String conversationId,
  ) async =>
      (epoch: epoch, pending: false);
  @override
  Future<void> stageMembershipChange(
    String conversationId, {
    List<DeviceKeyPackage> adds = const [],
    List<MlsDeviceRef> removes = const [],
  }) async {
    staged.add(conversationId);
    removed.addAll(removes.map((item) => item.deviceId));
  }

  @override
  Future<void> activateSession(Session session) async {}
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
