import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/device_lists.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/local_store.dart';

import 'native_test_env.dart';

/// The owner key of a bot's list and its retirement (L1 change 8, ABI 30),
/// against testing/vectors/l1-owner-key-v1.json. The server is a fake that
/// serves whatever chain a test hands it, as a dishonest one could.
class _Verifier implements DeviceListVerifier {
  _Verifier(this.bindings);
  final NativeCryptoBindings bindings;

  @override
  DeviceListChainResult checkChain(
    String accountId,
    List<List<int>> statements,
  ) =>
      bindings.checkDeviceListChain(idBytes(accountId), statements);

  @override
  DeviceListSummary checkStep({
    required String accountId,
    required List<int>? prev,
    required List<int> statement,
    required List<DeviceListPair> history,
  }) =>
      bindings.checkDeviceListStep(
        expectedAccountId: idBytes(accountId),
        prev: prev,
        statement: statement,
        history: history,
      );
}

class _Server implements DeviceListSource {
  List<Uint8List> chain = <Uint8List>[];
  int fetches = 0;

  /// Runs once, after the next answer was made and before it arrives.
  Future<void> Function()? beforeAnswer;

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) async {
    fetches++;
    final page = DeviceListPage(
      headVersion: chain.length,
      more: false,
      statements: [
        for (var i = after; i < chain.length; i++)
          (version: i + 1, statement: chain[i]),
      ],
    );
    final hook = beforeAnswer;
    beforeAnswer = null;
    await hook?.call();
    return page;
  }
}

class _DbStore extends MemoryLocalStore {
  _DbStore(this.db);
  final EncryptedLocalDatabase db;

  @override
  Future<DeviceListPin?> loadDeviceListPin(String accountId) =>
      db.readDeviceListPin(accountId);
  @override
  Future<bool> saveDeviceListPin(
    DeviceListPin pin, {
    required int? expectedVersion,
  }) =>
      db.writeDeviceListPin(pin, expectedVersion: expectedVersion);
  @override
  Future<bool> retireDeviceListPin(DeviceListPin pin) =>
      db.retireDeviceListPin(pin);
  @override
  Future<void> touchDeviceListPin(String accountId, int checkedAt) =>
      db.touchDeviceListPin(accountId, checkedAt);
  @override
  Future<void> saveDeviceListConflict({
    required String accountId,
    required int version,
    required List<int> pinnedStatement,
    required List<int> otherStatement,
    required int recordedAt,
  }) =>
      db.writeDeviceListConflict(
        accountId: accountId,
        version: version,
        pinnedStatement: pinnedStatement,
        otherStatement: otherStatement,
        recordedAt: recordedAt,
      );
  @override
  Future<List<DeviceListConflictProof>> loadDeviceListConflicts(
    String accountId,
  ) =>
      db.readDeviceListConflicts(accountId);
  @override
  Future<bool> replaceConflictedDeviceListPin(
    DeviceListPin pin,
    List<int> conflictedHead,
  ) =>
      db.replaceConflictedDeviceListPin(pin, conflictedHead);
}

/// Notes every retirement the pins ask the store to write.
class _RetireWatch extends MemoryLocalStore {
  _RetireWatch(this.asked, this._inner);
  final List<DeviceListPin> asked;
  final LocalStore _inner;

  @override
  Future<DeviceListPin?> loadDeviceListPin(String accountId) =>
      _inner.loadDeviceListPin(accountId);
  @override
  Future<bool> retireDeviceListPin(DeviceListPin pin) async {
    asked.add(pin);
    return true;
  }
}

void main() {
  final skip = nativeCryptoSkip();
  final vector = jsonDecode(
    File('../testing/vectors/l1-owner-key-v1.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  Uint8List hex(Object? value) {
    final text = value! as String;
    return Uint8List.fromList([
      for (var i = 0; i < text.length; i += 2)
        int.parse(text.substring(i, i + 2), radix: 16),
    ]);
  }

  final account = vector['account_id'] as String;
  final genesis = hex(vector['genesis_hex']);
  // Signed by the bot's own key, so whoever stole it can make this one.
  final add = hex(vector['add_hex']);
  final retireEarly = hex(vector['retire_after_genesis_hex']);
  final retireLate = hex(vector['retire_after_add_hex']);
  const botDevice = 'dev_a0a0a0a0a0a0a0a0';
  const secondDevice = 'dev_b1b1b1b1b1b1b1b1';

  test('the native checks read and refuse the vector', () {
    final bindings = NativeCryptoBindings.open(requireNativeCryptoLibrary());
    final head = bindings.checkDeviceListStep(
      expectedAccountId: idBytes(account),
      statement: genesis,
    );
    expect(head.ownerKey, hex(vector['owner_public_hex']));
    expect(head.recoveryKey, isNull);
    final end = bindings.checkDeviceListStep(
      expectedAccountId: idBytes(account),
      prev: genesis,
      statement: retireEarly,
    );
    expect(end.change, DeviceListChange.retire);
    expect(end.signerKind, deviceListSignerOwner);
    expect(end.entries, isEmpty);
    // The app's encoder writes the same body.
    expect(
      retireEarly.sublist(0, retireEarly.length - 3 - 64),
      DeviceListBody(
        accountId: idBytes(account),
        version: 2,
        prevHash: head.listHash,
        createdAtMs: end.createdAtMs,
        change: DeviceListChange.retire,
        entries: const [],
        ownerKey: head.ownerKey,
      ).encode(),
    );
    final cases = (vector['refused'] as List).cast<Map<String, dynamic>>();
    expect(cases, hasLength(18));
    const kinds = {
      'malformed': NativeCryptoError.deviceListMalformed,
      'signature': NativeCryptoError.deviceListSignature,
      'rule': NativeCryptoError.deviceListRule,
    };
    for (final refused in cases) {
      expect(
        () => bindings.checkDeviceListStep(
          expectedAccountId: idBytes(account),
          prev: refused['prev_hex'] == null ? null : hex(refused['prev_hex']),
          statement: hex(refused['statement_hex']),
        ),
        throwsA(
          isA<NativeCryptoException>()
              .having((e) => e.kind, 'kind', kinds[refused['error']]),
        ),
        reason: refused['name'] as String,
      );
    }
  }, skip: skip);

  for (final kind in ['drift', 'memory']) {
    group('pins ($kind)', () {
      late LocalStore store;
      late _Server server;
      late DeviceListPins pins;
      late NativeCryptoBindings bindings;
      EncryptedLocalDatabase? db;
      var now = DateTime.utc(2026, 12, 28);
      void later() => now = now.add(const Duration(minutes: 2));

      DeviceListPins open() => DeviceListPins(
            store: store,
            source: server,
            verifier: _Verifier(bindings),
            clock: () => now,
          );

      setUp(() {
        bindings = NativeCryptoBindings.open(requireNativeCryptoLibrary());
        if (kind == 'drift') {
          final database = EncryptedLocalDatabase(NativeDatabase.memory());
          db = database;
          store = _DbStore(database);
        } else {
          store = MemoryLocalStore();
        }
        server = _Server()..chain = [genesis];
        pins = open();
      });
      tearDown(() async {
        await db?.close();
        db = null;
      });

      Future<LeafVerdict> judge(DeviceListPins pins, String device) async {
        final keys = (await store.loadDeviceListPin(account))!.keys;
        final key =
            keys.firstWhere((key) => utf8.decode(key.deviceId) == device);
        return pins.judge(idBytes(account), key.deviceId, key.signingKey);
      }

      /// Whatever the server serves from here on, before and after a restart
      /// of the app, no device of the bot is approved.
      Future<void> expectFinal() async {
        final retired = (await store.loadDeviceListPin(account))!;
        expect(retired.retired, isTrue);
        expect(retired.conflict, isFalse);
        for (final chain in [
          [genesis],
          [genesis, add],
          [genesis, retireEarly],
          <Uint8List>[],
        ]) {
          server.chain = chain;
          for (final current in [pins, open()]) {
            later();
            await current.refresh(account, force: true);
            expect(await current.approvedKey(account, botDevice), isNull);
            expect(await current.approvedKey(account, secondDevice), isNull);
            expect(await current.isConfirmed(account), isFalse);
            expect(await judge(current, botDevice), LeafVerdict.removed);
          }
        }
        final stored = (await store.loadDeviceListPin(account))!;
        expect(stored.headStatement, retired.headStatement);
        expect(stored.conflict, isFalse);
      }

      test('a retirement ends an approved bot for good', () async {
        await pins.refresh(account);
        expect(await judge(pins, botDevice), LeafVerdict.approved);
        expect(await pins.approvedKey(account, botDevice), isNotNull);
        later();
        server.chain = [genesis, retireEarly];
        await pins.refresh(account);
        await expectFinal();
      });

      test('a bot retired before this app first saw it', () async {
        server.chain = [genesis, add, retireLate];
        await pins.refresh(account);
        await expectFinal();
      });

      test('it wins over a version the bot key signed at its height', () async {
        server.chain = [genesis, add];
        await pins.refresh(account);
        expect(await judge(pins, secondDevice), LeafVerdict.approved);
        later();
        server.chain = [genesis, retireEarly];
        final status = await pins.refresh(account);
        expect(status.state, DeviceListState.ok);
        await expectFinal();
      });

      test('it is taken from a list behind the pin', () async {
        // The pin is at 3 while the retired branch ends at 2.
        server.chain = [genesis, add];
        await pins.refresh(account);
        final head = (await store.loadDeviceListPin(account))!;
        // Stand in for a third version signed with the stolen key.
        expect(
          await store.saveDeviceListPin(
            // Any statement the server does not serve.
            _at(head, 3, [...add, 0]),
            expectedVersion: 2,
          ),
          isTrue,
        );
        later();
        server.chain = [genesis, retireEarly];
        await pins.refresh(account);
        await expectFinal();
      });

      test('a check that started earlier cannot undo it', () async {
        await pins.refresh(account);
        later();
        // The older check is answered with the bot key's version; before the
        // answer arrives, another check stores the retirement.
        server.chain = [genesis, add];
        server.beforeAnswer = () async {
          server.chain = [genesis, retireEarly];
          await open().refresh(account, force: true);
          expect((await store.loadDeviceListPin(account))!.retired, isTrue);
        };
        await pins.refresh(account);
        await expectFinal();
      });

      test('neither a late write nor a late conflict moves it', () async {
        server.chain = [genesis, add];
        await pins.refresh(account);
        final old = (await store.loadDeviceListPin(account))!;
        later();
        server.chain = [genesis, retireEarly];
        await pins.refresh(account);
        // Same version number as the retirement, so only finality stops it.
        expect(
          await store.saveDeviceListPin(_at(old, 3, add), expectedVersion: 2),
          isFalse,
        );
        await store.saveDeviceListConflict(
          accountId: account,
          version: 2,
          pinnedStatement: add,
          otherStatement: retireEarly,
          recordedAt: 1,
        );
        await expectFinal();
      });

      test('a list in conflict can be reset to its retirement', () async {
        server.chain = [genesis, add];
        await pins.refresh(account);
        await store.saveDeviceListConflict(
          accountId: account,
          version: 2,
          pinnedStatement: add,
          otherStatement: genesis,
          recordedAt: 1,
        );
        server.chain = [genesis, retireEarly];
        expect(
          (await pins.refresh(account)).state,
          DeviceListState.conflict,
        );
        final plan = await pins.prepareServedBranch(account);
        expect(plan.newDevices, 0);
        await pins.commitServedBranch(plan);
        await expectFinal();
      });

      test('a pin of another list identity never adopts a retirement',
          () async {
        // The same account, pinned under another genesis: the server's
        // retired list is not that list, and the store is not even asked.
        final asked = <DeviceListPin>[];
        final first = MemoryLocalStore();
        DeviceListPins over(LocalStore on) => DeviceListPins(
              store: on,
              source: server,
              verifier: _Verifier(bindings),
              clock: () => now,
            );
        server.chain = [genesis, add];
        await over(first).refresh(account);
        final live = (await first.loadDeviceListPin(account))!;
        server.chain = [genesis, retireEarly];
        // Above what the server serves, and beside it.
        for (final version in [3, 2]) {
          final own = MemoryLocalStore();
          final strange = DeviceListPin(
            accountId: account,
            version: version,
            listHash: live.listHash,
            listId: Uint8List(32),
            headStatement: add,
            conflict: false,
            checkedAt: 1,
            keys: live.keys,
          );
          expect(
            await own.saveDeviceListPin(strange, expectedVersion: null),
            isTrue,
          );
          later();
          final status = await over(_RetireWatch(asked, own)).refresh(account);
          expect(status.fresh, isFalse);
          expect(asked, isEmpty);
          final kept = (await own.loadDeviceListPin(account))!;
          expect(kept.retired, isFalse);
          expect(kept.headStatement, add);
        }
      });

      test('a retirement of another list identity changes nothing', () async {
        await pins.refresh(account);
        final pin = (await store.loadDeviceListPin(account))!;
        later();
        server.chain = [genesis, retireEarly];
        await open().refresh(account);
        final retired = (await store.loadDeviceListPin(account))!;
        expect(
          await store.retireDeviceListPin(pin),
          isFalse,
          reason: 'a live list is no retirement',
        );
        expect(
          await store.retireDeviceListPin(
            DeviceListPin(
              accountId: account,
              version: 2,
              listHash: retired.listHash,
              listId: Uint8List(32),
              headStatement: retired.headStatement,
              conflict: false,
              checkedAt: 1,
              keys: retired.keys,
            ),
          ),
          isFalse,
        );
      });
    }, skip: skip);
  }
}

/// [pin] as if at [version] with [head] as its statement.
DeviceListPin _at(DeviceListPin pin, int version, List<int> head) =>
    DeviceListPin(
      accountId: pin.accountId,
      version: version,
      listHash: pin.listHash,
      listId: pin.listId,
      headStatement: head,
      conflict: false,
      checkedAt: pin.checkedAt,
      keys: pin.keys,
    );
