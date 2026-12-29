import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/device_lists.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/crypto/mls_limits.dart';

/// Review C5: a pin says what a list approved when it was last read; it does
/// not say that the last check worked. While the last check failed, what the
/// pin approved still stands, and no device is newly added on it.
///
/// The chain rules are Rust's and are covered with real signatures in
/// `l1_device_list_pins_test.dart`. Here a statement is
/// `[version, valid, device...]`, so these tests need no native library.
Uint8List _statement(int version, List<int> devices, {bool valid = true}) =>
    Uint8List.fromList([version, valid ? 1 : 0, ...devices]);

List<int> _id(int device) => 'dev_$device'.codeUnits;
Uint8List _key(int device) => Uint8List(deviceSigningKeyBytes)
  ..fillRange(0, deviceSigningKeyBytes, device);

class _Verifier implements DeviceListVerifier {
  DeviceListSummary _read(List<int> statement) {
    if (statement[1] != 1) {
      throw const NativeCryptoException(NativeCryptoError.deviceListRule);
    }
    return DeviceListSummary(
      change: DeviceListChange.add,
      signerKind: 1,
      signerDeviceId: Uint8List.fromList(_id(1)),
      version: statement[0],
      listHash: Uint8List(32)..[0] = statement[0],
      prevHash: Uint8List(32)..[0] = statement[0] - 1,
      createdAtMs: 1,
      accountId: Uint8List.fromList('acct_bob'.codeUnits),
      entries: [
        for (final device in statement.skip(2))
          DeviceListPair(_id(device), _key(device)),
      ],
      recoveryKey: null,
    );
  }

  @override
  DeviceListChainResult checkChain(
    String accountId,
    List<List<int>> statements,
  ) {
    final all = statements.map(_read).toList();
    return DeviceListChainResult(
      all.last,
      all.first.listHash,
      [
        for (final pair in all.last.entries) DeviceListListedPair(pair, 1, 0),
      ],
    );
  }

  @override
  DeviceListSummary checkStep({
    required String accountId,
    required List<int>? prev,
    required List<int> statement,
    required List<DeviceListPair> history,
  }) =>
      _read(statement);
}

class _Server implements DeviceListSource {
  List<Uint8List> chain = <Uint8List>[];
  bool offline = false;
  bool malformed = false;
  bool gone = false;
  int fetches = 0;

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) async {
    fetches++;
    if (offline) throw StateError('offline');
    if (malformed) return DeviceListPage.fromJson(const {'head_version': 'x'});
    if (gone) return null;
    return DeviceListPage(
      headVersion: chain.length,
      more: false,
      statements: [
        for (var i = after; i < chain.length; i++)
          (version: i + 1, statement: chain[i]),
      ],
    );
  }
}

void main() {
  const account = 'acct_bob';
  late MemoryLocalStore store;
  late _Server server;
  late DeviceListPins pins;
  var now = DateTime.utc(2026, 12, 19, 12);

  void later() => now = now.add(const Duration(minutes: 2));

  Future<LeafVerdict> judge(int device) =>
      pins.judge(account.codeUnits, _id(device), _key(device));

  setUp(() async {
    store = MemoryLocalStore();
    server = _Server()
      ..chain = [
        _statement(1, [1]),
        _statement(2, [1, 2]),
      ];
    now = DateTime.utc(2026, 12, 19, 12);
    pins = DeviceListPins(
      store: store,
      source: server,
      verifier: _Verifier(),
      clock: () => now,
    );
    final status = await pins.refresh(account);
    expect(status.state, DeviceListState.ok);
    expect(status.fresh, isTrue);
    expect(await pins.approvedKey(account, 'dev_2'), _key(2));
    later();
  });

  final failures = <String, void Function()>{
    'an unreachable server': () => server.offline = true,
    'a malformed answer': () => server.malformed = true,
    'an account the server no longer shows': () => server.gone = true,
    'an older list': () => server.chain = server.chain.sublist(0, 1),
    'a next version that does not verify': () => server.chain = [
          ...server.chain,
          _statement(3, [1], valid: false),
        ],
  };
  for (final MapEntry(key: name, value: fail) in failures.entries) {
    test('$name holds new adds, also during the backoff', () async {
      final honest = server.chain;
      fail();
      final status = await pins.refresh(account);
      // What the pin approved stands: history and leaves in a group.
      expect(status.state, DeviceListState.ok);
      expect(status.fresh, isFalse);
      expect(status.pin!.version, 2);
      expect(await judge(2), LeafVerdict.approved);
      // Nothing new is added on it, now or while the next check waits.
      expect(await pins.approvedKey(account, 'dev_2'), isNull);
      final asked = server.fetches;
      now = now.add(const Duration(seconds: 30));
      expect((await pins.refresh(account)).fresh, isFalse);
      expect(await pins.approvedKey(account, 'dev_2'), isNull);
      expect(server.fetches, asked, reason: 'the one-minute limit holds');

      // A good answer lets the add through again.
      server
        ..offline = false
        ..malformed = false
        ..gone = false
        ..chain = honest;
      later();
      expect(await pins.approvedKey(account, 'dev_2'), _key(2));
    });
  }

  test('owner 2026-12-21: an older list from the server is told apart',
      () async {
    final honest = server.chain;
    server.chain = server.chain.sublist(0, 1);
    await pins.refresh(account);
    expect(pins.isBehind(account), isTrue);
    expect(await pins.approvedKey(account, 'dev_2'), isNull);
    // An unreachable server is not "behind".
    later();
    server.offline = true;
    await pins.refresh(account);
    expect(pins.isBehind(account), isFalse);
    // Caught up: added again, and no longer behind.
    server
      ..offline = false
      ..chain = honest;
    later();
    expect(await pins.approvedKey(account, 'dev_2'), _key(2));
    expect(pins.isBehind(account), isFalse);
  });

  test('a failed check does not hold back the next look at an older list',
      () async {
    server.chain = server.chain.sublist(0, 1);
    await pins.refresh(account);
    server.offline = true;
    for (var i = 0; i < 2; i++) {
      await pins.refresh(account, force: true);
    }
    server.offline = false;
    // Not at once, but well before the minute is over.
    final asked = server.fetches;
    await pins.refresh(account);
    expect(server.fetches, asked);
    now = now.add(const Duration(seconds: 6));
    await pins.refresh(account);
    expect(pins.isBehind(account), isTrue);
    // Answered: the one-minute limit holds again.
    final settled = server.fetches;
    now = now.add(const Duration(seconds: 6));
    await pins.refresh(account);
    expect(server.fetches, settled);
  });

  test('a device removed while the list could not be read is never added',
      () async {
    server.offline = true;
    expect(await pins.approvedKey(account, 'dev_2'), isNull);
    server
      ..offline = false
      ..chain = [
        ...server.chain,
        _statement(3, [1]),
      ];
    later();
    expect(await pins.approvedKey(account, 'dev_2'), isNull);
    expect(await pins.approvedKey(account, 'dev_1'), _key(1));
    expect(await judge(2), LeafVerdict.removed);
  });

  test('a slow server is waited for after a failed check', () async {
    final gate = _Gate(server);
    pins = DeviceListPins(
      store: store,
      source: gate,
      verifier: _Verifier(),
      clock: () => now,
    );
    server.chain = server.chain.sublist(0, 1);
    await pins.refresh(account);
    expect(pins.isBehind(account), isTrue);
    server.offline = true;
    await pins.refresh(account, force: true);
    server.offline = false;
    // Each read takes 8 seconds, and something asks every 6.
    gate.hold = true;
    final due = <int>[];
    var second = 0;
    for (; second < 120 && !pins.isBehind(account); second++) {
      if (second % 6 == 0) unawaited(pins.refresh(account));
      await Future<void>.delayed(Duration.zero);
      while (due.length < gate.holds.length) {
        due.add(second + 8);
      }
      for (var i = 0; i < due.length; i++) {
        if (due[i] == second) gate.holds[i].complete();
      }
      await Future<void>.delayed(Duration.zero);
      now = now.add(const Duration(seconds: 1));
    }
    expect(pins.isBehind(account), isTrue);
    expect(second, lessThan(30));
    expect(gate.holds.length, lessThanOrEqualTo(4));
  });

  group('overlapping checks: only the newest one counts', () {
    late _Gate gate;

    setUp(() {
      gate = _Gate(server);
      pins = DeviceListPins(
        store: store,
        source: gate,
        verifier: _Verifier(),
        clock: () => now,
      );
    });

    test('an older success after a newer failure holds adds', () async {
      gate.hold = true;
      final older = pins.refresh(account);
      await Future<void>.delayed(Duration.zero);
      gate.hold = false;
      server.offline = true;
      final newer = await pins.refresh(account, force: true);
      expect(newer.fresh, isFalse);
      server.offline = false;
      gate.holds.single.complete();
      await older;
      expect(await pins.approvedKey(account, 'dev_2'), isNull);
    });

    test('a success begun before a list update does not count', () async {
      gate.hold = true;
      final older = pins.refresh(account);
      await Future<void>.delayed(Duration.zero);
      // device_list.updated: version 3 drops dev_2.
      pins.invalidate(account);
      final newer = pins.refresh(account);
      await Future<void>.delayed(Duration.zero);
      gate.hold = false;
      gate.holds.first.complete();
      await older;
      server.chain = [
        ...server.chain,
        _statement(3, [1]),
      ];
      expect(await pins.approvedKey(account, 'dev_2'), isNull);
      gate.holds[1].complete();
      await newer;
      later();
      expect(await pins.approvedKey(account, 'dev_2'), isNull);
    });
  });

  group('an answer that arrives after a newer check', () {
    late _SlowAnswer slow;

    setUp(() {
      slow = _SlowAnswer(server);
      pins = DeviceListPins(
        store: store,
        source: slow,
        verifier: _Verifier(),
        clock: () => now,
      );
    });

    final answers = <String, void Function()>{
      'with the older list': () {},
      'as a failure': () => server.offline = true,
      'as an unknown account': () => server.gone = true,
    };
    for (final MapEntry(key: name, value: answer) in answers.entries) {
      test('$name approves nothing the newer one removed', () async {
        // The add gate and a leaf check wait on a slow server.
        answer();
        final gate = slow.holdNext();
        final add = pins.approvedKey(account, 'dev_2');
        await gate.reached;
        server
          ..offline = false
          ..gone = false
          ..chain = [
            ...server.chain,
            _statement(3, [1]),
          ];
        final newer = await pins.refresh(account, force: true);
        expect(newer.pin!.version, 3);
        gate.release();
        expect(await add, isNull);
        expect(await pins.approvedKey(account, 'dev_1'), _key(1));
      });
    }

    test('is not used for a leaf check either', () async {
      final gate = slow.holdNext();
      final refreshed = pins.refresh(account);
      await gate.reached;
      server.chain = [
        ...server.chain,
        _statement(3, [1]),
      ];
      await pins.refresh(account, force: true);
      gate.release();
      final status = await refreshed;
      expect(status.pin!.version, 3);
      expect(status.pin!.listedKey(_id(2)), isNull);
    });

    test('a pin that cannot be read again is an error, not an approval',
        () async {
      final failing = _FailingReads();
      pins = DeviceListPins(
        store: failing,
        source: slow,
        verifier: _Verifier(),
        clock: () => now,
      );
      await pins.refresh(account);
      later();
      final gate = slow.holdNext();
      final add = pins.approvedKey(account, 'dev_2');
      await gate.reached;
      failing.failReads = true;
      gate.release();
      await expectLater(add, throwsStateError);
    });
  });

  test('a check that never answers holds adds as well', () async {
    server.offline = false;
    final hung = DeviceListPins(
      store: store,
      source: _Hung(),
      verifier: _Verifier(),
      clock: () => now,
    );
    await expectLater(
      hung
          .approvedKey(account, 'dev_2')
          .timeout(const Duration(milliseconds: 20)),
      throwsA(anything),
    );
    expect(await hung.approvedKey(account, 'dev_2'), isNull);
  });
}

class _Hung implements DeviceListSource {
  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) =>
      Future<DeviceListPage?>.delayed(const Duration(minutes: 5));
}

/// Holds each fetch while [hold] is set, until the test completes it.
class _Gate implements DeviceListSource {
  _Gate(this.inner);
  final _Server inner;
  final List<Completer<void>> holds = <Completer<void>>[];
  bool hold = false;

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) async {
    if (hold) {
      final release = Completer<void>();
      holds.add(release);
      await release.future;
    }
    return inner.fetchDeviceList(accountId, after: after);
  }
}

/// Reads one answer from the server, then delivers it late.
class _SlowAnswer implements DeviceListSource {
  _SlowAnswer(this.inner);
  final _Server inner;
  _Held? _next;

  _Held holdNext() => _next = _Held();

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) async {
    final held = _next;
    if (held == null) return inner.fetchDeviceList(accountId, after: after);
    _next = null;
    DeviceListPage? page;
    Object? failure;
    try {
      page = await inner.fetchDeviceList(accountId, after: after);
    } catch (error) {
      failure = error;
    }
    held._reached.complete();
    await held._released.future;
    if (failure != null) throw failure;
    return page;
  }
}

class _Held {
  final Completer<void> _reached = Completer<void>();
  final Completer<void> _released = Completer<void>();
  Future<void> get reached => _reached.future;
  void release() => _released.complete();
}

class _FailingReads extends MemoryLocalStore {
  bool failReads = false;

  @override
  Future<DeviceListPin?> loadDeviceListPin(String accountId) async {
    if (failReads) throw StateError('storage unavailable');
    return super.loadDeviceListPin(accountId);
  }
}
