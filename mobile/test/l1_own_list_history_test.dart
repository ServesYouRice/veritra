import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/device_lists.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/core/passkeys.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/crypto/native_crypto_service.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';

import 'b7_passkey_fakes.dart' show FakePasskeys;
import 'native_test_env.dart';

/// A server restored from an older backup holds an older list of this
/// account's devices. The app sends the versions the server lost again, as
/// they were signed (docs/designs/L1-approved-device-list.md, "After a server
/// restore"). Real native engine, real pins; the fake server follows the
/// rules of the real route, which has its own tests
/// (server/internal/httpapi/device_list_history_test.go).
const _origin = 'https://localhost:8443';
const _account = 'acct_owner';
const _phone = 'dev_owner';
const _tablet = 'dev_tablet';

void main() {
  final skip = nativeCryptoSkip();
  late NativeCryptoBindings bindings;
  late _Server server;

  setUp(() {
    bindings = NativeCryptoBindings.open(requireNativeCryptoLibrary());
    server = _Server(bindings);
  });

  AppState start(_Crypto crypto, Session session) {
    final state = AppState(
      screenGuard: FakeScreenGuard(),
      apiClientFactory: (_) => server,
      cryptoService: crypto,
      localStore: crypto.localStore,
      syncServiceFactory: (_, __) => _QuietSync(),
      passkeyClient: FakePasskeys(),
      passkeyPlatform: PasskeyPlatform.windows,
    )
      ..api = server
      ..session = session
      ..ownListRestoreInterval = Duration.zero;
    addTearDown(state.dispose);
    return state;
  }

  /// An app signed in as [device] of the account, with its own store.
  Future<_App> app(String device) async {
    final store = MemoryLocalStore();
    final crypto = _Crypto(bindings: bindings, localStore: store);
    await crypto.createEnrollmentCredential(
      EnrollmentReservation(
        id: 'enroll_$device',
        accountId: _account,
        deviceId: device,
        challenge: const <int>[1, 2, 3],
      ),
    );
    final session = Session(
      baseUrl: _origin,
      token: 'tok_$device',
      accountId: _account,
      deviceId: device,
      deviceSecret: 'secret',
    );
    await store.saveSession(session);
    await crypto.activateSession(session);
    final key = await crypto.currentSigningKey();
    server.devicesById[device] = _Device(key);
    return _App(start(crypto, session), crypto, store, device, key);
  }

  /// A new app instance on the store of [old].
  Future<_App> restart(_App old) async {
    final session = old.state.session!;
    await old.settled();
    return _App(
      start(old.crypto, session),
      old.crypto,
      old.store,
      old.id,
      old.key,
    );
  }

  /// Signs the version after the server's head as [signer] and stores it.
  Future<void> publish(
    _App signer,
    DeviceListChange change,
    List<_Listed> devices, {
    List<int>? frankKey,
  }) async {
    final head = server.chain.isEmpty
        ? null
        : bindings.checkDeviceListChain(idBytes(_account), server.chain).head;
    final ids = {for (final device in devices) device.id};
    server.chain.add(
      await signer.crypto.signDeviceList(
        DeviceListBody(
          accountId: idBytes(_account),
          version: (head?.version ?? 0) + 1,
          prevHash: head?.listHash ?? DeviceListBody.zeroHash,
          createdAtMs: 1,
          change: change,
          entries: [
            for (final device in devices)
              DeviceListPair(idBytes(device.id), device.key),
          ],
          frankKeys: [
            for (final key in head?.frankKeys ?? const <DeviceListFrankKey>[])
              if (ids.contains(String.fromCharCodes(key.deviceId))) key,
            if (frankKey != null)
              DeviceListFrankKey(idBytes(signer.id), frankKey),
          ],
        ),
      ),
    );
  }

  /// Version 1 (this phone) and version 2 (the tablet added).
  Future<({_App phone, _App tablet})> twoDevices() async {
    final phone = await app(_phone);
    final tablet = await app(_tablet);
    await publish(phone, DeviceListChange.genesis, [phone]);
    await publish(phone, DeviceListChange.add, [phone, tablet]);
    return (phone: phone, tablet: tablet);
  }

  Future<void> frank(_App device, List<_App> listed) async => publish(
        device,
        DeviceListChange.frankKey,
        listed,
        frankKey: await device.crypto.currentFrankKey(),
      );

  test('sends the versions the server lost again, byte for byte', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(tablet, [phone, tablet]);
    await phone.sees(3);
    await frank(phone, [phone, tablet]);
    await phone.sees(4);
    final signed = List.of(server.chain);

    server.restoreTo(2);
    await phone.state.refreshDevices();
    await _until(() => server.chain.length == 4);
    expect(server.chain, signed);
    expect(server.uploads, 1);
    expect(server.published, 0, reason: 'nothing was signed for it');
    await _until(() => phone.pins.isFresh(_account));
    expect(phone.pins.isBehind(_account), isFalse);
    expect((await phone.pin())!.version, 4);

    // Level again: nothing more is sent.
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.uploads, 1);
  }, skip: skip);

  test('an app updated after its list was pinned fills its history in first',
      () async {
    final (:phone, :tablet) = await twoDevices();
    await frank(tablet, [phone, tablet]);
    await frank(phone, [phone, tablet]);
    // First sight at version 4: every earlier version is kept with it.
    await phone.sees(4);
    final signed = List.of(server.chain);
    server.restoreTo(1);
    // The tablet is not known to that server: it refuses the whole run.
    await phone.state.refreshDevices();
    await _until(() => server.uploads == 1);
    await phone.settled();
    expect(server.chain, hasLength(1));
    expect(server.lastUpload, signed.sublist(1));
  }, skip: skip);

  test('sends nothing with a gap in what it kept', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(tablet, [phone, tablet]);
    await frank(phone, [phone, tablet]);
    await phone.sees(4);
    // As on an app from before this change: only the pinned head is stored.
    await phone.forgetHistory();
    server.restoreTo(2);
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.uploads, 0);
    expect(server.chain, hasLength(2));
    expect((await phone.pin())!.version, 4);
    // One version behind, the pinned head is all it takes.
    server.chain.add(server.lost.first);
    await phone.state.refreshDevices();
    await _until(() => server.chain.length == 4);
  }, skip: skip);

  test('a lost removal waits for the password and then lands', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await publish(phone, DeviceListChange.remove, [phone]);
    server.devicesById[_tablet]!.revoked = true;
    await phone.sees(3);
    final signed = List.of(server.chain);

    server
      ..restoreTo(2)
      ..devicesById[_tablet]!.revoked = false;
    await phone.state.refreshDevices();
    await _until(() => server.uploads == 1);
    await phone.settled();
    expect(server.chain, hasLength(2));
    // The same refusal is not asked for again in the background.
    await phone.state.refreshDevices();
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.uploads, 1);

    expect(await phone.state.reauthenticate('password'), isTrue);
    await _until(() => server.chain.length == 3);
    expect(server.chain, signed);
    expect(server.devicesById[_tablet]!.revoked, isTrue);
    // The removed device's own app sends nothing back.
    await tablet.state.refreshDevices();
    await tablet.settled();
    expect(server.chain, signed);
  }, skip: skip);

  /// Signed in and just answered at version 3, a removal, which is lost.
  Future<(_App, List<Uint8List>)> removalLost() async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await publish(phone, DeviceListChange.remove, [phone]);
    server.devicesById[_tablet]!.revoked = true;
    await phone.sees(3);
    await phone.state.refreshDevices();
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await phone.state.backgroundWorkIdle;
    expect(phone.pins.isFresh(_account), isTrue);
    final signed = List.of(server.chain);
    server
      ..restoreTo(2)
      ..devicesById[_tablet]!.revoked = false;
    return (phone, signed);
  }

  for (final (name, act) in <(String, Future<void> Function(AppState))>[
    ('signing in', (state) => state.login(_origin, 'owner', 'password')),
    (
      'typing the password',
      (state) async => expect(await state.reauthenticate('password'), isTrue),
    ),
  ]) {
    test('$name asks the server again, however recent its last answer',
        () async {
      final (phone, signed) = await removalLost();
      await act(phone.state);
      expect(phone.state.error, isNull);
      await _until(() => server.chain.length == 3);
      expect(server.chain, signed);
      expect(server.devicesById[_tablet]!.revoked, isTrue);
    }, skip: skip);
  }

  // An app that ever removed a device also looks for revoked ones still on
  // the list, with a read of its own. A slow read is still under way when the
  // other checks run.
  for (final (listMs, otherMs) in [(0, 0), (200, 50), (1000, 50)]) {
    /// Version 5: the tablet removed too, or this phone's franking key.
    Future<(_App, List<Uint8List>)> removedBefore({
      required bool removal,
    }) async {
      final phone = await app(_phone);
      final old = await app('dev_old');
      final tablet = await app(_tablet);
      await publish(phone, DeviceListChange.genesis, [phone]);
      await publish(phone, DeviceListChange.add, [phone, old]);
      await publish(phone, DeviceListChange.remove, [phone]);
      await publish(phone, DeviceListChange.add, [phone, tablet]);
      server.devicesById['dev_old']!.revoked = true;
      await phone.sees(4);
      if (removal) {
        await publish(phone, DeviceListChange.remove, [phone]);
        server.devicesById[_tablet]!.revoked = true;
      } else {
        await frank(phone, [phone, tablet]);
      }
      await phone.sees(5);
      final signed = List.of(server.chain);
      final devices = Map.of(server.devicesById);
      server
        ..restoreTo(4)
        ..devicesById.addAll(devices)
        ..devicesById[_tablet]!.revoked = false
        ..listDelay = Duration(milliseconds: listMs)
        ..otherDelay = Duration(milliseconds: otherMs);
      return (phone, signed);
    }

    test(
        'signing in sends what was lost with an earlier removal on the list '
        '(list $listMs ms, others $otherMs ms)', () async {
      final (phone, signed) = await removedBefore(removal: true);
      await phone.state.login(_origin, 'owner', 'password');
      expect(phone.state.error, isNull);
      await _until(() => server.chain.length == 5);
      expect(server.chain, signed);
      expect(server.devicesById[_tablet]!.revoked, isTrue);
      expect(server.published, 0);
      await phone.state.backgroundWorkIdle;
      expect(server.uploads, 1);
    }, skip: skip);

    test('so does signing in with a passkey (list $listMs ms)', () async {
      // It gives no recent password, so a lost removal would wait for one.
      final (phone, signed) = await removedBefore(removal: false);
      await phone.state.signInWithPasskey(_origin);
      expect(phone.state.error, isNull);
      await _until(() => server.chain.length == 5);
      expect(server.chain, signed);
    }, skip: skip);

    test('so does a device refresh (list $listMs ms)', () async {
      final (phone, signed) = await removedBefore(removal: false);
      await phone.state.refreshDevices();
      await _until(() => server.chain.length == 5);
      expect(server.chain, signed);
      await phone.state.backgroundWorkIdle;
      expect(server.uploads, 1);
    }, skip: skip);
  }

  test('signing in sends again what was refused a moment before', () async {
    final (phone, signed) = await removalLost();
    phone.state.ownListRestoreInterval = const Duration(minutes: 1);
    phone.pins.invalidate(_account);
    await phone.state.refreshDevices();
    await _until(() => server.uploads == 1);
    await phone.state.backgroundWorkIdle;
    expect(server.chain, hasLength(2), reason: 'it needs the password');
    await phone.state.login(_origin, 'owner', 'password');
    await _until(() => server.chain.length == 3);
    expect(server.chain, signed);
  }, skip: skip);

  test('a sign-in whose device read fails still finds out', () async {
    final (phone, signed) = await removalLost();
    server.failDevices = 1;
    await phone.state.login(_origin, 'owner', 'password');
    await _until(() => server.chain.length == 3);
    expect(server.failDevices, 0);
    expect(server.chain, signed);
  }, skip: skip);

  for (final (name, next) in <(String, Session?)>[
    ('signed out', null),
    (
      'on another account',
      const Session(
        baseUrl: _origin,
        token: 'tok_other',
        accountId: 'acct_other',
        deviceId: 'dev_other',
        deviceSecret: 'secret',
      ),
    ),
  ]) {
    // Anywhere in the reads that come before the upload.
    for (var afterMs = 0; afterMs <= 350; afterMs += 50) {
      test('nothing is sent once the app is $name ($afterMs ms)', () async {
        final (phone, _) = await removalLost();
        server.listDelay = const Duration(milliseconds: 100);
        await phone.state.login(_origin, 'owner', 'password');
        await Future<void>.delayed(Duration(milliseconds: afterMs));
        phone.state.session = next;
        final before = server.uploads;
        await Future<void>.delayed(const Duration(milliseconds: 600));
        expect(server.uploads, before);
      }, skip: skip);
    }
  }

  // The lost version is not the removal here: the server shows the tablet as
  // removed, the pinned list still names it. The app would sign that removal,
  // but not on a list the server does not hold.
  for (final (listMs, otherMs) in [
    (0, 0),
    (20, 20),
    (50, 50),
    (200, 50),
    (1000, 50),
  ]) {
    for (final (name, act) in <(String, Future<void> Function(AppState))>[
      ('sign-in', (state) => state.login(_origin, 'owner', 'password')),
      ('password', (state) => state.reauthenticate('password')),
      (
        'refresh',
        (state) async {
          unawaited(state.refreshDevices());
          await state.refreshDevices();
        }
      ),
    ]) {
      test(
          'nothing is signed on a list the server has not confirmed '
          '($name, list $listMs ms, others $otherMs ms)', () async {
        final (:phone, :tablet) = await twoDevices();
        await phone.sees(2);
        await frank(phone, [phone, tablet]);
        await phone.sees(3);
        final signed = phone.crypto.signed;
        server
          ..restoreTo(2)
          ..devicesById[_tablet]!.revoked = true
          ..listDelay = Duration(milliseconds: listMs)
          ..otherDelay = Duration(milliseconds: otherMs);
        await act(phone.state);
        if (name == 'password') unawaited(phone.state.refreshDevices());
        // The server refuses that version, as it names a removed device.
        await _until(() => server.uploads > 0);
        await phone.state.backgroundWorkIdle;
        await Future<void>.delayed(Duration(milliseconds: 100 + 2 * listMs));
        expect(phone.crypto.signed, signed);
        expect(server.published, 0);
        expect(server.chain, hasLength(2));
      }, skip: skip);
    }
  }

  test('those who read the own list at the same time share one read', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(phone, [phone, tablet]);
    await phone.sees(3);
    server
      ..restoreTo(2)
      ..devicesById[_tablet]!.revoked = true
      ..recentAuth = true
      ..listDelay = const Duration(milliseconds: 100);
    final before = server.listReads;
    // The repair of each refresh, and a person's change.
    await Future.wait([
      phone.state.refreshDevices(),
      phone.state.refreshDevices(),
      phone.state.revokeDevice(_tablet),
    ]);
    await Future<void>.delayed(const Duration(milliseconds: 600));
    // 12 when shared; 28 when each reads for itself and overtakes the others.
    expect(server.listReads - before, lessThan(20));
  }, skip: skip);

  test('nor on a read that something else overtook each time', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(phone, [phone, tablet]);
    await phone.sees(3);
    final signed = phone.crypto.signed;
    server
      ..restoreTo(2)
      ..devicesById[_tablet]!.revoked = true
      ..recentAuth = true
      ..listDelay = const Duration(milliseconds: 40);
    // As an announced list change does.
    final events = Timer.periodic(
      const Duration(milliseconds: 15),
      (_) => phone.pins.invalidate(_account),
    );
    await phone.state.refreshDevices();
    await phone.state.revokeDevice(_tablet);
    await Future<void>.delayed(const Duration(milliseconds: 400));
    events.cancel();
    expect(phone.crypto.signed, signed);
    expect(server.published, 0);
  }, skip: skip);

  test('a person\'s change is not signed on a list that could not be read',
      () async {
    final (:phone, tablet: _) = await twoDevices();
    await phone.sees(2);
    final signed = phone.crypto.signed;
    server
      ..recentAuth = true
      ..failLists = true;
    await phone.state.revokeDevice(_tablet);
    expect(phone.state.errorFor(Ops.devices) ?? phone.state.error, isNotNull);
    expect(phone.crypto.signed, signed);
    expect(server.devicesById[_tablet]!.revoked, isFalse);
    server.failLists = false;
    await phone.state.revokeDevice(_tablet);
    expect(server.devicesById[_tablet]!.revoked, isTrue);
  }, skip: skip);

  test('removing a lost device works again after a restore', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(phone, [phone, tablet]);
    await phone.sees(3);
    final signed = List.of(server.chain);
    server
      ..restoreTo(2)
      ..recentAuth = true;
    await phone.state.revokeDevice(_tablet);
    expect(phone.state.error, isNull);
    expect(server.chain, hasLength(4));
    expect(server.chain.sublist(0, 3), signed);
    final head =
        bindings.checkDeviceListChain(idBytes(_account), server.chain).head;
    expect(head.change, DeviceListChange.remove);
    expect(head.entries.single.deviceId, idBytes(_phone));
    expect(server.devicesById[_tablet]!.revoked, isTrue);
  }, skip: skip);

  test('nothing is signed while the server stays behind', () async {
    final (:phone, :tablet) = await twoDevices();
    // Linked after the backup: the restored server does not know it, so it
    // cannot take the list back.
    final laptop = await app('dev_laptop');
    await publish(phone, DeviceListChange.add, [phone, tablet, laptop]);
    await phone.sees(3);
    final signed = List.of(server.chain);
    server
      ..restoreTo(2)
      ..recentAuth = true;
    phone.crypto.signed = 0;
    // The person is told. The device is not signed out with no version: a
    // third device could then sign a removal of its own on the older list.
    await phone.state.revokeDevice(_tablet);
    expect(phone.state.error, phone.state.l10n.errorOwnDeviceListBehind);
    expect(server.devicesById[_tablet]!.revoked, isFalse);
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.chain, signed.sublist(0, 2));
    expect(server.published, 0);
    expect(phone.crypto.signed, 0);
  }, skip: skip);

  test('a removal whose upload failed works when it is tried again', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(phone, [phone, tablet]);
    await phone.sees(3);
    final signed = List.of(server.chain);
    server
      ..restoreTo(2)
      ..recentAuth = true
      ..failUploads = 1;
    await phone.state.revokeDevice(_tablet);
    expect(phone.state.error, phone.state.l10n.errorOwnDeviceListBehind);
    expect(server.devicesById[_tablet]!.revoked, isFalse);

    await phone.state.revokeDevice(_tablet);
    expect(phone.state.error, isNull);
    expect(server.devicesById[_tablet]!.revoked, isTrue);
    expect(server.chain.sublist(0, 3), signed);
    final head =
        bindings.checkDeviceListChain(idBytes(_account), server.chain).head;
    expect(head.version, 4);
    expect(head.entries.single.deviceId, idBytes(_phone));
  }, skip: skip);

  test('keeps the newest 64 versions, and each on its own check', () async {
    final (:phone, :tablet) = await twoDevices();
    await frank(phone, [phone, tablet]);
    // Devices that came and went: enough versions to pass the limit.
    for (var i = 0; server.chain.length < 70; i++) {
      final guest = bindings.createDevice(_account, 'dev_guest_$i');
      final listed =
          _Listed('dev_guest_$i', Uint8List.fromList(guest.signingPublicKey()));
      guest.close();
      await publish(phone, DeviceListChange.add, [phone, tablet, listed]);
      await publish(phone, DeviceListChange.remove, [phone, tablet]);
    }
    await phone.sees(server.chain.length);
    final signed = List.of(server.chain);
    final version = signed.length;
    // One version too far back: a part is missing, so nothing is sent.
    server.restoreTo(version - 65);
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.uploads, 0);
    // The oldest kept version follows this one: everything comes back, in as
    // many requests as the size limit needs.
    server
      ..chain.add(signed[version - 65])
      ..recentAuth = true;
    await phone.state.refreshDevices();
    await _until(() => server.chain.length == version, ticks: 1000);
    expect(server.chain, signed);
    expect(server.uploads, greaterThan(1));
    expect(server.largestUpload, lessThanOrEqualTo(1 << 20));
  }, skip: skip);

  test('a record that no longer fits the list is read again', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(tablet, [phone, tablet]);
    await frank(phone, [phone, tablet]);
    for (final broken in ['{', '{"version":3,"statements":["AAAA"]}']) {
      await phone.store.saveSetting('l1.own_history.$_account', broken);
      final signed = List.of(server.chain);
      // A new app instance on the same store.
      final again = await restart(phone);
      await again.sees(signed.length);
      server.restoreTo(2);
      await again.state.refreshDevices();
      await _until(() => server.chain.length == signed.length);
      expect(server.chain, signed);
    }
  }, skip: skip);

  test('sends nothing when the histories contradict each other', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(phone, [phone, tablet]);
    await phone.sees(3);
    await publish(phone, DeviceListChange.remove, [phone]);
    await phone.sees(4);
    // The tablet missed both and signed its own version 3 after the restore.
    server.restoreTo(2);
    await frank(tablet, [phone, tablet]);
    final other = List.of(server.chain);
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.uploads, 0);
    expect(server.chain, other);
    final pin = (await phone.pin())!;
    expect(pin.version, 4);
    expect(pin.listedKey(idBytes(_tablet)), isNull);
    expect(phone.pins.isBehind(_account), isTrue, reason: 'the state stays');
  }, skip: skip);

  test('sends nothing to a server that shows another past', () async {
    final (:phone, :tablet) = await twoDevices();
    await frank(phone, [phone, tablet]);
    await phone.sees(3);
    // A genesis the tablet made up, then nothing.
    server.chain.clear();
    await publish(tablet, DeviceListChange.genesis, [tablet]);
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.uploads, 0);
    // No list at all shares nothing with this one either.
    server.chain.clear();
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.uploads, 0);
    expect((await phone.pin())!.version, 3);
  }, skip: skip);

  test('a device its own list does not name sends nothing', () async {
    final (:phone, :tablet) = await twoDevices();
    await tablet.sees(2);
    await frank(phone, [phone, tablet]);
    await publish(phone, DeviceListChange.remove, [phone]);
    await tablet.sees(4);
    server.restoreTo(3);
    await tablet.state.refreshDevices();
    await tablet.settled();
    expect(server.uploads, 0);
  }, skip: skip);

  test('a lost answer and an unreachable server leave one history', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await frank(phone, [phone, tablet]);
    await phone.sees(3);
    final signed = List.of(server.chain);
    server
      ..restoreTo(2)
      ..offline = true;
    await phone.state.refreshDevices();
    await phone.settled();
    expect(server.uploads, 0);
    expect((await phone.pin())!.version, 3);

    server
      ..offline = false
      ..loseAnswers = 1;
    await phone.state.refreshDevices();
    await _until(() => server.uploads == 1);
    await phone.settled();
    expect(server.chain, signed);
    await phone.state.refreshDevices();
    await _until(() => phone.pins.isFresh(_account));
    expect(server.uploads, 1);
    expect(server.chain, signed);
  }, skip: skip);

  test('two devices that send at once end in one history', () async {
    final (:phone, :tablet) = await twoDevices();
    await phone.sees(2);
    await tablet.sees(2);
    await frank(tablet, [phone, tablet]);
    // The tablet saw version 3 only; the phone saw version 4 too.
    await phone.sees(3);
    await tablet.sees(3);
    await frank(phone, [phone, tablet]);
    await phone.sees(4);
    final signed = List.of(server.chain);
    server.restoreTo(2);
    final gate = Completer<void>();
    server.uploadGate = gate.future;
    await Future.wait([
      phone.state.refreshDevices(),
      tablet.state.refreshDevices(),
    ]);
    await _until(() => server.waiting == 2);
    gate.complete();
    await _until(() => server.chain.length == 4);
    await phone.settled();
    await tablet.settled();
    expect(server.chain, signed);
    await tablet.sees(4);
    for (final device in [phone, tablet]) {
      final pin = (await device.pin())!;
      expect(pin.conflict, isFalse);
      expect(pin.headStatement, signed.last);
    }
  }, skip: skip);

  test('a server without the route, or one that refuses, is asked once',
      () async {
    for (final answer in [404, 409]) {
      server = _Server(bindings)..refuseHistory = answer;
      final (:phone, :tablet) = await twoDevices();
      await phone.sees(2);
      await frank(phone, [phone, tablet]);
      await phone.sees(3);
      server.restoreTo(2);
      for (var i = 0; i < 3; i++) {
        await phone.state.refreshDevices();
        await phone.settled();
      }
      expect(server.uploads, 1, reason: 'answer $answer');
      expect(server.chain, hasLength(2));
      expect((await phone.pin())!.version, 3);
    }
  }, skip: skip);
}

Future<void> _until(bool Function() condition, {int ticks = 1000}) async {
  for (var i = 0; i < ticks && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue);
}

/// A device as a list names it.
class _Listed {
  _Listed(this.id, this.key);
  final String id;
  final Uint8List key;
}

class _App extends _Listed {
  _App(this.state, this.crypto, this.store, super.id, super.key);
  final AppState state;
  final _Crypto crypto;
  final MemoryLocalStore store;

  DeviceListPins get pins => crypto.pins!;

  Future<DeviceListPin?> pin() => store.loadDeviceListPin(_account);

  /// Refreshes until this app pinned [version] and finished its own work.
  Future<void> sees(int version) async {
    for (var i = 0; i < 100; i++) {
      pins.invalidate(_account);
      await state.refreshDevices();
      await settled();
      if ((await pin())?.version == version) return;
    }
    fail('$id never pinned version $version');
  }

  /// Lets the work a device refresh starts come to rest.
  Future<void> settled() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
    await state.backgroundWorkIdle;
    // The next refresh is not held back by the one-minute limit.
    pins.invalidate(_account);
  }

  Future<void> forgetHistory() =>
      store.saveSetting('l1.own_history.$_account', '');
}

/// Lets a test reach the pins the app made.
class _Crypto extends NativeCryptoService {
  _Crypto({required super.bindings, required super.localStore});
  DeviceListPins? pins;
  int signed = 0;

  @override
  Future<Uint8List> signDeviceList(DeviceListBody body) {
    signed++;
    return super.signDeviceList(body);
  }

  @override
  set deviceListPins(DeviceListPins? value) =>
      super.deviceListPins = pins = value;
}

class _Device {
  _Device(this.key);
  final Uint8List key;
  bool revoked = false;
}

/// The list routes of one account, as the real server keeps them.
class _Server extends ApiClient with LegacySyncPageFake {
  _Server(this.bindings) : super(baseUrl: _origin);

  final NativeCryptoBindings bindings;
  final List<Uint8List> chain = <Uint8List>[];
  final Map<String, _Device> devicesById = <String, _Device>{};

  /// The versions the last [restoreTo] took away.
  List<Uint8List> lost = <Uint8List>[];

  bool recentAuth = false;
  bool offline = false;

  /// How long a read of the list, and the other reads of a sign-in, take.
  Duration listDelay = Duration.zero;
  Duration otherDelay = Duration.zero;

  /// Reads of the list so far.
  int listReads = 0;

  /// The list route alone answers 503.
  bool failLists = false;
  int? refuseHistory;

  /// Reads of the devices the server answers with 503.
  int failDevices = 0;

  /// Uploads the server answers with 503, having stored nothing.
  int failUploads = 0;

  /// Uploads that are stored, but whose answer never arrives.
  int loseAnswers = 0;
  int uploads = 0;

  /// The longest request body so far, in characters.
  int largestUpload = 0;
  int published = 0;
  int waiting = 0;
  Future<void>? uploadGate;
  List<Uint8List> lastUpload = <Uint8List>[];

  void restoreTo(int version) {
    lost = chain.sublist(version);
    chain.removeRange(version, chain.length);
    // Devices linked after the backup are unknown to the restored server.
    final listed = {
      for (final pair
          in bindings.checkDeviceListChain(idBytes(_account), chain).pairs)
        String.fromCharCodes(pair.pair.deviceId),
    };
    devicesById.removeWhere((id, _) => !listed.contains(id));
  }

  static Never _refuse(int status, String code) =>
      throw ApiException(status, '{"error":"$code"}');

  @override
  Future<int> restoreDeviceListHistory(
    String token,
    List<List<int>> statements,
  ) async {
    if (uploadGate case final Future<void> gate) {
      waiting++;
      await gate;
    }
    if (offline) throw const SocketException('down');
    uploads++;
    largestUpload = max(
      largestUpload,
      jsonEncode({
        'device_lists': [for (final item in statements) base64Encode(item)],
      }).length,
    );
    lastUpload = [for (final item in statements) Uint8List.fromList(item)];
    if (failUploads > 0) {
      failUploads--;
      throw ApiException(503, '');
    }
    if (refuseHistory == 404) throw ApiException(404, '404 page not found');
    if (refuseHistory != null) {
      _refuse(refuseHistory!, 'device_list_history_refused');
    }
    final account = idBytes(_account);
    final first = _versionOf(statements.first);
    final merged = List.of(chain);
    for (var i = 0; i < statements.length; i++) {
      final version = first + i;
      final statement = Uint8List.fromList(statements[i]);
      if (version <= chain.length) {
        if (!_equal(chain[version - 1], statement)) {
          _refuse(409, 'device_list_conflict');
        }
        continue;
      }
      if (version != merged.length + 1) _refuse(409, 'device_list_conflict');
      merged.add(statement);
    }
    var keep = chain.length;
    var needsAuth = false;
    var adds = false;
    final before = {
      for (final entry
          in bindings.checkDeviceListChain(account, chain).head.entries)
        String.fromCharCodes(entry.deviceId),
    };
    final caller = token.substring('tok_'.length);
    for (var length = chain.length + 1; length <= merged.length; length++) {
      final DeviceListChainResult checked;
      try {
        checked = bindings.checkDeviceListChain(
          account,
          merged.sublist(0, length),
        );
      } on NativeCryptoException {
        _refuse(409, 'device_list_conflict');
      }
      final head = checked.head;
      adds = adds || head.change == DeviceListChange.add;
      if (![
        DeviceListChange.add,
        DeviceListChange.remove,
        DeviceListChange.frankKey,
      ].contains(head.change)) {
        break;
      }
      final listed = [
        for (final entry in head.entries) String.fromCharCodes(entry.deviceId),
      ];
      if (!listed.contains(caller) ||
          !before.containsAll(listed) ||
          listed.any((id) => devicesById[id]?.revoked ?? true)) {
        continue;
      }
      if (!recentAuth && (adds || _liveButOff(checked).isNotEmpty)) {
        needsAuth = true;
        continue;
      }
      keep = length;
    }
    if (keep == chain.length && merged.length > chain.length) {
      if (needsAuth) _refuse(403, 'recent_auth_required');
      _refuse(409, 'device_list_history_refused');
    }
    chain
      ..clear()
      ..addAll(merged.take(keep));
    for (final id
        in _liveButOff(bindings.checkDeviceListChain(account, chain))) {
      devicesById[id]!.revoked = true;
    }
    if (loseAnswers > 0) {
      loseAnswers--;
      throw const SocketException('the answer was lost');
    }
    return chain.length;
  }

  /// `"VDL1" | 3 | lp(account) | u64 version | ...`
  static int _versionOf(List<int> statement) {
    final start = 7 + ((statement[5] << 8) | statement[6]);
    return ByteData.sublistView(Uint8List.fromList(statement)).getUint64(start);
  }

  List<String> _liveButOff(DeviceListChainResult checked) => [
        for (final pair in checked.pairs)
          if (pair.removedVersion != 0)
            if (String.fromCharCodes(pair.pair.deviceId) case final id
                when devicesById[id]?.revoked == false)
              id,
      ];

  static bool _equal(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  void _take(List<int> statement) {
    try {
      bindings.checkDeviceListChain(
        idBytes(_account),
        [...chain, Uint8List.fromList(statement)],
      );
    } on NativeCryptoException {
      _refuse(409, 'device_list_conflict');
    }
    chain.add(Uint8List.fromList(statement));
  }

  @override
  Future<int> publishDeviceList(String token, List<int> statement) async {
    published++;
    _take(statement);
    return chain.length;
  }

  @override
  Future<void> revokeDevice(
    String token,
    String deviceId, {
    List<int>? deviceList,
  }) async {
    if (!recentAuth) _refuse(403, 'recent_auth_required');
    if (deviceList != null) _take(deviceList);
    devicesById[deviceId]?.revoked = true;
  }

  @override
  Future<Session> login({
    required String username,
    required String password,
    String? deviceId,
    String? deviceSecret,
  }) async {
    recentAuth = true;
    return Session(
      baseUrl: _origin,
      token: 'tok_$deviceId',
      accountId: _account,
      deviceId: deviceId,
      deviceSecret: deviceSecret,
    );
  }

  @override
  Future<String?> reauthenticate(
    String token,
    String password,
    String deviceSecret,
  ) async {
    recentAuth = true;
    return null;
  }

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String token,
    String accountId, {
    required int after,
  }) async {
    await Future<void>.delayed(listDelay);
    if (offline) throw const SocketException('down');
    listReads++;
    if (failLists) throw ApiException(503, '');
    if (accountId != _account) return null;
    return DeviceListPage(
      headVersion: chain.length,
      more: false,
      statements: [
        for (var i = after; i < chain.length; i++)
          (version: i + 1, statement: chain[i]),
      ],
    );
  }

  @override
  Future<List<Device>> devices(String token) async {
    await Future<void>.delayed(otherDelay);
    if (failDevices > 0) {
      failDevices--;
      throw ApiException(503, '');
    }
    return <Device>[
      for (final entry in devicesById.entries)
        Device(
          id: entry.key,
          accountId: _account,
          name: entry.key,
          createdAt: DateTime.utc(2026),
          revokedAt: entry.value.revoked ? DateTime.utc(2026, 2) : null,
          signingKey: entry.value.key,
        ),
    ];
  }

  @override
  Future<Map<String, Object?>> setupStatus() async => const <String, Object?>{
        'sealed_sender': false,
        'passkeys': {'rp_id': 'localhost', 'android': true, 'apple': true},
      };

  @override
  Future<PasskeyCeremony> passkeyLoginOptions({
    required String deviceId,
    required String deviceSecret,
  }) async =>
      const PasskeyCeremony(id: 'cer', publicKey: {
        'rpId': 'localhost',
        'challenge': 'AAAA',
        'userVerification': 'required',
      });

  @override
  Future<Session> passkeyLogin({
    required String ceremonyId,
    required String deviceId,
    required String deviceSecret,
    required Map<String, Object?> credential,
    String? fallbackUsername,
  }) async =>
      Session(
        baseUrl: _origin,
        token: 'tok_$deviceId',
        accountId: _account,
        deviceId: deviceId,
        deviceSecret: deviceSecret,
      );

  // Answered, because a route that fails starts retries that look at the
  // list again and hide a check that missed it.
  @override
  Future<List<MlsRevocation>> mlsRevocations(String token) async {
    await Future<void>.delayed(otherDelay);
    return const <MlsRevocation>[];
  }

  @override
  Future<List<MlsPendingChange>> mlsPendingChanges(String token) async {
    await Future<void>.delayed(otherDelay);
    return const <MlsPendingChange>[];
  }

  @override
  Future<List<Conversation>> conversations(String token) async {
    await Future<void>.delayed(otherDelay);
    return const <Conversation>[];
  }

  @override
  Future<List<SyncEvent>> syncEvents(
    String token, {
    int after = 0,
    int limit = 100,
  }) async =>
      const <SyncEvent>[];

  @override
  Future<RecoveryKeyStatus> recoveryKeyStatus(String token) async =>
      const RecoveryKeyStatus(available: true, configured: false);
}

class _QuietSync implements SyncService {
  final _controller = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get events => _controller.stream;

  @override
  Future<void> connect() async {}

  @override
  Future<void> dispose() => _controller.close();
}
