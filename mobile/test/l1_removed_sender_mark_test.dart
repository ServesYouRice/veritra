import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/history_snapshot.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

import 'schema_fixtures.dart';

/// L1 schema 40: the "sent from a device <name> removed" mark is recorded on
/// the message row at entry, survives the upgrade, both stores' apply paths
/// and history snapshots (K1 backups, K2 transfers).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  InsertMessageEffect row(
    String key, {
    bool removed = false,
    String body = 'words',
  }) =>
      InsertMessageEffect(
        key: 'dev:$key',
        conversationId: 'conv',
        senderAccountId: 'bob',
        senderDeviceId: 'dev',
        kind: LocalMessageKind.text,
        body: body,
        createdAt: 1,
        state: LocalMessageState.received,
        senderRemoved: removed,
      );

  Future<Directory> tempDir() async {
    final dir = await Directory.systemTemp.createTemp('veritra-l1-mark-');
    addTearDown(() async {
      if (await dir.exists()) await dir.delete(recursive: true);
    });
    return dir;
  }

  for (final from in [36, 12]) {
    test(
      'schema $from upgrades to 40 with the mark column, rows kept',
      () async {
        final file = File('${(await tempDir()).path}/local.db');
        var database = EncryptedLocalDatabase(NativeDatabase(file));
        await database.applyMessageEffects([row('old')]);
        if (from == 12) {
          // A schema 12 fixture also lacks W8's columns and tables.
          await stripW8Schema(database);
        } else {
          await database.customStatement(
            'ALTER TABLE local_messages DROP COLUMN sender_removed',
          );
        }
        await database.customStatement('PRAGMA user_version = $from');
        await database.close();

        database = EncryptedLocalDatabase(NativeDatabase(file));
        addTearDown(database.close);
        final kept = (await database.readMessages('conv')).single;
        expect(kept.body, 'words');
        expect(kept.senderRemoved, isNull);
        expect(
          (await database.customSelect('PRAGMA user_version').getSingle())
              .read<int>('user_version'),
          EncryptedLocalDatabase.currentSchemaVersion,
        );
        await database.applyMessageEffects([row('new', removed: true)]);
        final marked = (await database.readMessages(
          'conv',
        ))
            .firstWhere((m) => m.key == 'dev:new');
        expect(marked.senderRemoved, isTrue);
      },
    );
  }

  test('a fresh database has the column and only 0/1 in it', () async {
    final file = File('${(await tempDir()).path}/local.db');
    final database = EncryptedLocalDatabase(NativeDatabase(file));
    await database.applyMessageEffects([row('a', removed: true)]);
    await database.close();
    final raw = sqlite3.open(file.path);
    try {
      expect(
        raw.select('SELECT sender_removed FROM local_messages').single[0],
        1,
      );
      expect(
        () => raw.execute('UPDATE local_messages SET sender_removed = 2'),
        throwsA(anything),
      );
    } finally {
      raw.close();
    }
  });

  for (final memory in [true, false]) {
    test(
        '${memory ? 'memory' : 'SQLite'}: an edit from a removed leaf marks '
        'its target; an approved edit never clears a mark', () async {
      final dir = memory ? null : await tempDir();
      final LocalStore store;
      EncryptedLocalDatabase? database;
      if (memory) {
        store = MemoryLocalStore();
      } else {
        database = EncryptedLocalDatabase(
          NativeDatabase(File('${dir!.path}/l.db')),
        );
        addTearDown(database.close);
        store = _DatabaseEffects(database);
      }
      if (memory) {
        await store.saveCryptoState(
          StoredCryptoState(
            counter: 1,
            stateKey: List.filled(32, 1),
            sealedState: [1],
          ),
          0,
        );
      }
      Future<void> apply(List<MessageEffect> effects) async {
        if (!memory) return database!.applyMessageEffects(effects);
        final current = (await store.loadCryptoState())!;
        final cursor = await store.loadSyncCursor();
        await store.commitMlsTransition(
          MlsStateTransition(
            messageId: 'event-${cursor + 1}',
            conversationId: 'conv',
            expectedCounter: current.counter,
            expectedCursor: cursor,
            state: StoredCryptoState(
              counter: current.counter + 1,
              stateKey: current.stateKey,
              sealedState: [current.counter + 1],
            ),
            cursor: cursor + 1,
            messageEffects: effects,
          ),
        );
      }

      Future<LocalMessage> read(String key) async =>
          (await store.loadMessages('conv')).firstWhere((m) => m.key == key);

      await apply([row('a'), row('b', removed: true)]);
      expect((await read('dev:a')).senderRemoved, isNot(isTrue));
      expect((await read('dev:b')).senderRemoved, isTrue);
      const edit = EditMessageEffect(
        targetKey: 'dev:a',
        editorAccountId: 'bob',
        body: 'rewritten',
        at: 2,
        conversationId: 'conv',
      );
      await apply([edit.markedSenderRemoved()]);
      expect((await read('dev:a')).body, 'rewritten');
      expect((await read('dev:a')).senderRemoved, isTrue);
      await apply([
        const EditMessageEffect(
          targetKey: 'dev:a',
          editorAccountId: 'bob',
          body: 'again',
          at: 3,
          conversationId: 'conv',
        ),
      ]);
      expect((await read('dev:a')).body, 'again');
      expect((await read('dev:a')).senderRemoved, isTrue);
    });
  }

  ReactionEffect react(String account, String reaction) => ReactionEffect(
        targetKey: 'dev:a',
        reactorAccountId: account,
        reaction: reaction,
        at: 2,
        conversationId: 'conv',
      );

  test('schema 45 upgrades to 46 with the reaction marks, reactions kept',
      () async {
    final file = File('${(await tempDir()).path}/local.db');
    var database = EncryptedLocalDatabase(NativeDatabase(file));
    await database.writeSessionJson('{"account_id":"me"}');
    EditMessageEffect waits(String key, {int? expires}) => EditMessageEffect(
          targetKey: 'dev:$key',
          editorAccountId: 'bob',
          body: 'waits',
          at: 1,
          conversationId: 'conv',
          expiresAt: expires,
        );
    await database
        .applyMessageEffects([row('a'), react('bob', 'x'), waits('b')]);
    await database
        .customStatement('DROP INDEX local_history_deferred_expires_at');
    await database.customStatement(
      'ALTER TABLE local_history_deferred_effects DROP COLUMN expires_at',
    );
    for (final column in ['sender_removed', 'c7_former']) {
      await database.customStatement(
        'ALTER TABLE local_message_reactions DROP COLUMN $column',
      );
    }
    await database.customStatement('DROP TABLE local_history_actions');
    await database.customStatement('DROP TABLE local_history_action_use');
    await database.customStatement('PRAGMA user_version = 45');
    await database.close();

    database = EncryptedLocalDatabase(NativeDatabase(file));
    addTearDown(database.close);
    final kept = (await database.readReactions('conv')).single;
    expect(kept.reaction, 'x');
    expect(kept.senderRemoved, isNull);
    await database
        .applyMessageEffects([react('carol', 'y').markedSenderRemoved()]);
    expect(
      {
        for (final r in await database.readReactions('conv'))
          r.reactorAccountId: r.senderRemoved,
      },
      {'bob': null, 'carol': true},
    );
    await expectLater(
      database.customStatement(
        'UPDATE local_message_reactions SET sender_removed = 2',
      ),
      throwsA(anything),
    );
    await expectLater(
      database.customStatement(
        'UPDATE local_message_reactions SET c7_former = 3',
      ),
      throwsA(anything),
    );
    expect(await database.historyActionsForTesting(), isEmpty);
    expect(
      await database
          .customSelect('SELECT * FROM local_history_action_use')
          .get(),
      isEmpty,
    );
    // The waiting edit is kept, and the next one's expiry is known.
    expect(await database.nextExpiry(), isNull);
    await database.applyMessageEffects([waits('c', expires: 5)]);
    expect(await database.nextExpiry(), 5);
    await database.purgeExpired();
    expect(
      {
        for (final e in (await database.readHistoryNamespace()).deferred.values)
          e.targetKey: e.body,
      },
      {'dev:b': 'waits', 'dev:c': ''},
    );
    expect(
      (await database.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version'),
      46,
    );
  });

  for (final memory in [true, false]) {
    test(
        '${memory ? 'memory' : 'SQLite'}: a reaction carries its own mark, '
        'and the next one from that account replaces it', () async {
      final store = MemoryLocalStore();
      final EncryptedLocalDatabase? database = memory
          ? null
          : EncryptedLocalDatabase(
              NativeDatabase(File('${(await tempDir()).path}/l.db')),
            );
      if (database != null) addTearDown(database.close);
      Future<void> apply(List<MessageEffect> effects) => database == null
          ? store.importC7History(effects)
          : database.applyMessageEffects(effects);
      Future<Map<String, (String, bool?)>> marks() async => {
            for (final r in database == null
                ? await store.loadReactions('conv')
                : await database.readReactions('conv'))
              r.reactorAccountId: (r.reaction, r.senderRemoved),
          };
      await apply([
        row('a'),
        react('bob', 'x').markedSenderRemoved(),
        react('carol', 'x'),
      ]);
      expect(await marks(), {'bob': ('x', true), 'carol': ('x', null)});
      await apply([react('bob', 'y')]);
      expect(await marks(), {'bob': ('y', null), 'carol': ('x', null)});
      // The message under them is not marked by its reactions.
      final message = database == null
          ? (await store.loadMessages('conv')).single
          : (await database.readMessages('conv')).single;
      expect(message.senderRemoved, isNot(isTrue));
    });
  }

  for (final memory in [true, false]) {
    test(
        '${memory ? 'memory' : 'SQLite'}: a list read later marks the '
        'messages of a removed device, once', () async {
      final EncryptedLocalDatabase? database = memory
          ? null
          : EncryptedLocalDatabase(
              NativeDatabase(File('${(await tempDir()).path}/l.db')),
            );
      if (database != null) addTearDown(database.close);
      final memoryStore = MemoryLocalStore();
      // `c` was written by a device still listed, `d` by someone else. The
      // edits of `e`, no text, and of `f`, never changed, were refused. So
      // were those that named `g` in another conversation and `h` in a
      // channel; both were edited by their own device afterwards.
      final rows = <MessageEffect>[
        for (final key in ['a', 'b', 'c', 'd', 'f', 'g', 'h']) row(key),
        const InsertMessageEffect(
          key: 'dev:e',
          conversationId: 'conv',
          senderAccountId: 'bob',
          senderDeviceId: 'dev',
          kind: LocalMessageKind.attachment,
          body: '{}',
          createdAt: 1,
          state: LocalMessageState.received,
        ),
        for (final key in ['b', 'e', 'g', 'h'])
          EditMessageEffect(
            targetKey: 'dev:$key',
            editorAccountId: 'bob',
            body: 'rewritten',
            at: 5,
            conversationId: 'conv',
          ),
      ];
      UncheckedRow wrote(
        String key, {
        String device = 'dev',
        int? edit,
        String conversation = 'conv',
        String? channel,
      }) =>
          (
            deviceId: device,
            messageKey: 'dev:$key',
            editedAt: edit,
            conversationId: conversation,
            channelId: channel,
          );
      final record = UncheckedSenders(const []).adding([
        wrote('a'),
        wrote('b', edit: 5),
        wrote('gone'),
        wrote('c', device: 'dev_listed'),
        wrote('e', edit: 5),
        wrote('f', edit: 5),
        wrote('g', edit: 4, conversation: 'other'),
        wrote('h', edit: 4, channel: 'chan'),
      ]).adding([wrote('a')]);
      expect(record.rows, hasLength(8), reason: 'nothing twice');
      const name = '${uncheckedSendersPrefix}bob';
      if (database != null) {
        await database.importC7History(
          rows,
          c7Settings: {name: record.encode()},
        );
      } else {
        await memoryStore.importC7History(
          rows,
          c7Settings: {name: record.encode()},
        );
      }
      bool removed(String device) => device == 'dev';
      Future<Set<String>> settle(String account) => database != null
          ? database.settleUncheckedSenders(account, removed: removed)
          : memoryStore.settleUncheckedSenders(account, removed: removed);

      expect(await settle('carol'), isEmpty, reason: 'not their list');
      expect(await settle('bob'), {'conv'});
      expect(await settle('bob'), isEmpty);
      final messages = database != null
          ? await database.readMessages('conv')
          : await memoryStore.loadMessages('conv');
      expect(
        {for (final m in messages) m.key: m.senderRemoved ?? false},
        {
          'dev:a': true,
          'dev:b': true,
          for (final key in ['c', 'd', 'e', 'f', 'g', 'h']) 'dev:$key': false,
        },
      );
    });
  }

  test('the record of unchecked messages is bounded and survives damage', () {
    var record = UncheckedSenders(const []);
    for (var i = 0; i < UncheckedSenders.limit + 5; i++) {
      record = record.adding([
        (
          deviceId: 'dev',
          messageKey: 'k$i',
          editedAt: null,
          conversationId: null,
          channelId: null,
        ),
      ]);
    }
    final read = UncheckedSenders.decode(record.encode());
    expect(read.rows, hasLength(UncheckedSenders.limit));
    expect(read.rows.first.messageKey, 'k5', reason: 'the newest are kept');
    for (final damaged in [null, '', '{', '[1]', '[["a","b"]]']) {
      expect(UncheckedSenders.decode(damaged).rows, isEmpty);
    }
  });

  test('snapshots carry the mark only when set, and read it back', () {
    LocalMessage message(String key, {bool? removed}) => LocalMessage(
          key: 'dev:$key',
          conversationId: 'conv',
          senderAccountId: 'bob',
          senderDeviceId: 'dev',
          kind: 'text',
          body: key,
          createdAt: 1,
          state: 'received',
          senderHidden: false,
          senderRemoved: removed,
        );
    final snapshot = HistorySnapshot(
      accountId: 'alice',
      sourceDeviceId: 'source',
      counter: 1,
      createdAt: 2,
      conversations: const [HistoryConversation('conv', 'dm')],
      messages: [message('plain'), message('marked', removed: true)],
      reactions: const [
        LocalMessageReaction(
          targetKey: 'dev:plain',
          reactorAccountId: 'bob',
          reaction: 'x',
          updatedAt: 1,
          senderRemoved: true,
        ),
        LocalMessageReaction(
          targetKey: 'dev:plain',
          reactorAccountId: 'carol',
          reaction: 'x',
          updatedAt: 1,
        ),
      ],
      pins: const [],
      starred: const {},
      preferences: const [],
    );
    final bytes = snapshot.encode();
    final root = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final rows = (root['messages'] as List).cast<Map<String, dynamic>>();
    final plain = rows.firstWhere((r) => r['key'] == 'dev:plain');
    final marked = rows.firstWhere((r) => r['key'] == 'dev:marked');
    // An unmarked row stays readable by an importer from before schema 40.
    expect(plain.containsKey('senderRemoved'), isFalse);
    expect(marked['senderRemoved'], isTrue);
    final read = HistorySnapshot.decode(bytes).messages;
    expect(read.firstWhere((m) => m.key == 'dev:marked').senderRemoved, isTrue);
    expect(
      read.firstWhere((m) => m.key == 'dev:plain').senderRemoved,
      isNot(isTrue),
    );
    // The same for a reaction (schema 46).
    final reactions = (root['reactions'] as List).cast<Map<String, dynamic>>();
    expect(reactions.first['senderRemoved'], isTrue);
    expect(reactions.last.containsKey('senderRemoved'), isFalse);
    expect(
      HistorySnapshot.decode(bytes).reactions.map((r) => r.senderRemoved),
      [true, null],
    );
    reactions.first['senderRemoved'] = 1;
    expect(
      () => HistorySnapshot.decode(utf8.encode(jsonEncode(root))),
      throwsFormatException,
    );
    reactions.first['senderRemoved'] = true;
    // Only `true` is a valid value.
    marked['senderRemoved'] = false;
    expect(
      () => HistorySnapshot.decode(utf8.encode(jsonEncode(root))),
      throwsFormatException,
    );
    marked['senderRemoved'] = 'yes';
    expect(
      () => HistorySnapshot.decode(utf8.encode(jsonEncode(root))),
      throwsFormatException,
    );
  });
}

/// Reads messages through the production SQLite reader.
class _DatabaseEffects extends MemoryLocalStore {
  _DatabaseEffects(this.database);
  final EncryptedLocalDatabase database;

  @override
  Future<List<LocalMessage>> loadMessages(String conversationId) =>
      database.readMessages(conversationId);
}
