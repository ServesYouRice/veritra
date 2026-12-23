import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';

import 'schema_fixtures.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/features/chat/chat_screen.dart';
import 'package:private_messenger/features/search/search_screen.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/storage/message_search.dart';
import 'package:private_messenger/sync/sync_service.dart';

import 'test_crypto_service.dart';

/// W10: search finds the message text this device holds, through an index in
/// the encrypted local database, and nothing about it reaches the server.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('words and snippets', () {
    test('a query becomes plain words, however odd the input', () {
      expect(searchTerms('Hello, WORLD!'), <String>['hello', 'world']);
      expect(searchTerms('  "quoted" NEAR( OR * - ^ :col '), <String>[
        'quoted',
        'near',
        'or',
        'col',
      ]);
      expect(searchTerms('ćevapi Ђорђе 42'), <String>['ćevapi', 'ђорђе', '42']);
      expect(searchTerms('!!!'), isEmpty);
      expect(
        searchTerms(List<String>.generate(20, (i) => 'w$i').join(' ')),
        hasLength(maxSearchTerms),
      );
      expect(ftsQueryFor(<String>['a', 'b"c']), '"a" "b""c"*');
    });

    test('a snippet marks the matches and keeps the text', () {
      final snippet = snippetFor('Meet me at the Station at noon', <String>[
        'station',
      ]);
      expect(snippet, 'Meet me at the \u0001Station\u0002 at noon');
      final long = '${'word ' * 40}needle${' word' * 40}';
      final cut = snippetFor(long, <String>['needle']);
      expect(cut, contains('\u0001needle\u0002'));
      expect(cut.startsWith('…'), isTrue);
      expect(cut.endsWith('…'), isTrue);
      expect(cut.length, lessThan(130));
    });
  });

  group('encrypted database', () {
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
      await _deleteTempDirectory(directory);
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

    Future<EncryptedLocalDatabase> open(SecureLocalStore store) async {
      await store.saveSyncCursor(0);
      return databases.last;
    }

    InsertMessageEffect message(
      String id,
      String body, {
      int at = 1,
      String conversation = 'conv_1',
      String kind = LocalMessageKind.text,
      int? expiresAt,
      String? channelId,
    }) =>
        InsertMessageEffect(
          key: 'dev_peer:$id',
          serverMessageId: id,
          conversationId: conversation,
          senderAccountId: 'acct_peer',
          senderDeviceId: 'dev_peer',
          kind: kind,
          body: body,
          createdAt: at,
          state: LocalMessageState.received,
          expiresAt: expiresAt,
          channelId: channelId,
        );

    Future<List<String>> found(SecureLocalStore store, String query) async => [
          for (final hit in await store.searchMessages(query)) hit.key,
        ];

    /// Every term the index still holds, as the index itself reports them.
    Future<Set<String>> indexedTerms(EncryptedLocalDatabase database) async {
      await database.customStatement(
        'CREATE VIRTUAL TABLE IF NOT EXISTS temp.search_terms USING '
        "fts5vocab(main, 'local_message_search', 'row')",
      );
      final rows = await database
          .customSelect('SELECT term FROM temp.search_terms')
          .get();
      return {for (final row in rows) row.read<String>('term')};
    }

    test('FTS5 is available in this build', () async {
      final database = await open(createStore());
      final row = await database
          .customSelect("SELECT sqlite_compileoption_used('ENABLE_FTS5') AS ok")
          .getSingle();
      expect(row.read<int>('ok'), 1);
      final table = await database
          .customSelect(
            "SELECT sql FROM sqlite_master "
            "WHERE name = 'local_message_search'",
          )
          .getSingle();
      expect(table.read<String>('sql'), contains('fts5'));
    });

    test('finds words without regard to case, accents or word end', () async {
      final store = createStore();
      final database = await open(store);
      await database.applyMessageEffects(<MessageEffect>[
        message('a', 'Meet me at the station at noon', at: 10),
        message('b', 'Ćevapi for dinner, anyone?', at: 20),
        message('c', 'Station closed, take the bus', at: 30),
        message('d', 'Привет, где станция?', at: 40),
      ]);
      // Newest first.
      expect(await found(store, 'station'), <String>[
        'dev_peer:c',
        'dev_peer:a',
      ]);
      expect(await found(store, 'STATION noon'), <String>['dev_peer:a']);
      expect(
          await found(store, 'stat'),
          <String>[
            'dev_peer:c',
            'dev_peer:a',
          ],
          reason: 'the last word may be unfinished');
      expect(await found(store, 'cevapi'), <String>['dev_peer:b']);
      expect(await found(store, 'ЧЕВАПИ'), isEmpty);
      expect(await found(store, 'станция'), <String>['dev_peer:d']);
      expect(
        await found(store, 'dinner bus'),
        isEmpty,
        reason: 'every word has to match',
      );
      expect(await found(store, ''), isEmpty);
      expect(await found(store, '   '), isEmpty);
      final hit = (await store.searchMessages('noon')).single;
      expect(hit.conversationId, 'conv_1');
      expect(hit.snippet, contains('\u0001noon\u0002'));
      expect(hit.createdAt, 10);
    });

    test('odd input is just words, never search syntax', () async {
      final store = createStore();
      final database = await open(store);
      await database.applyMessageEffects(<MessageEffect>[
        message('a', 'plain text with a "quote" and OR and AND'),
      ]);
      for (final input in <String>[
        '"',
        '""',
        'a OR',
        'NEAR(a b)',
        '*',
        'body:plain',
        '-plain',
        '^plain',
        'plain AND',
        '(',
        "'; DROP TABLE local_messages; --",
      ]) {
        await store.searchMessages(input); // must not throw
      }
      // A column filter is just two words here, and the text has no "body".
      expect(await found(store, 'body:plain'), isEmpty);
      expect(await found(store, 'plain:'), <String>['dev_peer:a']);
      expect(await found(store, '"quote"'), <String>['dev_peer:a']);
      expect(
        (await database.select(database.localMessages).get()),
        hasLength(1),
      );
    });

    test('only message text is indexed', () async {
      final store = createStore();
      final database = await open(store);
      await database.applyMessageEffects(<MessageEffect>[
        message('a', 'visible words'),
        message(
          'b',
          '[{"key":"secretattachmentkey"}]',
          kind: LocalMessageKind.attachment,
        ),
        message('c', 'unverifiable words', kind: LocalMessageKind.unverifiable),
        message('d', 'action words', kind: LocalMessageKind.action),
      ]);
      expect(await found(store, 'words'), <String>['dev_peer:a']);
      expect(await found(store, 'secretattachmentkey'), isEmpty);
      expect(await indexedTerms(database), <String>{'visible', 'words'});
    });

    test('an edit replaces the indexed text, a delete removes it', () async {
      final store = createStore();
      final database = await open(store);
      await database.applyMessageEffects(<MessageEffect>[
        message('a', 'first draft wording'),
      ]);
      await database.applyMessageEffects(<MessageEffect>[
        const EditMessageEffect(
          targetKey: 'dev_peer:a',
          editorAccountId: 'acct_peer',
          body: 'second version',
          at: 5,
        ),
      ]);
      expect(await found(store, 'wording'), isEmpty);
      expect(await found(store, 'second'), <String>['dev_peer:a']);
      expect(await indexedTerms(database), <String>{'second', 'version'});

      await database.applyMessageEffects(<MessageEffect>[
        const DeleteMessageEffect(
          targetKey: 'dev_peer:a',
          deleterAccountId: 'acct_peer',
          at: 6,
        ),
      ]);
      expect(await found(store, 'second'), isEmpty);
      expect(
        await indexedTerms(database),
        isEmpty,
        reason: 'deleted text leaves the index, not just the results',
      );
    });

    test('expired messages leave the index with the purge', () async {
      final store = createStore();
      final database = await open(store);
      final soon = DateTime.now().toUtc().add(const Duration(seconds: 2));
      await database.applyMessageEffects(<MessageEffect>[
        message(
          'gone',
          'ephemeralsecret words',
          expiresAt: soon.millisecondsSinceEpoch,
        ),
        message('kept', 'permanent words'),
      ]);
      expect(await found(store, 'ephemeralsecret'), <String>['dev_peer:gone']);
      // A hit says when it expires, so a shown result can leave on time.
      expect(
        (await store.searchMessages('ephemeralsecret')).single.expiresAt,
        soon.millisecondsSinceEpoch,
      );
      await store.purgeExpiredMessages(
        now: soon.add(const Duration(seconds: 1)),
      );
      expect(await found(store, 'ephemeralsecret'), isEmpty);
      expect(await found(store, 'words'), <String>['dev_peer:kept']);
      expect(await indexedTerms(database), <String>{'permanent', 'words'});
    });

    test('a hit names the channel its message was posted in', () async {
      final store = createStore();
      final database = await open(store);
      await database.applyMessageEffects(<MessageEffect>[
        message('a', 'channel words', channelId: 'chan_a'),
      ]);
      final hit = (await store.searchMessages('channel')).single;
      expect(hit.channelId, 'chan_a');
    });

    test('the newest rows come a page at a time, newest first', () async {
      final store = createStore();
      final database = await open(store);
      final later = DateTime.now().toUtc().add(const Duration(hours: 1));
      await database.applyMessageEffects(<MessageEffect>[
        message('a', 'one', at: 1),
        message('c', 'three', at: 3),
        message('b', 'two', at: 2),
        message('d', 'gone', at: 4, expiresAt: 5),
        message('e', 'other chat', at: 9, conversation: 'conv_2'),
        message('f', 'tie', at: 3, expiresAt: later.millisecondsSinceEpoch),
      ]);
      Future<List<String>> keys(int limit, int offset) async => [
            for (final row in await store.loadNewestMessages('conv_1',
                limit: limit, offset: offset))
              row.key,
          ];
      expect(await keys(2, 0), <String>['dev_peer:c', 'dev_peer:f']);
      expect(await keys(2, 2), <String>['dev_peer:b', 'dev_peer:a']);
      expect(await keys(2, 4), isEmpty);
    });

    test('signing out and resetting empty the index', () async {
      final store = createStore();
      final database = await open(store);
      await database.applyMessageEffects(<MessageEffect>[
        message('a', 'remember this phrase'),
      ]);
      expect(await found(store, 'phrase'), isNotEmpty);
      await store.clear();
      expect(await found(store, 'phrase'), isEmpty);
      expect(await indexedTerms(database), isEmpty);
      final left = await database
          .customSelect('SELECT count(*) AS n FROM local_message_search')
          .getSingle();
      expect(left.read<int>('n'), 0);
    });

    test('an upgrade from schema 11 indexes the text already stored', () async {
      final store = createStore();
      final database = await open(store);
      await database.applyMessageEffects(<MessageEffect>[
        message('a', 'written before the index', at: 1),
        message('b', 'attachment', kind: LocalMessageKind.attachment),
      ]);
      for (final trigger in <String>[
        'local_messages_search_ai',
        'local_messages_search_au',
        'local_messages_search_ad',
      ]) {
        await database.customStatement('DROP TRIGGER $trigger');
      }
      await database.customStatement('DROP TABLE local_message_search');
      await database.customStatement('DROP INDEX local_messages_search_id');
      await database.customStatement(
        'ALTER TABLE local_messages DROP COLUMN search_id',
      );
      await stripW8Schema(database);
      await database.customStatement('PRAGMA user_version = 11');
      await database.close();
      databases.removeLast();

      final upgraded = createStore();
      expect(await found(upgraded, 'index'), <String>['dev_peer:a']);
      final reopened = databases.last;
      // The backfill takes message text only: an attachment body (which
      // carries key material) is not indexed.
      expect(await found(upgraded, 'attachment'), isEmpty);
      expect(await indexedTerms(reopened), <String>{
        'written',
        'before',
        'the',
        'index',
      });
      final version =
          await reopened.customSelect('PRAGMA user_version').getSingle();
      expect(
        version.read<int>('user_version'),
        EncryptedLocalDatabase.currentSchemaVersion,
      );
      // And it stays in step afterwards.
      await reopened.applyMessageEffects(<MessageEffect>[
        message('c', 'written after the index', at: 3),
      ]);
      expect(await found(upgraded, 'index'), <String>[
        'dev_peer:c',
        'dev_peer:a',
      ]);
    });

    test(
      'text past its expiry is hidden even if its delete never ran',
      () async {
        final store = createStore();
        final database = await open(store);
        await database.applyMessageEffects(<MessageEffect>[
          message('kept', 'visible phrase'),
        ]);
        // A row that outlived its expiry, as after a failed purge.
        await database.customStatement(
          'INSERT INTO local_messages (key, conversation_id, '
          'sender_account_id, sender_device_id, kind, body, created_at, state, '
          "expires_at) VALUES ('dev_peer:old', 'conv_1', 'acct_peer', "
          "'dev_peer', 'text', 'stale phrase', 1, 'received', ?)",
          <Object?>[DateTime.now().millisecondsSinceEpoch - 1000],
        );
        expect(await found(store, 'phrase'), <String>['dev_peer:kept']);
        expect(
          (await store.loadMessages('conv_1')).map((item) => item.key),
          <String>['dev_peer:kept'],
        );
      },
    );
  });

  test('the memory store searches the same way', () async {
    final store = MemoryLocalStore();
    await store.saveCryptoState(
      StoredCryptoState(
        counter: 1,
        stateKey: List<int>.filled(32, 1),
        sealedState: <int>[1],
      ),
      0,
    );
    await store.commitMlsTransition(
      MlsStateTransition(
        messageId: 'm1',
        conversationId: 'conv_1',
        expectedCounter: 1,
        expectedCursor: 0,
        state: StoredCryptoState(
          counter: 2,
          stateKey: List<int>.filled(32, 1),
          sealedState: <int>[2],
        ),
        cursor: 1,
        messageEffects: <MessageEffect>[
          const InsertMessageEffect(
            key: 'dev_peer:a',
            conversationId: 'conv_1',
            senderAccountId: 'acct_peer',
            senderDeviceId: 'dev_peer',
            kind: LocalMessageKind.text,
            body: 'Meet at the Station',
            createdAt: 1,
            state: LocalMessageState.received,
          ),
        ],
      ),
    );
    final hits = await store.searchMessages('station meet');
    expect(hits.single.key, 'dev_peer:a');
    expect(await store.searchMessages('absent'), isEmpty);
  });

  testWidgets('opening a result scrolls to that message and marks it', (
    tester,
  ) async {
    final store = MemoryLocalStore();
    await store.saveCryptoState(
      StoredCryptoState(
        counter: 1,
        stateKey: List<int>.filled(32, 1),
        sealedState: <int>[1],
      ),
      0,
    );
    await store.commitMlsTransition(
      MlsStateTransition(
        messageId: 'm1',
        conversationId: 'conv_1',
        expectedCounter: 1,
        expectedCursor: 0,
        state: StoredCryptoState(
          counter: 2,
          stateKey: List<int>.filled(32, 1),
          sealedState: <int>[2],
        ),
        cursor: 1,
        messageEffects: <MessageEffect>[
          for (var i = 1; i <= 150; i++)
            InsertMessageEffect(
              key: 'dev_peer:m$i',
              conversationId: 'conv_1',
              senderAccountId: 'acct_peer',
              senderDeviceId: 'dev_peer',
              kind: LocalMessageKind.text,
              body: 'message number $i',
              createdAt: DateTime.utc(
                2026,
                10,
                24,
                8,
                0,
                i,
              ).millisecondsSinceEpoch,
              state: LocalMessageState.received,
            ),
        ],
      ),
    );
    final state = AppState(
      apiClientFactory: (_) => _SearchApi(),
      cryptoService: _MlsStub(),
      localStore: store,
      syncServiceFactory: (_, __) => _IdleSync(),
    )
      ..session = const Session(
        baseUrl: 'https://localhost:8080',
        token: 'token',
        accountId: 'acct_own',
        deviceId: 'dev_own',
      )
      ..conversations = <Conversation>[
        Conversation(id: 'conv_1', kind: 'group', title: 'Team'),
      ];
    await state.refreshHistory('conv_1');
    expect(state.timelineFor('conv_1'), hasLength(150));

    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          state: state,
          conversationId: 'conv_1',
          initialMessageKey: 'dev_peer:m12',
        ),
      ),
    );
    await tester.pumpAndSettle();
    // Message 12 is far back: it is on screen, and the newest is not.
    expect(find.text('message number 12'), findsOneWidget);
    expect(find.text('message number 150'), findsNothing);
    expect(find.byTooltip('Jump to latest'), findsOneWidget);
    // The mark goes by itself.
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('message number 12'), findsOneWidget);

    // A message this device no longer holds leaves the chat where it was.
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MaterialApp(
        home: ChatScreen(
          state: state,
          conversationId: 'conv_1',
          initialMessageKey: 'dev_peer:gone',
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('message number 150'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  group('search screen', () {
    late MemoryLocalStore store;
    late _RecordingHttpClient http;
    late _SearchApi api;
    late AppState state;

    Future<void> start({String? channelId, int? expiresAt}) async {
      store = MemoryLocalStore();
      await store.saveSession(
        const Session(
          baseUrl: 'https://localhost:8080',
          token: 'token',
          accountId: 'acct_own',
          deviceId: 'dev_own',
        ),
      );
      await store.saveCryptoState(
        StoredCryptoState(
          counter: 1,
          stateKey: List<int>.filled(32, 1),
          sealedState: <int>[1],
        ),
        0,
      );
      await store.commitMlsTransition(
        MlsStateTransition(
          messageId: 'm1',
          conversationId: 'conv_1',
          expectedCounter: 1,
          expectedCursor: 0,
          state: StoredCryptoState(
            counter: 2,
            stateKey: List<int>.filled(32, 1),
            sealedState: <int>[2],
          ),
          cursor: 1,
          messageEffects: <MessageEffect>[
            InsertMessageEffect(
              key: 'dev_peer:a',
              conversationId: 'conv_1',
              senderAccountId: 'acct_peer',
              senderDeviceId: 'dev_peer',
              kind: LocalMessageKind.text,
              body: 'The launch code is swordfish',
              channelId: channelId,
              expiresAt: expiresAt,
              createdAt: 1,
              state: LocalMessageState.received,
            ),
          ],
        ),
      );
      http = _RecordingHttpClient();
      api = _SearchApi(httpClient: http);
      state = AppState(
        apiClientFactory: (_) => api,
        cryptoService: TestOnlyCryptoService(),
        localStore: store,
        syncServiceFactory: (_, __) => _IdleSync(),
      );
      await state.tryRestoreSession();
    }

    Widget app(Widget child) => MaterialApp(home: child);

    testWidgets(
        'a message search shows the chat name and never calls the '
        'server', (tester) async {
      await start();
      await tester.pumpWidget(app(SearchScreen(state: state)));
      await tester.pumpAndSettle();
      expect(find.text('Search this device'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'swordfish');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.text('Team'), findsOneWidget, reason: 'the chat name');
      expect(
        find.textContaining('launch code', findRichText: true),
        findsOneWidget,
      );
      expect(
        api.metadataQueries,
        isEmpty,
        reason: 'message text must stay on this device',
      );

      // Switching mode never carries the words over to the server: the field
      // is cleared and nothing is asked until something new is typed.
      await tester.tap(find.text('People'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(api.metadataQueries, isEmpty);
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        isEmpty,
      );
      // A person is looked up as '@' and a username (a bare word may be a
      // community name and stays on the device).
      await tester.enterText(find.byType(TextField), '@alice');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(
        api.metadataQueries,
        isEmpty,
        reason: 'the account lookup waits for a submit',
      );
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pumpAndSettle();
      expect(api.metadataQueries, <String>['alice']);

      // Every request any other endpoint made went through the recording
      // client: none carried the words or the text they matched.
      for (final request in http.requests) {
        for (final secret in <String>['swordfish', 'launch code']) {
          expect(
            request.toLowerCase(),
            isNot(contains(secret)),
            reason: request,
          );
        }
      }
      // The spy does see what goes past the overrides.
      final before = http.requests.length;
      await tester.runAsync(
        () => expectLater(
          api.syncEvents('token', after: 0, limit: 1),
          throwsA(anything),
        ),
      );
      expect(http.requests.length, before + 1);
      state.dispose();
    });

    testWidgets('search holds the screen guard while it is open',
        (tester) async {
      await start();
      // Previews off: nothing behind Search asks for the guard.
      await state.setShowChatPreviews(false);
      expect(state.screenGuardChats, isTrue);
      expect(state.isScreenGuardActive, isFalse);
      await tester.pumpWidget(app(SearchScreen(state: state)));
      await tester.enterText(find.byType(TextField), 'swordfish');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.textContaining('launch code', findRichText: true),
          findsOneWidget);
      expect(state.isScreenGuardActive, isTrue);
      await tester.pumpWidget(const SizedBox());
      expect(state.isScreenGuardActive, isFalse);
      state.dispose();
    });

    Future<void> showHit(WidgetTester tester) async {
      await tester.pumpWidget(app(SearchScreen(state: state)));
      await tester.enterText(find.byType(TextField), 'swordfish');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(find.textContaining('launch code', findRichText: true),
          findsOneWidget);
    }

    Finder snippet() => find.textContaining('launch code', findRichText: true);

    testWidgets('a deleted message leaves shown results', (tester) async {
      await start();
      await showHit(tester);
      final msg = (await store.loadMessages('conv_1')).single;
      expect(await state.deleteMessageForMe(msg), isTrue);
      await state.finishDeleteForMe(msg.key);
      await tester.pumpAndSettle();
      expect(await state.searchMessages('swordfish'), isEmpty);
      expect(snippet(), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('a message hidden for Undo leaves shown results at once',
        (tester) async {
      await start();
      await showHit(tester);
      final msg = (await store.loadMessages('conv_1')).single;
      expect(await state.deleteMessageForMe(msg), isTrue);
      await tester.pumpAndSettle();
      expect(snippet(), findsNothing);
      await state.finishDeleteForMe(msg.key);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('an edited message shows its new text', (tester) async {
      await start();
      await showHit(tester);
      await store.commitMlsTransition(
        MlsStateTransition(
          messageId: 'm2',
          conversationId: 'conv_1',
          expectedCounter: 2,
          expectedCursor: 1,
          state: StoredCryptoState(
            counter: 3,
            stateKey: List<int>.filled(32, 1),
            sealedState: <int>[3],
          ),
          cursor: 2,
          messageEffects: const <MessageEffect>[
            EditMessageEffect(
              targetKey: 'dev_peer:a',
              editorAccountId: 'acct_peer',
              body: 'Nothing to see',
              at: 2,
            ),
          ],
        ),
      );
      await state.refreshHistory('conv_1');
      await tester.pumpAndSettle();
      expect(snippet(), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('an expired message leaves shown results when it expires',
        (tester) async {
      final at = DateTime.now().millisecondsSinceEpoch + 500;
      await start(expiresAt: at);
      await showHit(tester);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 600)),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(snippet(), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('a result gone before it is tapped does not open',
        (tester) async {
      await start();
      await showHit(tester);
      // Deleted without telling the app state: only the tap's check sees it.
      await store.hideMessage('conv_1', 'dev_peer:a');
      await tester.tap(snippet().last);
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      expect(snippet(), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('a result opens the channel it was posted in', (tester) async {
      await start(channelId: 'chan_a');
      state.conversations = [
        Conversation(
            id: 'conv_1', kind: 'community_shared', communityId: 'comm')
      ];
      state.channelsByCommunity = {
        'comm': [
          for (final id in ['chan_a', 'chan_b'])
            Channel(
                id: id,
                name: id,
                communityId: 'comm',
                kind: 'open',
                conversationId: 'conv_1',
                layoutGeneration: 1)
        ]
      };
      state.selectChannel('conv_1', 'chan_b');
      await showHit(tester);
      await tester.tap(snippet().last);
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(state.selectedChannelFor('conv_1'), 'chan_a');
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('closing a result\'s chat shows the earlier channel again',
        (tester) async {
      await start(channelId: 'chan_a');
      state.conversations = [
        Conversation(
            id: 'conv_1', kind: 'community_shared', communityId: 'comm')
      ];
      state.channelsByCommunity = {
        'comm': [
          for (final id in ['chan_a', 'chan_b'])
            Channel(
                id: id,
                name: id,
                communityId: 'comm',
                kind: 'open',
                conversationId: 'conv_1',
                layoutGeneration: 1)
        ]
      };
      state.selectChannel('conv_1', 'chan_b');
      await showHit(tester);
      // A fast double tap opens one chat.
      await tester.tap(snippet().last);
      await tester.tap(snippet().last, warnIfMissed: false);
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsOneWidget);
      expect(state.selectedChannelFor('conv_1'), 'chan_a');
      Navigator.of(tester.element(find.byType(ChatScreen))).pop();
      await tester.pumpAndSettle();
      expect(find.byType(ChatScreen), findsNothing);
      expect(state.selectedChannelFor('conv_1'), 'chan_b');
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('an ended session clears and closes Search', (tester) async {
      await start();
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SearchScreen(state: state),
              ),
            ),
            child: const Text('open search'),
          ),
        ),
      ));
      await tester.tap(find.text('open search'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'swordfish');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      expect(snippet(), findsOneWidget);
      api.unauthorized = true;
      unawaited(state.refreshConversations());
      for (var i = 0; i < 20 && state.session != null; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
      }
      await tester.pump(const Duration(seconds: 1));
      expect(state.session, isNull);
      expect(snippet(), findsNothing);
      expect(find.byType(SearchScreen), findsNothing);
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('a result whose channel is gone leaves the selection',
        (tester) async {
      await start(channelId: 'chan_gone');
      state.conversations = [
        Conversation(
            id: 'conv_1', kind: 'community_shared', communityId: 'comm')
      ];
      state.channelsByCommunity = {
        'comm': [
          Channel(
              id: 'chan_b',
              name: 'chan_b',
              communityId: 'comm',
              kind: 'open',
              conversationId: 'conv_1',
              layoutGeneration: 1)
        ]
      };
      state.selectChannel('conv_1', 'chan_b');
      await showHit(tester);
      await tester.tap(snippet().last);
      await tester.pumpAndSettle();
      expect(state.selectedChannelFor('conv_1'), 'chan_b');
      await tester.pumpWidget(const SizedBox());
      state.dispose();
    });

    testWidgets('tapping a result opens that chat at the message', (
      tester,
    ) async {
      await start();
      await tester.pumpWidget(app(SearchScreen(state: state)));
      await tester.enterText(find.byType(TextField), 'swordfish');
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Team'));
      await tester.pumpAndSettle();
      final chat = tester.widget<ChatScreen>(find.byType(ChatScreen));
      expect(chat.conversationId, 'conv_1');
      expect(chat.initialMessageKey, 'dev_peer:a');
      state.dispose();
    });
  });
}

class _MlsStub implements MlsConversationCryptoService {
  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _SearchApi extends ApiClient {
  _SearchApi({super.httpClient}) : super(baseUrl: 'https://localhost:8080');

  final List<String> metadataQueries = <String>[];

  /// When set, the server answers 401: the session has ended.
  bool unauthorized = false;

  @override
  Future<List<Conversation>> conversations(String token) async {
    if (unauthorized) throw ApiException(401);
    return <Conversation>[
      Conversation(id: 'conv_1', kind: 'group', title: 'Team'),
    ];
  }

  @override
  Future<List<Device>> devices(String token) async => <Device>[];

  @override
  Future<MessagePage> listMessagePage(
    String token,
    String conversationId, {
    int limit = 50,
    String? before,
  }) async =>
      const MessagePage(messages: <ReceivedMessageEnvelope>[]);

  @override
  Future<ConversationMute> conversationMute(
    String token,
    String conversationId,
  ) async =>
      const ConversationMute(muted: false);

  @override
  Future<List<ConversationMember>> conversationMembers(
    String token,
    String conversationId,
  ) async =>
      <ConversationMember>[];

  @override
  Future<List<MetadataSearchResult>> searchMetadata(
    String token,
    String query, {
    int limit = 20,
    int offset = 0,
  }) async {
    metadataQueries.add(query);
    return <MetadataSearchResult>[];
  }
}

/// Records every request the real [ApiClient] code opens: method, URL,
/// headers and body, then fails it as if offline. Nothing leaves the test.
class _RecordingHttpClient implements HttpClient {
  final List<_RecordingRequest> _opened = <_RecordingRequest>[];

  /// Each request as `METHOD url | header | body…`.
  List<String> get requests => <String>[
        for (final request in _opened) request.record,
      ];

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async {
    final request = _RecordingRequest('$method $url');
    _opened.add(request);
    return request;
  }

  @override
  void close({bool force = false}) {}

  @override
  dynamic noSuchMethod(Invocation invocation) {
    // Settings such as connectionTimeout are accepted and ignored.
    if (invocation.isSetter) return null;
    throw UnimplementedError('${invocation.memberName}');
  }
}

class _RecordingRequest implements HttpClientRequest {
  _RecordingRequest(this.record);

  String record;

  void _add(Object? data) => record = '$record | $data';

  @override
  late final HttpHeaders headers = _RecordingHeaders(_add);

  @override
  void write(Object? object) => _add(object);

  @override
  void add(List<int> data) => _add(String.fromCharCodes(data));

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  Future<HttpClientResponse> close() async =>
      throw const SocketException('offline in this test');

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter) return null;
    throw UnimplementedError('${invocation.memberName}');
  }
}

class _RecordingHeaders implements HttpHeaders {
  _RecordingHeaders(this._add);

  final void Function(Object?) _add;

  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) =>
      _add('$name: $value');

  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) =>
      _add('$name: $value');

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.isSetter) {
      _add('${invocation.memberName}: ${invocation.positionalArguments}');
      return null;
    }
    throw UnimplementedError('${invocation.memberName}');
  }
}

class _IdleSync implements SyncService {
  final _controller = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get events => _controller.stream;

  @override
  Future<void> connect() async {}

  @override
  Future<void> dispose() async {
    await _controller.close();
  }
}

/// Windows can hold a closed database file open for a moment longer, so the
/// temporary directory is removed with a few short retries.
Future<void> _deleteTempDirectory(Directory directory) async {
  for (var attempt = 0;; attempt++) {
    if (!await directory.exists()) return;
    try {
      await directory.delete(recursive: true);
      return;
    } on FileSystemException {
      if (attempt >= 20) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
