import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/native_crypto_service.dart';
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

      test(
          'an edit that the last page applied is not kept in the journal, so '
          'a later delete leaves no text', () async {
        await store.page([_edit('SECRET', 3000)]);
        await store.page([_post()], left: _nothing);
        expect((await store.post()).body, 'SECRET');
        expect((await store.journal()).deferred, isEmpty);
        await store.live([_delete(9000)]);
        expect((await store.post()).body, isNull);
        expect((await store.journal()).deferred, isEmpty);
      });

      test('no text waits for a post its author deleted', () async {
        // Deleted on the same page, on a newer one, and live, before and
        // after the edit was read.
        await store.page([_edit('SECRET', 2000), _delete(3000)]);
        await store.page([_edit('SECRET', 1500)]);
        await store.page([_edit('SECRET', 2000, 'q')]);
        expect(await store.waitingText(), contains('SECRET'));
        await store.live([_delete(9000, 'q')]);
        await store.restart();
        await store.page([_edit('SECRET', 1500, 'q')]);
        expect(await store.waitingText(), isNot(contains('SECRET')));
        // Nor after the last page, and the posts come deleted.
        await store.page([_post('q')], left: _nothing);
        expect(await store.waitingText(), isNot(contains('SECRET')));
        await store.live([_post()]);
        for (final id in ['p', 'q']) {
          expect((await store.post(id)).body, isNull);
          expect((await store.post(id)).deletedAt, isNotNull);
        }
      });

      test('the text of a waiting edit goes when it expires', () async {
        final soon = DateTime.now().millisecondsSinceEpoch + 60000;
        final later = DateTime.fromMillisecondsSinceEpoch(soon, isUtc: true);
        await store.page([
          _edit('SECRET', 2000, 'p', soon),
          _edit('SECRET', 2000, 'q', soon + 60000),
        ]);
        await store.restart();
        expect(await store.nextExpiry(), later);
        await store.purge(later);
        // An older edit of it does not come back either.
        await store.page([_edit('older', 1000)]);
        expect(
          {
            for (final a in await store.remembered())
              a.targetKey: (a.effect! as EditMessageEffect).body,
          },
          {'dev_x:p': '', 'dev_x:q': 'SECRET'},
        );
        // In the journal too, from a page and live.
        await store.page(const [], left: _nothing);
        await store.live([_edit('SECRET', 2000, 'r', soon + 60000)]);
        expect((await store.journal()).deferred, hasLength(3));
        final last = later.add(const Duration(minutes: 1));
        expect(await store.nextExpiry(), last);
        await store.purge(last);
        expect(await store.waitingText(), isEmpty);
        expect(await store.nextExpiry(), isNull);
      });

      test(
          'an edit that expired before its post came leaves the post edited, '
          'never the text it replaced', () async {
        const past = 5000;
        final soon = DateTime.now().millisecondsSinceEpoch + 60000;
        final later = DateTime.fromMillisecondsSinceEpoch(soon, isUtc: true);
        Future<void> expectHidden(String id) async {
          final row = await store.post(id);
          expect((row.body, row.formatJson, row.editedAt, row.deletedAt),
              (null, null, 2000, null));
        }

        // Its text went while it waited between two pages.
        await store.page([_edit('v2', 2000, 'p', soon)]);
        await store.purge(later);
        await store.restart();
        await store.page([_post(), _edit('v0', 1500)]);
        await expectHidden('p');
        // The same stream on one page.
        await store.page([_post('q'), _edit('v2', 2000, 'q', past)]);
        await expectHidden('q');
        // Live, with its post here, a late edit never takes the text away.
        await store.live([_post('r'), _edit('v2', 2000, 'r', past)]);
        expect((await store.post('r')).body, 'v2');
        // While it waited in the journal, from a page and live; then the
        // post comes, or a copy of it.
        await store.page([_edit('v2', 2000, 's', soon)], left: _nothing);
        await store.live([
          _edit('v2', 2000, 't', soon),
          _edit('v2', 2000, 'u', soon + 60000),
        ]);
        await store.purge(later);
        await store.restart();
        expect(
          await store.nextExpiry(),
          later.add(const Duration(minutes: 1)),
        );
        await store.live([_post('s')]);
        await expectHidden('s');
        await store.restore([_post('t'), _post('u')]);
        await expectHidden('t');
        expect((await store.post('u')).body, 'v2');
        // One applied in time stays, as it does live.
        await store.page([_post('w'), _edit('v2', 2000, 'w', soon)]);
        await store.purge(later);
        expect((await store.post('w')).body, 'v2');
      });

      test(
          'a restored or linked copy gets what the pages before it said of '
          'its posts', () async {
        for (final left in [_moving, _paging]) {
          final id = left == _moving ? 'm' : 'l';
          await store.page([
            _delete(5000, id),
            _edit('v2', 2000, '${id}e'),
            _react('', 2000, to: '${id}e'),
          ], left: left);
          await store.restart();
          await store.restore(
            [_post(id), _post('${id}e')],
            reactions: [_react('A', 1500, to: '${id}e')],
          );
          Future<void> expectCurrent() async {
            final row = await store.post(id);
            expect((row.body, row.deletedAt), (null, 5000));
            expect((await store.post('${id}e')).body, 'v2');
            expect(await store.reactions(), isEmpty);
          }

          await expectCurrent();
          // The text is not kept twice; then the posts themselves come.
          expect(await store.waitingText(), isNot(contains('v2')));
          await store.page([
            _post(id),
            _post('${id}e'),
            _edit('v1b', 1800, '${id}e'),
            _react('A', 1500, to: '${id}e'),
          ], left: left);
          await expectCurrent();
          await store.page(const [], left: _nothing);
          await expectCurrent();
        }
      });

      test('a copy that came first gets a later page\'s delete', () async {
        await store.restore([_post(), _post('q')]);
        await store.page([_delete(5000)], left: _paging);
        expect((await store.post()).body, isNull);
        // At the end nothing of it is left to wait, but for a copy that says
        // it is another conversation's: the post itself may still come.
        await store.restore([_post('o', 'conv_old')]);
        await store.page([_delete(5000, 'o')], left: _paging);
        await store.page(const [], left: _nothing);
        expect(
          (await store.journal()).deferred.values.map((e) => e.targetKey),
          ['dev_x:o'],
        );
        await store.live([_post('o')]);
        expect((await store.post('o')).body, isNull);
        expect((await store.post('q')).body, 'v1');
      });

      test(
          'after a move only what a post does not show is remembered of live '
          'actions, and an unread page changes nothing', () async {
        await store.page([_post(), _post('q'), _poll()], left: _paging);
        await store.live([
          for (var i = 0; i < 20; i++) _post('n$i'),
          for (var i = 0; i < 20; i++) _react('N', 9000, to: 'n$i'),
          for (var i = 0; i < 20; i++) _edit('new', 9000, 'n$i'),
          _edit('live', 9000),
          _react('L', 9000),
          _react('L', 8000, to: 'q'),
          _react('', 9000, to: 'q'),
          _vote([1], 9000),
        ]);
        expect(
          {for (final a in await store.remembered()) (a.kind, a.targetKey)},
          {
            (HistoryActionKind.reaction, 'dev_x:q'),
            (HistoryActionKind.vote, 'dev_x:poll'),
          },
        );
        // The channel's own stream acts on posts that the move brought.
        await store.restart();
        await store.page([
          _edit('v2', 2000),
          _react('A', 2000),
          _react('A', 2000, to: 'q'),
          _vote([0], 2000),
        ], left: _paging);
        expect((await store.post()).body, 'live');
        expect((await store.reactionRows()).map((r) => r.reaction).toSet(),
            {'N', 'L'});
        expect(
          parsePollBody((await store.post('poll')).body)!.votes,
          {
            'acct_y': [1],
          },
        );
      });

      test('leaving the group forgets what its pages said', () async {
        for (final left in [_moving, _paging]) {
          await store
              .page([_edit('SECRET', 2000), _delete(1, 'q')], left: left);
          expect(await store.remembered(), hasLength(2));
          await store.wipe();
          expect(await store.remembered(), isEmpty);
          expect((await store.journal()).deferred, isEmpty);
        }
      });

      test('a channel that moves on takes none of it along', () async {
        await store.page([_edit('v2', 2000), _post('q')]);
        await store.moveAway();
        expect(await store.remembered(), isEmpty);
      });

      test('the marks of a waiting edit outlast the stream and the journal',
          () async {
        await store.live([_edit('v2', 2000).markedSenderRemoved()]);
        await store.page([_post()]);
        expect((await store.post()).senderRemoved, isTrue);
        await store.page(
          [_edit('v2', 2000, 'q').markedC7Former(named: false)],
          left: _nothing,
        );
        await store.restart();
        await store.live([_post('q')]);
        final row = await store.post('q');
        expect((row.body, row.c7Former), ('v2', C7FormerMark.unnamed));
      });

      test('votes older than the close reach a poll that is already here',
          () async {
        await store.live([_poll()]);
        // Only its author closes it.
        await store.page([
          _close(5000),
          _vote([1], 6000),
          _close(1, by: 'acct_z'),
        ]);
        await store.page([
          _vote([1], 1500),
          _vote([0], 2000),
        ]);
        await store.page([
          _vote([1], 1000),
          _vote([1], 1000, by: 'acct_z'),
        ]);
        final poll = parsePollBody((await store.post('poll')).body)!;
        expect(poll.votes, {
          'acct_y': [0],
          'acct_z': [1],
        });
        expect(poll.closed, isTrue);
      });

      test(
          'the stream\'s order counts, also where the server\'s clock went back',
          () async {
        await store
            .page([_post(), _edit('first', 2001), _edit('second', 2000)]);
        expect((await store.post()).body, 'second');
        await store.page([_edit('second', 2000, 'q')]);
        await store.page([_post('q'), _edit('first', 2001, 'q')]);
        expect((await store.post('q')).body, 'second');
      });

      test('between the old stream and the channel\'s own the time decides',
          () async {
        final both = {..._moving, ..._paging};
        await store.page([_edit('before', 2000)], left: both, from: 'old');
        await store.page([_edit('after', 3000)], left: both);
        await store
            .page([_post(), _edit('first', 1000)], left: both, from: 'old');
        expect((await store.post()).body, 'after');
        await store.page([_edit('after', 3000, 'q')], left: both);
        await store.page([_edit('before', 2000, 'q')], left: both, from: 'old');
        await store.page([_post('q')], left: both, from: 'old');
        expect((await store.post('q')).body, 'after');
      });

      test('a moderator\'s delete without reach does not hide an older one',
          () async {
        DeleteMessageEffect moderator(int at, Set<String>? protects) =>
            DeleteMessageEffect(
              targetKey: 'dev_x:p',
              deleterAccountId: 'acct_m',
              conversationId: _conversation,
              channelId: _channel,
              at: at,
              moderatorProtects: protects,
            );
        await store.page([moderator(4000, null)]);
        await store.page([moderator(3000, const {})]);
        await store.page([_post()]);
        final row = await store.post();
        expect((row.body, row.deletedAt), (null, 3000));
      });

      test('votes of one account stay two rows, and pages stay quick',
          () async {
        final clock = Stopwatch()..start();
        for (var page = 60; page > 0; page--) {
          await store.page([
            if (page == 30) _close(page * 100),
            for (var i = 0; i < 50; i++) _vote([i % 2], page * 100 + i),
          ]);
        }
        expect(await store.remembered(), hasLength(3));
        expect(clock.elapsed, lessThan(const Duration(seconds: 10)));
        await store.page([_poll()]);
        final poll = parsePollBody((await store.post('poll')).body)!;
        expect(poll.votes, {
          'acct_y': [1],
        });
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
    expect(scope([move()], {'chan': 'm1'}), HistoryScope.moved);
    expect(scope([move(done: true)], {'chan': 'm1'}), HistoryScope.paging);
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
  });

  test('a full journal makes room at the account that holds the most', () {
    final namespace = HistoryNamespace();
    final journal = namespace.deferred;
    EditMessageEffect edit(String by, int at, [String body = 'x']) =>
        EditMessageEffect(
          targetKey: 'dev:$by$at',
          editorAccountId: by,
          conversationId: _conversation,
          body: body,
          at: at,
        );
    DeleteMessageEffect delete(String by, int at) => DeleteMessageEffect(
          targetKey: 'dev:$by$at',
          deleterAccountId: by,
          conversationId: _conversation,
          at: at,
        );
    void live(MessageEffect effect) =>
        deferHistoryEffect(namespace, effect, 'acct_c');
    Set<String> of(String account) => {
          for (final e in journal.values)
            if (e.actorAccountId == account) e.targetKey,
        };
    live(edit('quiet', 1));
    live(delete('quiet', 2));
    live(delete('loud', 1));
    for (var i = 2; i < DeferredJournal.entryLimit + 100; i++) {
      live(edit('loud', i));
    }
    expect(journal, hasLength(DeferredJournal.entryLimit));
    expect(of('quiet'), hasLength(2));
    // Its oldest edits went, its newest and its delete did not.
    expect(of('loud'), containsAll(['dev:loud1', 'dev:loud4195']));
    expect(of('loud'), isNot(contains('dev:loud2')));
    // Size counts as number does.
    for (var i = 0; i < 100; i++) {
      live(edit('large', i, 'y' * 60000));
    }
    expect(journal.bytes, lessThanOrEqualTo(DeferredJournal.byteLimit));
    expect(of('quiet'), hasLength(2));
    expect(of('large'), contains('dev:large99'));
    // With nothing but deletes it still takes the next one.
    final deletes = HistoryNamespace();
    for (var i = 0; i <= DeferredJournal.entryLimit; i++) {
      deferHistoryEffect(deletes, delete('loud', i), 'acct_c');
    }
    expect(deletes.deferred, hasLength(DeferredJournal.entryLimit));
  });

  test('an edit carries the expiry its author signed', () {
    final effects = messageEffectsFor(
      const DecryptedAppPayload(
        type: AppPayloadType.edit,
        actionId: 'e',
        body: {'message_id': 'dev_x:p', 'text': 'v2'},
        expiresAtMs: 5000,
      ),
      conversationId: _conversation,
      senderAccountId: 'acct_x',
      senderDeviceId: 'dev_x',
      createdAt: 1,
      state: LocalMessageState.received,
      // The server's own, shorter one is not the author's.
      expiresAt: 4000,
    );
    final edit = effects.whereType<EditMessageEffect>().single;
    expect(edit.expiresAt, 5000);
    expect(edit.markedSenderRemoved().expiresAt, 5000);
    expect(edit.markedC7Former(named: true).expiresAt, 5000);
  });

  test('a journal entry from before the marks still reads', () {
    final entry = <String, Object?>{
      'account': 'acct_c',
      'conversation': _conversation,
      'channel': null,
      'target': 'dev_x:p',
      'actor': 'acct_x',
      'deleted': false,
      'at': 1,
      'order': 1,
      'body': 'v2',
      'format': null,
    };
    final read = DeferredHistoryEffect.fromJson(entry);
    expect(read.toJson(), entry);
    expect((read.senderRemoved, read.c7Former, read.expiresAt),
        (false, null, null));
    expect(
      () => DeferredHistoryEffect.fromJson({...entry, 'former': 3}),
      throwsFormatException,
    );
  });

  test('what is remembered is bounded, per account and in all', () {
    HistoryRoom room(
      Map<String, (int, int)> used, {
      Map<String, (int, int)> deletes = const {},
    }) =>
        HistoryRoom({
          for (final e in used.entries) (e.key, false): e.value,
          for (final e in deletes.entries) (e.key, true): e.value,
        });
    HistoryAction action(MessageEffect effect) =>
        HistoryAction.of(effect, order: -1, stream: '')!;
    final edit = action(_edit('x', 1)), delete = action(_delete(1));
    const rows = HistoryRoom.rowLimit, text = HistoryRoom.textLimit;
    expect(room(const {}).take(edit), isTrue);
    expect(room({'acct_x': (rows ~/ 4, 0)}).take(edit), isFalse);
    expect(room({'acct_x': (1, text ~/ 4)}).take(edit), isFalse);
    expect(room({'acct_z': (rows ~/ 4, text ~/ 4)}).take(edit), isTrue);
    expect(room({'acct_z': (rows, 0)}).take(edit), isFalse);
    // Left out, a delete would show the post: nothing else takes its room,
    // and it takes none of the others'.
    expect(room({'acct_x': (rows, text)}).take(delete), isTrue);
    const deletes = HistoryRoom.deleteLimit;
    bool taken(HistoryAction action, (int, int) evil, [(int, int)? own]) =>
        room(const {}, deletes: {
          'acct_evil': evil,
          if (own != null) 'acct_x': own,
        }).take(action);
    expect(taken(edit, (deletes, text)), isTrue);
    expect(taken(delete, (deletes ~/ 4, 0)), isTrue);
    expect(taken(delete, (deletes, 0)), isFalse);
    expect(taken(delete, (0, text)), isFalse);
    expect(taken(delete, (0, 0), (deletes ~/ 4, 0)), isFalse);
    // Taken one by one too.
    final one = room(const {});
    for (var i = 0; i < deletes ~/ 4; i++) {
      expect(one.take(delete), isTrue);
    }
    expect(one.take(delete), isFalse);
    expect(one.take(edit), isTrue);
  });

  test(
      'the room taken is kept as actions come and go, and a live action '
      'reads no more rows for it', () async {
    final store = await _Store.open(memory: false);
    addTearDown(store.close);
    final database = store._database!;
    Future<void> expectCounted() async {
      Future<List<Map<String, Object?>>> read(String query) async =>
          (await database.customSelect('$query ORDER BY actor, deletes').get())
              .map((row) => row.data)
              .toList();
      expect(
        await read('SELECT * FROM local_history_action_use'),
        await read(
          "SELECT actor, kind = 'delete' AS deletes, COUNT(*) AS n, "
          'SUM(IFNULL(LENGTH(payload_json), 0)) AS size '
          'FROM local_history_actions GROUP BY actor, deletes',
        ),
      );
    }

    final soon = DateTime.now().millisecondsSinceEpoch + 60000;
    await store.page([
      _edit('SECRET', 2000, 'p', soon),
      _edit('v2', 2000, 'q'),
      _delete(3000, 'r'),
      _react('A', 2000),
      _vote([1], 2000),
    ]);
    await expectCounted();
    await store.page([_post('q'), _delete(1000, 'r')]);
    await store.purge(DateTime.fromMillisecondsSinceEpoch(soon));
    await store.live([_react('B', 9000), _delete(9000)]);
    await expectCounted();
    expect(await store.remembered(), isNotEmpty);

    await database.customStatement(
      'WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n '
      'WHERE i < 50000) INSERT INTO local_history_actions '
      "SELECT 1000 + i, '$_conversation', '$_channel', 'dev_x:f' || i, "
      "'reaction', 'acct_' || (i % 9), 1, '', NULL, NULL FROM n",
    );
    await expectCounted();
    final clock = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      await store.live([_react(i.isEven ? 'A' : '', 9000 + i)]);
    }
    // Counting the rows each time took over seven seconds.
    expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
    await store.wipe();
    await expectCounted();
    expect(await store.remembered(), isEmpty);
  });
}

const _conversation = 'conv_shared', _channel = 'chan_x';

InsertMessageEffect _post([
  String id = 'p',
  String conversation = _conversation,
]) =>
    InsertMessageEffect(
      key: 'dev_x:$id',
      conversationId: conversation,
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

EditMessageEffect _edit(String body, int at, [String id = 'p', int? expires]) =>
    EditMessageEffect(
      targetKey: 'dev_x:$id',
      editorAccountId: 'acct_x',
      conversationId: _conversation,
      channelId: _channel,
      body: body,
      at: at,
      expiresAt: expires,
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

PollCloseEffect _close(int at, {String by = 'acct_x'}) => PollCloseEffect(
      targetKey: 'dev_x:poll',
      closerAccountId: by,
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

  static const _account = 'acct_c', _device = 'dev_c';
  static const _session = Session(
    baseUrl: 'https://localhost',
    token: 't',
    accountId: _account,
    deviceId: _device,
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

  /// A page read from the conversation [from], the channel's own if null.
  Future<void> page(
    List<MessageEffect> effects, {
    Map<String, String?>? left,
    String? from,
  }) {
    final settings = {..._nothing, ...left ?? _moving};
    return _memory?.importC7History(
          effects,
          c7Settings: settings,
          movedFrom: from,
        ) ??
        _database!.importC7History(
          effects,
          c7Settings: settings,
          movedFrom: from,
        );
  }

  int _copies = 0;

  /// Imports a copy of [posts] and [reactions], as a restored backup or a
  /// linked device's history does.
  Future<void> restore(
    List<InsertMessageEffect> posts, {
    List<ReactionEffect> reactions = const [],
  }) async {
    final counter = ++_copies;
    final snapshot = HistorySnapshot(
      accountId: _account,
      sourceDeviceId: 'source',
      counter: counter,
      createdAt: 2,
      conversations: [
        for (final id in {for (final post in posts) post.conversationId})
          HistoryConversation(
            id,
            'community_shared',
            communityId: 'comm',
            historicalChannelIds: const [_channel],
          ),
      ],
      messages: [for (final post in posts) historyMessageFromInsert(post)],
      reactions: [
        for (final r in reactions)
          LocalMessageReaction(
            targetKey: r.targetKey,
            reactorAccountId: r.reactorAccountId,
            reaction: r.reaction,
            updatedAt: r.at,
          ),
      ],
      pins: const [],
      starred: const {},
      preferences: const [],
    );
    final context = HistoryImportContext(
      origin: _session.baseUrl,
      accountId: _account,
      sourceDeviceId: 'source',
      recipientDeviceId: _device,
      transferId: 'transfer_$counter',
      snapshotCounter: counter,
      snapshotCreatedAt: 2,
      digest: 'a' * 64,
    );
    await _memory?.importHistorySnapshot(snapshot.encode(), context);
    await _database?.importHistorySnapshot(
      HistorySnapshot.decode(snapshot.encode()),
      context,
      (_) => _session,
    );
  }

  int _counter = 0;

  /// Drops the import's state with an MLS transition, as leaving does.
  Future<void> wipe() async {
    _counter++;
    await _memory?.commitLocalMlsState(
      expectedCounter: _counter - 1,
      expectedCursor: 0,
      state: StoredCryptoState(
        counter: _counter,
        stateKey: List.filled(32, 1),
        sealedState: [1],
      ),
      c7Settings: _nothing,
    );
    await _database?.commitLocalMlsState(
      expectedCounter: _counter - 1,
      expectedCursor: 0,
      counter: _counter,
      stateKey: List.filled(32, 1),
      sealedState: [1],
      c7Settings: _nothing,
    );
  }

  Future<void> moveAway() async {
    await _memory?.moveChannelRows(
      fromConversationId: _conversation,
      fromChannelId: _channel,
      toConversationId: 'conv_next',
      toChannelId: null,
    );
    await _database?.moveChannelRows(
      fromConversationId: _conversation,
      fromChannelId: _channel,
      toConversationId: 'conv_next',
      toChannelId: null,
    );
  }

  Future<void> purge(DateTime now) async {
    await _memory?.purgeExpiredMessages(now: now);
    await _database?.purgeExpired(now: now);
  }

  Future<DateTime?> nextExpiry() async {
    if (_memory != null) return _memory.nextMessageExpiry();
    final at = await _database!.nextExpiry();
    return at == null
        ? null
        : DateTime.fromMillisecondsSinceEpoch(at, isUtc: true);
  }

  /// Everything kept of edits that wait, in either place.
  Future<String> waitingText() async => [
        for (final a in await remembered()) a.encodeEffect() ?? '',
        for (final e in (await journal()).deferred.values) e.body ?? '',
      ].join();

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
