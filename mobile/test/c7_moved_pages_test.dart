import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/poll.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/history_actions.dart';
import 'package:private_messenger/storage/history_snapshot.dart';
import 'package:private_messenger/storage/local_store.dart';

/// Earlier posts of a channel are imported newest page first (C3 conversion
/// and C7 "Load earlier posts"), so an action comes before its post and
/// before what it replaced. Whatever the order of pages, live messages and
/// restarts, a post ends up as its stream left it.
void main() {
  for (final memory in [true, false]) {
    group(memory ? 'memory' : 'SQLite', () {
      late _Store store;
      setUp(() async => store = await _Store.open(memory: memory));
      tearDown(() => store.close());

      test('the newest edit wins over an older one that comes with its post',
          () async {
        await store.page([_edit('v3', 3000)]);
        await store.restart();
        await store.page([_post(), _edit('v2', 2000)]);
        final row = await store.post();
        expect((row.body, row.editedAt), ('v3', 3000));
      });

      test('an edit made since the move wins, before and after its post',
          () async {
        await store.live([_edit('live', 9000)]);
        await store.page([_post(), _edit('v2', 2000)]);
        expect((await store.post()).body, 'live');
        // The server holds none of the kept places any more: the stream is
        // read again from its newest post.
        await store.live([_edit('live again', 9500)]);
        await store.page([_post(), _edit('v2', 2000)]);
        expect((await store.post()).body, 'live again');
      });

      test('an edit from before the import began wins over an older page',
          () async {
        await store.page(const [], left: _nothing);
        await store.live([_post(), _edit('live', 9000)]);
        await store.page([_edit('v2', 2000)]);
        expect((await store.post()).body, 'live');
      });

      test('"Load earlier posts" keeps the newer edit too', () async {
        await store.page([_post(), _edit('v3', 3000)], left: _paging);
        await store.page([_edit('v2', 2000)], left: _nothing);
        expect((await store.post()).body, 'v3');
      });

      test(
          'of two edits of one time the later in the stream wins, in one '
          'page or two', () async {
        await store.page([_edit('a', 2000), _edit('b', 2000)]);
        await store.page([_post(), _edit('0', 2000)]);
        expect((await store.post()).body, 'b');
        await store.page([_post('q'), _edit('a', 5, 'q'), _edit('b', 5, 'q')]);
        expect((await store.post('q')).body, 'b');
      });

      for (final left in [_moving, _paging]) {
        test(
            'a reaction taken back or changed on a newer page does not come '
            'back (${left == _moving ? 'move' : 'load earlier'})', () async {
          await store.page([
            _react('', 3000),
            _react('B', 3000, by: 'acct_z'),
          ], left: left);
          await store.restart();
          await store.page([
            _post(),
            _react('A', 2000),
            _react('A', 2000, by: 'acct_z'),
          ], left: left);
          expect(await store.reactions(), {'acct_z': 'B'});
        });
      }

      test('a reaction taken back since the move does not come back', () async {
        await store.live([_post(), _react('A', 2000)]);
        await store.live([_react('', 9000)]);
        await store.page([_react('A', 2000)]);
        expect(await store.reactions(), isEmpty);
        // And one made since, before its post is here, is not lost.
        await store.live([_react('L', 9000, to: 'q')]);
        await store.page([_post('q'), _react('A', 2000, to: 'q')]);
        expect(await store.reactions(), {'acct_y': 'L'});
      });

      test('the page with the post, read again, changes nothing', () async {
        final newer = [
          _react('', 3000),
          _vote([1], 3000),
          _close(3500)
        ];
        final older = [
          _post(),
          _poll(),
          _react('A', 2000),
          _vote([0], 2000),
        ];
        await store.page(newer);
        await store.page(older);
        await store.page(newer);
        await store.page(older);
        expect(await store.reactions(), isEmpty);
        final poll = parsePollBody((await store.post('poll')).body)!;
        expect(poll.votes, {
          'acct_y': [1],
        });
        expect(poll.closed, isTrue);
      });

      test('votes end as cast, and the poll closed, over three pages',
          () async {
        await store.page([
          _vote([], 4000, by: 'acct_gone'),
          _close(5000),
          // Cast at the same moment as the close and ordered after it: it
          // counts for nothing, as on a device that saw it live.
          _vote([1], 5000, by: 'acct_late'),
        ]);
        await store.restart();
        await store.page([
          _vote([1], 3000),
          _vote([0], 3000, by: 'acct_late'),
        ]);
        await store.page([
          _poll(),
          _vote([0], 2000),
          _vote([0], 2000, by: 'acct_gone'),
        ]);
        final poll = parsePollBody((await store.post('poll')).body)!;
        expect(poll.votes, {
          'acct_y': [1],
          'acct_late': [0],
        });
        expect(poll.closed, isTrue);
      });

      test('a pin removed on a newer page stays removed', () async {
        final now = DateTime.now().millisecondsSinceEpoch;
        await store.page([_pin(false, now - 1000), _pin(true, now, 'q')]);
        await store.page([_post(), _post('q'), _pin(true, now - 2000)]);
        expect(await store.pins(), {'dev_x:q'});
      });

      test('a deleted post of an older page is never shown', () async {
        await store.page([_delete(3000), _react('A', 2500)]);
        await store.page([_post(), _edit('v2', 2000)]);
        final row = await store.post();
        expect((row.body, row.deletedAt), (null, 3000));
        expect(await store.reactions(), isEmpty);
      });

      test('no text is kept beside the message, and nothing after the end',
          () async {
        await store.page([_edit('v3', 3000), _edit('waits', 3000, 'q')]);
        await store.page([_post()]);
        final kept = {
          for (final a in await store.remembered()) a.targetKey: a.effect,
        };
        expect(kept['dev_x:p'], isNull);
        expect(kept['dev_x:q'], isA<EditMessageEffect>());
        await store.page(const [], left: _nothing);
        expect(await store.remembered(), isEmpty);
      });

      test(
          'a page of large edits without their posts is taken and leaves the '
          'journal of live messages alone', () async {
        await store.page([
          for (var i = 0; i < 900; i++) _edit('x' * 5000, 2000, 'w$i'),
        ]);
        expect((await store.journal()).deferred, isEmpty);
        await store.page([_post('w7')]);
        expect((await store.post('w7')).body, 'x' * 5000);
        // The end of the stream: what still waits may take half the journal
        // at most, deletes before edits.
        await store.page([_delete(2000, 'late')], left: _nothing);
        final journal = (await store.journal()).deferred;
        expect(
          journal.bytes,
          inInclusiveRange(
            DeferredJournal.byteLimit ~/ 2 - 6000,
            DeferredJournal.byteLimit ~/ 2,
          ),
        );
        expect(
          journal.values.singleWhere((e) => e.deleted).targetKey,
          'dev_x:late',
        );
        await store.live([_edit('y' * 5000, 9000, 'other')]);
        expect(
          (await store.journal()).deferred.values.map((e) => e.targetKey),
          contains('dev_x:other'),
        );
        // So may not the next stream.
        final before = (await store.journal()).deferred.length;
        await store.page(
          [for (var i = 0; i < 50; i++) _edit('z' * 5000, 2000, 'v$i')],
          left: _nothing,
        );
        expect((await store.journal()).deferred, hasLength(before));
      });

      test('an edit by a former device marks the text it leaves', () async {
        await store.page([
          _post(),
          _edit('v2', 2000).markedC7Former(named: false),
        ]);
        expect((await store.post()).c7Former, C7FormerMark.unnamed);
        await store.live([_edit('v3', 3000)]);
        expect((await store.post()).c7Former, C7FormerMark.unnamed);
      });

      test('a waiting reaction keeps its mark', () async {
        await store.page([_react('A', 3000).markedC7Former(named: true)]);
        await store.restart();
        await store.page([_post()]);
        expect((await store.reactionRows()).single.c7Former, 1);
        await store.live([_react('B', 9000)]);
        expect((await store.reactionRows()).single.c7Former, isNull);
      });
    });
  }

  test('a scope is open while a move or a cursor has pages left', () {
    HistoryScope scope(Object? moves, Object? cursors, {String? channel}) =>
        historyScopeOf(
          'conv',
          channel,
          moves: moves == null ? null : jsonEncode(moves),
          import: cursors == null ? null : jsonEncode({'cursors': cursors}),
        );
    Map<String, Object?> move({bool done = false, String to = 'conv'}) => {
          'channel': 'chan',
          'from': 'old',
          'to': to,
          'wrap_key': 'k',
          if (done) 'imported': true,
        };
    expect(scope(null, null), HistoryScope.closed);
    expect(scope([move()], null), HistoryScope.moved);
    expect(scope([move()], null, channel: 'chan'), HistoryScope.moved);
    expect(scope([move()], null, channel: 'other'), HistoryScope.closed);
    expect(scope([move(to: 'x')], null), HistoryScope.closed);
    expect(scope([move(done: true)], null), HistoryScope.closed);
    expect(scope(null, {'': null, 'chan': 'm1'}), HistoryScope.paging);
    expect(scope(null, {'chan': null}, channel: 'chan'), HistoryScope.closed);
    expect(scope([move(done: true)], {'chan': 'm1'}), HistoryScope.moved);
    expect(
      historyScopeOf('conv', null, moves: '{', import: '[]'),
      HistoryScope.closed,
    );
  });

  test('the journal keeps its size as entries come, change and go', () {
    final namespace = HistoryNamespace();
    final journal = namespace.deferred;
    int counted() => journal.values.fold(
          0,
          (sum, e) => sum + utf8.encode(jsonEncode(e.toJson())).length,
        );
    expect(journal.bytes, 0);
    final clock = Stopwatch()..start();
    for (var i = 0; i < DeferredJournal.entryLimit; i++) {
      deferHistoryEffect(namespace, _edit('é' * 100, i, 'w$i'), 'acct_c');
    }
    // Each one re-encoded all the others before: minutes, not a moment.
    expect(clock.elapsed, lessThan(const Duration(seconds: 5)));
    expect(journal.bytes, counted());
    deferHistoryEffect(namespace, _edit('longer' * 9, 9999, 'w3'), 'acct_c');
    deferHistoryEffect(namespace, _delete(9999, 'w4'), 'acct_c');
    journal.remove(journal.keys.first);
    journal.remove('not there');
    expect(journal.bytes, counted());
    expect(namespace.copy().deferred.bytes, counted());
    // A live one past the limit is still refused, and changes nothing.
    deferHistoryEffect(namespace, _edit('x', 1, 'last'), 'acct_c');
    final full = journal.bytes;
    expect(
      () => deferHistoryEffect(namespace, _edit('x', 1, 'more'), 'acct_c'),
      throwsStateError,
    );
    expect(journal.bytes, full);
  });
}

const _conversation = 'conv_shared', _channel = 'chan_x';

InsertMessageEffect _post([String id = 'p']) => InsertMessageEffect(
      key: 'dev_x:$id',
      conversationId: _conversation,
      channelId: _channel,
      senderAccountId: 'acct_x',
      senderDeviceId: 'dev_x',
      kind: LocalMessageKind.text,
      body: 'v1',
      createdAt: 1000,
      state: LocalMessageState.received,
    );

InsertMessageEffect _poll() => InsertMessageEffect(
      key: 'dev_x:poll',
      conversationId: _conversation,
      channelId: _channel,
      senderAccountId: 'acct_x',
      senderDeviceId: 'dev_x',
      kind: LocalMessageKind.poll,
      body: pollRowBody(const {
        'question': 'q',
        'options': ['a', 'b'],
        'multiple_choice': false,
      }),
      createdAt: 1000,
      state: LocalMessageState.received,
    );

EditMessageEffect _edit(String body, int at, [String id = 'p']) =>
    EditMessageEffect(
      targetKey: 'dev_x:$id',
      editorAccountId: 'acct_x',
      conversationId: _conversation,
      channelId: _channel,
      body: body,
      at: at,
    );

DeleteMessageEffect _delete(int at, [String id = 'p']) => DeleteMessageEffect(
      targetKey: 'dev_x:$id',
      deleterAccountId: 'acct_x',
      conversationId: _conversation,
      channelId: _channel,
      at: at,
    );

ReactionEffect _react(
  String emoji,
  int at, {
  String by = 'acct_y',
  String to = 'p',
}) =>
    ReactionEffect(
      targetKey: 'dev_x:$to',
      reactorAccountId: by,
      conversationId: _conversation,
      channelId: _channel,
      reaction: emoji,
      at: at,
    );

PollVoteEffect _vote(List<int> choices, int at, {String by = 'acct_y'}) =>
    PollVoteEffect(
      targetKey: 'dev_x:poll',
      voterAccountId: by,
      choices: choices,
      conversationId: _conversation,
      channelId: _channel,
      at: at,
    );

PollCloseEffect _close(int at) => PollCloseEffect(
      targetKey: 'dev_x:poll',
      closerAccountId: 'acct_x',
      conversationId: _conversation,
      channelId: _channel,
      at: at,
    );

PinMessageEffect _pin(bool pinned, int at, [String id = 'p']) =>
    PinMessageEffect(
      conversationId: _conversation,
      channelId: _channel,
      targetKey: 'dev_x:$id',
      accountId: 'acct_x',
      at: at,
      pinned: pinned,
      durationSeconds: pinned ? 86400 : null,
    );

// The settings a page leaves: a move with pages left, a newcomer's import
// with pages left, or neither.
final _moving = <String, String?>{
  c7MovesSetting: jsonEncode([
    {
      'channel': _channel,
      'from': 'conv_old',
      'to': _conversation,
      'wrap_key': 'k',
    },
  ]),
};
final _paging = <String, String?>{
  c7ImportSetting(_conversation): jsonEncode({
    'cursors': {_channel: 'hist_9'},
  }),
};
final _nothing = <String, String?>{
  c7MovesSetting: null,
  c7ImportSetting(_conversation): null,
};

/// One of the two stores, at the level the import writes to.
class _Store {
  _Store._(this._memory, this._file);

  final MemoryLocalStore? _memory;
  final File _file;
  EncryptedLocalDatabase? _database;

  static const _session = Session(
    baseUrl: 'https://localhost',
    token: 't',
    accountId: 'acct_c',
    deviceId: 'dev_c',
  );

  static Future<_Store> open({required bool memory}) async {
    final directory = await Directory.systemTemp.createTemp('c7_pages');
    addTearDown(() => directory.delete(recursive: true));
    final store = _Store._(
      memory ? MemoryLocalStore() : null,
      File('${directory.path}/l.db'),
    );
    if (memory) {
      await store._memory!.saveSession(_session);
    } else {
      store._database = EncryptedLocalDatabase(NativeDatabase(store._file));
      await store._database!.writeSessionJson(jsonEncode({
        'base_url': _session.baseUrl,
        'token': _session.token,
        'account_id': _session.accountId,
        'device_id': _session.deviceId,
      }));
    }
    // The move is known, its first page still to come.
    await store.page(const []);
    return store;
  }

  /// Ends the process between two pages.
  Future<void> restart() async {
    if (_database == null) return;
    await _database!.close();
    _database = EncryptedLocalDatabase(NativeDatabase(_file));
  }

  Future<void> close() async => _database?.close();

  Future<void> page(List<MessageEffect> effects, {Map<String, String?>? left}) {
    final settings = {..._nothing, ...left ?? _moving};
    return _memory?.importC7History(effects, c7Settings: settings) ??
        _database!.importC7History(effects, c7Settings: settings);
  }

  Future<void> live(List<MessageEffect> effects) async => _memory == null
      ? await _database!.applyMessageEffects(effects)
      : _memory.applyLiveEffectsForTesting(effects);

  Future<LocalMessage> post([String id = 'p']) async => (_memory == null
          ? await _database!.readAllMessages()
          : await _memory.loadMessages(_conversation))
      .singleWhere((m) => m.key == 'dev_x:$id');

  Future<List<LocalMessageReaction>> reactionRows() async =>
      await _memory?.loadReactions(_conversation) ??
      await _database!.readAllReactions();

  Future<Map<String, String>> reactions() async => {
        for (final r in await reactionRows()) r.reactorAccountId: r.reaction,
      };

  Future<Set<String>> pins() async => {
        for (final p in await _memory?.loadPins(_conversation) ??
            await _database!.readPins(_conversation))
          p.targetKey,
      };

  Future<HistoryNamespace> journal() async =>
      await _memory?.loadHistoryNamespace() ??
      await _database!.readHistoryNamespace();

  Future<List<HistoryAction>> remembered() async =>
      _memory?.historyActionsForTesting() ??
      await _database!.historyActionsForTesting();
}
