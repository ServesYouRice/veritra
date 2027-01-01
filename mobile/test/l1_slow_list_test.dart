import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/device_lists.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/crypto/mls_commit_bundle.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/crypto/native_crypto_service.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/local_store.dart';

import 'l1_test_lists.dart';
import 'native_test_env.dart';

/// A message is decrypted only once, so its sender is judged right then. A
/// device list that takes longer to read than the app waits has to end like
/// one that cannot be read at all: in what the stored list says (owner,
/// 2026-12-29, docs/crypto.md "Message verdicts"). Real OpenMLS devices and
/// real pins; only the waiting time is shortened.
const _bob = 'acct_bob';
const _bobPhone = 'dev_bob';
const _listId = 0xab;

/// What this device holds about the sender's list.
enum _Stored { listed, removed, alerted, notListed, none }

enum _Read { fails, slow, answers }

void main() {
  final skip = nativeCryptoSkip();
  late NativeCryptoBindings bindings;

  setUp(() {
    bindings = NativeCryptoBindings.open(requireNativeCryptoLibrary());
  });

  /// The outcome of one payload, as a person or the app could notice it.
  Future<Map<String, Object?>> outcome(
    _Kind kind,
    _Stored stored,
    _Read read,
  ) =>
      withShortListWait(() async {
        final chat = await _Chat.start(bindings);
        await chat.holds(_Stored.listed);
        chat.source.read = _Read.fails;
        final first = await chat.send(AppPayloadType.text, {'text': 'first'});
        await chat.receive(first);
        final target = (await chat.rows()).single.key;

        await chat.holds(stored);
        chat.pins.invalidate(_bob);
        chat.source.read = read;
        final reads = chat.source.reads;
        final result = await kind.deliver(chat, target);
        expect(chat.source.reads, greaterThan(reads), reason: 'it was asked');
        final rows = await chat.rows();
        return {
          'result': result,
          'rows': [
            for (final row in rows)
              '${row.key == target ? 'first' : row.key.split(':').first}'
                  ' ${row.kind} ${row.body} ${row.senderRemoved}',
          ],
          'reactions': [
            for (final item in await chat.store.loadReactions('conv_1'))
              item.reaction,
          ],
          'alerts': await chat.store
              .loadSetting(NativeCryptoService.alertHeadSetting(_bob)),
          'sender': (await chat.store.loadApprovalLeaves('conv_1'))
              .singleWhere((leaf) => utf8.decode(leaf.deviceId) == _bobPhone)
              .verdict
              .name,
          'cursor': await chat.store.loadSyncCursor(),
        };
      });

  for (final kind in _Kind.values) {
    for (final stored in _Stored.values) {
      test('a slow read ends like a failed one (${kind.name}, ${stored.name})',
          () async {
        final failed = await outcome(kind, stored, _Read.fails);
        final slow = await outcome(kind, stored, _Read.slow);
        expect(slow, failed);
        // And that is the right end, not only the same one.
        final taken = stored == _Stored.listed ||
            (stored == _Stored.removed && kind != _Kind.alert);
        expect(kind.taken(slow), taken, reason: '$slow');
      }, skip: skip);
    }
  }

  // A message that only the stored list approved is looked at again once the
  // list can be read.
  const unchecked = '$uncheckedSendersPrefix$_bob';
  for (final read in [_Read.fails, _Read.slow]) {
    for (final later in [_Stored.removed, _Stored.listed]) {
      test(
          'a message shown while the list ${read.name}, later ${later.name}, '
          '${later == _Stored.removed ? 'gets the mark' : 'stays as it is'}',
          () async {
        await withShortListWait(() async {
          final chat = await _Chat.start(bindings);
          await chat.holds(_Stored.listed);
          chat.pins.invalidate(_bob);
          chat.source.read = _Read.answers;
          await chat.receive(
            await chat.send(AppPayloadType.text, {'text': 'before'}),
          );
          expect(await chat.store.loadSetting(unchecked), isNull);

          chat.pins.invalidate(_bob);
          chat.source.read = read;
          await chat.receive(
            await chat.send(AppPayloadType.text, {'text': 'meanwhile'}),
          );
          Future<Map<String?, bool>> marks() async => {
                for (final row in await chat.rows())
                  row.body: row.senderRemoved ?? false,
              };
          expect(await marks(), {'before': false, 'meanwhile': false});
          // Another failed read decides nothing.
          chat.source.read = _Read.fails;
          await chat.pins.refresh(_bob, force: true);
          expect(await chat.store.loadSetting(unchecked), isNotNull);
          expect(chat.marked, isEmpty);

          await chat.holds(later);
          chat.source.read = _Read.answers;
          await chat.pins.refresh(_bob, force: true);
          final removed = later == _Stored.removed;
          expect(await marks(), {'before': false, 'meanwhile': removed});
          expect(chat.marked, [
            if (removed) {'conv_1'},
          ]);
          expect(await chat.store.loadSetting(unchecked), isNull);

          // Settled for good: the next check has nothing to decide.
          await chat.holds(_Stored.removed);
          await chat.pins.refresh(_bob, force: true);
          expect(await marks(), {'before': false, 'meanwhile': removed});
        });
      }, skip: skip);
    }
  }

  test('a slow list read while the message is being stored counts', () async {
    await withShortListWait(() async {
      final chat = await _Chat.start(bindings);
      await chat.holds(_Stored.listed);
      chat.pins.invalidate(_bob);
      chat.source.read = _Read.slow;
      // The sender is judged by the stored list; then the answer comes.
      chat.store.onLeavesSaved = () async {
        chat.store.onLeavesSaved = null;
        await chat.holds(_Stored.removed);
        chat.source.answerNow();
        while (!chat.pins.isFresh(_bob)) {
          await Future<void>.delayed(Duration.zero);
        }
      };
      await chat.receive(
        await chat.send(AppPayloadType.text, {'text': 'words'}),
      );
      final row = (await chat.rows()).single;
      expect(row.body, 'words');
      expect(row.senderRemoved, isTrue);
      expect(await chat.store.loadSetting(unchecked), isNull);
    });
  }, skip: skip);

  test('an edit taken while the list fails marks the text it left', () async {
    await withShortListWait(() async {
      final chat = await _Chat.start(bindings);
      await chat.holds(_Stored.listed);
      chat.pins.invalidate(_bob);
      chat.source.read = _Read.answers;
      await chat.receive(
        await chat.send(AppPayloadType.text, {'text': 'first'}),
      );
      chat.pins.invalidate(_bob);
      chat.source.read = _Read.fails;
      await chat.receive(
        await chat.send(AppPayloadType.edit, {
          'message_id': (await chat.rows()).single.key,
          'text': 'second',
        }),
      );
      Future<LocalMessage> edited() async =>
          (await chat.rows()).singleWhere((row) => row.body == 'second');
      expect((await edited()).senderRemoved, isNot(isTrue));
      await chat.holds(_Stored.removed);
      chat.source.read = _Read.answers;
      await chat.pins.refresh(_bob, force: true);
      expect((await edited()).senderRemoved, isTrue);
    });
  }, skip: skip);

  test('a conflict found during the wait counts', () async {
    await withShortListWait(() async {
      final chat = await _Chat.start(bindings);
      await chat.holds(_Stored.listed);
      chat.pins.invalidate(_bob);
      chat.source
        ..read = _Read.slow
        ..onRead = () => unawaited(chat.store.saveDeviceListConflict(
              accountId: _bob,
              version: 3,
              pinnedStatement: const [1],
              otherStatement: const [2],
              recordedAt: 1,
            ));
      await chat.receive(
        await chat.send(AppPayloadType.text, {'text': 'words'}),
      );
      expect((await chat.store.loadDeviceListPin(_bob))!.conflict, isTrue);
      final row = (await chat.rows()).single;
      expect(row.key, startsWith('unapproved:'));
      expect(row.body, isNull);
    });
  }, skip: skip);

  test('the member and direct-chat checks still apply', () async {
    for (final direct in [false, true]) {
      await withShortListWait(() async {
        final chat = await _Chat.start(
          bindings,
          directWith: direct ? 'acct_carol' : null,
        );
        if (!direct) {
          // No member any more, and held before: the list alone does not
          // release it.
          await chat.holds(_Stored.none);
          await chat.crypto.refreshApprovalHold('conv_1');
          chat.authority.members = {'acct_alice', 'acct_carol'};
        }
        await chat.holds(_Stored.listed);
        chat.pins.invalidate(_bob);
        chat.source.read = _Read.slow;
        await chat.receive(
          await chat.send(AppPayloadType.text, {'text': 'words'}),
        );
        final row = (await chat.rows()).single;
        expect(row.key, startsWith('unapproved:'), reason: 'direct $direct');
        expect(row.body, isNull);
      });
    }
  }, skip: skip);

  test('with the real wait of 10 seconds', () async {
    final chat = await _Chat.start(bindings);
    await chat.holds(_Stored.listed);
    chat.pins.invalidate(_bob);
    chat.source.read = _Read.slow;
    final wait = Stopwatch()..start();
    await chat.receive(
      await chat.send(AppPayloadType.text, {'text': 'words'}),
    );
    expect(wait.elapsed, greaterThan(const Duration(seconds: 9)));
    expect((await chat.rows()).single.body, 'words');
  }, skip: skip, timeout: const Timeout(Duration(minutes: 1)));

  test('sending still waits for the list', () async {
    await withShortListWait(() async {
      final chat = await _Chat.start(bindings);
      await chat.holds(_Stored.listed);
      chat.pins.invalidate(_bob);
      chat.source.read = _Read.slow;
      expect(await chat.crypto.refreshApprovalHold('conv_1'), isTrue);
    });
  }, skip: skip);
}

enum _Kind {
  text,
  sealedText,
  edit,
  reaction,
  alert,
  call;

  Future<Object?> deliver(_Chat chat, String target) async {
    switch (this) {
      case text:
        final sent = await chat.send(AppPayloadType.text, {'text': 'words'});
        return (await chat.receive(sent)) != null;
      case sealedText:
        chat.tokens.next = true;
        final sent = await chat.send(AppPayloadType.text, {'text': 'words'});
        expect(sent.sealed, isTrue);
        final opened = await chat.crypto.processSealedApplicationMessage(
          chat.envelope(sent),
          ++chat.events,
        );
        return opened.senderDeviceId;
      case edit:
        await chat.receive(
          await chat.send(
            AppPayloadType.edit,
            {'message_id': target, 'text': 'words'},
          ),
        );
      case reaction:
        await chat.receive(
          await chat.send(
            AppPayloadType.reaction,
            {'message_id': target, 'reaction': '+1'},
          ),
        );
      case alert:
        await chat.receive(
          await chat.send(AppPayloadType.deviceListAlert, {
            'account_id': _bob,
            'head_version': 5,
            'list_id': 'ab' * 32,
          }),
        );
      case call:
        final signal = await chat.sender.encryptCallSignal('conv_1', {
          'kind': 'offer',
          'sdp': 'v=0',
        });
        return chat.crypto.processCallSignal(
          CallSession(
            id: 'call_1',
            conversationId: 'conv_1',
            createdBy: _bob,
            invitedAccountId: 'acct_alice',
            state: 'ringing',
            version: 1,
            metadata: signal.metadata,
            createdAt: DateTime.now().toUtc(),
          ),
          ++chat.events,
        );
    }
    return null;
  }

  /// Whether [outcome] is that of a payload that was used.
  bool taken(Map<String, Object?> outcome) => switch (this) {
        text || sealedText || edit => '${outcome['rows']}'.contains('words'),
        reaction => (outcome['reactions']! as List).isNotEmpty,
        alert => '${outcome['alerts']}'.contains('5:'),
        call => outcome['result'] != null,
      };
}

class _Chat {
  _Chat(
    this.sender,
    this.crypto,
    this.store,
    this.source,
    this.pins,
    this.marked,
  );

  final NativeCryptoService sender;
  final NativeCryptoService crypto;
  final _Store store;
  final _Source source;
  final DeviceListPins pins;
  final _Tokens tokens = _Tokens();
  final _Authority authority = _Authority();
  final List<Set<String>> marked;
  int events = 0;
  int _ids = 0;

  static Future<NativeCryptoService> _device(
    NativeCryptoBindings bindings,
    LocalStore store,
    String account,
    String device,
  ) async {
    final service = NativeCryptoService(bindings: bindings, localStore: store);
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
    return service;
  }

  /// Bob's chat, which Alice, whose app this is, has joined.
  static Future<_Chat> start(
    NativeCryptoBindings bindings, {
    String? directWith,
  }) async {
    final bobStore = MemoryLocalStore();
    final bob = await _device(bindings, bobStore, _bob, _bobPhone);
    final store = _Store();
    final alice = await _device(bindings, store, 'acct_alice', 'dev_alice');
    bob.deviceListPins = TestDeviceLists()
      ..approve(
        'acct_alice',
        'dev_alice',
        await alice.currentSigningKey(),
      );
    if (directWith != null) {
      await store.saveSetting(
        NativeCryptoService.directPersonSetting('conv_1'),
        jsonEncode({
          'account': 'acct_alice',
          'direct': true,
          'person': directWith,
          'asked': true,
          'checked': true,
        }),
      );
    }
    final source = _Source();
    final marked = <Set<String>>[];
    final pins = DeviceListPins(
      store: store,
      source: source,
      verifier: alice,
      onSendersMarked: marked.add,
    );
    alice.deviceListPins = pins;
    final chat = _Chat(bob, alice, store, source, pins, marked);
    bob
      ..conversationAuthority = _Authority()
      ..sealedTokenSource = chat.tokens;
    alice.conversationAuthority = chat.authority;
    chat.tokens.frankContext = SealedFrankContext(
      listedKey: await bob.currentFrankKey(),
      ownerKeys: const <List<int>>[],
    );
    await bob.initializeConversation('conv_1', [
      DeviceKeyPackage(
        id: 'kp_alice',
        deviceId: 'dev_alice',
        accountId: 'acct_alice',
        keyPackage:
            (await alice.createReplenishmentKeyPackages(count: 1)).single,
        ciphersuite: 'MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87',
        expiresAt: DateTime.now().add(const Duration(days: 1)),
      ),
    ]);
    final item = (await bobStore.pendingMlsMessages()).single;
    final bundle = MlsCommitBundle.decode(item.payload);
    await bob.completeCommitBundle(item);
    await alice.processMlsMessage(
      MlsMessage(
        id: 'mls_1',
        conversationId: 'conv_1',
        senderAccountId: _bob,
        senderDeviceId: _bobPhone,
        kind: 'welcome',
        payload: bundle.welcome,
        idempotencyKey: '${item.idempotencyKey}:welcome:dev_alice',
        syncEventId: ++chat.events,
        createdAt: DateTime.now().toUtc(),
        recipientDeviceId: 'dev_alice',
      ),
    );
    return chat;
  }

  Future<void> holds(_Stored stored) async {
    final key = await sender.currentSigningKey();
    store.pin = stored == _Stored.none
        ? null
        : DeviceListPin(
            accountId: _bob,
            version: 3,
            listHash: List<int>.filled(32, 1),
            listId: List<int>.filled(32, _listId),
            headStatement: const <int>[1],
            conflict: false,
            checkedAt: 0,
            keys: [
              DeviceListKeyRow(
                deviceId: utf8.encode('dev_bob_old'),
                signingKey: List<int>.filled(32, 7),
                addedVersion: 1,
                removedVersion: 0,
              ),
              if (stored != _Stored.notListed)
                DeviceListKeyRow(
                  deviceId: utf8.encode(_bobPhone),
                  signingKey: key,
                  addedVersion: 2,
                  removedVersion: stored == _Stored.removed ? 3 : 0,
                ),
            ],
          );
    // Another device of his names a list this one has not seen.
    await store.saveSetting(
      NativeCryptoService.alertHeadSetting(_bob),
      stored == _Stored.alerted ? '9:${'ab' * 32}:dev_bob_old' : '',
    );
  }

  Future<MessageEnvelope> send(
    AppPayloadType type,
    Map<String, Object?> body,
  ) =>
      sender.encryptPayload('conv_1', type, body);

  ReceivedMessageEnvelope envelope(MessageEnvelope sent) =>
      ReceivedMessageEnvelope(
        id: 'srv_${++_ids}',
        conversationId: 'conv_1',
        senderAccountId: sent.sealed ? '' : _bob,
        senderDeviceId: sent.sealed ? '' : _bobPhone,
        idempotencyKey: sent.idempotencyKey,
        ciphertext: sent.ciphertext,
        cryptoProtocol: sent.cryptoProtocol,
        createdAt: DateTime.now().toUtc(),
        frankCommit: sent.frankCommit,
        sealed: sent.sealed,
      );

  Future<List<int>?> receive(MessageEnvelope sent) =>
      crypto.processApplicationMessage(envelope(sent), ++events);

  Future<List<LocalMessage>> rows() => store.loadMessages('conv_1');
}

class _Store extends MemoryLocalStore {
  DeviceListPin? pin;
  Future<void> Function()? onLeavesSaved;

  @override
  Future<void> saveApprovalLeaves(ApprovalLeafChange change) async {
    await super.saveApprovalLeaves(change);
    await onLeavesSaved?.call();
  }

  @override
  Future<DeviceListPin?> loadDeviceListPin(String accountId) async =>
      accountId == _bob ? pin : null;

  @override
  Future<void> saveDeviceListConflict({
    required String accountId,
    required int version,
    required List<int> pinnedStatement,
    required List<int> otherStatement,
    required int recordedAt,
  }) async {
    pin = pin!.copyWith(conflict: true);
  }
}

class _Source implements DeviceListSource {
  _Read read = _Read.fails;
  void Function()? onRead;
  int reads = 0;

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) async {
    reads++;
    onRead?.call();
    if (read == _Read.fails) throw ApiException(503, '');
    if (read == _Read.answers) return _head;
    // Longer than any judgment waits, and no answer but [answerNow]'s.
    return (_waiting = Completer<DeviceListPage?>()).future;
  }

  Completer<DeviceListPage?>? _waiting;

  void answerNow() => _waiting!.complete(_head);

  /// The stored head again: what the pin says is confirmed.
  static final _head = DeviceListPage(
    headVersion: 3,
    statements: [
      (version: 3, statement: Uint8List.fromList(const [1])),
    ],
    more: false,
  );
}

class _Tokens implements SealedTokenSource {
  bool next = false;

  @override
  SealedFrankContext? frankContext;

  @override
  Future<SealedToken?> takeFor(String conversationId) async {
    if (!next) return null;
    next = false;
    return SealedToken(
      conversationId: conversationId,
      keyId: 'k' * 32,
      epoch: 20000,
      nonce: List<int>.filled(32, 3),
      output: List<int>.filled(64, 9),
    );
  }

  @override
  Future<void> putBack(SealedToken token) async {}
}

class _Authority implements ConversationAuthority {
  Set<String> members = const {'acct_alice', _bob};

  @override
  String? conversationKind(String conversationId) => 'dm';
  @override
  String? conversationChannel(String conversationId) => null;
  @override
  Set<String> memberAccounts(String conversationId) => members;
  @override
  String? roleOf(String conversationId, String accountId) => 'member';
}
