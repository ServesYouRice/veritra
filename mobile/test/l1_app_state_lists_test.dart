import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:drift/native.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/device_lists.dart';
import 'package:private_messenger/core/errors.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/core/roles/governance.dart';
import 'package:private_messenger/core/roles/governance_codec.dart';
import 'package:private_messenger/features/chat/approval_hold_banners.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/crypto_service.dart'
    show
        ConversationApprovalHeldException,
        ConversationNotNewException,
        ConversationAuthority,
        DirectChatAddRefusedException,
        DirectChatMatch,
        DirectChatPersonException,
        DirectChatSource;
import 'package:private_messenger/crypto/mls_limits.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/crypto/native_crypto_service.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/l10n/app_localizations.dart';
import 'package:private_messenger/l10n/l10n.dart' show englishL10n;
import 'package:private_messenger/push/background_wake_runner.dart';
import 'package:private_messenger/push/wake_worker_bridge.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/sync/sync_service.dart';

import 'native_test_env.dart';

/// L1-3 through AppState with the real native engine and real pins: every
/// version this device signs (setup genesis, migration genesis, removal,
/// recovery key) reaches the server and verifies as the next step of the
/// account's chain. The fake server keeps the chain the way L1-2 does
/// (version = head + 1, else 409 `device_list_conflict`).
const _origin = 'https://localhost:8443';
const _account = 'acct_owner';
const _own = 'dev_owner';

void main() {
  final skip = nativeCryptoSkip();
  late NativeCryptoBindings bindings;

  setUp(() {
    bindings = NativeCryptoBindings.open(requireNativeCryptoLibrary());
  });

  for (final answer in [
    'valid',
    'partial',
    'duplicate',
    'wrong-account',
    'ghost',
  ]) {
    test('creation discovers signed devices; claim answer $answer', () async {
      final api = _DiscoveryApi(bindings)..answer = answer;
      final store = MemoryLocalStore();
      final crypto = NativeCryptoService(bindings: bindings, localStore: store);
      final state = _state(api, crypto);
      addTearDown(state.dispose);
      await state.createOwner(_origin, 'owner', 'password', 'setup');
      await _addSignedPhone(bindings, api, crypto);
      final created = await state.startConversation(kind: 'group');
      expect(api.claims.single, ['dev_phone']);
      if (['duplicate', 'wrong-account', 'ghost'].contains(answer)) {
        expect(created, isNull);
        expect(api.bundles, isEmpty);
        expect(await crypto.groupEpoch('conv_discovery'), isNull);
      } else {
        expect(created?.id, 'conv_discovery');
        expect(api.bundles, hasLength(1));
        expect(
          api.bundles.single.added.map((ref) => ref.deviceId),
          answer == 'partial' ? isEmpty : ['dev_phone'],
        );
      }
    }, skip: skip);
  }

  test(
    'reconcile discovers an approved device omitted from pending adds',
    () async {
      final api = _DiscoveryApi(bindings);
      final store = MemoryLocalStore();
      final crypto = NativeCryptoService(bindings: bindings, localStore: store);
      final state = _state(api, crypto);
      addTearDown(state.dispose);
      await state.createOwner(_origin, 'owner', 'password', 'setup');
      await state.startConversation(kind: 'group');
      expect(api.claims, isEmpty);
      await _addSignedPhone(bindings, api, crypto);
      api.pending = true;
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await _until(() => api.bundles.length == 2);
      expect(api.claims.single, ['dev_phone']);
      expect(api.bundles.last.added.single.deviceId, 'dev_phone');
      expect(
        api.bundles.last.added.any((ref) => ref.deviceId == 'dev_ghost'),
        isFalse,
      );
    },
    skip: skip,
  );

  test(
      'second review: adds held by a failed list check still record the '
      'missing joins', () async {
    final api = _DiscoveryApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    await state.startConversation(kind: 'group');
    await _addSignedPhone(bindings, api, crypto);
    api
      ..listRead = 'unavailable'
      ..pending = true;
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    String? joins;
    for (var i = 0; i < 200 && (joins ?? '').isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      joins = await crypto.localStore.loadSetting('l1.missing_joins');
    }
    expect(api.bundles, hasLength(1), reason: 'nothing added');
    expect(joins, contains('conv_discovery'));
  }, skip: skip);

  test('failed add discovery still permits a removal commit', () async {
    final api = _DiscoveryApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    await _addSignedPhone(bindings, api, crypto);
    await state.startConversation(kind: 'group');
    expect(api.bundles.single.added.single.deviceId, 'dev_phone');
    api
      ..pending = true
      ..removing = true
      ..membersUnavailable = true;
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    await _until(() => api.bundles.length == 2);
    expect(api.bundles.last.added, isEmpty);
    expect(api.bundles.last.removed.single.deviceId, 'dev_phone');
    expect(
      api.claims,
      hasLength(1),
      reason: 'no claims during failed discovery',
    );
  }, skip: skip);

  // L2-3, the real-app path that lists a franking key: a device another
  // device added (change 2) has none on its list; its first sealed token
  // pass signs change 7 naming exactly its own key, once.
  test(
    'a device added without a franking key lists it with change 7, once',
    () async {
      final api = _ListApi(bindings);
      final store = MemoryLocalStore();
      final crypto = NativeCryptoService(bindings: bindings, localStore: store);
      final state = _state(api, crypto);
      addTearDown(state.dispose);
      const session = Session(
        baseUrl: _origin,
        token: 'tok',
        accountId: _account,
        deviceId: _own,
      );
      await crypto.createEnrollmentCredential(
        const EnrollmentReservation(
          id: 'enroll_own',
          accountId: _account,
          deviceId: _own,
          challenge: <int>[1, 2, 3],
        ),
      );
      await store.saveSession(session);
      await crypto.activateSession(session);
      final tablet = bindings.createDevice(_account, 'dev_tablet');
      addTearDown(tablet.close);
      final tabletPair = DeviceListPair(
        idBytes('dev_tablet'),
        tablet.signingPublicKey(),
      );
      api.chain.add(
        tablet.signDeviceList(
          DeviceListBody(
            accountId: idBytes(_account),
            version: 1,
            prevHash: DeviceListBody.zeroHash,
            createdAtMs: 1,
            change: DeviceListChange.genesis,
            entries: [tabletPair],
          ),
          idBytes('dev_tablet'),
        ),
      );
      await DeviceListPins(
        store: store,
        source: _ApiLists(api),
        verifier: crypto,
      ).pinChain(_account, api.chain, expectedHead: api.chain.last);
      state
        ..api = api
        ..session = session;

      // Not on the list: no context, nothing signed.
      expect(await state.debugSealedFrankContext(), isNull);
      expect(api.chain, hasLength(1));

      // The tablet adds this device: its entry has no franking key.
      final genesis =
          bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
      final add = tablet.signDeviceList(
        DeviceListBody(
          accountId: idBytes(_account),
          version: 2,
          prevHash: genesis.listHash,
          createdAtMs: 2,
          change: DeviceListChange.add,
          entries: [
            DeviceListPair(idBytes(_own), await crypto.currentSigningKey()),
            tabletPair,
          ],
        ),
        idBytes('dev_tablet'),
      );
      await api.publishDeviceList('tok', add);
      await DeviceListPins(
        store: store,
        source: _ApiLists(api),
        verifier: crypto,
      ).refresh(_account, force: true);
      expect(
        bindings
            .checkDeviceListChain(idBytes(_account), api.chain)
            .head
            .frankKeyOf(idBytes(_own)),
        isNull,
      );

      final own = await crypto.currentFrankKey();
      final context = await state.debugSealedFrankContext();
      expect(context, isNotNull);
      expect(context!.listedKey, own);
      expect(api.chain, hasLength(3));
      final head =
          bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
      expect(head.change, DeviceListChange.frankKey);
      expect(head.frankKeyOf(idBytes(_own)), own);
      expect(head.frankKeys, hasLength(1));
      expect(head.entries, hasLength(2));
      // The pin moved with it.
      expect((await store.loadDeviceListPin(_account))!.version, 3);

      // The next pass signs nothing.
      expect((await state.debugSealedFrankContext())!.listedKey, own);
      expect(api.chain, hasLength(3));
    },
    skip: skip,
  );

  // Condition A: with the server's sealed switch off, every version this
  // device signs alone lists no franking key (before D145 that was format
  // 1; format 3 always carries the section); change 7 adds the key later.
  test('with sealed sending off, the setup genesis lists no franking key',
      () async {
    final api = _ListApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    expect(api.chain, hasLength(1));
    await _expectNoFrankKeys(crypto, api.chain);
  }, skip: skip);

  test('setup carries a genesis that names this device with its key', () async {
    final api = _ListApi(bindings)..sealedSwitch = true;
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    expect(api.chain, hasLength(1));
    final chain = bindings.checkDeviceListChain(idBytes(_account), api.chain);
    expect(chain.head.change, DeviceListChange.genesis);
    expect(chain.head.entries.single.deviceId, idBytes(_own));
    expect(
      chain.head.entries.single.signingKey,
      await crypto.currentSigningKey(),
    );
    // L2-3: the genesis lists this device's own franking key.
    expect(
      chain.head.frankKeyOf(idBytes(_own)),
      await crypto.currentFrankKey(),
    );
    // Review fix: the own genesis is the account's anchor, not something
    // the first refresh takes from the server on trust: a server that shows
    // another chain for the account is not adopted.
    final pin = await crypto.localStore.loadDeviceListPin(_account);
    expect(pin?.version, 1);
    expect(pin?.headStatement, api.chain.single);
  }, skip: skip);

  test(
    'the own genesis is pinned even when the server shows another chain',
    () async {
      final api = _ListApi(bindings);
      final crypto = NativeCryptoService(
        bindings: bindings,
        localStore: MemoryLocalStore(),
      );
      final state = _state(api, crypto);
      addTearDown(state.dispose);
      // The server stores the real genesis but serves a made-up one: a ghost
      // device that signed a genesis of its own for this account.
      final ghost = bindings.createDevice(_account, 'dev_ghost');
      addTearDown(ghost.close);
      api.served = [
        ghost.signDeviceList(
          DeviceListBody(
            accountId: idBytes(_account),
            version: 1,
            prevHash: DeviceListBody.zeroHash,
            createdAtMs: 1,
            change: DeviceListChange.genesis,
            entries: [
              DeviceListPair(idBytes('dev_ghost'), ghost.signingPublicKey()),
            ],
          ),
          idBytes('dev_ghost'),
        ),
      ];
      await state.createOwner(_origin, 'owner', 'password', 'setup');
      final pin = await crypto.localStore.loadDeviceListPin(_account);
      expect(
        pin?.headStatement,
        api.chain.single,
        reason: 'the own genesis, not the chain the server served',
      );
      expect(
        pin?.standing(idBytes('dev_ghost'), ghost.signingPublicKey()),
        PinStanding.unknown,
      );
    },
    skip: skip,
  );

  for (final registration in [false, true]) {
    for (final read in ['empty', 'missing', 'unavailable']) {
      test(
          '${registration ? 'registration' : 'setup'} keeps its genesis '
          'when list reads are $read', () async {
        final api = _ListApi(bindings)..listRead = read;
        final store = MemoryLocalStore();
        final crypto = NativeCryptoService(
          bindings: bindings,
          localStore: store,
        );
        final state = _state(api, crypto);
        addTearDown(state.dispose);
        if (registration) {
          await state.registerWithInvite(
            _origin,
            'invite',
            'owner',
            'password',
          );
        } else {
          await state.createOwner(_origin, 'owner', 'password', 'setup');
        }
        expect(api.chain, hasLength(1));
        final original = api.chain.single;
        expect(
          (await store.loadDeviceListPin(_account))?.headStatement,
          original,
        );

        // Withholding the real list first must not allow a later first-use
        // replacement with a server-controlled identity for this account.
        final ghost = bindings.createDevice(_account, 'dev_ghost');
        addTearDown(ghost.close);
        api
          ..listRead = 'normal'
          ..served = [
            ghost.signDeviceList(
              DeviceListBody(
                accountId: idBytes(_account),
                version: 1,
                prevHash: DeviceListBody.zeroHash,
                createdAtMs: 1,
                change: DeviceListChange.genesis,
                entries: [
                  DeviceListPair(
                    idBytes('dev_ghost'),
                    ghost.signingPublicKey(),
                  ),
                ],
              ),
              idBytes('dev_ghost'),
            ),
          ];
        await DeviceListPins(
          store: store,
          source: _ApiLists(api),
          verifier: crypto,
        ).refresh(_account, force: true);
        final pin = await store.loadDeviceListPin(_account);
        expect(pin?.headStatement, original);
        expect(pin?.conflict, isFalse);
        expect(
          pin?.standing(idBytes('dev_ghost'), ghost.signingPublicKey()),
          PinStanding.unknown,
        );
        expect(
          pin?.standing(idBytes(_own), await crypto.currentSigningKey()),
          PinStanding.approved,
        );
      }, skip: skip);
    }
  }

  for (final registration in [false, true]) {
    for (final failure in ['journal', 'session', 'pin', 'crypto']) {
      test(
          '${registration ? 'registration' : 'setup'} stops at $failure '
          'storage failure and never restores through TOFU', () async {
        final api = _ListApi(bindings);
        final store = _FailingActivationStore(failure);
        final crypto = NativeCryptoService(
          bindings: bindings,
          localStore: store,
        );
        final state = _state(api, crypto);
        if (registration) {
          await state.registerWithInvite(
            _origin,
            'invite',
            'owner',
            'password',
          );
        } else {
          await state.createOwner(_origin, 'owner', 'password', 'setup');
        }
        expect(state.session, isNull);
        expect(state.error, isNotNull);
        expect(api.listFetches, 0);
        final saved = await store.loadSession();
        expect(saved != null, failure == 'pin' || failure == 'crypto');
        final genesis = api.chain.single;
        final ghost = bindings.createDevice(_account, 'dev_ghost');
        addTearDown(ghost.close);
        api.served = [
          ghost.signDeviceList(
            DeviceListBody(
              accountId: idBytes(_account),
              version: 1,
              prevHash: DeviceListBody.zeroHash,
              createdAtMs: 1,
              change: DeviceListChange.genesis,
              entries: [
                DeviceListPair(idBytes('dev_ghost'), ghost.signingPublicKey()),
              ],
            ),
            idBytes('dev_ghost'),
          ),
        ];
        state.dispose();
        // Real cold start: no in-memory pending identity or pin cache.
        final restart = _state(
          api,
          NativeCryptoService(bindings: bindings, localStore: store),
        );
        await restart.tryRestoreSession();
        expect(restart.session, isNull);
        expect(api.listFetches, 0);
        if (saved != null) {
          expect(restart.lifecycle, SessionLifecycle.recoveryRequired);
          // The pin failure persists across restart; no server chain is read.
          if (failure == 'pin') {
            expect(await store.loadDeviceListPin(_account), isNull);
            store.fail = false;
            await restart.tryRestoreSession();
          }
          expect(
            (await store.loadDeviceListPin(_account))?.headStatement,
            genesis,
          );
        }
        restart.dispose();
      }, skip: skip);
    }
  }

  for (final failure in ['crypto-committed', 'clear']) {
    test(
      'interruption after $failure restores the original native identity and pin',
      () async {
        final api = _ListApi(bindings);
        final store = _FailingActivationStore(failure);
        final crypto = NativeCryptoService(
          bindings: bindings,
          localStore: store,
        );
        final state = _state(api, crypto);
        await state.createOwner(_origin, 'owner', 'password', 'setup');
        expect(state.session, isNull);
        expect(state.error, isNotNull);
        expect(await store.loadCryptoState(), isNotNull);
        final original = api.chain.single;
        final key = bindings
            .checkDeviceListChain(idBytes(_account), [original])
            .head
            .entries
            .single
            .signingKey;
        state.dispose();
        final ghost = bindings.createDevice(_account, 'dev_ghost');
        addTearDown(ghost.close);
        api.served = [
          ghost.signDeviceList(
            DeviceListBody(
              accountId: idBytes(_account),
              version: 1,
              prevHash: DeviceListBody.zeroHash,
              createdAtMs: 1,
              change: DeviceListChange.genesis,
              entries: [
                DeviceListPair(idBytes('dev_ghost'), ghost.signingPublicKey()),
              ],
            ),
            idBytes('dev_ghost'),
          ),
        ];
        store.fail = false;
        final restoredCrypto = NativeCryptoService(
          bindings: bindings,
          localStore: store,
        );
        final restart = _state(api, restoredCrypto);
        addTearDown(restart.dispose);
        await restart.tryRestoreSession();
        expect(restart.session?.deviceId, _own);
        expect(await restoredCrypto.currentSigningKey(), key);
        expect(
          (await store.loadDeviceListPin(_account))?.headStatement,
          original,
        );
      },
      skip: skip,
    );
  }

  test(
    'activation journal survives closing and reopening the database',
    () async {
      final dir = Directory.systemTemp.createTempSync('l1-anchor-journal');
      final file = File('${dir.path}/local.sqlite');
      final api = _ListApi(bindings);
      var database = EncryptedLocalDatabase(NativeDatabase(file));
      var store = _JournalDatabaseStore(database)..failPin = true;
      var state = _state(
        api,
        NativeCryptoService(bindings: bindings, localStore: store),
      );
      try {
        await state.createOwner(_origin, 'owner', 'password', 'setup');
        expect(state.session, isNull);
        expect(await store.loadSession(), isNotNull);
        expect(await store.loadDeviceListPin(_account), isNull);
        state.dispose();
        await database.close();
        // No state survives in Dart. Only the on-disk journal/session do.
        database = EncryptedLocalDatabase(NativeDatabase(file));
        store = _JournalDatabaseStore(database);
        state = _state(
          api,
          NativeCryptoService(bindings: bindings, localStore: store),
        );
        api.listRead = 'unavailable';
        await state.tryRestoreSession();
        expect(
          (await store.loadDeviceListPin(_account))?.headStatement,
          api.chain.single,
        );
        expect(api.listFetches, 0);
        // A crash before the first MLS save loses that key, requiring explicit
        // recovery. It must never activate using a replacement server anchor.
        expect(state.session, isNull);
        expect(state.lifecycle, SessionLifecycle.recoveryRequired);
      } finally {
        state.dispose();
        await database.close();
        dir.deleteSync(recursive: true);
      }
    },
    skip: skip,
  );

  test(
      'an account from before L1 reviews its devices once; removals and the '
      'recovery key then chain, re-signed after a 409', () async {
    final api = _ListApi(bindings)..acceptGenesis = false;
    final store = MemoryLocalStore();
    final crypto = NativeCryptoService(bindings: bindings, localStore: store);
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    // An existing pre-L1 identity, with no locally signed genesis. New
    // accounts always keep their own genesis even if an old server ignores it.
    await crypto.createEnrollmentCredential(await api.reserveOwnerEnrollment());
    await store.saveSession(_ListApi._session);
    await crypto.activateSession(_ListApi._session);
    state
      ..api = api
      ..session = _ListApi._session;
    expect(api.chain, isEmpty);

    final phone = bindings.createDevice(_account, 'dev_phone');
    final stranger = bindings.createDevice(_account, 'dev_stranger');
    addTearDown(phone.close);
    addTearDown(stranger.close);
    api.serverDevices = [
      Device(
        id: _own,
        accountId: _account,
        name: 'This',
        createdAt: DateTime.utc(2026),
        signingKey: await crypto.currentSigningKey(),
      ),
      Device(
        id: 'dev_phone',
        accountId: _account,
        name: 'Phone',
        createdAt: DateTime.utc(2026),
        signingKey: phone.signingPublicKey(),
      ),
      Device(
        id: 'dev_stranger',
        accountId: _account,
        name: '?',
        createdAt: DateTime.utc(2026),
        signingKey: stranger.signingPublicKey(),
      ),
    ];
    await state.refreshDevices();
    await _until(() => state.ownDeviceListMissing);

    expect(
      await state.createApprovedDeviceList({_own, 'dev_phone'}),
      RecoveryActionResult.done,
    );
    var chain = bindings.checkDeviceListChain(idBytes(_account), api.chain);
    expect(chain.head.change, DeviceListChange.migrationGenesis);
    // Condition A: the switch is off, so no franking key (an empty format-3 section).
    await _expectNoFrankKeys(crypto, api.chain);
    expect(
      chain.head.entries.map((e) => utf8.decode(e.deviceId)),
      unorderedEquals([_own, 'dev_phone']),
    );
    // The unticked device was revoked; it was never listed, so no version.
    expect(api.revoked, {'dev_stranger': null});
    expect(state.ownDeviceListMissing, isFalse);

    // Another device of the account moved the head meanwhile: the first
    // revoke is refused with 409, and it is re-signed on the new head.
    api
      ..conflictsLeft = 1
      ..revokeAttempts = 0;
    await state.revokeDevice('dev_phone');
    expect(api.revokeAttempts, 2);
    chain = bindings.checkDeviceListChain(idBytes(_account), api.chain);
    expect(chain.head.change, DeviceListChange.remove);
    expect(chain.head.entries.single.deviceId, idBytes(_own));
    expect(api.revoked['dev_phone'], api.chain.last);

    final draft = await state.createRecoveryKeyDraft();
    expect(await state.saveRecoveryKey(draft), RecoveryActionResult.done);
    chain = bindings.checkDeviceListChain(idBytes(_account), api.chain);
    expect(chain.head.change, DeviceListChange.recoveryKey);
    expect(chain.head.recoveryKey, isNotNull);
    expect(api.recoveryKeyLists.single, api.chain.last);
  }, skip: skip);

  // ------------------------------------------------------------------
  // The four L1 flows of 2026-11-11 (docs/designs/L1-approved-devices.md):
  // the complete-adds audit, the incomplete-join notice, the recovery
  // retype and the pre-L1 recovery-key confirmation, with the review fixes.

  /// An owner with [groups] groups that hold only this device; then
  /// [devices] are signed onto the owner's list. A first catch-up runs
  /// before they are added, so no earlier pass sees them.
  Future<({_AuditApi api, AppState state, NativeCryptoService crypto})>
      auditSetup({
    int groups = 1,
    List<String> devices = const ['dev_phone'],
    Duration? interval,
    bool tearDown = true,
  }) async {
    final api = _AuditApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto)..reconcileFallback = Duration.zero;
    if (tearDown) addTearDown(state.dispose);
    expect(state.l1JoinAuditInterval, const Duration(minutes: 15));
    state.l1JoinAuditInterval = Duration.zero;
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    for (var i = 0; i < groups; i++) {
      expect(
        (await state.startConversation(kind: 'group'))?.id,
        'conv_${i + 1}',
      );
    }
    await _catchUp(state);
    expect(api.claims, isEmpty);
    for (final id in devices) {
      await _addSignedDevice(bindings, api, crypto, id);
    }
    state.l1JoinAuditInterval = interval ?? const Duration(minutes: 15);
    return (api: api, state: state, crypto: crypto);
  }

  /// A new app instance on the same store (a restart).
  Future<AppState> restart(
    _AuditApi api,
    NativeCryptoService crypto, {
    Duration fallback = Duration.zero,
    Duration interval = const Duration(minutes: 15),
  }) async {
    final state = _state(api, crypto)
      ..reconcileFallback = fallback
      ..l1JoinAuditInterval = interval;
    await state.tryRestoreSession();
    expect(state.session?.deviceId, _own);
    return state;
  }

  Future<void> stop(AppState state) async {
    state.dispose();
    await state.backgroundWorkIdle;
  }

  test(
      'audit: a group the server never reports gains the approved device '
      'by explicit claim; the next audit finds it complete', () async {
    final (:api, :state, :crypto) = await auditSetup(interval: Duration.zero);
    final created = api.bundles.length;
    await _catchUp(state);
    expect(api.claims, [
      ['dev_phone'],
    ]);
    expect(api.bundles, hasLength(created + 1));
    expect(api.bundles.last.added.map((ref) => ref.deviceId), ['dev_phone']);
    // The tree now holds it: the next audit claims nothing and clears the
    // recorded gap.
    await _catchUp(state);
    expect(api.claims, hasLength(1));
    expect(await crypto.localStore.loadSetting('l1.missing_joins'), isEmpty);
    expect(state.incompleteJoinAccounts('conv_1'), isEmpty);
  }, skip: skip);

  test(
      'audit: the reconcile fallback gives an honest coordinator the first '
      'turn', () async {
    final (:api, :state, :crypto) = await auditSetup();
    state.reconcileFallback = const Duration(minutes: 3);
    await _catchUp(state);
    expect(api.claims, isEmpty, reason: 'waits out the fallback first');
    // The gap is recorded (and persisted) at once, with no notice yet.
    final stored =
        jsonDecode((await crypto.localStore.loadSetting('l1.missing_joins'))!)
            as Map;
    expect(stored['owner'], '$_account\u0000$_own');
    expect((stored['joins'] as Map)['conv_1'], contains(_account));
    expect(state.incompleteJoinAccounts('conv_1'), isEmpty);
    expect(
      state.incompleteJoinAccounts(
        'conv_1',
        now: DateTime.now().toUtc().add(const Duration(hours: 1)),
      ),
      {_account},
    );
  }, skip: skip);

  test(
    'audit: at most 8 groups per pass, each at most every 15 minutes',
    () async {
      final (:api, :state, :crypto) = await auditSetup(groups: 9);
      // Claims answer nothing, so every audited group keeps its gap.
      api.answer = 'partial';
      await _catchUp(state);
      expect(api.claims, hasLength(8));
      await _catchUp(state);
      // Only the ninth was left; the first eight wait out their interval.
      expect(api.claims, hasLength(9));
      await _catchUp(state);
      expect(api.claims, hasLength(9));
      expect(api.bundles.where((bundle) => bundle.added.isNotEmpty), isEmpty);
    },
    skip: skip,
  );

  test(
    'audit: one refused device (403) does not keep its siblings out',
    () async {
      final (:api, :state, :crypto) = await auditSetup(
        devices: ['dev_phone', 'dev_tablet'],
      );
      api.refuse = {'dev_tablet'};
      await _catchUp(state);
      expect(api.claims, hasLength(3));
      expect(api.claims.first, unorderedEquals(['dev_phone', 'dev_tablet']));
      expect(
        api.claims.skip(1).map((ids) => ids.single),
        unorderedEquals(['dev_phone', 'dev_tablet']),
      );
      expect(api.bundles.last.added.map((ref) => ref.deviceId), ['dev_phone']);
    },
    skip: skip,
  );

  test('audit: a refused sign-in ends the pass', () async {
    final (:api, :state, :crypto) = await auditSetup(groups: 3);
    api
      ..refuse = {'dev_phone'}
      ..refuseStatus = 401;
    final created = api.bundles.length;
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    await _until(() => api.claims.isNotEmpty);
    await state.backgroundWorkIdle;
    // Neither the device by itself nor the other two groups were asked for.
    expect(api.claims, [
      ['dev_phone'],
    ]);
    expect(api.bundles, hasLength(created));
  }, skip: skip);

  test('audit: a group with its own change still out is left alone', () async {
    final (:api, :state, :crypto) = await auditSetup(interval: Duration.zero);
    // The change is made here and does not reach the server.
    api.bundlesLost = true;
    await _catchUp(state);
    expect(api.claims, hasLength(1));
    expect(await crypto.localStore.pendingMlsMessages(), hasLength(1));
    for (var i = 0; i < 2; i++) {
      await _catchUp(state);
      expect(api.claims, hasLength(1), reason: 'the change is still out');
    }
    expect(await crypto.localStore.pendingMlsMessages(), hasLength(1));
  }, skip: skip);

  test('audit: the record of a chat the user left is dropped', () async {
    final (:api, :state, :crypto) = await auditSetup(
      devices: const [],
      tearDown: false,
    );
    final add = await _signDeviceAdd(bindings, api, crypto, 'dev_phone');
    await stop(state);
    await _publishDeviceAdd(api, crypto, add);
    final since = DateTime.now()
        .toUtc()
        .subtract(const Duration(hours: 2))
        .millisecondsSinceEpoch;
    await crypto.localStore.saveSetting(
      'l1.missing_joins',
      jsonEncode({
        'owner': '$_account\u0000$_own',
        'joins': {
          'conv_1': {_account: since},
          'conv_left': {_account: since},
        },
      }),
    );
    // The commit is refused, so the record of the chat still held stays.
    api.refuseBundles = true;
    final running = await restart(api, crypto);
    addTearDown(running.dispose);
    await _catchUp(running);
    final stored =
        jsonDecode((await crypto.localStore.loadSetting('l1.missing_joins'))!)
            as Map;
    expect(stored['joins'], {
      'conv_1': {_account: since},
    });
    expect(running.incompleteJoinAccounts('conv_1'), {_account});
    expect(running.incompleteJoinAccounts('conv_left'), isEmpty);
  }, skip: skip);

  test(
      'audit (review fix): a change listed at a stale epoch still gets '
      'discovery', () async {
    final (:api, :state, :crypto) = await auditSetup();
    api
      ..pending = true // A device_list.updated event asks for reconcile.
      ..pendingList = const [
        MlsPendingChange(
          conversationId: 'conv_1',
          epoch: 99,
          add: [],
          remove: [],
        ),
      ];
    await _catchUp(state);
    expect(
      api.staleReadBeforeClaim,
      isTrue,
      reason: 'reconcile read the stale change before the audit claimed',
    );
    expect(api.claims, [
      ['dev_phone'],
    ]);
    expect(api.bundles.last.added.single.deviceId, 'dev_phone');
  }, skip: skip);

  test(
      'audit (review fix): an account the server leaves out of the member '
      'list is still examined', () async {
    final (:api, :state, :crypto) = await auditSetup();
    api.memberList = const <ConversationMember>[];
    await _catchUp(state);
    expect(api.claims, [
      ['dev_phone'],
    ]);
    expect(api.bundles.last.added.single.deviceId, 'dev_phone');
  }, skip: skip);

  test(
      'notice: a gap older than the grace is shown after a restart; a '
      'refused bundle keeps it, only the tree clears it', () async {
    final (:api, :state, :crypto) = await auditSetup(
      devices: const [],
      tearDown: false,
    );
    // Signed while this device is active, added while the app is closed.
    final add = await _signDeviceAdd(bindings, api, crypto, 'dev_phone');
    await stop(state);
    await _publishDeviceAdd(api, crypto, add);
    final twoHoursAgo = DateTime.now()
        .toUtc()
        .subtract(const Duration(hours: 2))
        .millisecondsSinceEpoch;
    await crypto.localStore.saveSetting(
      'l1.missing_joins',
      jsonEncode({
        'owner': '$_account\u0000$_own',
        'joins': {
          'conv_1': {_account: twoHoursAgo},
        },
      }),
    );
    // The claim answers but the server refuses the commit: the device stays
    // out of the tree, so the clock keeps running (d396c6d).
    api.refuseBundles = true;
    var running = await restart(api, crypto);
    await _catchUp(running);
    expect(api.claims, isNotEmpty);
    expect(api.refusedBundles, greaterThan(0));
    expect(running.incompleteJoinAccounts('conv_1'), {_account});
    await stop(running);

    // The server takes the commit: the notice stays until a later audit
    // finds the device in the tree.
    api.refuseBundles = false;
    running = await restart(api, crypto, interval: Duration.zero);
    addTearDown(running.dispose);
    await _catchUp(running);
    expect(api.bundles.last.added.single.deviceId, 'dev_phone');
    await _catchUp(running);
    expect(running.incompleteJoinAccounts('conv_1'), isEmpty);
    expect(await crypto.localStore.loadSetting('l1.missing_joins'), isEmpty);
  }, skip: skip);

  test('notice: clocks stored for another identity are not used', () async {
    final (:api, :state, :crypto) = await auditSetup(
      devices: const [],
      tearDown: false,
    );
    // Signed while this device is active, added while the app is closed.
    final add = await _signDeviceAdd(bindings, api, crypto, 'dev_phone');
    await stop(state);
    await _publishDeviceAdd(api, crypto, add);
    await crypto.localStore.saveSetting(
      'l1.missing_joins',
      jsonEncode({
        'owner': '$_account\u0000dev_other',
        'joins': {
          'conv_1': {_account: 1},
        },
      }),
    );
    final running = await restart(
      api,
      crypto,
      fallback: const Duration(minutes: 3),
    );
    addTearDown(running.dispose);
    await _catchUp(running);
    // A fresh clock: no notice, and no claim before the fallback.
    expect(running.incompleteJoinAccounts('conv_1'), isEmpty);
    expect(api.claims, isEmpty);
    final stored =
        jsonDecode((await crypto.localStore.loadSetting('l1.missing_joins'))!)
            as Map;
    expect(stored['owner'], '$_account\u0000$_own');
  }, skip: skip);

  /// An owner whose list's head names recovery key [key] (change 5), and
  /// [chained]: a genuine next version of that head, signed but not sent.
  Future<
      ({
        _ListApi api,
        RecoveryKeyDraft key,
        RecoveryKeyDraft other,
        Uint8List chained,
      })> ownerWithRecoveryKey() async {
    final api = _ListApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final owner = _state(api, crypto);
    await owner.createOwner(_origin, 'owner', 'password', 'setup');
    final key = await owner.createRecoveryKeyDraft();
    final other = await owner.createRecoveryKeyDraft();
    addTearDown(key.dispose);
    addTearDown(other.dispose);
    expect(await owner.saveRecoveryKey(key), RecoveryActionResult.done);
    final head =
        bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
    expect(head.change, DeviceListChange.recoveryKey);
    final tablet = bindings.createDevice(_account, 'dev_tablet');
    addTearDown(tablet.close);
    final chained = await crypto.signDeviceList(
      DeviceListBody(
        accountId: idBytes(_account),
        version: head.version + 1,
        prevHash: head.listHash,
        createdAtMs: 3,
        change: DeviceListChange.add,
        entries: [
          ...head.entries,
          DeviceListPair(idBytes('dev_tablet'), tablet.signingPublicKey()),
        ],
        recoveryKey: head.recoveryKey,
        // L2-3: devices that stay keep their franking keys.
        frankKeys: head.frankKeys,
      ),
    );
    await stop(owner);
    return (api: api, key: key, other: other, chained: chained);
  }

  /// A device recovered into the owner's account (K0-R) whose held seed is
  /// gone: it is not on the list and nothing was posted.
  Future<({AppState state, NativeCryptoService crypto})> recovered(
    _ListApi api, {
    RecoveryKeyDraft? heldKey,
    MemoryLocalStore? store,
  }) async {
    store ??= MemoryLocalStore();
    final crypto = NativeCryptoService(bindings: bindings, localStore: store);
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    const session = Session(
      baseUrl: _origin,
      token: 'tok',
      accountId: _account,
      deviceId: 'dev_rec',
    );
    await crypto.createEnrollmentCredential(
      const EnrollmentReservation(
        id: 'enroll_rec',
        accountId: _account,
        deviceId: 'dev_rec',
        challenge: <int>[4, 5, 6],
      ),
    );
    // The seed K0-R holds on the waiting identity, before activation.
    if (heldKey != null) {
      await crypto.holdRecoveryListSeed(
        await crypto.decodeRecoveryKey(heldKey.display),
      );
    }
    await store.saveSession(session);
    await crypto.activateSession(session);
    await store.saveSetting('k0.recovered_device', '$_account\u0000dev_rec');
    await DeviceListPins(
      store: store,
      source: _ApiLists(api),
      verifier: crypto,
    ).pinChain(_account, api.chain, expectedHead: api.chain.last);
    state
      ..api = api
      ..session = session;
    return (state: state, crypto: crypto);
  }

  test(
      'retype: a recovered device without its held seed signs change 4 '
      'from the typed key; a wrong key signs nothing', () async {
    final (:api, :key, :other, chained: _) = await ownerWithRecoveryKey();
    final (:state, :crypto) = await recovered(api);
    await state.refreshDevices();
    await _until(() => state.recoveryListNeedsRetype);
    final before = api.chain.length;

    expect(await state.finishRecoveryWithTypedKey(other.display), isFalse);
    expect(
      state.errorFor(Ops.recoveryKey),
      englishL10n.recoveryKeyNotThisAccount,
    );
    expect(api.chain, hasLength(before));
    expect(state.recoveryListNeedsRetype, isTrue);

    expect(await state.finishRecoveryWithTypedKey(key.display), isTrue);
    expect(api.chain, hasLength(before + 1));
    final head =
        bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
    expect(head.change, DeviceListChange.recovery);
    expect(head.entries.single.deviceId, idBytes('dev_rec'));
    expect(head.entries.single.signingKey, await crypto.currentSigningKey());
    // Condition A: the switch is off, so no franking key (an empty format-3 section).
    await _expectNoFrankKeys(crypto, api.chain);
    expect(state.recoveryListNeedsRetype, isFalse);
    expect(
      await crypto.localStore.loadSetting('l1.recovery_list_statement'),
      isEmpty,
    );
  }, skip: skip);

  for (final loses in ['fails', 'is refused']) {
    test(
        'a typed-key recovery whose own list write $loses keeps the signed '
        'version, and the next start finishes with the same bytes', () async {
      final (:api, :key, other: _, chained: _) = await ownerWithRecoveryKey();
      final store = _RecoveryPinStore();
      final (:state, :crypto) = await recovered(api, store: store);
      await state.refreshDevices();
      await _until(() => state.recoveryListNeedsRetype);
      final before = api.chain.length;
      store
        ..throwAbove = loses == 'fails' ? before : null
        ..refuseAbove = loses == 'fails' ? null : before;
      expect(await state.finishRecoveryWithTypedKey(key.display), isFalse);
      expect(api.chain, hasLength(before + 1));
      final kept = jsonDecode(
        (await store.loadSetting('l1.recovery_list_statement'))!,
      ) as Map;
      expect(base64Decode(kept['statement'] as String), api.chain.last);

      store
        ..throwAbove = null
        ..refuseAbove = null;
      // The server has this version already, so it answers with a conflict.
      api.conflictsLeft = 1;
      await state.refreshDevices();
      String? left = 'unread';
      for (var i = 0; i < 200 && left != ''; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        left = await store.loadSetting('l1.recovery_list_statement');
      }
      expect(left, isEmpty);
      expect(api.chain, hasLength(before + 1));
      final pin = await store.loadDeviceListPin(_account);
      expect(
        pin!.standing(idBytes('dev_rec'), await crypto.currentSigningKey()),
        PinStanding.approved,
      );
    }, skip: skip);
  }

  test('a refused typed-key recovery is not reported as done', () async {
    final (:api, :key, other: _, chained: _) = await ownerWithRecoveryKey();
    final (:state, crypto: _) = await recovered(api);
    await state.refreshDevices();
    await _until(() => state.recoveryListNeedsRetype);
    final before = api.chain.length;
    api.conflictsLeft = 1;
    expect(await state.finishRecoveryWithTypedKey(key.display), isFalse);
    expect(api.chain, hasLength(before));
  }, skip: skip);

  test(
    'with sealed sending on, the typed-key recovery lists its own key',
    () async {
      final (:api, :key, other: _, chained: _) = await ownerWithRecoveryKey();
      final (:state, :crypto) = await recovered(api);
      api.sealedSwitch = true;
      await state.refreshDevices();
      await _until(() => state.recoveryListNeedsRetype);
      expect(await state.finishRecoveryWithTypedKey(key.display), isTrue);
      final head =
          bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
      expect(head.change, DeviceListChange.recovery);
      expect(
        head.frankKeyOf(idBytes('dev_rec')),
        await crypto.currentFrankKey(),
      );
      expect(api.chain.last[4], 3); // L1 format 3 (D145)
    },
    skip: skip,
  );

  test(
      'review 2026-12-12: an interruption after the held seed is spent '
      'keeps the signed version, so no retype is needed', () async {
    final (:api, :key, other: _, chained: _) = await ownerWithRecoveryKey();
    final store = _StatementSaveFailsOnce();
    final (:state, crypto: _) =
        await recovered(api, heldKey: key, store: store);
    final before = api.chain.length;
    // The app stops before its own write of the signed version lands.
    await state.debugPostRecoveryDeviceList();
    expect(store.failed, isTrue);
    expect(api.chain, hasLength(before));
    // After a restart the stored version is posted: the seed is not needed.
    await state.debugPostRecoveryDeviceList();
    expect(api.chain, hasLength(before + 1));
    final head =
        bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
    expect(head.change, DeviceListChange.recovery);
    expect(head.entries.single.deviceId, idBytes('dev_rec'));
    await state.refreshDevices();
    await _until(() => !state.recoveryListNeedsRetype);
  }, skip: skip);

  test(
      'review 2026-12-12: a completion whose list check failed signs from '
      'the held seed on the next device refresh', () async {
    final (:api, :key, other: _, chained: _) = await ownerWithRecoveryKey();
    final (:state, crypto: _) = await recovered(api, heldKey: key);
    final before = api.chain.length;
    api.listRead = 'unavailable';
    await state.debugPostRecoveryDeviceList();
    // Second review: the seed is not spent on a list that was not checked.
    expect(api.chain, hasLength(before));
    api.listRead = 'normal';
    await state.refreshDevices();
    await _until(() => api.chain.length == before + 1);
    expect(
      bindings.checkDeviceListChain(idBytes(_account), api.chain).head.change,
      DeviceListChange.recovery,
    );
    await _until(() => !state.recoveryListNeedsRetype);
  }, skip: skip);

  test(
      'second review: a device refresh whose retry finishes recovery leaves '
      'no "type your key again" prompt', () async {
    final (:api, :key, other: _, chained: _) = await ownerWithRecoveryKey();
    final (:state, crypto: _) = await recovered(api, heldKey: key);
    final before = api.chain.length;
    // Completion could not read the list: the seed is kept, unspent.
    api.listRead = 'unavailable';
    await state.debugPostRecoveryDeviceList();
    expect(api.chain, hasLength(before));
    api.listRead = 'normal';
    // The retry finishes recovery during this refresh.
    await state.refreshDevices();
    await _until(() => api.chain.length == before + 1);
    // Let the refresh's background work end, then the prompt must be gone
    // without any further refresh.
    await Future<void>.delayed(const Duration(milliseconds: 300));
    expect(state.recoveryListNeedsRetype, isFalse);
  }, skip: skip);

  test(
      'review 2026-12-12: replacing the key on the forced screen first posts '
      'a stored recovery version that has not landed', () async {
    final (:api, :key, other: _, chained: _) = await ownerWithRecoveryKey();
    final (:state, crypto: _) = await recovered(api, heldKey: key);
    final before = api.chain.length;
    api.publishFailures = 1;
    await state.debugPostRecoveryDeviceList();
    expect(api.chain, hasLength(before));
    state.recoveryFollowUp = RecoveryFollowUpStep.recoveryKey;
    final fresh = await state.createRecoveryKeyDraft();
    addTearDown(fresh.dispose);
    expect(await state.saveRecoveryKey(fresh), RecoveryActionResult.done);
    final head =
        bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
    expect(api.chain, hasLength(before + 2));
    expect(head.change, DeviceListChange.recoveryKey);
  }, skip: skip);

  for (final sealedOn in [false, true]) {
    test(
        'held-seed recovery with sealed sending '
        '${sealedOn ? 'on lists its own key' : 'off lists no franking key'}',
        () async {
      final (:api, :key, other: _, chained: _) = await ownerWithRecoveryKey();
      final (:state, :crypto) = await recovered(api, heldKey: key);
      api.sealedSwitch = sealedOn;
      final before = api.chain.length;
      await state.debugPostRecoveryDeviceList();
      expect(api.chain, hasLength(before + 1));
      final head =
          bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
      expect(head.change, DeviceListChange.recovery);
      expect(head.entries.single.deviceId, idBytes('dev_rec'));
      if (sealedOn) {
        expect(
          head.frankKeyOf(idBytes('dev_rec')),
          await crypto.currentFrankKey(),
        );
        expect(api.chain.last[4], 3); // L1 format 3 (D145)
      } else {
        await _expectNoFrankKeys(crypto, api.chain);
      }
    }, skip: skip);
  }

  for (final chains in [false, true]) {
    test(
      'retype (review fix): after a conflict, a stored version the head '
      '${chains ? 'still chains on is kept' : 'moved past is dropped'}',
      () async {
        final (:api, :key, :other, :chained) = await ownerWithRecoveryKey();
        final (:state, :crypto) = await recovered(api);
        // The stale one chains on the genesis, which the head moved past.
        final stored = chains ? chained : api.chain.first;
        await crypto.localStore.saveSetting(
          'l1.recovery_list_statement',
          jsonEncode({
            'account_id': _account,
            'device_id': 'dev_rec',
            'statement': base64Encode(stored),
          }),
        );
        final before = api.chain.length;
        api.conflictsLeft = 1;
        await state.refreshDevices();
        await _until(() => api.conflictsLeft == 0);
        if (chains) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          expect(
            await crypto.localStore.loadSetting('l1.recovery_list_statement'),
            isNotEmpty,
          );
          expect(state.recoveryListNeedsRetype, isFalse);
          expect(api.chain, hasLength(before));
          return;
        }
        String? left = 'unread';
        for (var i = 0; i < 200 && left != ''; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          left = await crypto.localStore.loadSetting(
            'l1.recovery_list_statement',
          );
        }
        expect(left, isEmpty);
        await _until(() => state.recoveryListNeedsRetype);
        // The prompt leads to a fresh version on the current head.
        expect(await state.finishRecoveryWithTypedKey(key.display), isTrue);
        expect(api.chain, hasLength(before + 1));
        expect(
          bindings
              .checkDeviceListChain(idBytes(_account), api.chain)
              .head
              .change,
          DeviceListChange.recovery,
        );
      },
      skip: skip,
    );
  }

  test(
      'pre-L1 key: matched by rk_id, then set again with change 5 after '
      'recent auth; a wrong key sends nothing', () async {
    final api = _ListApi(bindings)..acceptGenesis = false;
    final store = MemoryLocalStore();
    final crypto = NativeCryptoService(bindings: bindings, localStore: store);
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await crypto.createEnrollmentCredential(await api.reserveOwnerEnrollment());
    await store.saveSession(_ListApi._session);
    await crypto.activateSession(_ListApi._session);
    state
      ..api = api
      ..session = _ListApi._session;
    api.serverDevices = [
      Device(
        id: _own,
        accountId: _account,
        name: 'This',
        createdAt: DateTime.utc(2026),
        signingKey: await crypto.currentSigningKey(),
      ),
    ];
    await state.refreshDevices();
    await _until(() => state.ownDeviceListMissing);
    expect(
      await state.createApprovedDeviceList({_own}),
      RecoveryActionResult.done,
    );
    expect(
      bindings
          .checkDeviceListChain(idBytes(_account), api.chain)
          .head
          .recoveryKey,
      isNull,
    );
    // A key set before L1: the server knows its rk_id, the list does not.
    final key = await state.createRecoveryKeyDraft();
    final other = await state.createRecoveryKeyDraft();
    addTearDown(key.dispose);
    addTearDown(other.dispose);
    final values = await crypto.deriveRecoveryKey(
      await crypto.decodeRecoveryKey(key.display),
    );
    api.recoveryStatus = RecoveryKeyStatus(
      available: true,
      configured: true,
      rkId: values.rkId,
    );
    await state.refreshRecoveryKeyStatus();
    await state.refreshDevices();
    await _until(() => state.recoveryKeyNeedsConfirmation);
    final before = api.chain.length;

    expect(
      await state.confirmPreL1RecoveryKey(other.display),
      RecoveryActionResult.failed,
    );
    expect(
      state.errorFor(Ops.recoveryKey),
      englishL10n.recoveryKeyNotThisAccount,
    );
    expect(api.chain, hasLength(before));
    expect(api.putRkIds, isEmpty);

    api.recentAuthLeft = 1;
    expect(
      await state.confirmPreL1RecoveryKey(key.display),
      RecoveryActionResult.needsRecentAuth,
    );
    expect(api.putRkIds, isEmpty);
    expect(api.chain, hasLength(before));
    expect(state.recoveryKeyNeedsConfirmation, isTrue);

    expect(
      await state.confirmPreL1RecoveryKey(key.display),
      RecoveryActionResult.done,
    );
    expect(api.putRkIds.single, values.rkId);
    final head =
        bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
    expect(head.change, DeviceListChange.recoveryKey);
    expect(head.recoveryKey, values.rkListPub);
    expect(api.recoveryKeyLists.single, api.chain.last);
    expect(state.recoveryKeyNeedsConfirmation, isFalse);
  }, skip: skip);

  /// acct_bob's genesis by dev_bob and two validly signed version 2s (a
  /// fork, which takes a key the list holds), and a chain from another
  /// genesis a server could make up alone.
  ({Uint8List genesis, Uint8List left, Uint8List right, Uint8List madeUp})
      bobFork({NativeCryptoDevice? device}) {
    final bob = device ?? bindings.createDevice('acct_bob', 'dev_bob');
    final two = bindings.createDevice('acct_bob', 'dev_two');
    final three = bindings.createDevice('acct_bob', 'dev_three');
    final server = bindings.createDevice('acct_bob', 'dev_server');
    for (final made in [if (device == null) bob, two, three, server]) {
      addTearDown(made.close);
    }
    Uint8List genesisBy(NativeCryptoDevice device, String id) =>
        device.signDeviceList(
          DeviceListBody(
            accountId: idBytes('acct_bob'),
            version: 1,
            prevHash: DeviceListBody.zeroHash,
            createdAtMs: 1,
            change: DeviceListChange.genesis,
            entries: [DeviceListPair(idBytes(id), device.signingPublicKey())],
          ),
          idBytes(id),
        );
    final genesis = genesisBy(bob, 'dev_bob');
    final head = bindings.checkDeviceListStep(
      expectedAccountId: idBytes('acct_bob'),
      statement: genesis,
    );
    Uint8List add(String id, List<int> key) => bob.signDeviceList(
          DeviceListBody(
            accountId: idBytes('acct_bob'),
            version: 2,
            prevHash: head.listHash,
            createdAtMs: 2,
            change: DeviceListChange.add,
            entries: [
              DeviceListPair(idBytes('dev_bob'), bob.signingPublicKey()),
              DeviceListPair(idBytes(id), key),
            ],
          ),
          idBytes('dev_bob'),
        );
    return (
      genesis: genesis,
      left: add('dev_two', two.signingPublicKey()),
      right: add('dev_three', three.signingPublicKey()),
      madeUp: genesisBy(server, 'dev_server'),
    );
  }

  ApprovalLeaf heldLeaf(String conversation, String account, String device,
          LeafVerdict verdict) =>
      ApprovalLeaf(
        conversationId: conversation,
        accountId: utf8.encode(account),
        deviceId: utf8.encode(device),
        signingKey: Uint8List(deviceSigningKeyBytes)..[0] = device.length,
        verdict: verdict,
        updatedAt: 1,
      );

  /// An owner signed in, a group's leaves judged as [leaves] (no MLS group:
  /// the stored verdicts are what the banner reads).
  Future<({_ListApi api, AppState state})> holdSetup(
    Map<String, LeafVerdict> leaves,
  ) async {
    final api = _ListApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    for (final conversation in ['conv_1', 'conv_2']) {
      await crypto.localStore.saveApprovalLeaves(
        ApprovalLeafChange(
          conversationId: conversation,
          leaves: [
            heldLeaf(conversation, _account, _own, LeafVerdict.approved),
            for (final entry in leaves.entries)
              heldLeaf(
                conversation,
                entry.key.split('/').first,
                entry.key.split('/').last,
                entry.value,
              ),
          ],
          replaceAll: true,
        ),
      );
    }
    return (api: api, state: state);
  }

  test(
      'second review: a new chat whose contact list cannot be checked now '
      'stops before anything is created, and works once it can', () async {
    final api = _DiscoveryApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    api.others['acct_bob'] = [bobFork().genesis];
    // Bob's list is stored from an earlier check.
    await DeviceListPins(
      store: crypto.localStore,
      source: _ApiLists(api),
      verifier: crypto,
    ).refresh('acct_bob', force: true);
    expect(await crypto.localStore.loadDeviceListPin('acct_bob'), isNotNull);

    api.listRead = 'unavailable';
    final refused = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(refused, isNull);
    expect(state.error, englishL10n.errorDeviceListsUnchecked('acct_bob'));
    expect(await crypto.groupEpoch('conv_discovery'), isNull);
    expect(api.bundles, isEmpty);

    api.listRead = 'normal';
    final created = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(created?.id, 'conv_discovery');
  }, skip: skip);

  test(
      'owner 2026-12-21: after a server restore with an older list, a new '
      'chat says why the contact cannot be added', () async {
    final api = _DiscoveryApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    final fork = bobFork();
    api.others['acct_bob'] = [fork.genesis, fork.left];
    await DeviceListPins(
      store: crypto.localStore,
      source: _ApiLists(api),
      verifier: crypto,
    ).refresh('acct_bob', force: true);
    expect((await crypto.localStore.loadDeviceListPin('acct_bob'))?.version, 2);
    // The server was restored from a backup that has only version 1.
    api.others['acct_bob'] = [fork.genesis];
    final refused = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(refused, isNull);
    expect(state.error, englishL10n.errorDeviceListBehind('acct_bob'));
    expect(await crypto.groupEpoch('conv_discovery'), isNull);
  }, skip: skip);

  test('check N4: a refused group names the member it is about', () async {
    final api = _DiscoveryApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    final fork = bobFork();
    api.others['acct_bob'] = [fork.genesis, fork.left];
    await DeviceListPins(
      store: crypto.localStore,
      source: _ApiLists(api),
      verifier: crypto,
    ).refresh('acct_bob', force: true);
    Future<String?> refusal() async {
      final refused = await state.startConversation(
        kind: 'group',
        title: 'Trip',
        memberAccountIds: ['acct_ana', 'acct_bob'],
        memberNames: {'acct_ana': '@ana', 'acct_bob': 'Bob (@bob)'},
      );
      expect(refused, isNull);
      return state.error;
    }

    // The server was restored from a backup that has only version 1.
    api.others['acct_bob'] = [fork.genesis];
    final behind = await refusal();
    expect(behind, contains('older list'));
    expect(behind, contains('Bob (@bob)'));
    expect(behind, isNot(contains('@ana')));

    api.listRead = 'unavailable';
    final unchecked = await refusal();
    expect(unchecked, contains('Check your connection'));
    expect(unchecked, contains('Bob (@bob)'));
    expect(unchecked, isNot(contains('@ana')));
  }, skip: skip);

  /// Bob's device in the last [newChatSetup].
  late NativeCryptoDevice bobDevice;

  /// An owner signed in against a server that shows a list only to someone
  /// who shares a chat, as the real one does, and Bob with a real device,
  /// its list and its key package.
  Future<
      ({
        _SharedChatApi api,
        AppState state,
        NativeCryptoService crypto,
        ({
          Uint8List genesis,
          Uint8List left,
          Uint8List right,
          Uint8List madeUp
        }) fork,
      })> newChatSetup({LocalStore? store}) async {
    final api = _SharedChatApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: store ?? MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    final bob = bindings.createDevice('acct_bob', 'dev_bob');
    addTearDown(bob.close);
    bobDevice = bob;
    final fork = bobFork(device: bob);
    api.others['acct_bob'] = [fork.genesis];
    api.packages['dev_bob'] = _packageOf(bob, 'acct_bob', 'dev_bob');
    return (api: api, state: state, crypto: crypto, fork: fork);
  }

  /// The invitation of [from], Bob's device unless given, that set conv_1 up
  /// with the owner's device in it: a real group and a real Welcome.
  Future<MlsMessage> invitation(
    NativeCryptoService crypto, {
    NativeCryptoDevice? from,
    String accountId = 'acct_bob',
    String deviceId = 'dev_bob',
    int event = 10,
  }) async {
    final device = from ?? bobDevice;
    final package =
        (await crypto.createReplenishmentKeyPackages(count: 1)).single;
    device.createGroup('conv_1');
    final added = device.addMember('conv_1', package, _account, _own);
    return MlsMessage(
      id: 'mls_$event',
      conversationId: 'conv_1',
      senderAccountId: accountId,
      senderDeviceId: deviceId,
      kind: 'welcome',
      payload: added.welcome,
      idempotencyKey: 'bob:$event',
      syncEventId: event,
      createdAt: DateTime.now().toUtc(),
      recipientDeviceId: _own,
    );
  }

  /// The devices of conv_1's group as this app holds it.
  Future<Set<String>?> devicesIn(NativeCryptoService crypto) async =>
      (await crypto.debugGroupLeaves('conv_1'))
          ?.map((leaf) => leaf.deviceId)
          .toSet();

  /// A DM with Bob whose answer was lost: the server has it, nobody set it
  /// up, and the app lists it as after any refresh.
  Future<void> loseChat(_SharedChatApi api, AppState state) async {
    api.loseCreate = true;
    expect(
      await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
      ),
      isNull,
    );
    expect(api.chats, hasLength(1), reason: 'the server made it');
    await state.refreshConversations();
    expect(state.existingDmWith('acct_bob')?.id, 'conv_1');
    expect(api.claims, isEmpty);
    expect(api.bundles, isEmpty);
  }

  /// Pins Bob's list as it is now, from a chat shared earlier.
  Future<void> pinBob(_SharedChatApi api, NativeCryptoService crypto) async {
    api.sharedBefore.add('acct_bob');
    await DeviceListPins(
      store: crypto.localStore,
      source: _ApiLists(api),
      verifier: crypto,
    ).refresh('acct_bob', force: true);
    api.sharedBefore.remove('acct_bob');
    expect(await crypto.localStore.loadDeviceListPin('acct_bob'), isNotNull);
  }

  test(
      'check N1: a known contact this account shares no chat with any more '
      'can be messaged', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await pinBob(api, crypto);
    // The shared group is gone: the server answers 404 for Bob's list.
    expect(await api.fetchDeviceList('tok', 'acct_bob', after: 0), isNull);

    final created = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(state.error, isNull);
    expect(created?.id, 'conv_1');
    // Checked again once the chat made the list readable, and only then
    // added: Bob's device is in the group from the first commit.
    expect(api.leaves['conv_1'], {'dev_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check N1: a chat stopped after it was created is set up by the next '
      'try', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await pinBob(api, crypto);
    api.membersUnavailable = true;
    final stopped = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(stopped, isNull);
    expect(state.error, isNotNull);
    expect(api.chats, hasLength(1), reason: 'the server made it');
    expect(await crypto.groupEpoch('conv_1'), isNull);

    // Before the next try the app lists it, as after any refresh.
    await state.refreshConversations();
    expect(state.existingDmWith('acct_bob')?.id, 'conv_1');
    api.membersUnavailable = false;
    final created = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(state.error, isNull);
    expect(created?.id, 'conv_1');
    expect(api.leaves['conv_1'], {'dev_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);

    // Set up once: a later try only opens it.
    final bundles = api.bundles.length;
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(api.bundles, hasLength(bundles));
  }, skip: skip);

  test(
      'check N1: a DM another device of this account made is never set up '
      'again here', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await pinBob(api, crypto);
    api.chats['conv_1'] = ['acct_bob'];
    api.kinds['conv_1'] = 'dm';
    api.setUpElsewhere.add('conv_1');
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(opened?.id, 'conv_1');
    expect(await crypto.groupEpoch('conv_1'), isNull);
    expect(api.bundles, isEmpty);
  }, skip: skip);

  /// The one hold shown for Bob in [conversation], who has no device there.
  ApprovalHoldAccount bobMissing(ApprovalHoldReason reason) =>
      ApprovalHoldAccount(
        accountId: 'acct_bob',
        reason: reason,
        own: false,
        absent: true,
      );

  test(
      'check N2: a contact whose list is in conflict gets a chat with '
      'sending held and a warning; trusting the list lets them in', () async {
    final (:api, :state, :crypto, :fork) = await newChatSetup();
    api.others['acct_bob'] = [fork.genesis, fork.left];
    await pinBob(api, crypto);
    api.others['acct_bob'] = [fork.genesis, fork.right];
    api.sharedBefore.add('acct_bob');
    await DeviceListPins(
      store: crypto.localStore,
      source: _ApiLists(api),
      verifier: crypto,
    ).refresh('acct_bob', force: true);
    expect(
      (await crypto.localStore.loadDeviceListPin('acct_bob'))?.conflict,
      isTrue,
    );

    final created = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(created?.id, 'conv_1');
    expect(api.leaves['conv_1'], isEmpty, reason: 'no device is approved');
    // Shown as the chat opens, before anything is sent.
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.conflict)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    expect(
      state.errorFor(Ops.send),
      englishL10n.errorConversationApprovalHeld,
    );
    expect(state.pendingOutbox, isEmpty);
    // Check again changes nothing: a conflict is the person's decision.
    await state.recheckApprovalHold('conv_1');
    await _catchUp(state);
    expect(api.leaves['conv_1'], isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);

    final plan = (await state.prepareContactDeviceListTrust('acct_bob'))!;
    expect(await state.trustContactDeviceList(plan), isTrue);
    await _until(() => api.leaves['conv_1']!.contains('dev_bob'), ticks: 600);
    await _until(() => state.approvalHoldAccounts('conv_1').isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check N2: a first-time contact whose list cannot be read gets a chat '
      'with sending held; Check again lets them in', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api.listDown.add('acct_bob');
    final created = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(created?.id, 'conv_1');
    expect(api.leaves['conv_1'], isEmpty);
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.checking)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    expect(state.pendingOutbox, isEmpty);
    // Every other way to encrypt to the chat is held as well.
    await expectLater(
      crypto.encryptCallSignal('conv_1', const {'type': 'offer'}),
      throwsA(isA<ConversationApprovalHeldException>()),
    );
    await expectLater(
      crypto.stageSelfUpdate('conv_1'),
      throwsA(isA<ConversationApprovalHeldException>()),
    );

    api.listDown.clear();
    await state.recheckApprovalHold('conv_1');
    await _until(() => api.leaves['conv_1']!.contains('dev_bob'), ticks: 600);
    await _until(() => state.approvalHoldAccounts('conv_1').isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test('check N2: the hold survives a restart', () async {
    final store = MemoryLocalStore();
    final (:api, :state, crypto: _, fork: _) = await newChatSetup(store: store);
    api.listDown.add('acct_bob');
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    final again = NativeCryptoService(bindings: bindings, localStore: store);
    addTearDown(again.dispose);
    await again.activateSession((await store.loadSession())!);
    await expectLater(
      again.encryptPayload(
        'conv_1',
        AppPayloadType.text,
        const {'text': 'hello'},
      ),
      throwsA(isA<ConversationApprovalHeldException>()),
    );
  }, skip: skip);

  test(
      'check N2: a contact with an older list after a server restore is '
      'held, and the chat says why', () async {
    final (:api, :state, :crypto, :fork) = await newChatSetup();
    api.others['acct_bob'] = [fork.genesis, fork.left];
    await pinBob(api, crypto);
    api.others['acct_bob'] = [fork.genesis];
    final created = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(created?.id, 'conv_1');
    expect(api.leaves['conv_1'], isEmpty);
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.behind)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
  }, skip: skip);

  test(
      'check N2: a contact with no key package to join with is held in a '
      'DM until a device joins', () async {
    final (:api, :state, crypto: _, fork: _) = await newChatSetup();
    api.usedUp.add('dev_bob');
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.joining)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    api.usedUp.remove('dev_bob');
    await _catchUp(state);
    expect(api.leaves['conv_1'], {'dev_bob'});
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check N2: a new group waits for a member with no confirmed device, '
      'not for one that is confirmed and joins later', () async {
    final (:api, :state, crypto: _, fork: _) = await newChatSetup();
    final carol = bindings.createDevice('acct_carol', 'dev_carol');
    addTearDown(carol.close);
    api.others['acct_carol'] = [
      carol.signDeviceList(
        DeviceListBody(
          accountId: idBytes('acct_carol'),
          version: 1,
          prevHash: DeviceListBody.zeroHash,
          createdAtMs: 1,
          change: DeviceListChange.genesis,
          entries: [
            DeviceListPair(idBytes('dev_carol'), carol.signingPublicKey()),
          ],
        ),
        idBytes('dev_carol'),
      ),
    ];
    // Carol's list is good, but the server has no key package of hers.
    api.packages['dev_carol'] = _packageOf(carol, 'acct_carol', 'dev_carol');
    api.usedUp.add('dev_carol');
    api.listDown.add('acct_bob');
    await state.startConversation(
      kind: 'group',
      memberAccountIds: ['acct_bob', 'acct_carol'],
    );
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.checking)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);

    // Without Bob in the group there is no one left to wait for.
    await state.loadConversationMembers('conv_1');
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    api.chats['conv_1'] = ['acct_carol'];
    await state.loadConversationMembers('conv_1');
    await state.refreshApprovalHoldSummary('conv_1');
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check N2: a server that hides the contact of a DM does not release '
      'the hold', () async {
    final (:api, :state, crypto: _, fork: _) = await newChatSetup();
    api.listDown.add('acct_bob');
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    api.hiddenMembers.add('acct_bob');
    await state.loadConversationMembers('conv_1');
    expect(state.memberAccounts('conv_1'), {_account});
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
  }, skip: skip);

  test(
      'check N2: a server that calls the DM a group and hides the contact '
      'does not release the hold', () async {
    for (final fromTheStart in [false, true]) {
      final (:api, :state, crypto: _, fork: _) = await newChatSetup();
      api.listDown.add('acct_bob');
      if (fromTheStart) api.answerKind = 'group';
      final opened = await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
      );
      // A group is no answer to a request for a chat with Bob.
      expect(opened, fromTheStart ? isNull : isNotNull);
      expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
      api.kinds['conv_1'] = 'group';
      api.hiddenMembers.add('acct_bob');
      await state.refreshConversations();
      await state.loadConversationMembers('conv_1');
      // One made as a direct chat stays one.
      expect(state.conversations.single.isDm, !fromTheStart);
      expect(state.memberAccounts('conv_1'), {_account});
      expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
      expect(api.leaves['conv_1'] ?? const <String>{}, isEmpty);
    }
  }, skip: skip);

  test(
      'check N2: a known contact whose list the server still denies having '
      'once the chat exists is held', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await pinBob(api, crypto);
    api.listHidden.add('acct_bob');
    final created = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(created?.id, 'conv_1');
    expect(api.leaves['conv_1'], isEmpty);
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.checking)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
  }, skip: skip);

  test(
      'check N2: a stop while the new group is sent leaves nothing to set up '
      'again, and no wait for a confirmed member', () async {
    final store = MemoryLocalStore();
    final (:api, :state, crypto: _, fork: _) = await newChatSetup(store: store);
    // Bob's list is good, but the server has no key package of his.
    api.usedUp.add('dev_bob');
    api.commitGate = Completer<void>();
    unawaited(
      state.startConversation(kind: 'group', memberAccountIds: ['acct_bob']),
    );
    final again = NativeCryptoService(bindings: bindings, localStore: store);
    addTearDown(again.dispose);
    await _until(() => api.commitWaiting);
    // The app starts again from what it had stored.
    await again.activateSession((await store.loadSession())!);
    expect(await again.groupEpoch('conv_1'), isNotNull);
    final setting = NativeCryptoService.newConversationSetting('conv_1');
    expect(await store.loadSetting(setting), isEmpty);
    expect(await again.refreshApprovalHold('conv_1'), isFalse);
    api.commitGate!.complete();
  }, skip: skip);

  test(
      'check N2: setting up a stopped group again keeps waiting for a member '
      'the server hid meanwhile', () async {
    final (:api, :state, crypto: _, fork: _) = await newChatSetup();
    api.listDown.add('acct_bob');
    api.membersUnavailable = true;
    await state.startConversation(
      kind: 'group',
      memberAccountIds: ['acct_bob'],
    );
    api
      ..membersUnavailable = false
      ..hiddenMembers.add('acct_bob');
    await state.refreshConversations();
    await state.loadConversationMembers('conv_1');
    await state.recheckApprovalHold('conv_1');
    api.hiddenMembers.remove('acct_bob');
    await state.loadConversationMembers('conv_1');
    await state.refreshApprovalHoldSummary('conv_1');
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.checking)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
  }, skip: skip);

  test(
      'check N2: a DM request answered with a stopped group opens nothing, and '
      'the group still waits for everyone it was made with', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api
      ..listDown.add('acct_carol')
      ..membersUnavailable = true;
    await state.startConversation(
      kind: 'group',
      memberAccountIds: ['acct_bob', 'acct_carol'],
    );
    api
      ..membersUnavailable = false
      ..answerId = 'conv_1';
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
      memberNames: {'acct_bob': 'Bob'},
    );
    expect(opened, isNull);
    expect(state.error, englishL10n.errorDirectChatSomeoneElse('Bob'));
    expect(await crypto.groupEpoch('conv_1'), isNull);
    final unfinished = await crypto.unfinishedNewConversation('conv_1');
    expect(unfinished?.dm, isFalse);
    expect(unfinished?.accounts, {'acct_bob', 'acct_carol'});

    await state.refreshConversations();
    await state.recheckApprovalHold('conv_1');
    expect(
        state.approvalHoldAccounts('conv_1'),
        contains(
          const ApprovalHoldAccount(
            accountId: 'acct_carol',
            reason: ApprovalHoldReason.checking,
            own: false,
            absent: true,
          ),
        ));
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
  }, skip: skip);

  test(
      'check N2: a stop right after the group was stored leaves nothing to '
      'set up again', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api.listDown.add('acct_bob');
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    // As a stop before the set-up was noted as finished leaves it.
    await crypto.beginNewConversation('conv_1', {'acct_bob'}, dm: true);
    final setting = NativeCryptoService.newConversationSetting('conv_1');
    expect(
      await crypto.localStore.loadSetting(setting),
      contains('"setting_up":true'),
    );
    expect(await crypto.refreshApprovalHold('conv_1'), isTrue);
    expect(
      await crypto.localStore.loadSetting(setting),
      allOf(contains('acct_bob'), contains('"setting_up":false')),
    );
  }, skip: skip);

  for (final known in [true, false]) {
    test(
        'check A: a lost answer to "create chat" is made good by the next '
        'try (${known ? 'known' : 'first-time'} contact)', () async {
      final (:api, :state, :crypto, fork: _) = await newChatSetup();
      if (known) await pinBob(api, crypto);
      await loseChat(api, state);
      final again = await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
      );
      expect(state.error, isNull);
      expect(again?.id, 'conv_1');
      expect(api.chats, hasLength(1));
      expect(api.leaves['conv_1'], {'dev_bob'});
      expect(state.approvalHoldAccounts('conv_1'), isEmpty);
      expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);

      // Set up once: a later try only opens it.
      await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
      );
      expect(api.bundles, hasLength(1));
    }, skip: skip);
  }

  test('check A: a lost answer is made good before the app lists the chat',
      () async {
    final (:api, :state, crypto: _, fork: _) = await newChatSetup();
    api.loseCreate = true;
    for (final expected in [isNull, isNotNull]) {
      expect(
        await state.startConversation(
          kind: 'dm',
          memberAccountIds: ['acct_bob'],
        ),
        expected,
      );
    }
    expect(api.leaves['conv_1'], {'dev_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check A: an already broken chat says so, does nothing by itself, and '
      'is repaired from inside when asked', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    await state.refreshApprovalHoldSummary('conv_1');
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.notSetUp)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    expect(state.errorFor(Ops.send), englishL10n.chatHoldNotSetUp);

    // Opening it, a catch-up, "Check again": nobody asked for a repair.
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    await state.recheckApprovalHold('conv_1');
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(api.claims, isEmpty);
    expect(api.bundles, isEmpty);
    expect(await crypto.groupEpoch('conv_1'), isNull);

    await state.finishChatSetup('conv_1');
    expect(state.errorFor(Ops.send), isNull);
    expect(api.leaves['conv_1'], {'dev_bob'});
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
    await state.finishChatSetup('conv_1');
    expect(api.bundles, hasLength(1));
  }, skip: skip);

  test('check A: the contact may finish a chat the other person started',
      () async {
    final (:api, :state, crypto: _, fork: _) = await newChatSetup();
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm'
      ..madeByPeer.add('conv_1');
    await state.refreshConversations();
    final conversation = state.existingDmWith('acct_bob')!;
    // Not before the person has accepted the chat.
    expect(state.requestBucket(conversation), RequestBucket.request);
    await state.finishChatSetup('conv_1');
    expect(api.claims, isEmpty);

    expect(await state.acceptMessageRequest('conv_1'), isTrue);
    await state.finishChatSetup('conv_1');
    expect(api.leaves['conv_1'], {'dev_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check A: a chat set up on another device is left alone, held, and '
      'joined through its invitation', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api.setUpElsewhere.add('conv_1');
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(opened?.id, 'conv_1');
    expect(state.error, isNull);
    expect(state.errorFor(Ops.send), isNull);
    expect(api.bundles, isEmpty);
    expect(await crypto.groupEpoch('conv_1'), isNull);
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.elsewhere)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    expect(
      state.errorFor(Ops.send),
      englishL10n.errorConversationApprovalHeld,
    );
    // Asked again: the server is asked again, and nothing else happens.
    await state.recheckApprovalHold('conv_1');
    expect(api.bundles, isEmpty);
    expect(await crypto.groupEpoch('conv_1'), isNull);

    await crypto.processMlsMessage(await invitation(crypto));
    await state.refreshApprovalHoldSummary('conv_1');
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  for (final withUs in [false, true]) {
    test(
        'check A: the slower of two devices, which the other one '
        '${withUs ? 'added' : 'did not add'}, gives its half up and joins '
        'the other', () async {
      final (:api, :state, :crypto, fork: _) = await newChatSetup();
      await loseChat(api, state);
      api.beatenWithUs = withUs;
      await state.finishChatSetup('conv_1');
      expect(await crypto.groupEpoch('conv_1'), isNull);
      expect(await crypto.localStore.pendingMlsMessages(), isEmpty);
      expect(await crypto.localStore.loadApprovalLeaves('conv_1'), isEmpty);
      expect(api.bundles, isEmpty);
      await state.refreshApprovalHoldSummary('conv_1');
      expect(
        state.approvalHoldAccounts('conv_1'),
        [bobMissing(ApprovalHoldReason.elsewhere)],
      );
      expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);

      // Asked again, in the chat and by starting it: a device that was added
      // only waits, and spends none of the contact's key packages.
      final claims = api.claims.length;
      await state.recheckApprovalHold('conv_1');
      await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
      );
      if (withUs) expect(api.claims, hasLength(claims));
      expect(state.error, isNull);
      expect(state.errorFor(Ops.send), isNull);
      expect(await crypto.groupEpoch('conv_1'), isNull);
      expect(
        state.approvalHoldAccounts('conv_1'),
        [bobMissing(ApprovalHoldReason.elsewhere)],
      );

      await crypto.processMlsMessage(await invitation(crypto));
      expect(await devicesIn(crypto), {_own, 'dev_bob'});
      expect(await crypto.refreshApprovalHold('conv_1'), isFalse);
      expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
    }, skip: skip);
  }

  test(
      'check A: an invitation that arrives before the refusal is joined, and '
      'the late refusal changes nothing', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api
      ..commitGate = Completer<void>()
      ..beatenWithUs = true;
    final asked = state.finishChatSetup('conv_1');
    await _until(() => api.commitWaiting);
    expect((await crypto.groupEpoch('conv_1'))?.epoch, 0);

    await crypto.processMlsMessage(await invitation(crypto));
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    expect(await crypto.localStore.pendingMlsMessages(), isEmpty);

    api.commitGate!.complete();
    await asked;
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    expect((await crypto.groupEpoch('conv_1'))?.pending, isFalse);
    await state.refreshApprovalHoldSummary('conv_1');
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check A: a half set-up with nobody to add, which the server takes as '
      'known, still makes way for the invitation', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api.usedUp.add('dev_bob');
    await state.finishChatSetup('conv_1');
    expect(api.bundles.single.hasCommit, isFalse);
    expect(await devicesIn(crypto), {_own});
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.joining)],
    );
    await crypto.processMlsMessage(await invitation(crypto));
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  // The group a lying server, or someone it works with, offers instead.
  for (final (who, account, device) in [
    ('a device its list does not name', 'acct_bob', 'dev_server'),
    ('another person', 'acct_mallory', 'dev_mallory'),
  ]) {
    for (final first in ['taken', 'refused', 'denied', 'empty']) {
      test(
          'check A: an invitation by $who does not cost this device its own '
          'group (${switch (first) {
            'taken' => 'first commit under way',
            'refused' => 'first commit refused later',
            'denied' => 'and the server then denies having added it',
            _ => 'nobody in it yet',
          }})', () async {
        final (:api, :state, :crypto, fork: _) = await newChatSetup();
        final underWay = first != 'empty';
        if (!underWay) api.usedUp.add('dev_bob');
        if (first == 'refused') api.beatenWithUs = true;
        if (first == 'denied') api.beatenWithUs = false;
        final forger = bindings.createDevice(account, device);
        addTearDown(forger.close);
        if (account == 'acct_mallory') {
          api.others[account] = [
            forger.signDeviceList(
              DeviceListBody(
                accountId: idBytes(account),
                version: 1,
                prevHash: DeviceListBody.zeroHash,
                createdAtMs: 1,
                change: DeviceListChange.genesis,
                entries: [
                  DeviceListPair(idBytes(device), forger.signingPublicKey()),
                ],
              ),
              idBytes(device),
            ),
          ];
          api.sharedBefore.add(account);
          api.extraMembers['conv_1'] = [account];
        }
        if (underWay) api.commitGate = Completer<void>();
        final started = state.startConversation(
          kind: 'dm',
          memberAccountIds: ['acct_bob'],
        );
        if (underWay) {
          await _until(() => api.commitWaiting);
        } else {
          await started;
        }
        final package =
            (await crypto.createReplenishmentKeyPackages(count: 1)).single;
        forger.createGroup('conv_1');
        await crypto.processMlsMessage(
          MlsMessage(
            id: 'mls_10',
            conversationId: 'conv_1',
            senderAccountId: account,
            senderDeviceId: device,
            kind: 'welcome',
            payload:
                forger.addMember('conv_1', package, _account, _own).welcome,
            idempotencyKey: 'forged:10',
            syncEventId: 10,
            createdAt: DateTime.now().toUtc(),
            recipientDeviceId: _own,
          ),
        );
        // Its own group stays, and sync moved past the invitation.
        expect(await crypto.localStore.loadSyncCursor(), 10);
        expect(await devicesIn(crypto), {_own});
        expect(await crypto.waitingAccounts('conv_1'), {'acct_bob'});
        // The chat works, so nothing in it says to ask to be added again.
        expect(await crypto.localStore.loadMessages('conv_1'), isEmpty);
        if (!underWay) return;
        api.commitGate!.complete();
        await started;
        // A sync pass may be the one sending it, and is not waited for.
        for (var i = 0;
            i < 200 &&
                (await crypto.localStore.pendingMlsMessages()).isNotEmpty;
            i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
        if (first == 'refused' || first == 'denied') {
          // Never the other person's group. One of the contact's account is
          // what the server could always offer: joined and held, as when
          // the refusal comes first.
          expect(
            await devicesIn(crypto),
            account == 'acct_bob' && first == 'refused'
                ? {_own, device}
                : isNull,
          );
          expect(await crypto.refreshApprovalHold('conv_1'), isTrue);
          expect(await crypto.waitingAccounts('conv_1'), {'acct_bob'});
          expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
          return;
        }
        expect(api.bundles, hasLength(1));
        expect(await devicesIn(crypto), {_own, 'dev_bob'});
        expect(api.leaves['conv_1'], {'dev_bob'});
        expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
        // Nothing of the invitation is kept once its own set-up was taken.
        await crypto.refreshApprovalHold('conv_1');
        expect(
          await crypto.localStore.loadSetting(
            NativeCryptoService.newConversationSetting('conv_1'),
          ),
          isEmpty,
        );
      }, skip: skip);
    }
  }

  for (final restarted in [false, true]) {
    test(
        'check A: the real invitation, to a group with a device of the '
        'contact this one has not seen approved, is kept until the refusal '
        'and then joined under the hold'
        '${restarted ? ', also after a restart' : ''}', () async {
      final (:api, :state, :crypto, :fork) = await newChatSetup();
      await loseChat(api, state);
      // Bob links a second device just after this one read his list.
      final two = bindings.createDevice('acct_bob', 'dev_two');
      addTearDown(two.close);
      final linked = bobDevice.signDeviceList(
        DeviceListBody(
          accountId: idBytes('acct_bob'),
          version: 2,
          prevHash: bindings
              .checkDeviceListStep(
                expectedAccountId: idBytes('acct_bob'),
                statement: fork.genesis,
              )
              .listHash,
          createdAtMs: 2,
          change: DeviceListChange.add,
          entries: [
            DeviceListPair(idBytes('dev_bob'), bobDevice.signingPublicKey()),
            DeviceListPair(idBytes('dev_two'), two.signingPublicKey()),
          ],
        ),
        idBytes('dev_bob'),
      );
      api
        ..commitGate = Completer<void>()
        ..beatenWithUs = true;
      final asked = state.finishChatSetup('conv_1');
      await _until(() => api.commitWaiting);
      api.others['acct_bob'] = [fork.genesis, linked];
      api.listDown.add('acct_bob');
      final package =
          (await crypto.createReplenishmentKeyPackages(count: 1)).single;
      bobDevice
        ..createGroup('conv_1')
        ..addMember('conv_1', two.createKeyPackage(), 'acct_bob', 'dev_two');
      await crypto.processMlsMessage(
        MlsMessage(
          id: 'mls_10',
          conversationId: 'conv_1',
          senderAccountId: 'acct_bob',
          senderDeviceId: 'dev_bob',
          kind: 'welcome',
          payload:
              bobDevice.addMember('conv_1', package, _account, _own).welcome,
          idempotencyKey: 'bob:10',
          syncEventId: 10,
          createdAt: DateTime.now().toUtc(),
          recipientDeviceId: _own,
        ),
      );
      expect(await devicesIn(crypto), {_own});
      expect(await crypto.localStore.loadMessages('conv_1'), isEmpty);

      var app = state;
      var service = crypto;
      if (restarted) {
        // The app stopped before the answer came: the next one asks again.
        api.commitGate = null;
        service = NativeCryptoService(
          bindings: bindings,
          localStore: crypto.localStore,
        );
        app = _state(api, service);
        addTearDown(app.dispose);
        await app.tryRestoreSession();
        await app.refreshConversations();
      } else {
        api.commitGate!.complete();
        await asked;
      }
      for (var i = 0;
          i < 200 && (await crypto.localStore.pendingMlsMessages()).isNotEmpty;
          i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      // Joined, and held: nothing goes to the device nobody approved yet.
      expect(await crypto.localStore.pendingMlsMessages(), isEmpty);
      expect(await devicesIn(service), {_own, 'dev_bob', 'dev_two'});
      expect(await service.refreshApprovalHold('conv_1'), isTrue);
      expect(await app.sendMessageTo('conv_1', 'hello'), isFalse);
      await app.refreshApprovalHoldSummary('conv_1');
      expect(
        app.approvalHoldAccounts('conv_1').single.reason,
        isNot(ApprovalHoldReason.elsewhere),
      );

      api.listDown.clear();
      await app.recheckApprovalHold('conv_1');
      expect(app.approvalHoldAccounts('conv_1'), isEmpty);
      expect(await app.sendMessageTo('conv_1', 'hello'), isTrue);
    }, skip: skip);
  }

  test(
      'check A: an invitation already waiting on the server is joined, not '
      'raced', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api
      ..addedElsewhere.add('conv_1')
      ..welcomes.add(await invitation(crypto));
    await state.finishChatSetup('conv_1');
    expect(state.errorFor(Ops.send), isNull);
    expect(api.claims, isEmpty);
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check A: an invitation this device cannot open does not cost it its '
      'own set-up', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api.usedUp.add('dev_bob');
    await state.finishChatSetup('conv_1');
    final real = await invitation(crypto);
    // Made for a key package this device never had.
    final other = bindings.createDevice(_account, _own);
    addTearDown(other.close);
    final server = bindings.createDevice('acct_bob', 'dev_bob');
    addTearDown(server.close);
    server.createGroup('conv_1');
    await crypto.processMlsMessage(
      MlsMessage(
        id: 'mls_9',
        conversationId: 'conv_1',
        senderAccountId: 'acct_bob',
        senderDeviceId: 'dev_bob',
        kind: 'welcome',
        payload: server
            .addMember('conv_1', other.createKeyPackage(), _account, _own)
            .welcome,
        idempotencyKey: 'bob:9',
        syncEventId: 9,
        createdAt: DateTime.now().toUtc(),
        recipientDeviceId: _own,
      ),
    );
    expect(await devicesIn(crypto), {_own});
    expect(await crypto.waitingAccounts('conv_1'), {'acct_bob'});
    await crypto.processMlsMessage(real);
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
  }, skip: skip);

  test(
      'check A: a lying server cannot get a chat made again on a device that '
      'is or was in it', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    // No message: the device was in the chat, and nothing else shows it.
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    final bundles = api.bundles.length;
    final claims = api.claims.length;
    Future<void> askAll() async {
      await state.refreshApprovalHoldSummary('conv_1');
      await state.finishChatSetup('conv_1');
      await state.recheckApprovalHold('conv_1');
      await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
      );
      expect(api.bundles, hasLength(bundles));
      expect(api.claims, hasLength(claims));
    }

    // In it: the server says anything, the group stays.
    await askAll();
    expect(await devicesIn(crypto), {_own, 'dev_bob'});

    // Left it: gone for good on this device, whatever else is forgotten.
    await crypto.deleteConversationState('conv_1');
    await crypto.localStore.saveApprovalLeaves(
      const ApprovalLeafChange(
        conversationId: 'conv_1',
        leaves: [],
        replaceAll: true,
      ),
    );
    await askAll();
    expect(await crypto.groupEpoch('conv_1'), isNull);
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);

    // Called new and this account's own, also as a group.
    for (final kind in ['dm', 'group']) {
      api
        ..saysNew = true
        ..answerId = 'conv_1'
        ..kinds['conv_1'] = kind;
      state.conversations = const [];
      await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
      );
      expect(api.bundles, hasLength(bundles), reason: kind);
      expect(api.claims, hasLength(claims), reason: kind);
      expect(await crypto.groupEpoch('conv_1'), isNull, reason: kind);
    }
  }, skip: skip);

  test(
      'check A: a chat with any history here, or an invitation that could '
      'not be opened, was set up once and is not made again', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    final other = bindings.createDevice(_account, _own);
    addTearDown(other.close);
    bobDevice.createGroup('conv_1');
    await crypto.processMlsMessage(
      MlsMessage(
        id: 'mls_9',
        conversationId: 'conv_1',
        senderAccountId: 'acct_bob',
        senderDeviceId: 'dev_bob',
        kind: 'welcome',
        payload: bobDevice
            .addMember('conv_1', other.createKeyPackage(), _account, _own)
            .welcome,
        idempotencyKey: 'bob:9',
        syncEventId: 9,
        createdAt: DateTime.now().toUtc(),
        recipientDeviceId: _own,
      ),
    );
    expect(await crypto.localStore.loadMessages('conv_1'), hasLength(1));
    await state.refreshApprovalHoldSummary('conv_1');
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    await state.finishChatSetup('conv_1');
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(api.claims, isEmpty);
    expect(api.bundles, isEmpty);
    expect(await crypto.groupEpoch('conv_1'), isNull);
  }, skip: skip);

  test(
      'check A: a repaired chat stays held until the contact is in it, '
      'whatever the server says', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api
      ..usedUp.add('dev_bob')
      ..hiddenMembers.add('acct_bob');
    await state.finishChatSetup('conv_1');
    Future<void> held() async {
      expect(await crypto.waitingAccounts('conv_1'), {'acct_bob'});
      expect(await crypto.refreshApprovalHold('conv_1'), isTrue);
      expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    }

    await held();
    // Called a group, or its contact left out: still a DM with Bob.
    api.kinds['conv_1'] = 'group';
    await state.refreshConversations();
    await held();
    api
      ..kinds['conv_1'] = 'dm'
      ..hiddenMembers.clear()
      ..usedUp.clear();
    await state.refreshConversations();
    await state.recheckApprovalHold('conv_1');
    await _until(() => api.leaves['conv_1']?.contains('dev_bob') ?? false);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'check A: a repair adds only the contact and this account, and only '
      'approved devices', () async {
    final (:api, :state, :crypto, :fork) = await newChatSetup();
    // Mallory has a real, validly signed list and a key package.
    final mallory = bindings.createDevice('acct_mallory', 'dev_mallory');
    addTearDown(mallory.close);
    api.others['acct_mallory'] = [
      mallory.signDeviceList(
        DeviceListBody(
          accountId: idBytes('acct_mallory'),
          version: 1,
          prevHash: DeviceListBody.zeroHash,
          createdAtMs: 1,
          change: DeviceListChange.genesis,
          entries: [
            DeviceListPair(idBytes('dev_mallory'), mallory.signingPublicKey()),
          ],
        ),
        idBytes('dev_mallory'),
      ),
    ];
    api.sharedBefore.add('acct_mallory');
    api.packages['dev_mallory'] =
        _packageOf(mallory, 'acct_mallory', 'dev_mallory');
    await loseChat(api, state);
    api.extraMembers['conv_1'] = ['acct_mallory'];
    // Bob's list forked since: none of his devices is approved.
    api.others['acct_bob'] = [fork.genesis, fork.left];
    await pinBob(api, crypto);
    api.others['acct_bob'] = [fork.genesis, fork.right];
    api.sharedBefore.add('acct_bob');
    await state.finishChatSetup('conv_1');
    expect(api.claims.expand((ids) => ids), isEmpty);
    expect(await devicesIn(crypto), {_own});
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.conflict)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
  }, skip: skip);

  test(
      'check A: an invitation of a device that is not approved takes no hold '
      'away', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api.beatenWithUs = false;
    await state.finishChatSetup('conv_1');
    final server = bindings.createDevice('acct_bob', 'dev_server');
    addTearDown(server.close);
    await crypto.processMlsMessage(
      await invitation(crypto, from: server, deviceId: 'dev_server'),
    );
    expect(await crypto.refreshApprovalHold('conv_1'), isTrue);
    expect(await crypto.waitingAccounts('conv_1'), {'acct_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
  }, skip: skip);

  test(
      'check A: a server that denies a set-up it took gains nothing: the '
      'next one, only when asked, is new and held', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api.beatenWithUs = false;
    await state.finishChatSetup('conv_1');
    api.setUpElsewhere.clear();
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(api.bundles, isEmpty, reason: 'nobody asked');
    api.usedUp.add('dev_bob');
    await state.recheckApprovalHold('conv_1');
    expect(api.bundles, hasLength(1));
    expect(await devicesIn(crypto), {_own});
    expect(await crypto.waitingAccounts('conv_1'), {'acct_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
  }, skip: skip);

  test(
      'check A: a request for Bob answered with a chat shown as with someone '
      'else is not set up', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm'
      ..peerShown['conv_1'] = 'acct_carol';
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(api.claims, isEmpty);
    expect(api.bundles, isEmpty);
    expect(await crypto.groupEpoch('conv_1'), isNull);
  }, skip: skip);

  test('check A: a repair that finds no connection can be tried again',
      () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    api.membersUnavailable = true;
    await state.finishChatSetup('conv_1');
    expect(state.errorFor(Ops.send), isNotNull);
    expect(await crypto.groupEpoch('conv_1'), isNull);
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    api.membersUnavailable = false;
    await state.recheckApprovalHold('conv_1');
    expect(api.leaves['conv_1'], {'dev_bob'});
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test('check A: asking twice at once makes one group', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    await loseChat(api, state);
    await Future.wait(<Future<void>>[
      state.finishChatSetup('conv_1'),
      state.startConversation(kind: 'dm', memberAccountIds: ['acct_bob']),
      state.finishChatSetup('conv_1'),
    ]);
    expect(state.error, isNull);
    expect(state.errorFor(Ops.send), isNull);
    expect(api.bundles, hasLength(1));
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
  }, skip: skip);

  test('check A: a group nobody set up is left as it is', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'group';
    await state.refreshConversations();
    await state.refreshApprovalHoldSummary('conv_1');
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    await state.finishChatSetup('conv_1');
    expect(api.claims, isEmpty);
    expect(api.bundles, isEmpty);
    expect(await crypto.groupEpoch('conv_1'), isNull);
  }, skip: skip);

  test('check N2: a deleted chat leaves no record of who it waited for',
      () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api.listDown.add('acct_bob');
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    final setting = NativeCryptoService.newConversationSetting('conv_1');
    expect(await crypto.localStore.loadSetting(setting), contains('acct_bob'));
    await crypto.deleteConversationState('conv_1');
    expect(await crypto.localStore.loadSetting(setting), isEmpty);
  }, skip: skip);

  test(
      'check N1: a group stopped after it was created is held, and Check '
      'again sets it up', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api.membersUnavailable = true;
    final stopped = await state.startConversation(
      kind: 'group',
      memberAccountIds: ['acct_bob'],
    );
    expect(stopped, isNull);
    await state.refreshConversations();
    await state.refreshApprovalHoldSummary('conv_1');
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.checking)],
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    expect(
      state.errorFor(Ops.send),
      englishL10n.errorConversationApprovalHeld,
    );

    api.membersUnavailable = false;
    await state.recheckApprovalHold('conv_1');
    expect(await crypto.groupEpoch('conv_1'), isNotNull);
    expect(api.leaves['conv_1'], {'dev_bob'});
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      'hold banner: one reason per account, the own account apart, a list '
      'not made yet is waiting; Check again reads the lists', () async {
    final (:api, :state) = await holdSetup({
      'acct_bob/dev_ghost': LeafVerdict.unapproved,
      '$_account/dev_ghost': LeafVerdict.unapproved,
      'acct_frank/dev_frank': LeafVerdict.removed,
      'acct_dave/dev_dave': LeafVerdict.checking,
      'acct_erin/dev_erin': LeafVerdict.checking,
    });
    final fork = bobFork();
    api.others['acct_bob'] = [fork.genesis, fork.left];
    api.others['acct_dave'] = <Uint8List>[];
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    final fetches = api.listFetches;
    await state.recheckApprovalHold('conv_1');
    expect(api.listFetches, greaterThan(fetches));
    expect(state.approvalHoldAccounts('conv_1'), const [
      ApprovalHoldAccount(
        accountId: 'acct_bob',
        reason: ApprovalHoldReason.unapproved,
        own: false,
      ),
      ApprovalHoldAccount(
        accountId: _account,
        reason: ApprovalHoldReason.unapproved,
        own: true,
      ),
      ApprovalHoldAccount(
        accountId: 'acct_frank',
        reason: ApprovalHoldReason.removed,
        own: false,
      ),
      ApprovalHoldAccount(
        accountId: 'acct_dave',
        reason: ApprovalHoldReason.waiting,
        own: false,
      ),
      ApprovalHoldAccount(
        accountId: 'acct_erin',
        reason: ApprovalHoldReason.checking,
        own: false,
      ),
    ]);
    // Check again is spaced: a second press at once reads no list.
    final again = api.listFetches;
    await state.recheckApprovalHold('conv_1');
    expect(api.listFetches, again);
  }, skip: skip);

  test(
      'conflict reset: refused for the own account and for a chain the '
      'server made up; a proven branch clears the conflict', () async {
    final (:api, :state) = await holdSetup({
      'acct_bob/dev_ghost': LeafVerdict.unapproved,
    });
    final fork = bobFork();
    api.others['acct_bob'] = [fork.genesis, fork.left];
    await state.recheckApprovalHold('conv_1');
    // The server shows another validly signed version 2 (another chat's
    // Check again reads it): a sticky conflict, shown in every chat.
    api.others['acct_bob'] = [fork.genesis, fork.right];
    await state.recheckApprovalHold('conv_2');
    await state.refreshApprovalHoldSummary('conv_1');
    expect(
      state.approvalHoldAccounts('conv_1').single.reason,
      ApprovalHoldReason.conflict,
    );

    // The own list is its own authority: even a conflict there, with the
    // server serving the pinned branch, is never reset from a chat.
    final own = (await state.localStore.loadDeviceListPin(_account))!;
    await state.localStore.saveDeviceListConflict(
      accountId: _account,
      version: own.version,
      pinnedStatement: own.headStatement,
      otherStatement: const [1, 2, 3],
      recordedAt: 1,
    );
    expect(await state.prepareContactDeviceListTrust(_account), isNull);
    expect(
      (await state.localStore.loadDeviceListPin(_account))!.conflict,
      isTrue,
    );
    // Nor at the commit: a plan for the own account (made past the app,
    // straight on the pins) is refused, and the conflict stays.
    final ownPlan = await DeviceListPins(
      store: state.localStore,
      source: _ApiLists(api),
      verifier: state.cryptoService as NativeCryptoService,
    ).prepareServedBranch(_account);
    expect(await state.trustContactDeviceList(ownPlan), isFalse);
    final ownAfter = (await state.localStore.loadDeviceListPin(_account))!;
    expect(ownAfter.conflict, isTrue);
    expect(ownAfter.headStatement, own.headStatement);
    api.others['acct_bob'] = [fork.madeUp];
    expect(await state.prepareContactDeviceListTrust('acct_bob'), isNull);
    expect(
      state.approvalHoldAccounts('conv_1').single.reason,
      ApprovalHoldReason.conflict,
    );
    final pin = await state.localStore.loadDeviceListPin('acct_bob');
    expect(pin?.conflict, isTrue);

    api.others['acct_bob'] = [fork.genesis, fork.right];
    final plan = (await state.prepareContactDeviceListTrust('acct_bob'))!;
    // dev_three, which the pinned left branch never listed.
    expect(plan.newDevices, 1);
    expect(
      (await state.localStore.loadDeviceListPin('acct_bob'))!.conflict,
      isTrue,
    );
    // What the server shows after the confirmation does not matter: the
    // branch the person was shown is pinned.
    api.others['acct_bob'] = [fork.madeUp];
    expect(await state.trustContactDeviceList(plan), isTrue);
    final trusted = await state.localStore.loadDeviceListPin('acct_bob');
    expect(trusted?.conflict, isFalse);
    expect(trusted?.headStatement, fork.right);
    // The stored leaf is still not on the list: held, no longer a conflict.
    for (final conversation in ['conv_1', 'conv_2']) {
      expect(
        state.approvalHoldAccounts(conversation).single.reason,
        ApprovalHoldReason.unapproved,
      );
    }
  }, skip: skip);

  test(
      'a send the approval hold refuses shows the hold banner at once, '
      'without a sync pass', () async {
    final api = _DiscoveryApi(bindings);
    final crypto = NativeCryptoService(
      bindings: bindings,
      localStore: MemoryLocalStore(),
    );
    final state = _state(api, crypto);
    addTearDown(state.dispose);
    await state.createOwner(_origin, 'owner', 'password', 'setup');
    await _addSignedPhone(bindings, api, crypto);
    final created = await state.startConversation(kind: 'group');
    expect(created?.id, 'conv_discovery');
    // The own list forks (a sticky conflict): every own leaf is held.
    final own = (await crypto.localStore.loadDeviceListPin(_account))!;
    await crypto.localStore.saveDeviceListConflict(
      accountId: _account,
      version: own.version,
      pinnedStatement: own.headStatement,
      otherStatement: const [1, 2, 3],
      recordedAt: 1,
    );
    // Let any background pass settle: the banner must not come from one.
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(state.approvalHoldAccounts('conv_discovery'), isEmpty);
    final bundles = api.bundles.length;

    expect(await state.sendMessageTo('conv_discovery', 'hello'), isFalse);
    expect(state.pendingOutbox, isEmpty);
    expect(api.bundles, hasLength(bundles));
    expect(
      state.errorFor(Ops.send),
      englishL10n.errorConversationApprovalHeld,
    );
    await _until(
      () => state.approvalHoldAccounts('conv_discovery').isNotEmpty,
    );
    expect(state.approvalHoldAccounts('conv_discovery'), const [
      ApprovalHoldAccount(
        accountId: _account,
        reason: ApprovalHoldReason.conflict,
        own: true,
      ),
    ]);
  }, skip: skip);

  testWidgets('hold banners: wording, Check again, and trusting a list',
      (tester) async {
    late AppState state;
    late _ListApi api;
    late ({
      Uint8List genesis,
      Uint8List left,
      Uint8List right,
      Uint8List madeUp
    }) fork;
    await tester.runAsync(() async {
      final setup = await holdSetup({
        'acct_bob/dev_ghost': LeafVerdict.unapproved,
        '$_account/dev_ghost': LeafVerdict.unapproved,
        'acct_frank/dev_frank': LeafVerdict.removed,
      });
      state = setup.state;
      api = setup.api;
      fork = bobFork();
      api.others['acct_bob'] = [fork.genesis, fork.left];
      await state.recheckApprovalHold('conv_1');
      api.others['acct_bob'] = [fork.genesis, fork.right];
      await state.recheckApprovalHold('conv_2');
      await state.refreshApprovalHoldSummary('conv_1');
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (context, _) => ApprovalHoldBanners(
              state: state,
              conversationId: 'conv_1',
              memberName: (account) => account == 'acct_bob' ? 'Bob' : 'Frank',
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.text(englishL10n.chatHoldConflict('Bob')), findsOneWidget);
    expect(find.text(englishL10n.chatHoldOwnUnapproved), findsOneWidget);
    expect(find.text(englishL10n.chatHoldRemoved('Frank')), findsOneWidget);
    // Check again for the others, the safety number and trust for Bob.
    expect(find.text(englishL10n.chatHoldCheckAgain), findsNWidgets(2));
    expect(find.text(englishL10n.chatHoldCompare), findsOneWidget);

    // Trusting needs the warning to be confirmed; cancel changes nothing.
    // The branch is read first, and the warning says what it approves.
    await tester.tap(find.text(englishL10n.chatHoldTrust));
    await pumpUntil(
      tester,
      () =>
          find.text(englishL10n.chatHoldTrustBody('Bob')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(
      find.text(englishL10n.chatHoldTrustNewDevices('Bob', 1)),
      findsOneWidget,
    );
    await tester.tap(find.text(englishL10n.commonCancel));
    await tester.pumpAndSettle();
    expect(find.text(englishL10n.chatHoldConflict('Bob')), findsOneWidget);

    // A made-up chain is refused before any warning, and said so.
    api.others['acct_bob'] = [fork.madeUp];
    await tester.tap(find.text(englishL10n.chatHoldTrust));
    await pumpUntil(
      tester,
      () => find.text(englishL10n.chatHoldTrustRefused).evaluate().isNotEmpty,
    );
    expect(find.text(englishL10n.chatHoldTrustRefused), findsOneWidget);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.text(englishL10n.chatHoldConflict('Bob')), findsOneWidget);

    // The proven branch is taken.
    api.others['acct_bob'] = [fork.genesis, fork.left];
    await tester.tap(find.text(englishL10n.chatHoldTrust));
    await pumpUntil(
      tester,
      () => find
          .text(englishL10n.chatHoldTrustNewDevices('Bob', 0))
          .evaluate()
          .isNotEmpty,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('l1-hold-trust-confirm')));
    await pumpUntil(
      tester,
      () => find.text(englishL10n.chatHoldTrusted('Bob')).evaluate().isNotEmpty,
    );
    expect(find.text(englishL10n.chatHoldTrusted('Bob')), findsOneWidget);
    expect(find.text(englishL10n.chatHoldUnapproved('Bob')), findsOneWidget);
  }, skip: skip != false);

  testWidgets(
      'check N2: the banner of a contact who has no device in the chat names '
      'them, and offers no safety number to compare', (tester) async {
    late AppState state;
    await tester.runAsync(() async {
      final setup = await newChatSetup();
      state = setup.state;
      setup.api.others['acct_bob'] = [setup.fork.genesis, setup.fork.left];
      await pinBob(setup.api, setup.crypto);
      setup.api
        ..others['acct_bob'] = [setup.fork.genesis, setup.fork.right]
        ..sharedBefore.add('acct_bob');
      await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
      );
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ApprovalHoldBanners(
            state: state,
            conversationId: 'conv_1',
            memberName: (_) => 'Bob',
          ),
        ),
      ),
    );
    expect(find.text(englishL10n.chatHoldConflict('Bob')), findsOneWidget);
    expect(find.text(englishL10n.chatHoldTrust), findsOneWidget);
    // The number would cover this device alone.
    expect(find.text(englishL10n.chatHoldCompare), findsNothing);
    // Nor does the warning speak of numbers or of devices in the chat.
    await tester.tap(find.text(englishL10n.chatHoldTrust));
    await pumpUntil(
      tester,
      () => find.text(englishL10n.chatHoldTrustConfirm).evaluate().isNotEmpty,
    );
    expect(find.textContaining('safety numbers'), findsNothing);
    expect(find.textContaining('devices in this chat'), findsNothing);
    await tester.tap(find.text(englishL10n.commonCancel));
    await tester.pumpAndSettle();
    await tester.pumpWidget(const SizedBox());
  }, skip: skip != false);

  testWidgets('check A: the banner of a chat nobody set up offers to finish it',
      (tester) async {
    late AppState state;
    late _SharedChatApi api;
    await tester.runAsync(() async {
      final setup = await newChatSetup();
      state = setup.state;
      api = setup.api;
      await loseChat(api, state);
      await state.refreshApprovalHoldSummary('conv_1');
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: state,
            builder: (_, __) => ApprovalHoldBanners(
              state: state,
              conversationId: 'conv_1',
              memberName: (_) => 'Bob',
            ),
          ),
        ),
      ),
    );
    expect(find.text(englishL10n.chatHoldNotSetUp), findsOneWidget);
    expect(find.text(englishL10n.chatHoldCheckAgain), findsNothing);
    // Another device was first.
    api.setUpElsewhere.add('conv_1');
    await tester.tap(find.text(englishL10n.chatHoldFinishSetUp));
    await pumpUntil(
      tester,
      () => find.text(englishL10n.chatHoldElsewhere).evaluate().isNotEmpty,
    );
    expect(find.text(englishL10n.chatHoldNotSetUp), findsNothing);
    expect(find.text(englishL10n.chatHoldFinishSetUp), findsNothing);
    // It was not: checking again sets the chat up, and the notice goes.
    api.setUpElsewhere.clear();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.tap(find.text(englishL10n.chatHoldCheckAgain));
    await pumpUntil(
      tester,
      () => find.byType(MaterialBanner).evaluate().isEmpty,
    );
    expect(api.leaves['conv_1'], {'dev_bob'});
    await tester.pumpWidget(const SizedBox());
  }, skip: skip != false);

  // --------------------------------------------------------------------------
  // The right person (2026-12-22): a direct chat is with whom this device can
  // tell it is, and only with them, whatever the server says.

  /// Gives [accountId] one device with a good list and a key package, which
  /// this account can read as from a group they share.
  NativeCryptoDevice personWithDevice(
    _SharedChatApi api,
    String accountId,
    String deviceId,
  ) {
    final device = bindings.createDevice(accountId, deviceId);
    addTearDown(device.close);
    api.others[accountId] = [
      device.signDeviceList(
        DeviceListBody(
          accountId: idBytes(accountId),
          version: 1,
          prevHash: DeviceListBody.zeroHash,
          createdAtMs: 1,
          change: DeviceListChange.genesis,
          entries: [
            DeviceListPair(idBytes(deviceId), device.signingPublicKey()),
          ],
        ),
        idBytes(deviceId),
      ),
    ];
    api.sharedBefore.add(accountId);
    api.packages[deviceId] = _packageOf(device, accountId, deviceId);
    return device;
  }

  /// A DM with Bob, set up from here, and Carol, whom the app can add.
  Future<
      ({
        _SharedChatApi api,
        AppState state,
        NativeCryptoService crypto,
        NativeCryptoDevice carol,
      })> chatWithBob({LocalStore? store}) async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup(store: store);
    final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
      memberNames: {'acct_bob': 'Bob'},
    );
    expect(opened?.id, 'conv_1');
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    return (api: api, state: state, crypto: crypto, carol: carol);
  }

  // Only an account's own devices are told of a new list version. The others
  // hear of a revoked device, a retired bot's too, through its groups.
  test('a revoked device of a contact has their list read at once', () async {
    final store = MemoryLocalStore();
    final (:api, :state, crypto: _, :fork) = await newChatSetup(store: store);
    api.others['acct_bob'] = [fork.genesis];
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
      memberNames: {'acct_bob': 'Bob'},
    );
    expect(opened, isNotNull);
    Future<int?> pinned() async =>
        (await store.loadDeviceListPin('acct_bob'))?.version;
    expect(await pinned(), 1);

    api.others['acct_bob'] = [fork.genesis, fork.left];
    await _catchUp(state);
    expect(await pinned(), 1, reason: 'nothing says that it changed');
    SyncEvent revoked(int id, Object? account) => SyncEvent(
          id: id,
          type: 'mls.revocation.pending',
          conversationId: opened!.id,
          payload: {'account_id': account, 'device_id': 'dev_gone'},
          createdAt: DateTime.utc(2026, 12, 28),
        );
    // A name that is none, and a list that cannot be read, stop nothing.
    api.events
      ..add(revoked(9001, 7))
      ..add(revoked(9002, 'acct_unknown'))
      ..add(revoked(9003, 'acct_bob'))
      ..add(revoked(9004, 'acct_bob'));
    await _catchUp(state);
    expect(await pinned(), 2);
    expect(await store.loadSyncCursor(), 9004);
  }, skip: skip);

  test('a revoked device seen in the background has the list read on resume',
      () async {
    final store = MemoryLocalStore();
    final (:api, :state, crypto: _, :fork) = await newChatSetup(store: store);
    api.others['acct_bob'] = [fork.genesis];
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
      memberNames: {'acct_bob': 'Bob'},
    );
    await _catchUp(state);
    Future<int?> pinned() async =>
        (await store.loadDeviceListPin('acct_bob'))?.version;
    expect(await pinned(), 1);
    api.others['acct_bob'] = [fork.genesis, fork.left];
    api.events.add(
      SyncEvent(
        id: 9001,
        type: 'mls.revocation.pending',
        conversationId: opened!.id,
        payload: {'account_id': 'acct_bob', 'device_id': 'dev_gone'},
        createdAt: DateTime.utc(2026, 12, 28),
      ),
    );
    state.handleAppLifecycleState(AppLifecycleState.detached);
    await BackgroundWakeRunner(
      profile: 'demo',
      bridge: _WakeBridge(),
      restoreExisting: state.restoreForBackgroundWake,
      catchUp: state.catchUpForBackgroundWake,
      mayStart: () => !state.foregroundActive,
    ).run(
      WakePermit(
        permit: 'permit-1',
        profile: 'demo',
        wakeGeneration: 1,
        budgetMs: 20000,
        deadlineEpochMs: DateTime.now().millisecondsSinceEpoch + 20000,
      ),
    );
    expect(await store.loadSyncCursor(), 9001);
    expect(await pinned(), 1, reason: 'a background pass asks for no lists');
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    for (var i = 0; i < 300 && await pinned() != 2; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(await pinned(), 2);
  }, skip: skip);

  Future<Conversation?> askForCarol(AppState state) => state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_carol'],
        memberNames: {'acct_carol': 'Carol'},
      );

  test(
      'right person: asking for Carol never opens the chat with Bob, whatever '
      'the server answers', () async {
    for (final shownAsCarol in [false, true]) {
      for (final asNew in [false, true]) {
        final (:api, :state, :crypto, carol: _) = await chatWithBob();
        state.selectedConversationId = null;
        final bundles = api.bundles.length;
        final claims = api.claims.length;
        api
          ..answerId = 'conv_1'
          ..saysNew = asNew;
        if (shownAsCarol) api.peerShown['conv_1'] = 'acct_carol';

        final opened = await askForCarol(state);
        expect(opened, isNull);
        expect(state.error, contains('Carol'));
        expect(state.selectedConversationId, isNull);
        expect(state.conversations.single.peerAccountId, 'acct_bob');
        expect(state.existingDmWith('acct_carol'), isNull);
        expect(api.bundles, hasLength(bundles));
        expect(api.claims, hasLength(claims));
        expect(await devicesIn(crypto), {_own, 'dev_bob'});

        // The chat with Bob is as it was.
        final bob = await state.startConversation(
          kind: 'dm',
          memberAccountIds: ['acct_bob'],
        );
        expect(bob?.id, 'conv_1');
        expect(state.error, isNull);
        expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
      }
    }
  }, skip: skip);

  test(
      'right person: a listed chat keeps its person when the server names '
      'another later', () async {
    final store = MemoryLocalStore();
    final (:api, :state, :crypto, carol: _) = await chatWithBob(store: store);
    api.peerShown['conv_1'] = 'acct_carol';
    await state.refreshConversations();
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    expect(state.existingDmWith('acct_carol'), isNull);
    expect(state.existingDmWith('acct_bob')?.id, 'conv_1');

    // Asking for Carol finds no chat of hers here, and the server's answer
    // is Bob's chat again.
    api.answerId = 'conv_1';
    expect(await askForCarol(state), isNull);
    expect(state.conversations.single.peerAccountId, 'acct_bob');

    // Nor when the server calls it a group with a name of its choice.
    api.kinds['conv_1'] = 'group';
    await state.refreshConversations();
    expect(state.conversations.single.isDm, isTrue);
    expect(state.conversations.single.title, isNull);
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
  }, skip: skip);

  test(
      'right person: a third person the server lists in a direct chat never '
      'gets a device added', () async {
    for (final reported in [false, true]) {
      final (:api, :state, :crypto, carol: _) = await chatWithBob();
      state
        ..reconcileFallback = Duration.zero
        ..l1JoinAuditInterval = Duration.zero;
      api.claims.clear();
      api.extraMembers['conv_1'] = ['acct_carol'];
      api.reportsExtra = reported;
      for (var i = 0; i < 3; i++) {
        api.events.add(
          SyncEvent(
            id: 20 + i,
            type: 'membership.updated',
            accountId: 'acct_carol',
            conversationId: 'conv_1',
            payload: const {'conversation_id': 'conv_1', 'role': 'member'},
            createdAt: DateTime.now().toUtc(),
          ),
        );
        await _catchUp(state);
      }
      expect(await devicesIn(crypto), {_own, 'dev_bob'});
      expect(api.leaves['conv_1'], {'dev_bob'});
      expect(api.claims, isEmpty, reason: 'no key package of hers is spent');
      expect(state.incompleteJoinAccounts('conv_1', now: DateTime.utc(2100)),
          isEmpty);
      expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
    }
  }, skip: skip);

  /// A chat the server lists as with Bob whose group Carol set up, with this
  /// device in it.
  Future<
      ({
        _SharedChatApi api,
        AppState state,
        NativeCryptoService crypto,
        MlsMessage welcome,
      })> carolsChatShownAsBob() async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
    api
      ..chats['conv_1'] = ['acct_carol']
      ..kinds['conv_1'] = 'dm'
      ..madeByPeer.add('conv_1')
      ..peerShown['conv_1'] = 'acct_bob';
    await state.refreshConversations();
    // With no group here there is nothing to tell it by yet.
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    final welcome = await invitation(
      crypto,
      from: carol,
      accountId: 'acct_carol',
      deviceId: 'dev_carol',
    );
    return (api: api, state: state, crypto: crypto, welcome: welcome);
  }

  test(
      'right person: an invitation shows who a chat is with, whatever the '
      'server listed', () async {
    final (:api, :state, :crypto, :welcome) = await carolsChatShownAsBob();
    api.welcomes.add(welcome);
    await _catchUp(state);
    expect(await devicesIn(crypto), {_own, 'dev_carol'});
    expect(state.conversations.single.peerAccountId, 'acct_carol');
    expect(state.existingDmWith('acct_bob'), isNull);
    await state.refreshConversations();
    expect(state.conversations.single.peerAccountId, 'acct_carol');

    // It was shown with Bob: nothing is sent until it was opened again, and
    // Carol is not accepted by trying.
    expect(state.isMessageRequest(state.conversations.single), isTrue);
    expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
    expect(state.errorFor(Ops.send), englishL10n.errorDirectChatPerson);
    expect(state.isMessageRequest(state.conversations.single), isTrue);

    // Asking for Bob does not open it either.
    api.answerId = 'conv_1';
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
      memberNames: {'acct_bob': 'Bob'},
    );
    expect(opened, isNull);
    expect(state.error, englishL10n.errorDirectChatSomeoneElse('Bob'));
    expect(state.isMessageRequest(state.conversations.single), isTrue);

    // Opened under Carol's name it is a chat with Carol.
    state.selectConversation('conv_1');
    expect(await state.acceptMessageRequest('conv_1'), isTrue);
    expect(await state.sendMessageTo('conv_1', 'for Carol'), isTrue);
  }, skip: skip);

  test(
      'right person: a message written to Bob is not encrypted once the group '
      'turns out to be with Carol', () async {
    final (:api, :state, :crypto, :welcome) = await carolsChatShownAsBob();
    state.selectConversation('conv_1');
    // The chat is open under Bob's name when the invitation is applied.
    await crypto.processMlsMessage(welcome);
    expect(state.conversations.single.peerAccountId, 'acct_carol');
    expect(await crypto.groupEpoch('conv_1'), isNotNull);
    expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
    expect(state.errorFor(Ops.send), englishL10n.errorDirectChatPerson);
    expect(state.pendingOutbox, isEmpty);
    expect(state.conversations.single.peerAccountId, 'acct_carol');
    // The next try does not go through under the new name by itself.
    expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
    expect(state.pendingOutbox, isEmpty);
    await expectLater(
      crypto.encryptPayload(
        'conv_1',
        AppPayloadType.text,
        const <String, Object?>{'text': 'for Bob'},
      ),
      throwsA(isA<DirectChatPersonException>()),
    );
    expect(api.claims, isEmpty);
  }, skip: skip);

  test(
      'right person: a chat asked for with Bob whose group turns out to be '
      'with Carol is held', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
    api.setUpElsewhere.add('conv_1');
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    expect(opened?.id, 'conv_1');
    expect(
      state.approvalHoldAccounts('conv_1'),
      [bobMissing(ApprovalHoldReason.elsewhere)],
    );
    api
      ..chats['conv_1'] = ['acct_carol']
      ..welcomes.add(
        await invitation(
          crypto,
          from: carol,
          accountId: 'acct_carol',
          deviceId: 'dev_carol',
        ),
      );
    await _catchUp(state);
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    expect(
      state.approvalHoldAccounts('conv_1'),
      contains(
        const ApprovalHoldAccount(
          accountId: 'acct_carol',
          reason: ApprovalHoldReason.outsider,
          own: false,
        ),
      ),
    );
    expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
    expect(state.pendingOutbox, isEmpty);
    // Nor is it Carol's to open.
    expect(await askForCarol(state), isNull);
  }, skip: skip);

  /// A chat with Bob to which his device added Carol.
  Future<({AppState state, NativeCryptoService crypto})>
      carolAddedByBob() async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm'
      ..madeByPeer.add('conv_1')
      ..welcomes.add(await invitation(crypto));
    await state.refreshConversations();
    await _catchUp(state);
    await state.acceptMessageRequest('conv_1');
    expect(state.approvalHoldAccounts('conv_1'), isEmpty);
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);

    final added = bobDevice.addMember(
      'conv_1',
      carol.createKeyPackage(),
      'acct_carol',
      'dev_carol',
    );
    api
      ..extraMembers['conv_1'] = ['acct_carol']
      ..welcomes.add(
        MlsMessage(
          id: 'mls_11',
          conversationId: 'conv_1',
          senderAccountId: 'acct_bob',
          senderDeviceId: 'dev_bob',
          kind: 'commit',
          payload: added.commit,
          idempotencyKey: 'bob:11',
          syncEventId: 11,
          createdAt: DateTime.now().toUtc(),
        ),
      );
    await _catchUp(state);
    await state.loadConversationMembers('conv_1');
    return (state: state, crypto: crypto);
  }

  test(
      'right person: a third person whom the other side adds to a direct chat '
      'holds it', () async {
    final (:state, :crypto) = await carolAddedByBob();
    expect(await devicesIn(crypto), {_own, 'dev_bob', 'dev_carol'});
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    expect(state.approvalHoldAccounts('conv_1'), const [
      ApprovalHoldAccount(
        accountId: 'acct_carol',
        reason: ApprovalHoldReason.outsider,
        own: false,
      ),
    ]);
    final waiting = state.pendingOutbox.length;
    expect(await state.sendMessageTo('conv_1', 'secret'), isFalse);
    expect(state.pendingOutbox, hasLength(waiting));
    expect(crypto.groupMemberAccounts('conv_1'), {_account, 'acct_bob'});
  }, skip: skip);

  testWidgets('right person: the notice names who should not be in the chat',
      (tester) async {
    late AppState state;
    await tester.runAsync(() async {
      state = (await carolAddedByBob()).state;
    });
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ApprovalHoldBanners(
            state: state,
            conversationId: 'conv_1',
            memberName: (account) => account == 'acct_carol' ? 'Carol' : 'Bob',
          ),
        ),
      ),
    );
    expect(find.text(englishL10n.chatHoldOutsider('Carol')), findsOneWidget);
    expect(find.byType(MaterialBanner), findsOneWidget);
    expect(find.byIcon(Icons.gpp_maybe_outlined), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  }, skip: skip != false);

  test(
      'right person: only the two people can be added to a direct chat, also '
      'when asked for directly', () async {
    final (:api, state: _, :crypto, carol: _) = await chatWithBob();
    expect(await crypto.directChatPeople('conv_1'), {_account, 'acct_bob'});
    await expectLater(
      crypto.stageMembershipChange(
        'conv_1',
        adds: [api.packages['dev_carol']!],
      ),
      throwsA(isA<DirectChatAddRefusedException>()),
    );
    // Nor is it made again as a chat with someone else.
    await expectLater(
      crypto.beginNewConversation('conv_1', {'acct_carol'}, dm: true),
      throwsStateError,
    );
    expect(crypto.directPerson('conv_1'), 'acct_bob');
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
  }, skip: skip);

  test(
      'right person: a chat used before whose person nothing here shows is '
      'not opened', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm';
    await crypto.deleteConversationState('conv_1');
    for (final listed in [false, true]) {
      if (listed) await state.refreshConversations();
      state.selectedConversationId = null;
      final opened = await state.startConversation(
        kind: 'dm',
        memberAccountIds: ['acct_bob'],
        memberNames: {'acct_bob': 'Bob'},
      );
      expect(opened, isNull);
      expect(state.error, englishL10n.errorDirectChatUnsure('Bob'));
      expect(state.selectedConversationId, isNull);
      expect(api.claims, isEmpty);
      expect(api.bundles, isEmpty);
    }
  }, skip: skip);

  test(
      'right person: a message already on its way to Bob stops when the '
      'invitation turns out to be from Carol', () async {
    final (:api, :state, :crypto, :welcome) = await carolsChatShownAsBob();
    state.selectConversation('conv_1');
    await state.acceptMessageRequest('conv_1');
    final applied = crypto.processMlsMessage(welcome);
    final sending = state.sendMessageTo('conv_1', 'for Bob');
    await applied;
    expect(await sending, isFalse);
    expect(state.pendingOutbox, isEmpty);
    expect(state.isMessageRequest(state.conversations.single), isTrue);
    expect(api.claims, isEmpty);
  }, skip: skip);

  test(
      'right person: nothing is encrypted unless the app shows the person the '
      'chat is with', () async {
    final (api: _, state: _, :crypto, carol: _) = await chatWithBob();
    final shown = _ShownAs();
    crypto.conversationAuthority = shown;
    Future<Object?> encrypt() => crypto.encryptPayload(
          'conv_1',
          AppPayloadType.text,
          const <String, Object?>{'text': 'hello'},
        );
    for (final person in ['acct_carol', null]) {
      shown.person = person;
      await expectLater(encrypt(), throwsA(isA<DirectChatPersonException>()));
      await expectLater(
        crypto.encryptCallSignal('conv_1', const {'kind': 'offer'}),
        throwsA(isA<DirectChatPersonException>()),
      );
    }
    shown.person = 'acct_bob';
    expect(await encrypt(), isNotNull);
  }, skip: skip);

  test('right person: a forward goes only to the people it was picked for',
      () async {
    final (:api, :state, :crypto, carol: _) = await chatWithBob();
    expect(await state.sendMessageTo('conv_1', 'source'), isTrue);
    await state.refreshHistory('conv_1');
    final waiting = state.pendingOutbox.length;
    final source = state.historyFor('conv_1').messages.single;
    final before = await crypto.localStore.loadMessages('conv_1');
    expect(
      await state.forwardMessage(
        source,
        ['conv_1'],
        people: {'conv_1': 'acct_carol'},
      ),
      isFalse,
    );
    expect(state.errorFor(Ops.send), englishL10n.errorDirectChatPerson);
    expect(state.pendingOutbox, hasLength(waiting));
    expect(
      await crypto.localStore.loadMessages('conv_1'),
      hasLength(before.length),
    );
    expect(
      await state.forwardMessage(
        source,
        ['conv_1'],
        people: {'conv_1': 'acct_bob'},
      ),
      isTrue,
    );
    expect(api.chats, hasLength(1));
  }, skip: skip);

  test(
      'right person: a request is accepted, blocked and set up only as from '
      'the person it was shown with', () async {
    final (:api, :state, crypto: _, :welcome) = await carolsChatShownAsBob();
    api.welcomes.add(welcome);
    await _catchUp(state);
    // The screen still showed Bob when the button was pressed.
    expect(
      await state.acceptMessageRequest('conv_1', from: 'acct_bob'),
      isFalse,
    );
    expect(
      await state.blockMessageRequest('conv_1', from: 'acct_bob'),
      isFalse,
    );
    expect(state.isBlocked('acct_carol'), isFalse);
    expect(state.isMessageRequest(state.conversations.single), isTrue);
    expect(
      await state.acceptMessageRequest('conv_1', from: 'acct_carol'),
      isTrue,
    );
  }, skip: skip);

  test(
      'right person: a chat known to be with Bob comes before one the server '
      'only lists so', () async {
    final (:api, :state, :crypto, carol: _) = await chatWithBob();
    api
      ..chats['conv_0'] = ['acct_bob']
      ..kinds['conv_0'] = 'dm';
    await state.refreshConversations();
    state.conversations = [
      ...state.conversations.where((item) => item.id == 'conv_0'),
      ...state.conversations.where((item) => item.id == 'conv_1'),
    ];
    expect(state.conversations.first.peerAccountId, 'acct_bob');
    expect(crypto.directPersonChecked('conv_0'), isFalse);
    expect(state.existingDmWith('acct_bob')?.id, 'conv_1');
  }, skip: skip);

  /// An invitation to a group Bob made, with [alsoIn] in it too. As a group
  /// from before role records, unless [recorded].
  Future<MlsMessage> groupInvitation(
    NativeCryptoService crypto, {
    NativeCryptoDevice? alsoIn,
    bool recorded = false,
  }) async {
    final package =
        (await crypto.createReplenishmentKeyPackages(count: 1)).single;
    if (recorded) {
      bobDevice.createGroupWithRoles(
        'conv_1',
        encodeGovernance(GovernanceState.genesis('acct_bob')),
      );
    } else {
      bobDevice.createGroup('conv_1');
    }
    if (alsoIn != null) {
      bobDevice.addMember(
        'conv_1',
        alsoIn.createKeyPackage(),
        'acct_carol',
        'dev_carol',
      );
    }
    final added = bobDevice.addMember('conv_1', package, _account, _own);
    return MlsMessage(
      id: 'mls_10',
      conversationId: 'conv_1',
      senderAccountId: 'acct_bob',
      senderDeviceId: 'dev_bob',
      kind: 'welcome',
      payload: added.welcome,
      idempotencyKey: 'bob:10',
      syncEventId: 10,
      createdAt: DateTime.now().toUtc(),
      recipientDeviceId: _own,
    );
  }

  test(
      "right person: the server's name for a chat never gets a device added, "
      "also while the other person's list is withheld", () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    personWithDevice(api, 'acct_carol', 'dev_carol');
    state
      ..reconcileFallback = Duration.zero
      ..l1JoinAuditInterval = Duration.zero;
    api
      ..listHidden.add('acct_bob')
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm'
      ..madeByPeer.add('conv_1')
      ..peerShown['conv_1'] = 'acct_carol'
      ..extraMembers['conv_1'] = ['acct_carol'];
    await state.refreshConversations();
    expect(await crypto.directChatPeople('conv_1'), {_account});
    api.welcomes.add(await invitation(crypto));
    await _catchUp(state);
    for (var i = 0; i < 3; i++) {
      api.events.add(
        SyncEvent(
          id: 20 + i,
          type: 'membership.updated',
          accountId: 'acct_carol',
          conversationId: 'conv_1',
          payload: const {'conversation_id': 'conv_1', 'role': 'member'},
          createdAt: DateTime.now().toUtc(),
        ),
      );
      await _catchUp(state);
    }
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    expect(api.claims, isEmpty);
    expect(api.bundles, isEmpty);
    // The one other person in the group is the better name, though not sure.
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    expect(crypto.directPersonChecked('conv_1'), isFalse);
    expect(
      state.approvalHoldAccounts('conv_1').map((hold) => hold.reason),
      isNot(contains(ApprovalHoldReason.outsider)),
    );
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);

    // Once the list can be read, the chat is Bob's and works.
    api.listHidden.clear();
    await state.recheckApprovalHold('conv_1');
    expect(crypto.directPersonChecked('conv_1'), isTrue);
    state.selectConversation('conv_1');
    await state.acceptMessageRequest('conv_1');
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
  }, skip: skip);

  test(
      "right person: nothing is encrypted on the server's word for who a chat "
      'is with', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm';
    await state.refreshConversations();
    await crypto.initializeConversation('conv_1', const []);
    expect(await devicesIn(crypto), {_own});
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    Future<Object?> encrypt() => crypto.encryptPayload(
          'conv_1',
          AppPayloadType.text,
          const <String, Object?>{'text': 'hello'},
        );
    await expectLater(
      encrypt(),
      throwsA(
        isA<DirectChatPersonException>()
            .having((error) => error.unsure, 'unsure', isTrue)
            .having(
              (error) => describeError(error, englishL10n),
              'text',
              englishL10n.errorDirectChatNotKnown,
            ),
      ),
    );
    // Asking for that person does not make this device any surer.
    expect(
      await crypto.claimDirectChat('conv_1', 'acct_bob'),
      DirectChatMatch.unsure,
    );
    await expectLater(encrypt(), throwsA(isA<DirectChatPersonException>()));
  }, skip: skip);

  test(
      'right person: with two others in a direct chat and nothing to tell them '
      'apart, neither is taken for the right one', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
    api
      ..chats['conv_1'] = ['acct_bob', 'acct_carol']
      ..kinds['conv_1'] = 'dm'
      ..madeByPeer.add('conv_1')
      ..peerShown['conv_1'] = 'acct_carol'
      ..welcomes.add(await groupInvitation(crypto, alsoIn: carol));
    await state.refreshConversations();
    await _catchUp(state);
    await state.refreshApprovalHoldSummary('conv_1');
    expect(await devicesIn(crypto), {_own, 'dev_bob', 'dev_carol'});
    expect(crypto.directPersonChecked('conv_1'), isFalse);
    expect(crypto.groupMemberAccounts('conv_1'), {_account});
    expect(
      {
        for (final hold in state.approvalHoldAccounts('conv_1'))
          hold.accountId: hold.reason,
      },
      {
        'acct_bob': ApprovalHoldReason.outsider,
        'acct_carol': ApprovalHoldReason.outsider,
      },
    );
    state.selectConversation('conv_1');
    await state.acceptMessageRequest('conv_1');
    expect(await state.sendMessageTo('conv_1', 'hello'), isFalse);
    expect(state.pendingOutbox, isEmpty);
  }, skip: skip);

  test(
      'right person: a commit that adds a third person is applied to a chat '
      'whose person was worked out first', () async {
    final store = MemoryLocalStore();
    final (:api, :state, crypto: _, carol: carol) =
        await chatWithBob(store: store);
    await state.backgroundWorkIdle;
    // As a chat from before this was kept, whose list was not read yet.
    await store.saveSetting(
      NativeCryptoService.directPersonSetting('conv_1'),
      '',
    );
    final again = NativeCryptoService(bindings: bindings, localStore: store)
      ..conversationAuthority = (_ShownAs()..person = 'acct_bob')
      ..deviceListPins = DeviceListPins(
        store: store,
        source: _ApiLists(api),
        verifier: state.cryptoService as NativeCryptoService,
      );
    addTearDown(again.dispose);
    await again.activateSession(state.session!);
    expect(again.directPerson('conv_1'), isNull);
    bobDevice.joinGroup('conv_1', api.bundles.single.welcome);
    final added = bobDevice.addMember(
      'conv_1',
      carol.createKeyPackage(),
      'acct_carol',
      'dev_carol',
    );
    await again.processMlsMessage(
      MlsMessage(
        id: 'mls_12',
        conversationId: 'conv_1',
        senderAccountId: 'acct_bob',
        senderDeviceId: 'dev_bob',
        kind: 'commit',
        payload: added.commit,
        idempotencyKey: 'bob:12',
        syncEventId: 12,
        createdAt: DateTime.now().toUtc(),
      ),
    );
    expect(await devicesIn(again), {_own, 'dev_bob', 'dev_carol'});
    expect(again.directPerson('conv_1'), 'acct_bob');
    expect(again.directPersonChecked('conv_1'), isTrue);
    await again.refreshApprovalHold('conv_1');
    expect(again.groupMemberAccounts('conv_1'), {_account, 'acct_bob'});
  }, skip: skip);

  for (final three in [false, true]) {
    for (final recorded in [false, true]) {
      test(
          'right person: a group of ${three ? 'three' : 'two'} '
          '${recorded ? 'with' : 'without'} a role record that is once listed '
          'as a direct chat stays a group', () async {
        final (:api, :state, :crypto, fork: _) = await newChatSetup();
        final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
        api
          ..chats['conv_1'] = ['acct_bob', if (three) 'acct_carol']
          ..kinds['conv_1'] = 'group'
          ..madeByPeer.add('conv_1')
          ..welcomes.add(
            await groupInvitation(
              crypto,
              alsoIn: three ? carol : null,
              recorded: recorded,
            ),
          );
        await state.refreshConversations();
        await _catchUp(state);
        await state.acceptMessageRequest('conv_1');
        expect(await state.sendMessageTo('conv_1', 'before'), isTrue);

        api
          ..kinds['conv_1'] = 'dm'
          ..peerShown['conv_1'] = 'acct_bob';
        await state.refreshConversations();
        expect(state.conversations.single.isGroup, isTrue);
        expect(await state.sendMessageTo('conv_1', 'meanwhile'), isTrue);
        // Nor is it the answer to a request for a chat with Bob.
        for (final kind in ['dm', 'group']) {
          api
            ..answerId = 'conv_1'
            ..kinds['conv_1'] = kind;
          final opened = await state.startConversation(
            kind: 'dm',
            memberAccountIds: ['acct_bob'],
            memberNames: {'acct_bob': 'Bob'},
          );
          expect(opened, isNull);
          expect(state.error, englishL10n.errorDirectChatSomeoneElse('Bob'));
        }
        await state.refreshConversations();
        expect(state.conversations.single.isGroup, isTrue);
        expect(crypto.directPerson('conv_1'), isNull);
        expect(await state.sendMessageTo('conv_1', 'after'), isTrue);
        expect(state.approvalHoldAccounts('conv_1'), isEmpty);
      }, skip: skip);
    }
  }

  test(
      "right person: a chat opened as Bob's that turns out to be a group sends "
      'nothing until it is opened again', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
    api
      ..chats['conv_1'] = ['acct_bob']
      ..extraMembers['conv_1'] = ['acct_carol']
      ..kinds['conv_1'] = 'dm'
      ..madeByPeer.add('conv_1');
    await state.refreshConversations();
    state.selectConversation('conv_1');
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    api.welcomes
        .add(await groupInvitation(crypto, alsoIn: carol, recorded: true));
    await _catchUp(state);
    expect(state.conversations.single.isGroup, isTrue);
    expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
    expect(state.errorFor(Ops.send), englishL10n.errorDirectChatPerson);
    // Nor did trying accept the group.
    expect(state.isMessageRequest(state.conversations.single), isTrue);
    await expectLater(
      crypto.encryptPayload(
        'conv_1',
        AppPayloadType.text,
        const <String, Object?>{'text': 'for Bob'},
      ),
      throwsA(isA<DirectChatPersonException>()),
    );
    state.selectConversation('conv_1');
    await state.acceptMessageRequest('conv_1');
    expect(await state.sendMessageTo('conv_1', 'for the group'), isTrue);
  }, skip: skip);

  test(
      'right person: a list without the chat in between does not make it safe '
      'to send in', () async {
    final (:api, :state, :crypto, :welcome) = await carolsChatShownAsBob();
    state.selectConversation('conv_1');
    await state.acceptMessageRequest('conv_1');
    for (final learnedBefore in [false, true]) {
      if (learnedBefore) {
        await crypto.processMlsMessage(welcome);
        expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
      }
      final members = api.chats.remove('conv_1')!;
      await state.refreshConversations();
      expect(state.conversations, isEmpty);
      api.chats['conv_1'] = members;
      await state.refreshConversations();
      expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
      expect(state.pendingOutbox, isEmpty);
    }
    expect(state.conversations.single.peerAccountId, 'acct_carol');
  }, skip: skip);

  test(
      "right person: someone's direct chat is no answer to a request for a "
      'group', () async {
    for (final kind in ['dm', 'group']) {
      final (:api, :state, :crypto, carol: _) = await chatWithBob();
      state.selectedConversationId = null;
      final claims = api.claims.length;
      api
        ..answerId = 'conv_1'
        ..kinds['conv_1'] = kind
        ..peerShown['conv_1'] = 'acct_carol';
      final opened = await state.startConversation(
        kind: 'group',
        title: 'Trip',
        memberAccountIds: ['acct_carol'],
      );
      expect(opened, isNull);
      expect(state.error, englishL10n.errorUnexpectedResponse);
      expect(state.selectedConversationId, isNull);
      expect(api.claims, hasLength(claims));
      await expectLater(
        crypto.beginNewConversation('conv_1', {'acct_carol'}, dm: false),
        throwsA(isA<ConversationNotNewException>()),
      );
      expect(state.conversations.single.peerAccountId, 'acct_bob');
      expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
    }
  }, skip: skip);

  /// Has the server name [account] as a member to add to conv_1, and syncs.
  Future<void> reportMember(
    _SharedChatApi api,
    AppState state,
    NativeCryptoService crypto,
    String account, {
    required int event,
  }) async {
    api
      ..extraMembers['conv_1'] = [account]
      ..reportsExtra = true
      ..epochs['conv_1'] = (await crypto.groupEpoch('conv_1'))!.epoch
      ..leaves['conv_1'] = (await devicesIn(crypto))!;
    state
      ..reconcileFallback = Duration.zero
      ..l1JoinAuditInterval = Duration.zero;
    for (var i = 0; i < 3; i++) {
      api.events.add(
        SyncEvent(
          id: event + i,
          type: 'membership.updated',
          accountId: account,
          conversationId: 'conv_1',
          payload: const {'conversation_id': 'conv_1', 'role': 'member'},
          createdAt: DateTime.now().toUtc(),
        ),
      );
      await _catchUp(state);
    }
  }

  for (final listed in [true, false]) {
    test(
        "right person: a direct chat this app ${listed ? 'no longer' : 'never'} "
        'listed is no answer to a request for a group', () async {
      final store = MemoryLocalStore();
      final (:api, :state, :crypto, fork: _) = await newChatSetup(store: store);
      personWithDevice(api, 'acct_carol', 'dev_carol');
      api
        ..listHidden.add('acct_bob')
        ..kinds['conv_1'] = 'dm'
        ..madeByPeer.add('conv_1');
      if (listed) {
        api.chats['conv_1'] = ['acct_bob'];
        await state.refreshConversations();
      }
      api.welcomes.add(await invitation(crypto));
      await _catchUp(state);
      expect(await devicesIn(crypto), {_own, 'dev_bob'});
      expect(crypto.directPersonChecked('conv_1'), isFalse);
      api.chats.remove('conv_1');
      await state.refreshConversations();
      expect(state.conversations, isEmpty);
      await state.backgroundWorkIdle;

      final again = NativeCryptoService(bindings: bindings, localStore: store);
      final restarted = _state(api, again);
      addTearDown(restarted.dispose);
      await restarted.tryRestoreSession();
      api
        ..chats['conv_1'] = ['acct_bob']
        ..kinds['conv_1'] = 'group'
        ..answerId = 'conv_1';
      final kept = await store.loadSetting(
        NativeCryptoService.directPersonSetting('conv_1'),
      );
      final opened = await restarted.startConversation(
        kind: 'group',
        title: 'Trip',
        memberAccountIds: ['acct_carol'],
      );
      expect(opened, isNull);
      expect(restarted.error, englishL10n.errorUnexpectedResponse);
      expect(restarted.selectedConversationId, isNull);
      expect(restarted.conversations, isEmpty);
      expect(api.claims, isEmpty);
      expect(await devicesIn(again), {_own, 'dev_bob'});
      expect(
        await store.loadSetting(
          NativeCryptoService.directPersonSetting('conv_1'),
        ),
        kept,
      );
      expect(
        await store.loadSetting(
          NativeCryptoService.newConversationSetting('conv_1'),
        ),
        anyOf(isNull, isEmpty),
      );
      if (!listed) return;

      // It is still Bob's chat, whatever the list calls it now.
      await restarted.refreshConversations();
      expect(restarted.conversations.single.isDm, isTrue);
      expect(restarted.conversations.single.peerAccountId, 'acct_bob');
      api.listHidden.clear();
      await reportMember(api, restarted, again, 'acct_carol', event: 40);
      expect(await devicesIn(again), {_own, 'dev_bob'});
      expect(api.claims, isEmpty);
    }, skip: skip);
  }

  /// Another device of this account, on its signed list.
  Future<NativeCryptoDevice> linkedPhone(
    _SharedChatApi api,
    NativeCryptoService crypto,
  ) async {
    final phone = bindings.createDevice(_account, 'dev_phone');
    addTearDown(phone.close);
    final head =
        bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
    final statement = await crypto.signDeviceList(
      DeviceListBody(
        accountId: idBytes(_account),
        version: head.version + 1,
        prevHash: head.listHash,
        createdAtMs: 2,
        change: DeviceListChange.add,
        entries: [
          ...head.entries,
          DeviceListPair(idBytes('dev_phone'), phone.signingPublicKey()),
        ],
        frankKeys: head.frankKeys,
      ),
    );
    api._take(statement);
    await DeviceListPins(
      store: crypto.localStore,
      source: _ApiLists(api),
      verifier: crypto,
    ).pinOwnStep(_account, statement);
    return phone;
  }

  /// [phone] brings [added] into conv_1, and this app applies it.
  Future<void> phoneAdds(
    NativeCryptoDevice phone,
    NativeCryptoService crypto,
    NativeCryptoDevice added,
    String account,
    String device,
  ) async {
    final commit = phone.addMember(
      'conv_1',
      added.createKeyPackage(),
      account,
      device,
    );
    await crypto.processMlsMessage(
      MlsMessage(
        id: 'mls_70',
        conversationId: 'conv_1',
        senderAccountId: _account,
        senderDeviceId: 'dev_phone',
        kind: 'commit',
        payload: commit.commit,
        idempotencyKey: 'phone:70',
        syncEventId: 70,
        createdAt: DateTime.now().toUtc(),
      ),
    );
  }

  for (final asked in ['after', 'before']) {
    test(
        'right person: a chat another own device made, with nobody else in it, '
        'is not taken for the one asked for ($asked joining it)', () async {
      final (:api, :state, :crypto, fork: _) = await newChatSetup();
      final phone = await linkedPhone(api, crypto);
      // The phone's chat, with Carol say, who has no device that can join.
      final theirs = await invitation(
        crypto,
        from: phone,
        accountId: _account,
        deviceId: 'dev_phone',
      );
      api
        ..chats['conv_1'] = ['acct_bob']
        ..kinds['conv_1'] = 'dm'
        ..usedUp.add('dev_bob');
      Future<Conversation?> ask() => state.startConversation(
            kind: 'dm',
            memberAccountIds: ['acct_bob'],
            memberNames: {'acct_bob': 'Bob'},
          );
      if (asked == 'before') {
        await state.refreshConversations();
        expect((await ask())?.id, 'conv_1');
        expect(crypto.directPersonChecked('conv_1'), isTrue);
      }
      await crypto.processMlsMessage(theirs);
      await state.refreshConversations();
      expect(await devicesIn(crypto), {_own, 'dev_phone'});
      expect(crypto.directPersonChecked('conv_1'), isFalse);

      state.selectedConversationId = null;
      expect(await ask(), isNull);
      expect(state.error, englishL10n.errorDirectChatUnsure('Bob'));
      expect(state.selectedConversationId, isNull);
      expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
      api
        ..usedUp.clear()
        ..claims.clear();
      await reportMember(api, state, crypto, 'acct_bob', event: 40);
      expect(await devicesIn(crypto), {_own, 'dev_phone'});
      expect(api.claims, isEmpty);

      // The phone knows whom it made it with, and adds them.
      await phoneAdds(phone, crypto, bobDevice, 'acct_bob', 'dev_bob');
      await state.recheckApprovalHold('conv_1');
      expect(crypto.directPersonChecked('conv_1'), isTrue);
      expect(await state.sendMessageTo('conv_1', 'for Bob'), isTrue);
      expect((await ask())?.id, 'conv_1');
    }, skip: skip);
  }

  test(
      'right person: of two chats listed with someone, the one this device is '
      'sure of is opened', () async {
    final (:api, :state, :crypto, carol: _) = await chatWithBob();
    for (final (id, asked) in [('conv_named', false), ('conv_asked', true)]) {
      api
        ..chats[id] = ['acct_bob']
        ..kinds[id] = 'dm';
      if (asked) {
        expect(
          await crypto.claimDirectChat(id, 'acct_bob'),
          DirectChatMatch.theirs,
        );
      }
    }
    final sure = api.chats.remove('conv_1')!;
    await state.refreshConversations();
    expect(
      state.conversations.map((item) => item.peerAccountId),
      ['acct_bob', 'acct_bob'],
    );
    expect(state.existingDmWith('acct_bob')?.id, 'conv_asked');
    api.chats['conv_1'] = sure;
    await state.refreshConversations();
    expect(state.conversations.last.id, 'conv_1');
    expect(state.existingDmWith('acct_bob')?.id, 'conv_1');
  }, skip: skip);

  test(
      'right person: a direct chat nobody set up yet is no answer to a request '
      'for a group', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm';
    await state.refreshConversations();
    expect(await crypto.neverSetUp('conv_1'), isTrue);
    await expectLater(
      crypto.beginNewConversation('conv_1', {'acct_carol'}, dm: false),
      throwsA(isA<ConversationNotNewException>()),
    );
    expect(crypto.knownDirect('conv_1'), isTrue);
    expect(await crypto.neverSetUp('conv_1'), isTrue);
  }, skip: skip);

  test(
      "right person: a chat asked for as Bob's and then joined through Carol's "
      "invitation does not become Carol's", () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm';
    await state.refreshConversations();
    expect(
      await crypto.claimDirectChat('conv_1', 'acct_bob'),
      DirectChatMatch.theirs,
    );
    expect(crypto.directPersonChecked('conv_1'), isFalse);
    await crypto.processMlsMessage(
      await invitation(
        crypto,
        from: carol,
        accountId: 'acct_carol',
        deviceId: 'dev_carol',
      ),
    );
    api.peerShown['conv_1'] = 'acct_carol';
    await state.refreshConversations();
    expect(crypto.directPerson('conv_1'), 'acct_bob');
    expect(crypto.directPersonChecked('conv_1'), isFalse);
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    expect(await crypto.refreshApprovalHold('conv_1'), isTrue);
    expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
    expect(
      await crypto.claimDirectChat('conv_1', 'acct_carol'),
      DirectChatMatch.someoneElse,
    );
  }, skip: skip);

  test(
      'right person: a half set-up given up for the chat another own device '
      'made does not make this device sure of it', () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    // Linked a moment ago: this device has not seen it approved.
    final phone = bindings.createDevice(_account, 'dev_phone');
    addTearDown(phone.close);
    final theirs = await invitation(
      crypto,
      from: phone,
      accountId: _account,
      deviceId: 'dev_phone',
    );
    api
      ..commitGate = Completer<void>()
      ..beatenWithUs = true;
    final started = state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    await _until(() => api.commitWaiting);
    await crypto.processMlsMessage(theirs);
    // Kept until the refusal: its own group is not given up for it.
    expect(await devicesIn(crypto), {_own});
    expect(crypto.directPersonChecked('conv_1'), isTrue);
    api.commitGate!.complete();
    await started;
    expect(await devicesIn(crypto), {_own, 'dev_phone'});
    expect(crypto.directPersonChecked('conv_1'), isFalse);
    expect(crypto.directPersonFixed('conv_1'), isTrue);
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    expect(await crypto.directChatPeople('conv_1'), {_account});
    expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
    // Kept, not only remembered.
    expect(
      jsonDecode(
        (await crypto.localStore.loadSetting(
          NativeCryptoService.directPersonSetting('conv_1'),
        ))!,
      ),
      containsPair('checked', false),
    );
  }, skip: skip);

  test(
      "right person: a chat asked for as Bob's never becomes Carol's, also "
      'when the group another own device made turns out to be with her',
      () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    final carol = personWithDevice(api, 'acct_carol', 'dev_carol');
    final phone = await linkedPhone(api, crypto);
    final theirs = await invitation(
      crypto,
      from: phone,
      accountId: _account,
      deviceId: 'dev_phone',
    );
    api
      ..chats['conv_1'] = ['acct_bob']
      ..kinds['conv_1'] = 'dm'
      ..usedUp.add('dev_bob');
    await state.refreshConversations();
    await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
    );
    await crypto.processMlsMessage(theirs);
    await phoneAdds(phone, crypto, carol, 'acct_carol', 'dev_carol');
    api.peerShown['conv_1'] = 'acct_carol';
    await state.refreshConversations();
    await state.recheckApprovalHold('conv_1');
    expect(state.conversations.single.peerAccountId, 'acct_bob');
    expect(state.existingDmWith('acct_carol'), isNull);
    expect(
      state
          .approvalHoldAccounts('conv_1')
          .where((held) => held.accountId == 'acct_carol')
          .map((held) => held.reason),
      [ApprovalHoldReason.outsider],
    );
    expect(await state.sendMessageTo('conv_1', 'for Bob'), isFalse);
    expect(await crypto.directChatPeople('conv_1'), {_account});
  }, skip: skip);

  for (final checked in [true, false]) {
    test(
        "right person: a direct chat ${checked ? 'known to be with Bob' : ''}"
        "${checked ? '' : 'not known yet'} that the server lists as a private "
        "channel's group stays a direct chat, and nobody is added", () async {
      final _SharedChatApi api;
      final AppState state;
      final NativeCryptoService crypto;
      if (checked) {
        (:api, :state, :crypto, carol: _) = await chatWithBob();
      } else {
        (:api, :state, :crypto, fork: _) = await newChatSetup();
        personWithDevice(api, 'acct_carol', 'dev_carol');
        api
          ..listHidden.add('acct_bob')
          ..chats['conv_1'] = ['acct_bob']
          ..kinds['conv_1'] = 'dm'
          ..madeByPeer.add('conv_1');
        await state.refreshConversations();
        api.welcomes.add(await invitation(crypto));
        await _catchUp(state);
      }
      expect(crypto.directPersonChecked('conv_1'), checked);
      state
        ..reconcileFallback = Duration.zero
        ..l1JoinAuditInterval = Duration.zero;
      api.claims.clear();
      api
        ..extraMembers['conv_1'] = ['acct_carol']
        ..reportsExtra = true;
      for (final listedSo in [true, false]) {
        state.channelsByCommunity = {
          if (listedSo)
            'comm_1': [
              Channel(
                id: 'ch_1',
                communityId: 'comm_1',
                name: '',
                kind: 'private',
                conversationId: 'conv_1',
                layoutGeneration: 1,
              ),
            ],
        };
        await crypto.refreshApprovalHold('conv_1');
        for (var i = 0; i < 3; i++) {
          api.events.add(
            SyncEvent(
              id: (listedSo ? 20 : 30) + i,
              type: 'membership.updated',
              accountId: 'acct_carol',
              conversationId: 'conv_1',
              payload: const {'conversation_id': 'conv_1', 'role': 'member'},
              createdAt: DateTime.now().toUtc(),
            ),
          );
          await _catchUp(state);
        }
        await state.refreshConversations();
        expect(crypto.knownDirect('conv_1'), isTrue);
        expect(state.conversations.single.isDm, isTrue);
        expect(state.conversations.single.peerAccountId, 'acct_bob');
        expect(await devicesIn(crypto), {_own, 'dev_bob'});
        expect(api.claims, isEmpty);
      }
      expect(await state.sendMessageTo('conv_1', 'hello'), checked);
    }, skip: skip);
  }

  test(
      'right person: a listed chat that cannot be read is not opened, and the '
      'app says so', () async {
    final (:api, :state, crypto: _, fork: _) = await newChatSetup();
    final unreadable = 'conv_${'x' * 200}';
    api
      ..chats[unreadable] = ['acct_bob']
      ..kinds[unreadable] = 'dm';
    await state.refreshConversations();
    expect(state.existingDmWith('acct_bob')?.id, unreadable);
    final opened = await state.startConversation(
      kind: 'dm',
      memberAccountIds: ['acct_bob'],
      memberNames: {'acct_bob': 'Bob'},
    );
    expect(opened, isNull);
    expect(state.error, englishL10n.errorDirectChatUnsure('Bob'));
    expect(state.selectedConversationId, isNull);
  }, skip: skip);

  test('right person: a restart keeps the person of a chat', () async {
    for (final recorded in [true, false]) {
      final store = MemoryLocalStore();
      final (:api, :state, crypto: _, carol: _) =
          await chatWithBob(store: store);
      await state.backgroundWorkIdle;
      if (!recorded) {
        // As a chat from before this was kept, or a stop before it was.
        await store.saveSetting(
          NativeCryptoService.directPersonSetting('conv_1'),
          '',
        );
      }
      api.peerShown['conv_1'] = 'acct_carol';
      await store.saveProjection(
        [
          Conversation(
            id: 'conv_1',
            kind: 'dm',
            createdBy: _account,
            peerAccountId: 'acct_carol',
            peerUsername: 'carol',
          ),
        ],
        const {},
      );
      final again = NativeCryptoService(bindings: bindings, localStore: store);
      final restarted = _state(api, again);
      addTearDown(restarted.dispose);
      final shown = <String?>{};
      restarted.addListener(
        () => shown.addAll(
          restarted.conversations.map((item) => item.peerAccountId),
        ),
      );
      await restarted.tryRestoreSession();
      await restarted.refreshConversations();
      expect(shown, {'acct_bob'}, reason: 'never shown as with Carol');
      expect(restarted.conversations.single.peerUsername, isNull);
      expect(restarted.existingDmWith('acct_bob')?.id, 'conv_1');
      expect((await askForCarol(restarted))?.id, isNot('conv_1'));
    }
  }, skip: skip);

  test('right person: one chat that cannot be read leaves the others right',
      () async {
    final store = MemoryLocalStore();
    final (:api, :state, crypto: _, carol: _) = await chatWithBob(store: store);
    await state.backgroundWorkIdle;
    final unreadable = 'conv_${'x' * 100000}';
    api
      ..peerShown['conv_1'] = 'acct_carol'
      ..chats[unreadable] = ['acct_carol']
      ..kinds[unreadable] = 'dm'
      ..listFirst = unreadable;
    await store.saveProjection(
      [
        for (final id in [unreadable, 'conv_1'])
          Conversation(id: id, kind: 'dm', peerAccountId: 'acct_carol'),
      ],
      const {},
    );
    final again = NativeCryptoService(bindings: bindings, localStore: store);
    final restarted = _state(api, again);
    addTearDown(restarted.dispose);
    final shown = <String?>{};
    restarted.addListener(
      () => shown.addAll(
        restarted.conversations
            .where((item) => item.id == 'conv_1')
            .map((item) => item.peerAccountId),
      ),
    );
    await restarted.tryRestoreSession();
    await restarted.refreshConversations();
    expect(restarted.conversations.map((item) => item.id), [
      unreadable,
      'conv_1',
    ]);
    expect(shown, {'acct_bob'}, reason: 'never shown as with Carol');
    expect(restarted.conversations.last.peerAccountId, 'acct_bob');
    expect(restarted.existingDmWith('acct_bob')?.id, 'conv_1');
  }, skip: skip);

  test('right person: a group the server lists as a direct chat stays a group',
      () async {
    final (:api, :state, :crypto, fork: _) = await newChatSetup();
    personWithDevice(api, 'acct_carol', 'dev_carol');
    await state.startConversation(
      kind: 'group',
      memberAccountIds: ['acct_bob'],
    );
    expect(await devicesIn(crypto), {_own, 'dev_bob'});
    api
      ..kinds['conv_1'] = 'dm'
      ..peerShown['conv_1'] = 'acct_carol'
      ..answerId = 'conv_1';
    await state.refreshConversations();
    expect(state.conversations.single.isGroup, isTrue);
    expect(state.conversations.single.peerAccountId, isNull);
    expect(await askForCarol(state), isNull);
    expect(state.error, englishL10n.errorDirectChatSomeoneElse('Carol'));
    // It works as the group it is, also for more people.
    expect(await state.sendMessageTo('conv_1', 'hello'), isTrue);
    expect(await crypto.directChatPeople('conv_1'), isNull);
  }, skip: skip);
}

Future<void> _addSignedPhone(
  NativeCryptoBindings bindings,
  _DiscoveryApi api,
  NativeCryptoService crypto,
) async {
  final phone = bindings.createDevice(_account, 'dev_phone');
  try {
    final head =
        bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
    final statement = await crypto.signDeviceList(
      DeviceListBody(
        accountId: idBytes(_account),
        version: head.version + 1,
        prevHash: head.listHash,
        createdAtMs: 2,
        change: DeviceListChange.add,
        entries: [
          ...head.entries,
          DeviceListPair(idBytes('dev_phone'), phone.signingPublicKey()),
        ],
        // L2-3: devices that stay keep their franking keys.
        frankKeys: head.frankKeys,
      ),
    );
    api._take(statement);
    await DeviceListPins(
      store: crypto.localStore,
      source: _ApiLists(api),
      verifier: crypto,
    ).pinOwnStep(_account, statement);
    api.package = DeviceKeyPackage(
      id: 'kp_phone',
      accountId: _account,
      deviceId: 'dev_phone',
      keyPackage: phone.createKeyPackage(),
      ciphersuite: 'MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
  } finally {
    phone.close();
  }
}

/// Condition A: the last statement of [chain] has an empty franking
/// section. Format 3 (D145) is the only L1 format and always carries the
/// section; before D145 this was format 1. A genesis is also checked to be
/// byte for byte the encoding of the same content: re-signed from its parsed
/// body, deterministic ML-DSA-87 gives the same bytes only if the body is the
/// same.
Future<void> _expectNoFrankKeys(
  NativeCryptoService crypto,
  List<Uint8List> chain,
) async {
  final statement = chain.last;
  expect(utf8.decode(statement.sublist(0, 4)), 'VDL1');
  expect(statement[4], 3, reason: 'L1 format byte');
  final head =
      crypto.bindings.checkDeviceListChain(idBytes(_account), chain).head;
  expect(head.frankKeys, isEmpty);
  if (chain.length != 1) return;
  final again = await crypto.signDeviceList(
    DeviceListBody(
      accountId: idBytes(_account),
      version: head.version,
      prevHash: DeviceListBody.zeroHash,
      createdAtMs: head.createdAtMs,
      change: head.change,
      entries: head.entries,
      recoveryKey: head.recoveryKey,
    ),
  );
  expect(again, statement);
}

class _WakeBridge extends PlatformWakeWorkerBridge {
  @override
  Future<WakePermitStatus> validatePermit(WakePermit permit) async =>
      const WakePermitStatus(true, 20000);
  @override
  Future<WakeNoticeResult> presentGenericNotice(
    WakePermit permit,
    String noticeId,
  ) async =>
      WakeNoticeResult.shown;
}

class _DiscoveryApi extends _ListApi {
  _DiscoveryApi(super.bindings);
  final claims = <List<String>>[];
  final bundles = <MlsCommitBundle>[];
  DeviceKeyPackage? package;
  String answer = 'valid';
  bool pending = false;
  bool removing = false;
  bool membersUnavailable = false;

  @override
  Future<List<SyncEvent>> syncEvents(
    String token, {
    int after = 0,
    int limit = 100,
  }) async =>
      [
        if (pending && after == 0)
          SyncEvent(
            id: 1,
            type: 'device_list.updated',
            accountId: _account,
            payload: const {'version': 2},
            createdAt: DateTime.utc(2026, 11, 11),
          ),
      ];

  @override
  Future<Conversation> createConversationDetailed(
    String token, {
    required String kind,
    String? title,
    String? communityId,
    String? channelId,
    List<String> memberAccountIds = const [],
    int? retentionSeconds,
  }) async =>
      Conversation(id: 'conv_discovery', kind: kind, createdBy: _account);

  @override
  Future<List<ConversationMember>> conversationMembers(
    String token,
    String id,
  ) async {
    if (membersUnavailable) throw ApiException(503, '');
    return [ConversationMember(accountId: _account, role: 'owner')];
  }

  @override
  Future<List<DeviceKeyPackage>> claimDeviceKeyPackages(
    String token,
    String id,
    List<String> deviceIds,
  ) async {
    claims.add(deviceIds);
    final item = package!;
    if (answer == 'partial') return [];
    if (answer == 'duplicate') return [item, item];
    if (answer == 'valid') return [item];
    return [
      DeviceKeyPackage(
        id: item.id,
        accountId: answer == 'wrong-account' ? 'acct_other' : _account,
        deviceId: answer == 'ghost' ? 'dev_ghost' : item.deviceId,
        keyPackage: item.keyPackage,
        ciphersuite: item.ciphersuite,
        expiresAt: item.expiresAt,
      ),
    ];
  }

  @override
  Future<int> sendMlsCommitBundle(
    String token,
    String id, {
    required String idempotencyKey,
    required MlsCommitBundle bundle,
  }) async {
    bundles.add(bundle);
    pending = false;
    return bundle.epoch + (bundle.hasCommit ? 1 : 0);
  }

  @override
  Future<List<MlsPendingChange>> mlsPendingChanges(String token) async => [
        if (pending)
          MlsPendingChange(
            conversationId: 'conv_discovery',
            epoch: removing ? 1 : 0,
            add: const [(accountId: _account, deviceId: 'dev_ghost')],
            remove: [
              if (removing) (accountId: _account, deviceId: 'dev_phone')
            ],
          ),
      ];
}

/// [device]'s key package as the server hands it out.
DeviceKeyPackage _packageOf(
  NativeCryptoDevice device,
  String accountId,
  String deviceId,
) =>
    DeviceKeyPackage(
      id: 'kp_$deviceId',
      accountId: accountId,
      deviceId: deviceId,
      keyPackage: device.createKeyPackage(),
      ciphersuite: 'MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );

/// A server that keeps chats and their members, and answers for them as the
/// real one does: another account's list is readable only while a chat is
/// shared with it (404 otherwise), a pair has one DM, and a member device
/// that is not in a group yet is reported as a pending change.
/// An app that shows every direct chat as with [person].
class _ShownAs implements ConversationAuthority, DirectChatSource {
  String? person;

  @override
  Set<String> memberAccounts(String conversationId) => const <String>{};
  @override
  String? conversationKind(String conversationId) => 'dm';
  @override
  String? conversationChannel(String conversationId) => null;
  @override
  String? shownDirectPerson(String conversationId) => person;
  @override
  bool nameOutOfDate(String conversationId) => false;
  @override
  void directPersonLearned(String conversationId) {}
  @override
  String? roleOf(String conversationId, String accountId) => null;
}

class _SharedChatApi extends _DiscoveryApi {
  _SharedChatApi(super.bindings);

  /// Conversation -> its members other than this account.
  final Map<String, List<String>> chats = <String, List<String>>{};
  final Map<String, String> kinds = <String, String>{};

  /// Accounts a chat outside [chats] is shared with.
  final Set<String> sharedBefore = <String>{};

  /// Members the member list leaves out.
  final Set<String> hiddenMembers = <String>{};

  /// Accounts whose list the server denies having (404), whoever asks.
  final Set<String> listHidden = <String>{};

  /// What a new conversation is answered as, when not as asked.
  String? answerKind;

  /// The conversation a new one is answered with instead.
  String? answerId;

  /// The answer to the next new conversation is lost on the way.
  bool loseCreate = false;

  /// Conversations their other member made.
  final Set<String> madeByPeer = <String>{};

  /// Whom the server says a DM is with, when not who is in it.
  final Map<String, String> peerShown = <String, String>{};
  String? listFirst;

  /// Members the server lists beyond the ones the chat was made with.
  final Map<String, List<String>> extraMembers = <String, List<String>>{};

  /// Whether devices of [extraMembers] are reported as pending adds too.
  bool reportsExtra = false;

  /// Events in the feed besides [welcomes].
  final List<SyncEvent> events = <SyncEvent>[];

  /// Conversations another device set up: like the real server, nothing is
  /// claimed for them and no group is taken from a device outside.
  final Set<String> setUpElsewhere = <String>{};

  /// Conversations another device set up with this device in it. Like the
  /// real server: this device may claim, a commit for the first epoch is a
  /// conflict, and one with nothing to commit is taken as known.
  final Set<String> addedElsewhere = <String>{};

  /// Another device's first commit comes just before this one's next, with
  /// this device in it (a conflict) or not (refused).
  bool? beatenWithUs;

  /// Answers a new conversation as new, whatever the server has.
  bool saysNew = false;

  /// Welcomes waiting for this device in the event feed.
  final List<MlsMessage> welcomes = <MlsMessage>[];

  /// Every commit waits here once set, as if the app stopped while sending.
  Completer<void>? commitGate;
  bool commitWaiting = false;

  /// Accounts whose list cannot be read now (503).
  final Set<String> listDown = <String>{};
  final Map<String, DeviceKeyPackage> packages = <String, DeviceKeyPackage>{};

  /// Devices with no key package left: claiming skips them, and like on the
  /// real server they stay listed as pending.
  final Set<String> usedUp = <String>{};

  /// Conversation -> the devices its commits added.
  final Map<String, Set<String>> leaves = <String, Set<String>>{};
  final Map<String, int> epochs = <String, int>{};

  static ApiException _notInGroup() =>
      ApiException(403, '{"error":"mls_not_in_group"}');

  bool _shares(String accountId) =>
      sharedBefore.contains(accountId) ||
      chats.values.any((members) => members.contains(accountId));

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String token,
    String accountId, {
    required int after,
  }) async {
    if (accountId != _account) {
      if (listDown.contains(accountId)) throw ApiException(503, '');
      if (!_shares(accountId) || listHidden.contains(accountId)) return null;
    }
    return super.fetchDeviceList(token, accountId, after: after);
  }

  Conversation _chat(String id, {bool existed = false}) => Conversation(
        id: id,
        kind: kinds[id]!,
        createdBy: madeByPeer.contains(id) ? chats[id]!.first : _account,
        peerAccountId:
            kinds[id] == 'dm' ? peerShown[id] ?? chats[id]!.first : null,
        existedOnServer: existed,
      );

  @override
  Future<Conversation> createConversationDetailed(
    String token, {
    required String kind,
    String? title,
    String? communityId,
    String? channelId,
    List<String> memberAccountIds = const [],
    int? retentionSeconds,
  }) async {
    if (kind == 'dm') {
      for (final id in chats.keys) {
        if (kinds[id] == 'dm' && chats[id]!.first == memberAccountIds.single) {
          return _chat(id, existed: !saysNew);
        }
      }
    }
    if (answerId case final String id) return _chat(id);
    final id = 'conv_${chats.length + 1}';
    chats[id] = List<String>.of(memberAccountIds);
    kinds[id] = answerKind ?? kind;
    if (loseCreate) {
      loseCreate = false;
      throw const SocketException('answer lost');
    }
    return _chat(id);
  }

  @override
  Future<List<Conversation>> conversations(String token) async => [
        if (listFirst case final String first) _chat(first),
        for (final id in chats.keys)
          if (id != listFirst) _chat(id),
      ];

  @override
  Future<List<ConversationMember>> conversationMembers(
    String token,
    String id,
  ) async {
    if (membersUnavailable) throw ApiException(503, '');
    return [
      ConversationMember(accountId: _account, role: 'owner'),
      for (final member in chats[id]!)
        if (!hiddenMembers.contains(member))
          ConversationMember(accountId: member, role: 'member'),
      for (final member in extraMembers[id] ?? const <String>[])
        ConversationMember(accountId: member, role: 'member'),
    ];
  }

  @override
  Future<List<DeviceKeyPackage>> claimDeviceKeyPackages(
    String token,
    String id,
    List<String> deviceIds,
  ) async {
    claims.add(deviceIds);
    if (setUpElsewhere.contains(id)) throw _notInGroup();
    return [
      for (final device in deviceIds)
        if (packages[device] case final DeviceKeyPackage package
            when !usedUp.contains(device))
          package,
    ];
  }

  @override
  Future<int> sendMlsCommitBundle(
    String token,
    String id, {
    required String idempotencyKey,
    required MlsCommitBundle bundle,
  }) async {
    if (commitGate case final Completer<void> gate) {
      commitWaiting = true;
      await gate.future;
    }
    if (beatenWithUs case final bool withUs) {
      beatenWithUs = null;
      (withUs ? addedElsewhere : setUpElsewhere).add(id);
    }
    if (setUpElsewhere.contains(id)) throw _notInGroup();
    if (addedElsewhere.contains(id)) {
      if (!bundle.hasCommit) return 1;
      throw ApiException(409, '{"error":"mls_epoch_conflict","epoch":1}');
    }
    final epoch = await super.sendMlsCommitBundle(
      token,
      id,
      idempotencyKey: idempotencyKey,
      bundle: bundle,
    );
    epochs[id] = epoch;
    leaves
        .putIfAbsent(id, () => <String>{})
        .addAll([for (final ref in bundle.added) ref.deviceId]);
    return epoch;
  }

  @override
  Future<List<SyncEvent>> syncEvents(
    String token, {
    int after = 0,
    int limit = 100,
  }) async =>
      [
        ...await super.syncEvents(token, after: after, limit: limit),
        for (final event in events)
          if (event.id > after) event,
        for (final welcome in welcomes)
          if (welcome.syncEventId > after)
            SyncEvent(
              id: welcome.syncEventId,
              type: 'mls.message.created',
              accountId: _account,
              conversationId: welcome.conversationId,
              payload: {'mls_message_id': welcome.id, 'kind': welcome.kind},
              createdAt: welcome.createdAt,
            ),
      ];

  @override
  Future<List<MlsMessage>> mlsMessages(
    String token, {
    int after = 0,
    int limit = 100,
  }) async =>
      [
        for (final welcome in welcomes)
          if (welcome.syncEventId > after) welcome,
      ];

  @override
  Future<List<MlsPendingChange>> mlsPendingChanges(String token) async => [
        for (final id in epochs.keys)
          if ([
            for (final package in packages.values)
              if ((chats[id]!.contains(package.accountId) ||
                      (reportsExtra &&
                          (extraMembers[id] ?? const [])
                              .contains(package.accountId))) &&
                  !leaves[id]!.contains(package.deviceId))
                (accountId: package.accountId, deviceId: package.deviceId),
          ]
              case final add when add.isNotEmpty)
            MlsPendingChange(
              conversationId: id,
              epoch: epochs[id]!,
              add: add,
              remove: const [],
            ),
      ];
}

AppState _state(_ListApi api, NativeCryptoService crypto) => AppState(
      screenGuard: FakeScreenGuard(),
      apiClientFactory: (_) => api,
      cryptoService: crypto,
      localStore: crypto.localStore,
      syncServiceFactory: (_, __) => _QuietSync(),
    );

/// Pumps until [condition] holds, letting the app's async work run.
Future<void> pumpUntil(WidgetTester tester, bool Function() condition) async {
  for (var i = 0; i < 200 && !condition(); i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 5)),
    );
    await tester.pump(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue);
}

Future<void> _until(bool Function() condition, {int ticks = 200}) async {
  for (var i = 0; i < ticks && !condition(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(condition(), isTrue);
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

class _ApiLists implements DeviceListSource {
  _ApiLists(this.api);
  final _ListApi api;

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) =>
      api.fetchDeviceList('tok', accountId, after: after);
}

class _ListApi extends ApiClient with LegacySyncPageFake {
  _ListApi(this.bindings) : super(baseUrl: _origin);

  final NativeCryptoBindings bindings;
  final List<Uint8List> chain = <Uint8List>[];
  bool acceptGenesis = true;
  int conflictsLeft = 0;
  int revokeAttempts = 0;

  /// Publishes that fail as an unreachable server would.
  int publishFailures = 0;
  final Map<String, List<int>?> revoked = <String, List<int>?>{};
  final List<List<int>> recoveryKeyLists = <List<int>>[];
  List<Device> serverDevices = const <Device>[];

  /// The server's `sealed_sender` switch, as its setup status reports it
  /// (L2-3, condition A). Off by default, like a real server.
  bool sealedSwitch = false;

  @override
  Future<Map<String, Object?>> setupStatus() async => <String, Object?>{
        'sealed_sender': sealedSwitch,
      };

  static const _session = Session(
    baseUrl: _origin,
    token: 'tok',
    accountId: _account,
    deviceId: _own,
  );

  /// Takes [statement] the way L1-2 does: it must be the next version
  /// and verify against the head; else 409 or 400.
  void _take(List<int>? statement) {
    if (statement == null) return;
    if (conflictsLeft > 0) {
      conflictsLeft--;
      // Another device's version landed first (as the server says); the
      // client must refresh, re-sign and send again.
      throw ApiException(
        409,
        '{"error":"device_list_conflict","head_version":${chain.length}}',
      );
    }
    final list = [...chain, Uint8List.fromList(statement)];
    try {
      bindings.checkDeviceListChain(idBytes(_account), list);
    } on NativeCryptoException {
      throw ApiException(400, '{"error":"invalid_device_list"}');
    }
    chain.add(Uint8List.fromList(statement));
  }

  @override
  Future<EnrollmentReservation> reserveOwnerEnrollment({
    String setupToken = '',
  }) async =>
      const EnrollmentReservation(
        id: 'enroll_1',
        accountId: _account,
        deviceId: _own,
        challenge: <int>[1, 2, 3],
      );

  @override
  Future<Session> createOwner({
    required String username,
    required String password,
    required String deviceName,
    required EnrollmentReservation enrollment,
    required EnrollmentCredential credential,
    String setupToken = '',
    String? instanceName,
    List<int>? deviceList,
  }) async {
    if (acceptGenesis) _take(deviceList);
    return _session;
  }

  @override
  Future<List<BlockedAccount>> listBlocks(String token) async =>
      const <BlockedAccount>[];

  int listFetches = 0;
  String listRead = 'normal';

  /// What fetches serve instead of [chain] (a lying server).
  List<Uint8List>? served;

  /// What fetches serve for accounts other than this one.
  final Map<String, List<Uint8List>> others = <String, List<Uint8List>>{};

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String token,
    String accountId, {
    required int after,
  }) async {
    listFetches++;
    if (listRead == 'empty') {
      return const DeviceListPage(headVersion: 0, statements: [], more: false);
    }
    if (listRead == 'missing') return null;
    if (listRead == 'unavailable') throw ApiException(503, '');
    if (accountId != _account) {
      // Other accounts' lists, as a test sets them (null: unknown).
      final other = others[accountId];
      if (other == null) return null;
      return DeviceListPage(
        headVersion: other.length,
        more: false,
        statements: [
          for (var i = after; i < other.length; i++)
            (version: i + 1, statement: other[i]),
        ],
      );
    }
    final rest = (served ?? chain).skip(after).toList();
    return DeviceListPage(
      headVersion: (served ?? chain).length,
      more: false,
      statements: [
        for (var i = 0; i < rest.length; i++)
          (version: after + i + 1, statement: rest[i]),
      ],
    );
  }

  @override
  Future<EnrollmentReservation> reserveRegistrationEnrollment(
    String inviteCode,
  ) =>
      reserveOwnerEnrollment();

  @override
  Future<Session> register({
    required String inviteCode,
    required String username,
    required String password,
    required String deviceName,
    required EnrollmentReservation enrollment,
    required EnrollmentCredential credential,
    List<int>? deviceList,
  }) async {
    if (acceptGenesis) _take(deviceList);
    return _session;
  }

  @override
  Future<int> publishDeviceList(String token, List<int> statement) async {
    if (publishFailures > 0) {
      publishFailures--;
      throw ApiException(503, '');
    }
    _take(statement);
    return chain.length;
  }

  @override
  Future<void> revokeDevice(
    String token,
    String deviceId, {
    List<int>? deviceList,
  }) async {
    revokeAttempts++;
    _take(deviceList);
    revoked[deviceId] = deviceList;
    serverDevices = [
      for (final device in serverDevices)
        if (device.id != deviceId) device,
    ];
  }

  /// What `GET /account/recovery-key` answers (null: none configured).
  RecoveryKeyStatus? recoveryStatus;
  int recentAuthLeft = 0;
  final List<List<int>> putRkIds = <List<int>>[];

  @override
  Future<RecoveryKeyStatus> putRecoveryKey(
    String token, {
    required List<int> rkAuthPub,
    required List<int> rkId,
    List<int>? deviceList,
  }) async {
    if (recentAuthLeft > 0) {
      recentAuthLeft--;
      throw ApiException(403, '{"error":"recent_auth_required"}');
    }
    _take(deviceList);
    putRkIds.add(rkId);
    if (deviceList != null) recoveryKeyLists.add(deviceList);
    return recoveryStatus = RecoveryKeyStatus(
      available: true,
      configured: true,
      setAt: DateTime.utc(2026, 11, 7),
      rkId: Uint8List.fromList(rkId),
    );
  }

  @override
  Future<List<Device>> devices(String token) async => serverDevices;

  @override
  Future<List<Conversation>> conversations(String token) async =>
      const <Conversation>[];

  @override
  Future<void> publishDeviceKeyPackages(
    String token,
    List<List<int>> packages, {
    Duration lifetime = const Duration(days: 14),
  }) async {}

  @override
  Future<List<SyncEvent>> syncEvents(
    String token, {
    int after = 0,
    int limit = 100,
  }) async =>
      const <SyncEvent>[];

  @override
  Future<List<MlsRevocation>> mlsRevocations(String token) async =>
      const <MlsRevocation>[];

  @override
  Future<Map<String, Object?>> pushConfig(String token) async =>
      const <String, Object?>{'enabled': false};

  @override
  Future<List<Invite>> listInvites(String token) async => const <Invite>[];

  @override
  Future<List<Community>> listCommunities(String token) async =>
      const <Community>[];

  @override
  Future<RecoveryKeyStatus> recoveryKeyStatus(String token) async =>
      recoveryStatus ??
      const RecoveryKeyStatus(available: true, configured: false);
}

/// Injects a durable-store failure at each activation boundary.
class _FailingActivationStore extends MemoryLocalStore {
  _FailingActivationStore(this.stage);
  final String stage;
  bool fail = true;

  @override
  Future<void> saveSetting(String name, String value) async {
    if (fail && stage == 'journal' && name.startsWith('l1.activation.')) {
      throw StateError('journal write failed');
    }
    if (fail &&
        stage == 'clear' &&
        name.startsWith('l1.activation.') &&
        value.isEmpty) {
      throw StateError('journal clear failed');
    }
    await super.saveSetting(name, value);
  }

  @override
  Future<void> saveSession(Session session) async {
    if (fail && stage == 'session') throw StateError('session write failed');
    await super.saveSession(session);
  }

  @override
  Future<bool> saveDeviceListPin(
    DeviceListPin pin, {
    required int? expectedVersion,
  }) async {
    if (fail && stage == 'pin') throw StateError('pin write failed');
    return super.saveDeviceListPin(pin, expectedVersion: expectedVersion);
  }

  @override
  Future<void> saveCryptoState(StoredCryptoState state, int cursor) async {
    if (fail && stage == 'crypto') throw StateError('crypto write failed');
    await super.saveCryptoState(state, cursor);
    if (fail && stage == 'crypto-committed') {
      throw StateError('lost crypto write result');
    }
  }
}

/// Uses the production SQLite journal/session/pin primitives across reopen.
/// MLS state is deliberately absent: the injected failure precedes activation.
class _JournalDatabaseStore extends MemoryLocalStore {
  _JournalDatabaseStore(this.database);
  final EncryptedLocalDatabase database;
  bool failPin = false;

  @override
  Future<void> saveSetting(String name, String value) =>
      database.writeMetadata('setting:$name', value);

  @override
  Future<String?> loadSetting(String name) =>
      database.readMetadata('setting:$name');

  @override
  Future<void> saveSession(Session session) => database.writeSessionJson(
        jsonEncode({
          'base_url': session.baseUrl,
          'token': session.token,
          'account_id': session.accountId,
          'device_id': session.deviceId,
        }),
      );

  @override
  Future<Session?> loadSession() async {
    final raw = await database.readSessionJson();
    if (raw == null) return null;
    final value = jsonDecode(raw) as Map<String, dynamic>;
    return Session(
      baseUrl: value['base_url'] as String,
      token: value['token'] as String,
      accountId: value['account_id'] as String,
      deviceId: value['device_id'] as String,
    );
  }

  @override
  Future<DeviceListPin?> loadDeviceListPin(String accountId) =>
      database.readDeviceListPin(accountId);

  @override
  Future<bool> saveDeviceListPin(
    DeviceListPin pin, {
    required int? expectedVersion,
  }) async {
    if (failPin) throw StateError('pin write failed');
    return database.writeDeviceListPin(pin, expectedVersion: expectedVersion);
  }
}

/// Runs one foreground catch-up (sync, reconcile, the L1 audit) to its end.
Future<void> _catchUp(AppState state) async {
  final before = state.lastSyncedAt;
  state.handleAppLifecycleState(AppLifecycleState.resumed);
  await _until(() => state.lastSyncedAt != before, ticks: 600);
  await state.backgroundWorkIdle;
}

/// Signs [deviceId] onto the owner's list (an add) and offers its package.
Future<void> _addSignedDevice(
  NativeCryptoBindings bindings,
  _AuditApi api,
  NativeCryptoService crypto,
  String deviceId,
) async {
  await _publishDeviceAdd(
    api,
    crypto,
    await _signDeviceAdd(bindings, api, crypto, deviceId),
  );
}

/// The owner's next list version adding [deviceId] (signed, not sent), and
/// the device's key package offered by [api].
Future<Uint8List> _signDeviceAdd(
  NativeCryptoBindings bindings,
  _AuditApi api,
  NativeCryptoService crypto,
  String deviceId,
) async {
  final device = bindings.createDevice(_account, deviceId);
  try {
    api.packages[deviceId] = DeviceKeyPackage(
      id: 'kp_$deviceId',
      accountId: _account,
      deviceId: deviceId,
      keyPackage: device.createKeyPackage(),
      ciphersuite: 'MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87',
      expiresAt: DateTime.now().add(const Duration(days: 1)),
    );
    final head =
        bindings.checkDeviceListChain(idBytes(_account), api.chain).head;
    return await crypto.signDeviceList(
      DeviceListBody(
        accountId: idBytes(_account),
        version: head.version + 1,
        prevHash: head.listHash,
        createdAtMs: 2,
        change: DeviceListChange.add,
        entries: [
          ...head.entries,
          DeviceListPair(idBytes(deviceId), device.signingPublicKey()),
        ],
        // L2-3: devices that stay keep their franking keys.
        frankKeys: head.frankKeys,
      ),
    );
  } finally {
    device.close();
  }
}

/// The server takes [statement] and the owner's pin advances to it.
Future<void> _publishDeviceAdd(
  _AuditApi api,
  NativeCryptoService crypto,
  Uint8List statement,
) async {
  api._take(statement);
  await DeviceListPins(
    store: crypto.localStore,
    source: _ApiLists(api),
    verifier: crypto,
  ).pinOwnStep(_account, statement);
}

/// A server for the audit: numbered groups it lists, a pending-change list
/// it controls (empty: it reports nothing), explicit claims by device with
/// per-device 403s, and commit bundles it may refuse.
class _AuditApi extends _DiscoveryApi {
  _AuditApi(super.bindings);
  final Map<String, DeviceKeyPackage> packages = <String, DeviceKeyPackage>{};
  final List<Conversation> groups = <Conversation>[];
  List<MlsPendingChange> pendingList = const <MlsPendingChange>[];
  List<ConversationMember>? memberList;
  Set<String> refuse = const <String>{};
  int refuseStatus = 403;
  bool refuseBundles = false;
  bool bundlesLost = false;
  int refusedBundles = 0;
  bool _servedStale = false;

  /// Whether a pending-change read that listed [pendingList] came before
  /// the first claim (null: no claim yet).
  bool? staleReadBeforeClaim;

  @override
  Future<Conversation> createConversationDetailed(
    String token, {
    required String kind,
    String? title,
    String? communityId,
    String? channelId,
    List<String> memberAccountIds = const [],
    int? retentionSeconds,
  }) async {
    final created = Conversation(
      id: 'conv_${groups.length + 1}',
      kind: kind,
      createdBy: _account,
    );
    groups.add(created);
    return created;
  }

  @override
  Future<List<Conversation>> conversations(String token) async =>
      List<Conversation>.of(groups);

  @override
  Future<List<ConversationMember>> conversationMembers(
    String token,
    String id,
  ) async =>
      memberList ?? [ConversationMember(accountId: _account, role: 'owner')];

  @override
  Future<List<DeviceKeyPackage>> claimDeviceKeyPackages(
    String token,
    String id,
    List<String> deviceIds,
  ) async {
    claims.add(deviceIds);
    staleReadBeforeClaim ??= _servedStale;
    if (deviceIds.any(refuse.contains)) {
      throw ApiException(refuseStatus, '{"error":"forbidden"}');
    }
    if (answer == 'partial') return const <DeviceKeyPackage>[];
    return [
      for (final device in deviceIds)
        if (packages[device] case final DeviceKeyPackage package) package,
    ];
  }

  @override
  Future<int> sendMlsCommitBundle(
    String token,
    String id, {
    required String idempotencyKey,
    required MlsCommitBundle bundle,
  }) async {
    if (bundlesLost) throw const SocketException('offline');
    if (refuseBundles && bundle.added.isNotEmpty) {
      refusedBundles++;
      throw ApiException(409, '{"error":"mls_epoch_conflict"}');
    }
    return super.sendMlsCommitBundle(
      token,
      id,
      idempotencyKey: idempotencyKey,
      bundle: bundle,
    );
  }

  @override
  Future<List<MlsPendingChange>> mlsPendingChanges(String token) async {
    if (pendingList.isNotEmpty) _servedStale = true;
    return pendingList;
  }
}

/// Loses this device's own write of a list version above the limit.
class _RecoveryPinStore extends MemoryLocalStore {
  int? throwAbove;
  int? refuseAbove;

  @override
  Future<bool> saveDeviceListPin(
    DeviceListPin pin, {
    required int? expectedVersion,
  }) async {
    if (throwAbove != null && pin.version > throwAbove!) {
      throw StateError('list write failed');
    }
    if (refuseAbove != null && pin.version > refuseAbove!) return false;
    return super.saveDeviceListPin(pin, expectedVersion: expectedVersion);
  }
}

/// Fails the app's own write of the signed recovery version once, as if
/// the app stopped right after signing.
class _StatementSaveFailsOnce extends MemoryLocalStore {
  bool failed = false;

  @override
  Future<void> saveSetting(String name, String value) async {
    if (!failed && name == 'l1.recovery_list_statement' && value.isNotEmpty) {
      failed = true;
      throw StateError('stopped');
    }
    return super.saveSetting(name, value);
  }
}
