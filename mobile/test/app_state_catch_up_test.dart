import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/conversation_pause.dart';
import 'package:private_messenger/sync/sync_recovery.dart';
import 'package:private_messenger/sync/sync_service.dart';

/// The catch-up loop in [AppState]: received messages whose publication
/// failed (TASK-031), undecryptable peer messages under D54 (TASK-032),
/// storage errors around the recovery record (TASK-034) and projection
/// refreshes per run of events (TASK-036).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('bounded scan position (TASK-209)', () {
    test(
      'pages across empty budget-limited pages and persists the cursor',
      () async {
        final api = _ScriptedApi()
          ..accountScanBudget = 3
          ..events = <SyncEvent>[
            for (var id = 1; id <= 6; id++) _envelopeEvent(id, 'msg_h$id'),
            _envelopeEvent(7, 'msg_visible'),
          ]
          ..hiddenFromAccount.addAll(<int>{1, 2, 3, 4, 5, 6});
        final store = MemoryLocalStore();
        await _keepIdentity(store);
        final harness = await _Harness.start(api, store: store);

        await harness.waitFor(() async => await store.loadSyncCursor() == 7);
        await harness.waitFor(() => harness.state.lastSyncedAt != null);
        // Two empty truncated pages, then the visible one, in one run.
        expect(api.pageAfters, <int>[0, 3, 6]);
        expect(harness.crypto.applied, <String>['msg_visible']);
        harness.dispose();
      },
    );

    test('a hidden tail after the last event is crossed once', () async {
      final api = _ScriptedApi()
        ..accountScanBudget = 10
        ..events = <SyncEvent>[
          _envelopeEvent(1, 'msg_one'),
          for (var id = 2; id <= 5; id++) _envelopeEvent(id, 'msg_h$id'),
        ]
        ..hiddenFromAccount.addAll(<int>{2, 3, 4, 5});
      final store = MemoryLocalStore();
      await _keepIdentity(store);
      final harness = await _Harness.start(api, store: store);

      await harness.waitFor(() async => await store.loadSyncCursor() == 5);
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      expect(api.pageAfters, <int>[0]);
      api.pageAfters.clear();
      harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() => api.pageAfters.isNotEmpty);
      // The next poll starts behind the hidden run.
      expect(api.pageAfters.first, 5);
      harness.dispose();
    });

    test(
      'the cursor is not moved past an event that was not applied',
      () async {
        // Showing the page fails after the events committed; the server's
        // scan position is further, but the page was not fully applied.
        final api = _ScriptedApi()
          ..accountScanBudget = 10
          ..scanReportOverride = 9
          ..events = <SyncEvent>[_envelopeEvent(4, 'msg_one')];
        final store = _FlakyStore()..historyFailures = 1;
        await _keepIdentity(store);
        final harness = await _Harness.start(api, store: store);

        await harness.waitFor(() => harness.state.syncError != null);
        expect(await store.loadSyncCursor(), 4);
        harness.dispose();
      },
    );

    test(
      'a server without the scan fields ends on a short page as before',
      () async {
        final api = _ScriptedApi()
          ..events = <SyncEvent>[
            _envelopeEvent(4, 'msg_one'),
            _envelopeEvent(5, 'msg_two'),
          ];
        final store = MemoryLocalStore();
        await _keepIdentity(store);
        final harness = await _Harness.start(api, store: store);

        await harness.waitFor(() async => await store.loadSyncCursor() == 5);
        await harness.waitFor(() => harness.state.lastSyncedAt != null);
        expect(api.syncCalls, 1);
        harness.dispose();
      },
    );
  });

  group('received messages whose publication failed (TASK-031)', () {
    test(
      'are shown once by the next catch-up, even with no new events',
      () async {
        final api = _ScriptedApi()
          ..events = <SyncEvent>[
            _envelopeEvent(4, 'msg_one'),
            _envelopeEvent(5, 'msg_two'),
          ];
        // Reading history to show the page fails once.
        final store = _FlakyStore()..historyFailures = 1;
        final published = <String>[];
        final harness = await _Harness.start(
          api,
          store: store,
          configure: _recordPublished(published),
        );

        await harness.waitFor(() => harness.state.syncError != null);
        expect(await store.loadSyncCursor(), 5);
        expect(store.historyFailures, 0);
        expect(harness.state.messagesFor('conv_1'), isEmpty);
        expect(published, isEmpty);

        // Nothing new on the server.
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.waitFor(() => published.isNotEmpty);
        expect(published, <String>['msg_one', 'msg_two']);
        expect(
          harness.state.messagesFor('conv_1').map((item) => item.id),
          unorderedEquals(<String>['msg_one', 'msg_two']),
        );
        await harness.waitFor(() => harness.state.syncError == null);

        // Shown exactly once.
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.settle();
        await harness.waitFor(() => harness.state.syncError == null);
        expect(published, <String>['msg_one', 'msg_two']);
        expect(api.syncCalls, greaterThanOrEqualTo(3));
        harness.dispose();
      },
    );

    test(
      'a failed batch and its retry are both kept for the next catch-up',
      () async {
        // The 50th envelope fills a batch; showing it fails, and so does the
        // retry after the failure.
        final api = _ScriptedApi()
          ..events = <SyncEvent>[
            for (var id = 1; id <= 51; id++) _envelopeEvent(id, 'msg_$id'),
          ];
        final store = _FlakyStore()..historyFailures = 2;
        final published = <String>[];
        final harness = await _Harness.start(
          api,
          store: store,
          configure: _recordPublished(published),
        );

        await harness.waitFor(() => harness.state.syncError != null);
        expect(await store.loadSyncCursor(), 50);
        expect(store.historyFailures, 0);
        expect(published, isEmpty);

        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.waitFor(() => published.length >= 51);
        await harness.waitFor(() => harness.state.syncError == null);
        expect(published, <String>[for (var id = 1; id <= 51; id++) 'msg_$id']);
        expect(harness.state.messagesFor('conv_1'), hasLength(51));
        harness.dispose();
      },
    );

    test('are dropped when the session changes', () async {
      final api = _ScriptedApi()
        ..events = <SyncEvent>[_envelopeEvent(4, 'msg_one')];
      final store = _FlakyStore()..historyFailures = 1;
      await _keepIdentity(store);
      final published = <String>[];
      final harness = await _Harness.start(
        api,
        store: store,
        configure: _recordPublished(published),
      );
      await harness.waitFor(() => harness.state.syncError != null);
      expect(await store.loadSyncCursor(), 4);

      // Signed out and in again before any catch-up could show them.
      await harness.state.logout();
      await harness.state.login('https://localhost:8080', 'me', 'password');
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      await harness.settle();

      expect(await store.loadSyncCursor(), 4);
      expect(published, isEmpty);
      expect(harness.state.messagesFor('conv_1'), isEmpty);
      harness.dispose();
    });
  });

  group('a peer message that can never be decrypted (D54, TASK-032)', () {
    test(
      'gets a placeholder and sync goes on for other conversations',
      () async {
        final api = _ScriptedApi()
          ..events = <SyncEvent>[
            _envelopeEvent(4, 'msg_locked', ciphertext: _neverDecrypts),
            _envelopeEvent(5, 'msg_ok', conversationId: 'conv_2'),
          ];
        final store = MemoryLocalStore();
        await _keepIdentity(store);
        final harness = await _Harness.start(api, store: store);

        await harness.waitFor(() async => await store.loadSyncCursor() == 5);
        await harness.waitFor(() => harness.state.lastSyncedAt != null);
        expect(harness.state.syncRecovery, isNull);
        expect(await store.loadSyncRecovery(), isNull);
        expect(harness.crypto.applied, <String>['msg_locked', 'msg_ok']);
        expect(harness.state.messagesFor('conv_2').single.id, 'msg_ok');
        // The locked one is shown as its placeholder, with no content.
        final locked = harness.state.messagesFor('conv_1').single;
        final row = harness.state.historyFor('conv_1').forEnvelope(locked)!;
        expect(row.key, 'undecryptable:4:msg_locked');
        expect(row.kind, LocalMessageKind.invalid);
        expect(row.body, isNull);
        harness.dispose();
      },
    );

    test('a failed MLS control message still stops all sync (I33)', () async {
      final api = _ScriptedApi()
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_bad'),
          _envelopeEvent(5, 'msg_ok', conversationId: 'conv_2'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(api, store: store);
      harness.crypto.rejectedMls.add('mls_bad');

      await harness.waitFor(() => harness.state.syncRecovery != null);
      expect(harness.state.syncRecovery!.kind, SyncFailureKind.mlsState);
      expect((await store.loadSyncRecovery())!.eventId, 4);
      expect(await store.loadSyncCursor(), 0);
      expect(harness.crypto.applied, isEmpty);
      harness.dispose();
    });

    test(
      'a stop recorded for it before D54 is cleared once and applied',
      () async {
        final api = _ScriptedApi()
          ..events = <SyncEvent>[
            _envelopeEvent(4, 'msg_locked', ciphertext: _neverDecrypts),
            _envelopeEvent(5, 'msg_ok'),
          ];
        final store = MemoryLocalStore();
        await _keepIdentity(store);
        await store.saveSyncRecovery(
          SyncRecovery(
            kind: SyncFailureKind.applicationUndecryptable,
            recordedAt: DateTime.utc(2026, 10, 1),
            eventId: 4,
            eventType: 'message.envelope.created',
            conversationId: 'conv_1',
          ),
        );
        final harness = await _Harness.start(api, store: store);

        await harness.waitFor(() async => await store.loadSyncCursor() == 5);
        await harness.waitFor(() => harness.state.lastSyncedAt != null);
        expect(harness.state.syncRecovery, isNull);
        expect(harness.state.deviceRecoveryRequired, isFalse);
        expect(await store.loadSyncRecovery(), isNull);
        expect(harness.crypto.applied, <String>['msg_locked', 'msg_ok']);

        // Only once: a later stop of this kind (a failure the crypto service
        // still refuses) stays until the person picks a recovery choice.
        final calls = api.syncCalls;
        await store.saveSyncRecovery(
          SyncRecovery(
            kind: SyncFailureKind.applicationUndecryptable,
            recordedAt: DateTime.utc(2026, 11, 1),
            eventId: 6,
          ),
        );
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.waitFor(() => harness.state.syncRecovery != null);
        await harness.settle();
        expect(harness.state.syncRecovery!.eventId, 6);
        expect(await store.loadSyncRecovery(), isNotNull);
        expect(api.syncCalls, calls);
        harness.dispose();
      },
    );

    test('other stored stops are not cleared', () async {
      final api = _ScriptedApi()
        ..events = <SyncEvent>[_envelopeEvent(4, 'msg_ok')];
      final store = MemoryLocalStore();
      await store.saveSyncRecovery(
        SyncRecovery(
          kind: SyncFailureKind.mlsState,
          recordedAt: DateTime.utc(2026, 10, 1),
          eventId: 3,
        ),
      );
      final harness = await _Harness.start(api, store: store);
      await harness.waitFor(() => harness.state.syncRecovery != null);
      await harness.settle();
      expect(harness.state.syncRecovery!.kind, SyncFailureKind.mlsState);
      expect(await store.loadSyncRecovery(), isNotNull);
      expect(api.syncCalls, 0);
      harness.dispose();
    });
  });

  group("one conversation's MLS failure pauses only it (C1 P1)", () {
    test(
      'a failed control message pauses its conversation, not the device',
      () async {
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..events = <SyncEvent>[
            _mlsEvent(4, 'mls_bad'),
            _envelopeEvent(5, 'msg_ok', conversationId: 'conv_2'),
            _envelopeEvent(6, 'msg_held'),
          ];
        final store = MemoryLocalStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.rejectedMls.add('mls_bad');

        await harness.waitFor(() async => await store.loadSyncCursor() == 6);
        await harness.waitFor(() => harness.state.lastSyncedAt != null);
        expect(harness.state.syncRecovery, isNull);
        expect(harness.state.deviceRecoveryRequired, isFalse);
        expect(await store.loadSyncRecovery(), isNull);
        final pause = (await store.loadConversationPause('conv_1'))!;
        expect(pause.kind, SyncFailureKind.mlsState);
        expect(pause.failedEventId, 4);
        expect(pause.resumeAfter, 3);
        expect(harness.state.conversationSyncPaused('conv_1'), isTrue);
        expect(harness.state.conversationSyncPaused('conv_2'), isFalse);
        // The other conversation went on. The paused one's later event was
        // passed by the cursor alone: no marker, nothing applied.
        expect(harness.crypto.order, <String>['msg_ok']);
        expect(await store.hasProcessedMlsMessage('mls:4:mls_bad'), isFalse);
        final held = await store.hasProcessedMlsMessage(
          'application:6:msg_held',
        );
        expect(held, isFalse);
        harness.dispose();
      },
    );

    test(
      'a retry applies the held events in order and lifts the pause',
      () async {
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..events = <SyncEvent>[
            _mlsEvent(4, 'mls_bad'),
            _envelopeEvent(5, 'msg_ok', conversationId: 'conv_2'),
            _envelopeEvent(6, 'msg_held'),
          ];
        final store = MemoryLocalStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.rejectedMls.add('mls_bad');
        await harness.waitFor(() async => await store.loadSyncCursor() == 6);
        await harness.waitFor(
          () => harness.state.conversationSyncPaused('conv_1'),
        );

        // The cause is gone, and a newer event of the conversation arrived.
        harness.crypto.rejectedMls.clear();
        api.events = <SyncEvent>[...api.events, _envelopeEvent(7, 'msg_new')];
        await harness.state.retryConversationPause('conv_1');
        await harness.waitFor(() async => await store.loadSyncCursor() == 7);
        await harness.waitFor(
          () => !harness.state.conversationSyncPaused('conv_1'),
        );

        expect(await store.loadConversationPause('conv_1'), isNull);
        expect(harness.crypto.order, <String>[
          'msg_ok',
          'mls_bad',
          'msg_held',
          'msg_new',
        ]);
        expect(await store.hasProcessedMlsMessage('mls:4:mls_bad'), isTrue);
        final held = await store.hasProcessedMlsMessage(
          'application:6:msg_held',
        );
        expect(held, isTrue);
        expect(harness.state.syncRecovery, isNull);
        harness.dispose();
      },
    );

    // docs/crypto.md, "Rejoining a conversation": the commits made while
    // this account was out of the chat are behind the cursor, and only the
    // conversation's own stream has them.
    for (final restarted in [false, true]) {
      test(
        'withheld commits are applied before the event that needs them'
        '${restarted ? ', after a restart too' : ''}',
        () async {
          final api = _ScriptedApi()
            ..conversationRoute = !restarted
            ..withheld.addAll(<int>[6, 7])
            ..events = <SyncEvent>[
              _mlsEvent(4, 'mls_join'),
              _envelopeEvent(5, 'msg_before'),
              _mlsEvent(6, 'mls_update'),
              _mlsEvent(7, 'mls_removal'),
              _envelopeEvent(8, 'msg_other', conversationId: 'conv_2'),
              _mlsEvent(9, 'mls_again'),
              _envelopeEvent(10, 'msg_after'),
            ];
          final store = MemoryLocalStore();
          if (restarted) {
            // Stopped between the pause and its replay.
            await _keepIdentity(store);
            for (final (id, key) in [
              (4, 'mls:4:mls_join'),
              (5, 'application:5:msg_before'),
              (8, 'application:8:msg_other'),
            ]) {
              await store.commitSyncEvent(
                SyncEventCommit(
                  eventKey: key,
                  conversationId: id == 8 ? 'conv_2' : 'conv_1',
                  expectedCursor: await store.loadSyncCursor(),
                  cursor: id,
                ),
              );
            }
            await store.pauseConversation(
              conversationId: 'conv_1',
              failedEventId: 9,
              kind: SyncFailureKind.mlsState,
              resumeAfter: await store.lastAppliedMlsEvent('conv_1'),
            );
            for (final id in [9, 10]) {
              await store.skipPausedConversationEvent(
                conversationId: 'conv_1',
                eventId: id,
                expectedCursor: await store.loadSyncCursor(),
              );
            }
            api.conversationRoute = true;
          }
          final harness = await _Harness.start(
            api,
            store: store,
            configure: (state) => (state.cryptoService as _FakeMlsCrypto)
              ..needs['mls_again'] = 'mls_removal'
              ..needs['mls_removal'] = 'mls_update',
          );
          await harness.waitFor(
            () async =>
                await store.hasProcessedMlsMessage('application:10:msg_after'),
          );
          await harness.waitFor(
            () => !harness.state.conversationSyncPaused('conv_1'),
          );
          // Nobody asked for the retry, and nothing is applied twice.
          expect(harness.crypto.order, <String>[
            if (!restarted) ...['mls_join', 'msg_before', 'msg_other'],
            'mls_update',
            'mls_removal',
            'mls_again',
            'msg_after',
          ]);
          expect(await store.loadConversationPause('conv_1'), isNull);
          expect(await store.loadSyncCursor(), 10);
          harness.dispose();
        },
      );
    }

    test('a message pruned since it was applied does not end the retry',
        () async {
      // Between the join and the event that fails lies a message that was
      // read here and is no longer kept there.
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..prunedLater.add(5)
        ..withheld.add(6)
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_join'),
          _envelopeEvent(5, 'msg_gone'),
          _mlsEvent(6, 'mls_removal'),
          _mlsEvent(7, 'mls_again'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(
        api,
        store: store,
        configure: (state) => (state.cryptoService as _FakeMlsCrypto)
            .needs['mls_again'] = 'mls_removal',
      );
      await harness.waitFor(
        () => store.hasProcessedMlsMessage('mls:7:mls_again'),
      );
      await harness.waitFor(
        () => !harness.state.conversationSyncPaused('conv_1'),
      );
      expect(harness.crypto.order, [
        'mls_join',
        'msg_gone',
        'mls_removal',
        'mls_again',
      ]);
      harness.dispose();
    });

    test('a commit withheld below a message read since is still applied',
        () async {
      // Out of the chat, this device was not sent 5. It was back for 6, a
      // message it could not read, and then met a commit that builds on 5.
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..withheld.add(5)
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_join'),
          _mlsEvent(5, 'mls_other_added'),
          _envelopeEvent(6, 'msg_unread'),
          _mlsEvent(7, 'mls_removal'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(
        api,
        store: store,
        configure: (state) => (state.cryptoService as _FakeMlsCrypto)
            .needs['mls_removal'] = 'mls_other_added',
      );
      await harness.waitFor(
        () => store.hasProcessedMlsMessage('mls:7:mls_removal'),
      );
      await harness.waitFor(
        () => !harness.state.conversationSyncPaused('conv_1'),
      );
      expect(harness.crypto.order, [
        'mls_join',
        'msg_unread',
        'mls_other_added',
        'mls_removal',
      ]);
      harness.dispose();
    });

    test('the replay goes on after the pruned event the server names',
        () async {
      // The last message (5) and its read notice (6) are gone; the withheld
      // removal (7) is not, and must not be jumped over.
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..namesPruned = true
        ..prunedLater.addAll([5, 6])
        ..withheld.addAll([6, 7])
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_join'),
          _envelopeEvent(5, 'msg_gone'),
          _mlsEvent(7, 'mls_removal'),
          _mlsEvent(8, 'mls_again'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(
        api,
        store: store,
        configure: (state) => (state.cryptoService as _FakeMlsCrypto)
            .needs['mls_again'] = 'mls_removal',
      );
      await harness.waitFor(
        () => store.hasProcessedMlsMessage('mls:8:mls_again'),
      );
      await harness.waitFor(
        () => !harness.state.conversationSyncPaused('conv_1'),
      );
      expect(harness.crypto.order, [
        'mls_join',
        'msg_gone',
        'mls_removal',
        'mls_again',
      ]);
      harness.dispose();
    });

    test('a pruned event below the failure leaves the retry on offer',
        () async {
      // A withheld event was pruned too: the commit cannot apply, but the
      // event that failed is still kept, so nothing says "leave only".
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..prunedLater.add(5)
        ..withheld.add(5)
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_join'),
          _mlsEvent(5, 'mls_gone'),
          _mlsEvent(6, 'mls_bad'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(
        api,
        store: store,
        configure: (state) =>
            (state.cryptoService as _FakeMlsCrypto).rejectedMls.add('mls_bad'),
      );
      await harness.waitFor(
        () async =>
            ((await store.loadConversationPause('conv_1'))?.generation ?? 0) >
            1,
      );
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      final pause = (await store.loadConversationPause('conv_1'))!;
      expect(pause.kind, SyncFailureKind.mlsState);
      expect(pause.retryable, isTrue);
      expect(pause.failedEventId, 6);
      // Where the server sent it on to is not kept: the retry is told again.
      expect(pause.resumeAfter, 4);
      harness.crypto.rejectedMls.clear();
      await harness.state.retryConversationPause('conv_1');
      expect(await store.loadConversationPause('conv_1'), isNull);
      harness.dispose();
    });

    test('a server that always names one event more does not keep it busy',
        () async {
      // Below the event that failed the server refuses every cursor, each
      // time as if one more event was pruned.
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..prunedBelow = 59
        ..withheld.add(6)
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_join'),
          _mlsEvent(6, 'mls_removal'),
          _mlsEvent(60, 'mls_again'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(
        api,
        store: store,
        configure: (state) => (state.cryptoService as _FakeMlsCrypto)
            .needs['mls_again'] = 'mls_removal',
      );
      await harness.waitFor(
        () async =>
            (await store.loadConversationPause('conv_1'))?.generation == 2,
      );
      // A few answers are followed, then only the failed event is tried.
      expect(api.replaysFrom, [4, 5, 6, 7, 8, 9, 10, 11, 12, 59]);
      final pause = (await store.loadConversationPause('conv_1'))!;
      expect(pause.failedEventId, 60);
      expect(pause.retryable, isTrue);
      harness.dispose();
    });

    test('a replay cut off after a pruned event starts again by itself',
        () async {
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..namesPruned = true
        ..prunedLater.add(5)
        ..withheld.add(6)
        ..cutOffAfterPruned = true
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_join'),
          _envelopeEvent(5, 'msg_gone'),
          _mlsEvent(6, 'mls_removal'),
          _mlsEvent(7, 'mls_again'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(
        api,
        store: store,
        configure: (state) => (state.cryptoService as _FakeMlsCrypto)
            .needs['mls_again'] = 'mls_removal',
      );
      await harness.waitFor(() => api.replaysFailed > 0);
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      expect((await store.loadConversationPause('conv_1'))!.generation, 1);

      // The connection is back. Nobody presses Retry.
      api.cutOffAfterPruned = false;
      harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(
        () => store.hasProcessedMlsMessage('mls:7:mls_again'),
      );
      await harness.waitFor(
        () => !harness.state.conversationSyncPaused('conv_1'),
      );
      expect(harness.crypto.order, [
        'mls_join',
        'msg_gone',
        'mls_removal',
        'mls_again',
      ]);
      harness.dispose();
    });

    for (final (status, counted) in [(500, true), (503, false)]) {
      test(
          'a replay the server answers with $status keeps no other chat '
          'waiting', () async {
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..withheld.add(5)
          ..events = <SyncEvent>[
            _mlsEvent(4, 'mls_join'),
            _mlsEvent(5, 'mls_removal'),
            _mlsEvent(6, 'mls_again'),
          ]
          // The check before a pause asks for the failed event alone.
          ..failReplaysWith = status;
        final store = MemoryLocalStore();
        final harness = await _Harness.start(
          api,
          store: store,
          configure: (state) => (state.cryptoService as _FakeMlsCrypto)
              .needs['mls_again'] = 'mls_removal',
        );
        await harness.waitFor(
          () => harness.state.conversationSyncPaused('conv_1'),
        );
        await harness.waitFor(() => harness.state.lastSyncedAt != null);
        api.events = <SyncEvent>[
          ...api.events,
          _envelopeEvent(7, 'msg_other', conversationId: 'conv_2'),
        ];
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.waitFor(
          () => store.hasProcessedMlsMessage('application:7:msg_other'),
        );
        final pause = (await store.loadConversationPause('conv_1'))!;
        expect(pause.generation, counted ? 2 : 1);
        expect(pause.retryable, isTrue);
        final tried = api.replaysFailed;
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.waitFor(() => harness.state.lastSyncedAt != null);
        await harness.settle();
        if (counted) expect(api.replaysFailed, tried);

        // Once the server answers again: by itself, or when asked.
        api.failReplaysWith = null;
        if (counted) {
          await harness.state.retryConversationPause('conv_1');
        } else {
          harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        }
        await harness.waitFor(
          () => store.hasProcessedMlsMessage('mls:6:mls_again'),
        );
        harness.dispose();
      });
    }

    test('withheld commits that do not help are tried once', () async {
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..withheld.add(5)
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_join'),
          _mlsEvent(5, 'mls_removal'),
          _mlsEvent(6, 'mls_bad'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(
        api,
        store: store,
        configure: (state) =>
            (state.cryptoService as _FakeMlsCrypto).rejectedMls.add('mls_bad'),
      );
      await harness.waitFor(
        () async =>
            (await store.loadConversationPause('conv_1'))?.generation == 2,
      );
      for (var i = 0; i < 3; i++) {
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      final pause = (await store.loadConversationPause('conv_1'))!;
      expect(pause.generation, 2, reason: 'the rest is the user\'s choice');
      expect(pause.failedEventId, 6);
      expect(pause.resumeAfter, 5);
      expect(harness.state.conversationSyncPaused('conv_1'), isTrue);
      harness.dispose();
    });

    test(
      'a retry that fails again keeps the pause and skips nothing',
      () async {
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..events = <SyncEvent>[
            _mlsEvent(4, 'mls_bad'),
            _envelopeEvent(5, 'msg_ok', conversationId: 'conv_2'),
            _envelopeEvent(6, 'msg_held'),
          ];
        final store = MemoryLocalStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.rejectedMls.add('mls_bad');
        await harness.waitFor(() async => await store.loadSyncCursor() == 6);
        await harness.waitFor(
          () => harness.state.conversationSyncPaused('conv_1'),
        );

        await harness.state.retryConversationPause('conv_1');
        await harness.waitFor(
          () async =>
              (await store.loadConversationPause('conv_1'))?.generation == 2,
        );
        final pause = (await store.loadConversationPause('conv_1'))!;
        expect(pause.failedEventId, 4);
        expect(pause.resumeAfter, 3);
        expect(await store.loadSyncCursor(), 6);
        expect(harness.crypto.order, <String>['msg_ok']);
        expect(harness.state.conversationSyncPaused('conv_1'), isTrue);
        expect(harness.state.syncRecovery, isNull);
        harness.dispose();
      },
    );

    test(
      'a short page that is not the last one does not end the replay',
      () async {
        // Six held events, served two to a page.
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..events = <SyncEvent>[
            _mlsEvent(4, 'mls_bad'),
            _envelopeEvent(5, 'msg_a'),
            _envelopeEvent(6, 'msg_b'),
            _envelopeEvent(7, 'msg_c'),
            _envelopeEvent(8, 'msg_d'),
            _envelopeEvent(9, 'msg_e'),
          ];
        final store = MemoryLocalStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.rejectedMls.add('mls_bad');
        await harness.waitFor(() async => await store.loadSyncCursor() == 9);
        await harness.waitFor(
          () => harness.state.conversationSyncPaused('conv_1'),
        );
        expect(harness.crypto.order, isEmpty);

        harness.crypto.rejectedMls.clear();
        api.conversationPageCap = 2;
        await harness.state.retryConversationPause('conv_1');
        await harness.waitFor(
          () => !harness.state.conversationSyncPaused('conv_1'),
        );

        // Nothing at or below the cursor was left behind, and the pause went
        // only after the last of them.
        expect(await store.loadConversationPause('conv_1'), isNull);
        expect(harness.crypto.order, <String>[
          'mls_bad',
          'msg_a',
          'msg_b',
          'msg_c',
          'msg_d',
          'msg_e',
        ]);
        expect(await store.loadSyncCursor(), 9);
        harness.dispose();
      },
    );

    test('a budget-limited empty page does not end the replay (D92)', () async {
      // Four events the conversation stream hides from this device sit
      // between the failed event and the next visible one. The server
      // scans two candidates a request, so the replay meets an empty page
      // that says it was cut short, and must go on from the scan position.
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_bad'),
          _envelopeEvent(5, 'msg_h1'),
          _envelopeEvent(6, 'msg_h2'),
          _envelopeEvent(7, 'msg_h3'),
          _envelopeEvent(8, 'msg_h4'),
          _envelopeEvent(9, 'msg_e'),
        ];
      final store = MemoryLocalStore();
      final harness = await _Harness.start(api, store: store);
      harness.crypto.rejectedMls.add('mls_bad');
      await harness.waitFor(() async => await store.loadSyncCursor() == 9);
      await harness.waitFor(
        () => harness.state.conversationSyncPaused('conv_1'),
      );

      harness.crypto.rejectedMls.clear();
      api.hideFromConversationStream.addAll(<int>[5, 6, 7, 8]);
      api.conversationScanBudget = 2;
      await harness.state.retryConversationPause('conv_1');
      await harness.waitFor(
        () => !harness.state.conversationSyncPaused('conv_1'),
      );

      expect(harness.crypto.order, <String>['mls_bad', 'msg_e']);
      expect(await store.loadConversationPause('conv_1'), isNull);
      harness.dispose();
    });

    test(
      'a failure on a later short page keeps the pause where it stopped',
      () async {
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..events = <SyncEvent>[
            _mlsEvent(4, 'mls_bad'),
            _envelopeEvent(5, 'msg_a'),
            _envelopeEvent(6, 'msg_b'),
            _envelopeEvent(7, 'msg_c'),
            _mlsEvent(8, 'mls_bad_too'),
            _envelopeEvent(9, 'msg_d'),
          ];
        final store = MemoryLocalStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.rejectedMls.addAll(<String>['mls_bad', 'mls_bad_too']);
        await harness.waitFor(() async => await store.loadSyncCursor() == 9);
        await harness.waitFor(
          () => harness.state.conversationSyncPaused('conv_1'),
        );

        // The first cause is gone, the second event still fails. It sits on
        // the third page, so the replay has to get there to see it.
        harness.crypto.rejectedMls.remove('mls_bad');
        api.conversationPageCap = 2;
        await harness.state.retryConversationPause('conv_1');
        await harness.waitFor(
          () async =>
              (await store.loadConversationPause('conv_1'))?.failedEventId == 8,
        );

        final pause = (await store.loadConversationPause('conv_1'))!;
        expect(pause.resumeAfter, 7);
        expect(harness.state.conversationSyncPaused('conv_1'), isTrue);
        expect(harness.crypto.order, <String>[
          'mls_bad',
          'msg_a',
          'msg_b',
          'msg_c',
        ]);
        expect(await store.loadSyncCursor(), 9);
        final last = await store.hasProcessedMlsMessage('application:9:msg_d');
        expect(last, isFalse);
        harness.dispose();
      },
    );

    test('a stop recorded before pauses existed becomes the pause', () async {
      final api = _ScriptedApi()
        ..conversationRoute = true
        ..events = <SyncEvent>[
          _mlsEvent(4, 'mls_bad'),
          _envelopeEvent(5, 'msg_ok', conversationId: 'conv_2'),
        ];
      final store = MemoryLocalStore();
      await store.saveSyncRecovery(
        SyncRecovery(
          kind: SyncFailureKind.mlsState,
          recordedAt: DateTime.utc(2026, 10, 1),
          eventId: 4,
          eventType: 'mls.message.created',
          conversationId: 'conv_1',
        ),
      );
      final harness = await _Harness.start(api, store: store);

      await harness.waitFor(() async => await store.loadSyncCursor() == 5);
      expect(harness.state.syncRecovery, isNull);
      expect(await store.loadSyncRecovery(), isNull);
      final pause = (await store.loadConversationPause('conv_1'))!;
      expect(pause.failedEventId, 4);
      expect(pause.resumeAfter, 3);
      expect(harness.crypto.order, <String>['msg_ok']);
      harness.dispose();
    });

    test(
      'without the conversation stream the device stops as before',
      () async {
        final api = _ScriptedApi()
          ..events = <SyncEvent>[
            _mlsEvent(4, 'mls_bad'),
            _envelopeEvent(5, 'msg_ok', conversationId: 'conv_2'),
          ];
        final store = MemoryLocalStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.rejectedMls.add('mls_bad');

        await harness.waitFor(() => harness.state.syncRecovery != null);
        expect(harness.state.syncRecovery!.kind, SyncFailureKind.mlsState);
        expect(await store.loadConversationPauses(), isEmpty);
        expect(await store.loadSyncCursor(), 0);
        expect(harness.crypto.order, isEmpty);
        harness.dispose();
      },
    );

    test(
      'an event the server cannot serve again is never passed over',
      () async {
        // The conversation stream answers, but not with the failed event.
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..hideFromConversationStream.add(4)
          ..events = <SyncEvent>[_mlsEvent(4, 'mls_bad')];
        final store = MemoryLocalStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.rejectedMls.add('mls_bad');

        await harness.waitFor(() => harness.state.syncRecovery != null);
        expect(await store.loadConversationPauses(), isEmpty);
        expect(await store.loadSyncCursor(), 0);
        harness.dispose();
      },
    );
  });

  // Each test fails on an uncaught asynchronous error: catch-ups run
  // unawaited, so nothing may escape them.
  group('storage errors around the recovery record (TASK-034)', () {
    test('a passing error reading it goes offline and is retried', () async {
      final api = _ScriptedApi()
        ..events = <SyncEvent>[_projectionEvent(4, 'conversation.updated')];
      final store = _FlakyStore()..recoveryReadFailures = 1;
      final harness = await _Harness.start(api, store: store);

      await harness.waitFor(
        () =>
            harness.state.syncError == harness.state.l10n.syncErrorStorageBusy,
      );
      expect(harness.state.connectionStatus, ConnectionStatus.offline);
      expect(harness.state.syncRecovery, isNull);
      expect(api.syncCalls, 0);
      // The scheduled retry catches up without any wake.
      await harness.waitFor(() async => await store.loadSyncCursor() == 4);
      await harness.waitFor(() => harness.state.syncError == null);
      expect(harness.state.connectionStatus, ConnectionStatus.online);
      harness.dispose();
    });

    test(
      'a lasting error reading it records a local storage recovery',
      () async {
        final api = _ScriptedApi()
          ..events = <SyncEvent>[_projectionEvent(4, 'conversation.updated')];
        final store = _FlakyStore()
          ..recoveryReadFailures = 1
          ..recoveryReadError = _refused;
        final harness = await _Harness.start(api, store: store);

        await harness.waitFor(() => harness.state.syncRecovery != null);
        expect(harness.state.syncRecovery!.kind, SyncFailureKind.localStorage);
        expect(harness.state.deviceRecoveryRequired, isTrue);
        expect(harness.state.connectionStatus, ConnectionStatus.offline);
        expect(
          (await store.loadSyncRecovery())!.kind,
          SyncFailureKind.localStorage,
        );
        expect(api.syncCalls, 0);
        harness.dispose();
      },
    );

    test('a refused write of the record still stops sync in memory', () async {
      final api = _ScriptedApi()
        ..events = <SyncEvent>[_projectionEvent(4, 'conversation.updated')];
      final store = _FlakyStore()
        ..syncCommitFailures = 1
        ..refuseRecoveryWrites = true;
      final harness = await _Harness.start(api, store: store);

      await harness.waitFor(() => harness.state.syncRecovery != null);
      await harness.settle();
      expect(harness.state.syncRecovery!.kind, SyncFailureKind.localStorage);
      expect(harness.state.deviceRecoveryRequired, isTrue);
      expect(harness.state.connectionStatus, ConnectionStatus.offline);
      expect(harness.state.syncError, isNotNull);
      store.refuseRecoveryWrites = false;
      expect(await store.loadSyncRecovery(), isNull);
      expect(await store.loadSyncCursor(), 0);
      harness.dispose();
    });

    test(
      'a sign-out that fails in storage after a 401 does not escape',
      () async {
        final api = _ScriptedApi()
          ..events = <SyncEvent>[_projectionEvent(4, 'conversation.updated')]
          ..syncStatus = 401;
        final store = _FlakyStore()..refuseClear = true;
        final harness = await _Harness.start(api, store: store);

        await harness.waitFor(() => store.clearAttempts > 0);
        await harness.settle();
        expect(harness.state.syncRecovery, isNull);
        expect(await store.loadSyncRecovery(), isNull);
        harness.dispose();
      },
    );
  });

  group('projection refreshes per run of events (TASK-036)', () {
    Future<_ScriptedApi> catchUp(List<SyncEvent> events, int cursor) async {
      final api = _ScriptedApi()..events = events;
      final store = MemoryLocalStore();
      final harness = await _Harness.start(api, store: store);
      await harness.waitFor(() async => await store.loadSyncCursor() == cursor);
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      await harness.settle();
      harness.dispose();
      return api;
    }

    test(
      'a burst of device events costs one device and list refresh',
      () async {
        final one = await catchUp(<SyncEvent>[
          _projectionEvent(1, 'device.updated'),
        ], 1);
        final burst = await catchUp(<SyncEvent>[
          for (var id = 1; id <= 50; id++)
            _projectionEvent(id, 'device.updated'),
        ], 50);
        expect(burst.deviceCalls, one.deviceCalls);
        expect(burst.conversationCalls, one.conversationCalls);
      },
    );

    test(
      'a member-linked notice asks for a pass, not a device refresh',
      () async {
        final base = await catchUp(<SyncEvent>[
          _projectionEvent(1, 'conversation.updated'),
        ], 1);
        final device = await catchUp(<SyncEvent>[
          _projectionEvent(1, 'device.updated'),
        ], 1);
        final notice = await catchUp(<SyncEvent>[
          _projectionEvent(1, 'device.member_linked', conversationId: null),
        ], 1);
        expect(notice.deviceCalls, base.deviceCalls);
        expect(notice.conversationCalls, lessThan(device.conversationCalls));
      },
    );

    test(
      'each run is refreshed and committed before the next message',
      () async {
        // The same two runs, of one event each.
        final single = await catchUp(<SyncEvent>[
          _projectionEvent(1, 'conversation.updated'),
          _envelopeEvent(2, 'msg_a'),
          _projectionEvent(3, 'conversation.updated'),
          _envelopeEvent(4, 'msg_b'),
        ], 4);

        final api = _ScriptedApi()
          ..events = <SyncEvent>[
            _projectionEvent(1, 'conversation.updated'),
            _projectionEvent(2, 'membership.added'),
            _envelopeEvent(3, 'msg_a'),
            _projectionEvent(4, 'conversation.updated'),
            _projectionEvent(5, 'retention.updated'),
            _envelopeEvent(6, 'msg_b'),
          ];
        final store = MemoryLocalStore();
        final harness = await _Harness.start(api, store: store);
        await harness.waitFor(() async => await store.loadSyncCursor() == 6);
        await harness.waitFor(() => harness.state.lastSyncedAt != null);
        await harness.settle();

        // A message is applied only once the run before it is committed.
        expect(harness.crypto.cursorAtApply, <int>[2, 5]);
        expect(api.conversationCalls, single.conversationCalls);
        harness.dispose();
      },
    );

    test('a failed refresh commits none of its run', () async {
      final api = _ScriptedApi()
        ..events = <SyncEvent>[
          _projectionEvent(1, 'conversation.updated'),
          _envelopeEvent(2, 'msg_a'),
          _projectionEvent(3, 'conversation.updated'),
          _projectionEvent(4, 'device.updated'),
        ]
        ..failDevicesDuringSync = true;
      final store = MemoryLocalStore();
      final harness = await _Harness.start(api, store: store);

      await harness.waitFor(() => harness.state.syncError != null);
      expect(await store.loadSyncCursor(), 2);
      expect(harness.crypto.applied, <String>['msg_a']);

      api.failDevicesDuringSync = false;
      harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() async => await store.loadSyncCursor() == 4);
      expect(harness.crypto.applied, <String>['msg_a']);
      harness.dispose();
    });
  });

  group('a held C4 commit (docs/crypto.md, held commits)', () {
    test(
      'pauses its conversation as held and replays by itself when due',
      () async {
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..events = <SyncEvent>[
            _mlsEvent(4, 'mls_held'),
            _envelopeEvent(5, 'msg_ok', conversationId: 'conv_2'),
            _envelopeEvent(6, 'msg_after'),
          ];
        final store = _AgedPauseStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.heldMls.add('mls_held');
        await harness.waitFor(() async => await store.loadSyncCursor() == 6);
        await harness.waitFor(
          () => harness.state.conversationSyncPaused('conv_1'),
        );
        final pause = (await store.loadConversationPause('conv_1'))!;
        expect(pause.kind, SyncFailureKind.governanceHeld);
        expect(pause.held, isTrue);
        expect(pause.generation, 1);
        expect(harness.state.syncRecovery, isNull);
        expect(harness.crypto.order, <String>['msg_ok']);

        // Before its backoff runs out, a foreground pass leaves it alone.
        harness.crypto.heldMls.clear();
        api.events = <SyncEvent>[
          ...api.events,
          _envelopeEvent(7, 'msg_other', conversationId: 'conv_2'),
        ];
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.waitFor(() async => await store.loadSyncCursor() == 7);
        await harness.settle();
        expect((await store.loadConversationPause('conv_1'))!.generation, 1);
        expect(harness.crypto.order, <String>['msg_ok', 'msg_other']);

        // Once it is due, the next pass replays it with no user action, in
        // order, and the pause lifts.
        store.age = const Duration(minutes: 2);
        api.events = <SyncEvent>[
          ...api.events,
          _envelopeEvent(8, 'msg_more', conversationId: 'conv_2'),
        ];
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.waitFor(
          () => !harness.state.conversationSyncPaused('conv_1'),
        );
        expect(await store.loadConversationPause('conv_1'), isNull);
        expect(
          harness.crypto.order,
          containsAllInOrder(<String>['mls_held', 'msg_after']),
        );
        expect(await store.hasProcessedMlsMessage('mls:4:mls_held'), isTrue);
        expect(harness.state.syncRecovery, isNull);
        harness.dispose();
      },
    );

    test(
      'a due replay that is still held stays held, one generation on',
      () async {
        final api = _ScriptedApi()
          ..conversationRoute = true
          ..events = <SyncEvent>[_mlsEvent(4, 'mls_held')];
        final store = _AgedPauseStore();
        final harness = await _Harness.start(api, store: store);
        harness.crypto.heldMls.add('mls_held');
        await harness.waitFor(() async => await store.loadSyncCursor() == 4);
        await harness.waitFor(
          () => harness.state.conversationSyncPaused('conv_1'),
        );

        store.age = const Duration(minutes: 2);
        harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
        await harness.waitFor(
          () async =>
              (await store.loadConversationPause('conv_1'))?.generation == 2,
        );
        final pause = (await store.loadConversationPause('conv_1'))!;
        expect(pause.kind, SyncFailureKind.governanceHeld);
        expect(pause.failedEventId, 4);
        expect(harness.crypto.order, isEmpty);
        expect(harness.state.syncRecovery, isNull);
        harness.dispose();
      },
    );
  });
}

SyncEvent _projectionEvent(
  int id,
  String type, {
  String? conversationId = 'conv_1',
}) =>
    SyncEvent(
      id: id,
      type: type,
      conversationId: conversationId,
      payload: const <String, Object?>{},
      createdAt: DateTime.utc(2026, 9, 24),
    );

/// The ciphertext [_FakeMlsCrypto] treats as one this device can never
/// decrypt (D54).
const _neverDecrypts = <int>[9];

SyncEvent _mlsEvent(int id, String messageId) => SyncEvent(
      id: id,
      type: 'mls.message.created',
      conversationId: 'conv_1',
      payload: <String, Object?>{'mls_message_id': messageId},
      createdAt: DateTime.utc(2026, 9, 24),
    );

void Function(AppState) _recordPublished(List<String> published) =>
    (state) => state.onMessagesPublished =
        (items) => published.addAll(items.map((item) => item.id));

/// Protected MLS state, so signing in again keeps this device's identity
/// and its cursor.
Future<void> _keepIdentity(LocalStore store) => store.saveCryptoState(
      StoredCryptoState(
        counter: 1,
        stateKey: List<int>.filled(32, 7),
        sealedState: const <int>[1],
      ),
      0,
    );

const _session = Session(
  baseUrl: 'https://localhost:8080',
  token: 'token',
  accountId: 'acct_me',
  deviceId: 'dev_me',
  deviceSecret: 'secret',
);

SyncEvent _envelopeEvent(
  int id,
  String messageId, {
  List<int> ciphertext = const <int>[1],
  String conversationId = 'conv_1',
}) =>
    SyncEvent(
      id: id,
      type: 'message.envelope.created',
      conversationId: conversationId,
      payload: <String, Object?>{
        'message_id': messageId,
        'conversation_id': conversationId,
        'envelope': ReceivedMessageEnvelope(
          id: messageId,
          conversationId: conversationId,
          senderAccountId: 'acct_peer',
          senderDeviceId: 'dev_peer',
          idempotencyKey: 'idem_$messageId',
          ciphertext: ciphertext,
          cryptoProtocol: 'mls10-openmls-v1',
          createdAt: DateTime.utc(2026, 9, 24, 0, 0, id),
        ).toJson(),
      },
      createdAt: DateTime.utc(2026, 9, 24),
    );

class _Harness {
  _Harness(this.state, this.store, this.crypto);

  final AppState state;
  final LocalStore store;
  final _FakeMlsCrypto crypto;

  static Future<_Harness> start(
    _ScriptedApi api, {
    LocalStore? store,
    void Function(AppState state)? configure,
  }) async {
    final local = store ?? MemoryLocalStore();
    await local.saveSession(_session);
    final crypto = _FakeMlsCrypto(local);
    final state = AppState(
      apiClientFactory: (_) => api,
      cryptoService: crypto,
      localStore: local,
      syncServiceFactory: (_, __) => _QuietSync(),
    );
    configure?.call(state);
    await state.tryRestoreSession();
    return _Harness(state, local, crypto);
  }

  Future<void> settle() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> waitFor(FutureOr<bool> Function() condition) async {
    final deadline = DateTime.now().add(const Duration(seconds: 15));
    while (DateTime.now().isBefore(deadline)) {
      if (await condition()) return;
      await Future<void>.delayed(const Duration(milliseconds: 2));
    }
    fail('condition not reached');
  }

  void dispose() => state.dispose();
}

/// A memory store whose pauses read as recorded [age] earlier, so a held
/// commit's backoff can run out without waiting.
class _AgedPauseStore extends MemoryLocalStore {
  Duration age = Duration.zero;

  ConversationPause _aged(ConversationPause pause) =>
      pause.copyWith(recordedAt: pause.recordedAt.subtract(age));

  @override
  Future<List<ConversationPause>> loadConversationPauses() async => [
        for (final pause in await super.loadConversationPauses()) _aged(pause),
      ];
}

/// EBUSY: a storage error that passes by itself.
const _busy = FileSystemException('busy', '', OSError('busy', 16));

/// EACCES: a storage error that does not pass by itself.
const _refused = FileSystemException('refused', '', OSError('refused', 13));

/// A memory store whose reads and writes fail a set number of times.
class _FlakyStore extends MemoryLocalStore {
  int historyFailures = 0;
  int recoveryReadFailures = 0;
  Object recoveryReadError = _busy;
  bool refuseRecoveryWrites = false;
  int syncCommitFailures = 0;
  bool refuseClear = false;
  int clearAttempts = 0;

  @override
  Future<List<LocalMessage>> loadMessages(String conversationId) async {
    if (historyFailures > 0) {
      historyFailures--;
      throw _busy;
    }
    return super.loadMessages(conversationId);
  }

  @override
  Future<SyncRecovery?> loadSyncRecovery() async {
    if (recoveryReadFailures > 0) {
      recoveryReadFailures--;
      throw recoveryReadError;
    }
    return super.loadSyncRecovery();
  }

  @override
  Future<void> saveSyncRecovery(SyncRecovery? recovery) async {
    if (refuseRecoveryWrites) throw _refused;
    return super.saveSyncRecovery(recovery);
  }

  @override
  Future<void> commitSyncEvent(SyncEventCommit commit) async {
    if (syncCommitFailures > 0 && commit.eventKey.startsWith('sync:')) {
      syncCommitFailures--;
      throw _refused;
    }
    return super.commitSyncEvent(commit);
  }

  @override
  Future<void> clearCachedState({
    bool preserveOutbox = false,
    bool keepDrafts = false,
  }) async {
    clearAttempts++;
    if (refuseClear) throw _refused;
    return super.clearCachedState(
      preserveOutbox: preserveOutbox,
      keepDrafts: keepDrafts,
    );
  }
}

class _ScriptedApi extends ApiClient with LegacySyncPageFake {
  _ScriptedApi() : super(baseUrl: 'https://localhost:8080');

  List<SyncEvent> events = <SyncEvent>[];
  int? syncStatus;
  int syncCalls = 0;
  int conversationCalls = 0;
  int deviceCalls = 0;
  bool failDevicesDuringSync = false;

  /// Whether the per-conversation stream (C1 P1) is served. Off, a failure
  /// at one conversation's event still stops the device (I33).
  bool conversationRoute = false;

  /// Event ids the account stream leaves out: the server withheld them when
  /// the cursor passed, and serves them in the conversation stream now.
  final Set<int> withheld = <int>{};

  /// Event ids retention pruned after the account stream passed them: the
  /// conversation stream refuses a cursor below one.
  final Set<int> prunedLater = <int>{};

  /// Whether that refusal names the last pruned event; an older server's
  /// does not.
  bool namesPruned = false;

  /// The stream refuses every cursor below this, naming the event after it
  /// as the last pruned one.
  int prunedBelow = 0;

  /// Loses the connection after the refusal for [prunedLater].
  bool cutOffAfterPruned = false;

  /// The cursor of every replay request, in order.
  final List<int> replaysFrom = <int>[];

  /// When set, a replay is answered with this status.
  int? failReplaysWith;
  int replaysFailed = 0;

  /// Event ids the conversation stream leaves out.
  final Set<int> hideFromConversationStream = <int>{};

  /// The most events one conversation page holds. A server may answer with
  /// short pages, and the client halves a page that is over the response
  /// limit, so a page below the asked size is not the end of the stream.
  int? conversationPageCap;

  /// When set, a page examines at most this many of the conversation's
  /// events after the cursor, hidden ones included, and reports the scan
  /// position (C1 bounds). Null models a server without them.
  int? conversationScanBudget;

  @override
  Future<ConversationSyncPage> conversationSyncPage(
    String token,
    String conversationId, {
    int after = 0,
    int limit = 100,
  }) async {
    if (!conversationRoute) {
      throw ApiException(404, '{"error":"not_found"}');
    }
    if (limit > 1) replaysFrom.add(after);
    if (after < prunedBelow) {
      throw ApiException(
        409,
        '{"error":"conversation_recovery_required",'
        '"pruned_through":${after + 1}}',
      );
    }
    final cut = cutOffAfterPruned && prunedLater.every((id) => id <= after);
    final failure = cut ? 503 : failReplaysWith;
    if (failure != null && limit > 1) {
      replaysFailed++;
      throw ApiException(failure, '{"error":"internal"}');
    }
    if (prunedLater.any((id) => id > after)) {
      final named =
          namesPruned ? ',"pruned_through":${prunedLater.reduce(max)}' : '';
      throw ApiException(
        409,
        '{"error":"conversation_recovery_required"$named}',
      );
    }
    final cap = min(limit, conversationPageCap ?? limit);
    final budget = conversationScanBudget;
    final candidates = events
        .where(
          (event) => event.conversationId == conversationId && event.id > after,
        )
        .toList(growable: false);
    if (budget == null) {
      return ConversationSyncPage(
        candidates
            .where((event) => !hideFromConversationStream.contains(event.id))
            .take(cap)
            .toList(growable: false),
      );
    }
    final page = <SyncEvent>[];
    var through = after;
    var truncated = false;
    var scanned = 0;
    for (final event in candidates) {
      if (page.length >= cap) break;
      if (scanned >= budget) {
        truncated = true;
        break;
      }
      scanned++;
      through = event.id;
      if (!hideFromConversationStream.contains(event.id)) page.add(event);
    }
    return ConversationSyncPage(
      page,
      scannedThrough: through,
      truncated: truncated,
    );
  }

  @override
  Future<List<Conversation>> conversations(String token) async {
    conversationCalls++;
    return <Conversation>[
      Conversation(id: 'conv_1', kind: 'group'),
      Conversation(id: 'conv_2', kind: 'group'),
    ];
  }

  @override
  Future<List<Device>> devices(String token) async {
    deviceCalls++;
    if (failDevicesDuringSync && syncCalls > 0) {
      throw ApiException(503, '{"error":"unavailable"}');
    }
    return const <Device>[];
  }

  @override
  Future<List<MlsRevocation>> mlsRevocations(String token) async =>
      const <MlsRevocation>[];

  @override
  Future<Map<String, Object?>> pushConfig(String token) async =>
      const <String, Object?>{'enabled': false};

  /// When set, the account page examines at most this many events after
  /// the cursor, hidden ones included, and reports the scan position
  /// (TASK-209). Null models a server without it.
  int? accountScanBudget;

  /// Event ids the account stream scans but does not send (a blocked
  /// sender's), and the cursors each page was asked from.
  final Set<int> hiddenFromAccount = <int>{};
  final List<int> pageAfters = <int>[];

  /// Reported in place of the real scan position, for a server that
  /// claims to have looked further than the page shows.
  int? scanReportOverride;

  @override
  Future<ConversationSyncPage> syncEventsPage(
    String token, {
    int after = 0,
    int limit = 100,
  }) async {
    final budget = accountScanBudget;
    if (budget == null) {
      return ConversationSyncPage(
        await syncEvents(token, after: after, limit: limit),
      );
    }
    syncCalls++;
    pageAfters.add(after);
    if (syncStatus == 401) {
      throw ApiException(401, '{"error":"unauthorized"}');
    }
    final page = <SyncEvent>[];
    var through = after;
    var truncated = false;
    var scanned = 0;
    for (final event in events.where((event) => event.id > after)) {
      if (page.length >= limit) break;
      if (scanned >= budget) {
        truncated = true;
        break;
      }
      scanned++;
      through = event.id;
      if (!hiddenFromAccount.contains(event.id)) page.add(event);
    }
    return ConversationSyncPage(
      page,
      scannedThrough: scanReportOverride ?? through,
      truncated: truncated,
    );
  }

  @override
  Future<List<SyncEvent>> syncEvents(
    String token, {
    int after = 0,
    int limit = 100,
  }) async {
    syncCalls++;
    if (syncStatus == 401) {
      throw ApiException(401, '{"error":"unauthorized"}');
    }
    return events
        .where((event) => event.id > after && !withheld.contains(event.id))
        .take(limit)
        .toList(growable: false);
  }

  @override
  Future<Session> login({
    required String username,
    required String password,
    required String deviceId,
    required String deviceSecret,
  }) async =>
      Session(
        baseUrl: baseUrl,
        token: 'token_again',
        accountId: 'acct_me',
        deviceId: deviceId,
        username: username,
      );

  @override
  Future<void> publishDeviceKeyPackages(
    String token,
    List<List<int>> keyPackages, {
    Duration lifetime = const Duration(days: 14),
  }) async {}

  @override
  Future<ReceivedMessageEnvelope> message(
    String token,
    String messageId,
  ) async =>
      throw ApiException(404, '{"error":"not_found"}');

  MlsMessage _mls(SyncEvent event) => MlsMessage(
        id: (event.payload as Map)['mls_message_id'] as String,
        conversationId: event.conversationId!,
        senderAccountId: 'acct_peer',
        senderDeviceId: 'dev_peer',
        kind: 'commit',
        payload: const <int>[1],
        idempotencyKey: 'idem_${event.id}',
        syncEventId: event.id,
        createdAt: DateTime.utc(2026, 9, 24),
      );

  @override
  Future<List<MlsMessage>> mlsMessages(
    String token, {
    int after = 0,
    int limit = 100,
  }) async =>
      <MlsMessage>[
        for (final event in events)
          if (event.type == 'mls.message.created' && event.id > after)
            _mls(event),
      ].take(limit).toList(growable: false);

  @override
  Future<MlsMessage> mlsMessage(String token, String messageId) async => _mls(
        events.firstWhere(
          (event) =>
              event.type == 'mls.message.created' &&
              (event.payload as Map)['mls_message_id'] == messageId,
        ),
      );
}

class _FakeMlsCrypto implements MlsConversationCryptoService {
  _FakeMlsCrypto(this.store);

  final LocalStore store;
  final List<String> applied = <String>[];

  /// Every control and application message applied, in order.
  final List<String> order = <String>[];
  final List<int> cursorAtApply = <int>[];
  final Set<String> rejectedMls = <String>{};

  /// MLS messages refused until another one was applied.
  final Map<String, String> needs = <String, String>{};

  /// C4 commits that wait for evidence (held, never refused).
  final Set<String> heldMls = <String>{};

  @override
  Future<void> activateSession(Session session) async {}

  @override
  Future<void> processMlsMessage(MlsMessage message) async {
    if (rejectedMls.contains(message.id)) throw StateError('commit rejected');
    if (needs[message.id] case final needed? when !order.contains(needed)) {
      throw StateError('$needed is missing');
    }
    if (heldMls.contains(message.id)) {
      throw const GovernanceHeldException('removal_unproven');
    }
    order.add(message.id);
    await store.commitSyncEvent(
      SyncEventCommit(
        eventKey: 'mls:${message.syncEventId}:${message.id}',
        conversationId: message.conversationId,
        expectedCursor: await store.loadSyncCursor(),
        cursor: message.syncEventId,
      ),
    );
  }

  @override
  Future<List<int>?> processApplicationMessage(
    ReceivedMessageEnvelope envelope,
    int syncEventId,
  ) async {
    applied.add(envelope.id);
    order.add(envelope.id);
    cursorAtApply.add(await store.loadSyncCursor());
    if (envelope.ciphertext.length == 1 &&
        envelope.ciphertext.single == _neverDecrypts.single) {
      // What NativeCryptoService commits for a message it can never
      // decrypt (D54): the same group state, the cursor, and a placeholder
      // row with no content.
      final previous = (await store.loadCryptoState())!;
      await store.commitMlsTransition(
        MlsStateTransition(
          messageId: 'application:$syncEventId:${envelope.id}',
          conversationId: envelope.conversationId,
          expectedCounter: previous.counter,
          expectedCursor: await store.loadSyncCursor(),
          state: StoredCryptoState(
            counter: previous.counter + 1,
            stateKey: previous.stateKey,
            sealedState: previous.sealedState,
          ),
          cursor: syncEventId,
          upsertedEnvelopes: <ReceivedMessageEnvelope>[envelope],
          messageEffects: <MessageEffect>[
            InsertMessageEffect(
              key: 'undecryptable:$syncEventId:${envelope.id}',
              serverMessageId: envelope.id,
              conversationId: envelope.conversationId,
              senderAccountId: envelope.senderAccountId,
              senderDeviceId: envelope.senderDeviceId,
              kind: LocalMessageKind.invalid,
              createdAt: envelope.createdAt.millisecondsSinceEpoch,
              state: LocalMessageState.received,
            ),
          ],
        ),
      );
      return null;
    }
    await store.commitSyncEvent(
      SyncEventCommit(
        eventKey: 'application:$syncEventId:${envelope.id}',
        conversationId: envelope.conversationId,
        expectedCursor: await store.loadSyncCursor(),
        cursor: syncEventId,
      ),
    );
    return null;
  }

  @override
  Future<List<List<int>>> createReplenishmentKeyPackages({
    int count = 5,
  }) async =>
      <List<int>>[
        for (var i = 0; i < count; i++) <int>[i],
      ];

  @override
  Future<void> dispose() async {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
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
