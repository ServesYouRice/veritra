// "This chat" search: the conversation scope is applied by the store, before
// its result limit, so a busier chat cannot crowd an older match out.
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/local_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory directory;
  late List<EncryptedLocalDatabase> databases;

  setUp(() async {
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    directory = await Directory.systemTemp.createTemp('veritra-search-');
    databases = <EncryptedLocalDatabase>[];
  });

  tearDown(() async {
    for (final database in databases) {
      await database.close();
    }
    await SecureLocalStore.releaseInstanceLocks();
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  SecureLocalStore createStore() => SecureLocalStore(
        storage: const FlutterSecureStorage(),
        directoryProvider: () async => directory,
        databaseFactory: (file, keyHex) {
          final database = openEncryptedLocalDatabase(file, keyHex);
          databases.add(database);
          return database;
        },
      );

  Future<void> seed(LocalStore store) async {
    await store.saveCryptoState(
      StoredCryptoState(
        counter: 1,
        stateKey: List<int>.filled(32, 1),
        sealedState: <int>[1],
      ),
      0,
    );
    await store.saveProjection(
      <Conversation>[
        Conversation(id: 'conv_quiet', kind: 'group'),
        Conversation(id: 'conv_busy', kind: 'group'),
      ],
      const <String, List<ReceivedMessageEnvelope>>{},
    );
  }

  Future<void> receive(
    LocalStore store,
    String conversationId,
    String id,
    String body, {
    required int createdAt,
  }) async {
    final counter = (await store.loadCryptoState())!.counter;
    final cursor = await store.loadSyncCursor();
    await store.commitMlsTransition(MlsStateTransition(
      messageId: 'application:${cursor + 1}',
      conversationId: conversationId,
      expectedCounter: counter,
      expectedCursor: cursor,
      state: StoredCryptoState(
        counter: counter + 1,
        stateKey: List<int>.filled(32, 1),
        sealedState: <int>[counter + 1],
      ),
      cursor: cursor + 1,
      messageEffects: <MessageEffect>[
        InsertMessageEffect(
          key: 'dev_peer:$id',
          serverMessageId: 'msg_$id',
          conversationId: conversationId,
          senderAccountId: 'acct_peer',
          senderDeviceId: 'dev_peer',
          kind: LocalMessageKind.text,
          body: body,
          createdAt: createdAt,
          state: LocalMessageState.received,
        ),
      ],
    ));
  }

  final stores = <String, LocalStore Function()>{
    'memory': MemoryLocalStore.new,
    'encrypted': createStore,
  };

  for (final MapEntry(key: name, value: make) in stores.entries) {
    test('$name store: one chat is searched before the limit applies',
        () async {
      final store = make();
      await seed(store);
      await receive(store, 'conv_quiet', 'old', 'invoice from march',
          createdAt: 1000);
      for (var i = 0; i < 60; i++) {
        await receive(store, 'conv_busy', 'busy$i', 'invoice number $i',
            createdAt: 2000 + i);
      }

      // Across all chats the 50 newest hits are all from the busy chat.
      final all = await store.searchMessages('invoice');
      expect(all, hasLength(50));
      expect(all.every((hit) => hit.conversationId == 'conv_busy'), isTrue);

      final scoped =
          await store.searchMessages('invoice', conversationId: 'conv_quiet');
      expect(scoped.map((hit) => hit.key), <String>['dev_peer:old']);

      final busy =
          await store.searchMessages('invoice', conversationId: 'conv_busy');
      expect(busy, hasLength(50));
      expect(busy.every((hit) => hit.conversationId == 'conv_busy'), isTrue);
    });
  }
}
