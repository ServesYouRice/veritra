import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/errors.dart';
import 'package:private_messenger/core/mls_self_update_policy.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/core/roles/governance.dart';
import 'package:private_messenger/core/roles/governance_commands.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/crypto/native_crypto_service.dart';
import 'package:private_messenger/l10n/l10n.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_recovery.dart';
import 'package:private_messenger/sync/sync_service.dart';

/// D70 S4 app wiring: expired key packages are pruned after a caught-up
/// pass (throttled), leaving a conversation drops its MLS group (only on
/// the user's leave, and only after the server took it) and its unsent
/// messages, and a record over its size limit (native -8) stops sync with
/// a localized message and an offer to leave that conversation.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a caught-up pass prunes key packages, at most once per interval',
    () async {
      final api = _ScriptedApi()..events = <SyncEvent>[_envelopeEvent(4, 'm1')];
      final harness = await _Harness.start(api);
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      expect(harness.crypto.prunes, 1);

      final passes = api.syncCalls;
      harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() => api.syncCalls > passes);
      await harness.waitFor(() => harness.state.syncError == null);
      await harness.settle();
      expect(harness.crypto.prunes, 1);
      harness.dispose();
    },
  );

  test('a failed prune never stops sync', () async {
    final api = _ScriptedApi()..events = <SyncEvent>[_envelopeEvent(4, 'm1')];
    final harness = await _Harness.start(
      api,
      configure: (crypto) => crypto.pruneError = StateError('prune'),
    );
    await harness.waitFor(() => harness.state.lastSyncedAt != null);
    expect(harness.crypto.prunes, 1);
    expect(harness.state.syncRecovery, isNull);
    expect(harness.state.syncError, isNull);
    harness.dispose();
  });

  test(
    'leaving drops the group and that conversation\'s unsent messages',
    () async {
      final api = _ScriptedApi()..events = <SyncEvent>[_envelopeEvent(4, 'm1')];
      final harness = await _Harness.start(api);
      final state = harness.state;
      await harness.waitFor(() => state.lastSyncedAt != null);
      expect(harness.crypto.deleted, isEmpty);
      await harness.store.enqueueEnvelope(_outgoing('conv_1', 'out_1'));
      await harness.store.enqueueEnvelope(_outgoing('conv_2', 'out_2'));

      expect(await state.leaveConversation('conv_1'), isTrue);
      expect(api.left, <String>['conv_1']);
      // The group goes in the next pass, before it reads events.
      await harness.waitFor(() => harness.crypto.deleted.isNotEmpty);
      expect(harness.crypto.deleted, <String>['conv_1']);
      expect(
        (await harness.store.pendingEnvelopes()).map((e) => e.idempotencyKey),
        <String>['out_2'],
      );
      // Done once: later passes do not delete it again.
      await harness.waitFor(
        () async =>
            !(await harness.store.loadSetting('mls.left_conversations') ?? '')
                .contains('conv_1'),
      );
      harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() => state.syncError == null);
      await harness.settle();
      expect(harness.crypto.deleted, <String>['conv_1']);
      harness.dispose();
    },
  );

  test('a failed group drop is tried again by the next pass', () async {
    final api = _ScriptedApi();
    final harness = await _Harness.start(
      api,
      configure: (crypto) => crypto.deleteFailures = 1,
    );
    await harness.waitFor(() => harness.state.lastSyncedAt != null);
    expect(await harness.state.leaveConversation('conv_1'), isTrue);
    await harness.waitFor(() => harness.crypto.deleteAttempts == 1);
    expect(harness.crypto.deleted, isEmpty);
    // Sync was not stopped by it.
    await harness.waitFor(() => harness.state.syncError == null);
    expect(harness.state.syncRecovery, isNull);

    harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
    await harness.waitFor(() => harness.crypto.deleted.isNotEmpty);
    expect(harness.crypto.deleted, <String>['conv_1']);
    harness.dispose();
  });

  test(
    'a failed drop stops a re-add Welcome; Retry drops, then joins',
    () async {
      final api = _ScriptedApi();
      final harness = await _Harness.start(
        api,
        configure: (crypto) => crypto.deleteFailures = 3,
      );
      final state = harness.state;
      await harness.waitFor(() => state.lastSyncedAt != null);
      expect(await state.leaveConversation('conv_1'), isTrue);
      await harness.waitFor(() => harness.crypto.deleteAttempts == 1);

      // Added back while the old group is still stored: the drop is tried
      // before the Welcome and fails, so sync stops there with Retry.
      api.events = <SyncEvent>[_welcomeEvent(4, 'conv_1')];
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() => state.syncRecovery != null);
      expect(state.syncRecovery!.kind, SyncFailureKind.localStorage);
      expect(state.syncRecovery!.eventId, 4);
      expect(state.syncRecovery!.choices, contains(SyncRecoveryChoice.retry));
      expect(harness.crypto.deleteAttempts, 3);
      expect(harness.crypto.groups, contains('conv_1'));
      expect(harness.crypto.joined, isEmpty);
      expect(await harness.store.loadSyncCursor(), 0);

      await state.retrySyncRecovery();
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 4,
      );
      expect(harness.crypto.deleted, <String>['conv_1']);
      expect(harness.crypto.joined, <String>['conv_1']);
      expect(harness.crypto.groups, contains('conv_1'));
      expect(state.syncRecovery, isNull);

      // The rejoined group stays.
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() => state.syncError == null);
      await harness.settle();
      expect(harness.crypto.deleted, <String>['conv_1']);
      expect(harness.crypto.groups, contains('conv_1'));
      harness.dispose();
    },
  );

  test('the drop runs before a re-add Welcome in the same pass', () async {
    final api = _ScriptedApi();
    final harness = await _Harness.start(
      api,
      configure: (crypto) => crypto.deleteFailures = 2,
    );
    final state = harness.state;
    await harness.waitFor(() => state.lastSyncedAt != null);
    expect(await state.leaveConversation('conv_1'), isTrue);
    await harness.waitFor(() => harness.crypto.deleteAttempts == 1);

    // The pass-start drop fails again; the one before the Welcome works.
    api.events = <SyncEvent>[_welcomeEvent(4, 'conv_1')];
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    await harness.waitFor(
      () async => await harness.store.loadSyncCursor() == 4,
    );
    expect(harness.crypto.deleteAttempts, 3);
    expect(harness.crypto.deleted, <String>['conv_1']);
    expect(harness.crypto.joined, <String>['conv_1']);
    expect(
      await harness.store.loadSetting('mls.left_conversations'),
      isNot(contains('conv_1')),
    );
    harness.dispose();
  });

  test(
    'a note write that fails stops the Welcome; the rejoined group stays',
    () async {
      final api = _ScriptedApi();
      final store = _NoteStore();
      final harness = await _Harness.start(api, store: store);
      final state = harness.state;
      await harness.waitFor(() => state.lastSyncedAt != null);
      // The leave is noted, then every note write fails for a while: the
      // pass-start drop deletes the group but cannot clear the note, and the
      // drop before the Welcome cannot either.
      store.failNoteWrites = 1000;
      store.allowNoteWrites = 1;
      expect(await state.leaveConversation('conv_1'), isTrue);
      await harness.waitFor(() => harness.crypto.deleted.isNotEmpty);
      api.events = <SyncEvent>[_welcomeEvent(4, 'conv_1')];
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() => state.syncRecovery != null);
      expect(state.syncRecovery!.kind, SyncFailureKind.localStorage);
      expect(harness.crypto.joined, isEmpty);

      store.failNoteWrites = 0;
      await state.retrySyncRecovery();
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 4,
      );
      expect(harness.crypto.joined, <String>['conv_1']);
      final drops = harness.crypto.deleteAttempts;
      // Later passes find no note: the joined group is not dropped.
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() => state.syncError == null);
      await harness.settle();
      expect(harness.crypto.deleteAttempts, drops);
      expect(harness.crypto.groups, contains('conv_1'));
      harness.dispose();
    },
  );

  test(
    'a Welcome that joins nothing (D74) clears the note only by the drop',
    () async {
      final api = _ScriptedApi();
      final harness = await _Harness.start(
        api,
        configure: (crypto) => crypto.deleteFailures = 2,
      );
      final state = harness.state;
      await harness.waitFor(() => state.lastSyncedAt != null);
      expect(await state.leaveConversation('conv_1'), isTrue);
      await harness.waitFor(() => harness.crypto.deleteAttempts == 1);

      harness.crypto.unavailableWelcomes.add('mls_4');
      api.events = <SyncEvent>[_welcomeEvent(4, 'conv_1')];
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 4,
      );
      // The old group went with the note, so the next re-add can join.
      expect(harness.crypto.groups, isNot(contains('conv_1')));
      expect(harness.crypto.joined, isEmpty);

      api.events = <SyncEvent>[...api.events, _welcomeEvent(5, 'conv_1')];
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 5,
      );
      expect(harness.crypto.joined, <String>['conv_1']);
      harness.dispose();
    },
  );

  test('a -9 Welcome with a failing drop keeps the note', () async {
    final api = _ScriptedApi();
    final harness = await _Harness.start(
      api,
      configure: (crypto) => crypto.deleteFailures = 3,
    );
    final state = harness.state;
    await harness.waitFor(() => state.lastSyncedAt != null);
    expect(await state.leaveConversation('conv_1'), isTrue);
    await harness.waitFor(() => harness.crypto.deleteAttempts == 1);
    harness.crypto.unavailableWelcomes.add('mls_4');
    api.events = <SyncEvent>[_welcomeEvent(4, 'conv_1')];
    state.handleAppLifecycleState(AppLifecycleState.resumed);
    await harness.waitFor(() => state.syncRecovery != null);
    expect(
      await harness.store.loadSetting('mls.left_conversations'),
      contains('conv_1'),
    );
    expect(harness.crypto.groups, contains('conv_1'));
    harness.dispose();
  });
  test(
    'a leave racing a pass that holds an older add-Welcome keeps no group',
    () async {
      // The add-Welcome (event 5) was fetched by a pass that is still under
      // way when the user leaves; the server's leave event is 6. Without the
      // floor the pass joins the group after the leave cleared its note.
      final gate = Completer<void>();
      final api = _ScriptedApi()
        ..events = <SyncEvent>[_welcomeEvent(5, 'conv_1')]
        ..latestEventId = 6
        ..mlsGate = gate;
      final harness = await _Harness.start(
        api,
        configure: (crypto) => crypto.groups.remove('conv_1'),
      );
      final state = harness.state;
      await api.mlsGateReached.future;
      expect(harness.crypto.joined, isEmpty);

      expect(await state.leaveConversation('conv_1'), isTrue);
      expect(api.left, <String>['conv_1']);
      gate.complete();
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 5,
      );
      await harness.waitFor(() => state.lastSyncedAt != null);
      await harness.settle();

      // Skipped: nothing joined, and no group left behind by the pass.
      expect(harness.crypto.joined, isEmpty);
      expect(harness.crypto.groups, isNot(contains('conv_1')));
      expect(state.syncRecovery, isNull);
      // The key package it used is still replaced.
      expect(
        await harness.store.loadSetting('mls.key_package_need'),
        contains('"welcome":"mls_5"'),
      );

      // A re-add after the leave (event 8) is not older and joins.
      api.events = <SyncEvent>[...api.events, _welcomeEvent(8, 'conv_1')];
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 8,
      );
      expect(harness.crypto.joined, <String>['conv_1']);
      expect(harness.crypto.groups, contains('conv_1'));
      // The rejoined group stays.
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(() => state.syncError == null);
      await harness.settle();
      expect(harness.crypto.groups, contains('conv_1'));
      harness.dispose();
    },
  );

  test(
    'the leave event id is the exact floor: a re-add above it joins',
    () async {
      // The leave response reports event 6. The server's newest event is 9
      // by the time anything else is asked, and a re-add Welcome (event 8)
      // sits above the leave but at or below that bound: the old bound
      // would have skipped it, the exact floor does not.
      final gate = Completer<void>();
      final api = _ScriptedApi()
        ..events = <SyncEvent>[_welcomeEvent(5, 'conv_1')]
        ..leaveEventId = 6
        ..latestEventId = 9
        ..mlsGate = gate;
      final harness = await _Harness.start(
        api,
        configure: (crypto) => crypto.groups.remove('conv_1'),
      );
      final state = harness.state;
      await api.mlsGateReached.future;
      expect(await state.leaveConversation('conv_1'), isTrue);
      expect(
        await harness.store.loadSetting('mls.left_floors'),
        contains('"conv_1":6'),
      );
      gate.complete();
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 5,
      );
      await harness.waitFor(() => state.lastSyncedAt != null);
      await harness.settle();
      // The older Welcome (5) is skipped.
      expect(harness.crypto.joined, isEmpty);
      expect(harness.crypto.groups, isNot(contains('conv_1')));

      api.events = <SyncEvent>[...api.events, _welcomeEvent(8, 'conv_1')];
      state.handleAppLifecycleState(AppLifecycleState.resumed);
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 8,
      );
      expect(harness.crypto.joined, <String>['conv_1']);
      expect(harness.crypto.groups, contains('conv_1'));
      harness.dispose();
    },
  );

  test(
    'the leave event id stands alone: no bound read, no fetched page',
    () async {
      // The bound request fails, and the pass holds a page up to event 12,
      // above the leave (6). Neither may raise the floor above the leave.
      final gate = Completer<void>();
      final api = _ScriptedApi()
        ..events = <SyncEvent>[_welcomeEvent(12, 'conv_1')]
        ..leaveEventId = 6
        ..latestFails = true
        ..mlsGate = gate;
      final harness = await _Harness.start(
        api,
        configure: (crypto) => crypto.groups.remove('conv_1'),
      );
      await api.mlsGateReached.future;
      expect(await harness.state.leaveConversation('conv_1'), isTrue);
      expect(
        await harness.store.loadSetting('mls.left_floors'),
        contains('"conv_1":6'),
      );
      gate.complete();
      // A Welcome above the leave is a re-add, so it joins.
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 12,
      );
      expect(harness.crypto.joined, <String>['conv_1']);
      harness.dispose();
    },
  );

  test('a pass fetched page counts only for the session it ran under', () {
    // Same session: the page the pass holds stands in for the bound.
    expect(
      passFetchedFloor(
        fetchedThrough: 5,
        fetchedGeneration: 3,
        sessionGeneration: 3,
      ),
      5,
    );
    // The session changed since: that pass says nothing about this one.
    expect(
      passFetchedFloor(
        fetchedThrough: 5,
        fetchedGeneration: 3,
        sessionGeneration: 4,
      ),
      0,
    );
    // No pass has run yet.
    expect(
      passFetchedFloor(
        fetchedThrough: 0,
        fetchedGeneration: -1,
        sessionGeneration: 1,
      ),
      0,
    );
  });

  test(
    'when the server cannot date the leave, the held page sets the floor',
    () async {
      // The bound request fails, so the newest id the pass fetched (5, beyond
      // the committed cursor 0) stands in for it.
      final gate = Completer<void>();
      final api = _ScriptedApi()
        ..events = <SyncEvent>[_welcomeEvent(5, 'conv_1')]
        ..latestFails = true
        ..mlsGate = gate;
      final harness = await _Harness.start(
        api,
        configure: (crypto) => crypto.groups.remove('conv_1'),
      );
      await api.mlsGateReached.future;
      expect(await harness.state.leaveConversation('conv_1'), isTrue);
      gate.complete();
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 5,
      );
      expect(harness.crypto.joined, isEmpty);
      expect(harness.crypto.groups, isNot(contains('conv_1')));
      harness.dispose();
    },
  );

  test('a leave does not skip another conversation\'s Welcome', () async {
    final gate = Completer<void>();
    final api = _ScriptedApi()
      ..events = <SyncEvent>[_welcomeEvent(5, 'conv_2')]
      ..latestEventId = 6
      ..mlsGate = gate;
    final harness = await _Harness.start(
      api,
      configure: (crypto) => crypto.groups.remove('conv_2'),
    );
    await api.mlsGateReached.future;
    expect(await harness.state.leaveConversation('conv_1'), isTrue);
    gate.complete();
    await harness.waitFor(
      () async => await harness.store.loadSyncCursor() == 5,
    );
    expect(harness.crypto.joined, <String>['conv_2']);
    harness.dispose();
  });

  test('the leave floor survives a restart', () async {
    final api = _ScriptedApi()..latestEventId = 6;
    final harness = await _Harness.start(api);
    await harness.waitFor(() => harness.state.lastSyncedAt != null);
    expect(await harness.state.leaveConversation('conv_1'), isTrue);
    expect(
      await harness.store.loadSetting('mls.left_floors'),
      contains('"conv_1":6'),
    );
    harness.dispose();

    // A new process on the same store: the older Welcome is still skipped.
    final again = _ScriptedApi()
      ..latestEventId = 6
      ..events = <SyncEvent>[_welcomeEvent(5, 'conv_1')];
    final restarted = await _Harness.start(
      again,
      store: harness.store as MemoryLocalStore,
      configure: (crypto) => crypto.groups.remove('conv_1'),
    );
    await restarted.waitFor(
      () async => await restarted.store.loadSyncCursor() == 5,
    );
    expect(restarted.crypto.joined, isEmpty);
    restarted.dispose();
  });

  test('a leave the server refuses keeps the group', () async {
    final api = _ScriptedApi()..refuseLeave = true;
    final harness = await _Harness.start(api);
    await harness.waitFor(() => harness.state.lastSyncedAt != null);
    expect(await harness.state.leaveConversation('conv_1'), isFalse);
    harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
    await harness.waitFor(() => harness.state.syncError == null);
    await harness.settle();
    expect(harness.crypto.deleted, isEmpty);
    expect(await harness.store.loadSetting('mls.left_conversations'), isNull);
    harness.dispose();
  });

  // C4 leave proof in the commit (ABI 24): a signed leave statement that
  // did not end in a removal is voided with a self-update; one in flight or
  // one the server took is left alone. The statement itself is sent by
  // _beforeLeavingRecordGroup (a role engine this fake is not), so each test
  // sets the marker it leaves behind.
  test('a leave the server refused voids its signed statement', () async {
    final api = _ScriptedApi()..refuseLeave = true;
    final harness = await _Harness.start(api, selfUpdates: true);
    final crypto = harness.crypto as _SelfUpdatingCrypto;
    await harness.waitFor(() => harness.state.lastSyncedAt != null);
    await harness.settle();
    expect(crypto.staged, isEmpty);
    await harness.store.saveSetting(
      governanceLeaveSignedOutSetting('conv_1'),
      '1',
    );
    expect(await harness.state.leaveConversation('conv_1'), isFalse);
    await harness.waitFor(() => crypto.staged.contains('conv_1'));
    expect(crypto.staged, isNot(contains('conv_2')));
    harness.dispose();
  });

  test('no void while the leave is in flight', () async {
    final gate = Completer<void>();
    final api = _ScriptedApi()..leaveGate = gate;
    final harness = await _Harness.start(api, selfUpdates: true);
    final crypto = harness.crypto as _SelfUpdatingCrypto;
    await harness.waitFor(() => harness.state.lastSyncedAt != null);
    await harness.store.saveSetting(
      governanceLeaveSignedOutSetting('conv_1'),
      '1',
    );
    final leaving = harness.state.leaveConversation('conv_1');
    await api.leaveReached.future;
    // A sync pass while the server holds the leave stages nothing there.
    final passes = api.syncCalls;
    harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
    await harness.waitFor(() => api.syncCalls > passes);
    await harness.waitFor(() => harness.state.syncError == null);
    await harness.settle();
    expect(crypto.staged, isEmpty);
    // Refused after all: now it is voided.
    api.refuseLeave = true;
    gate.complete();
    expect(await leaving, isFalse);
    await harness.waitFor(() => crypto.staged.contains('conv_1'));
    harness.dispose();
  });

  // Review MEDIUM (round 7): members drop a leave proof on the leaver's
  // next commit, so a commit of the leaver's still queued when it sends
  // member_leave would void a real leave. The leaver sends nothing until
  // its MLS queue for that group is empty.
  test(
    'a governing leaver with MLS work queued sends no leave proof',
    () async {
      final store = _QueueStore();
      final api = _ScriptedApi();
      final harness = await _Harness.start(
        api,
        store: store,
        selfUpdates: true,
        governing: true,
      );
      final crypto = harness.crypto as _LeavingAdminCrypto;
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      await harness.settle();
      store.queued = PendingMlsMessage(
        idempotencyKey: 'commit_waiting',
        conversationId: 'conv_1',
        kind: 'mls_commit_bundle',
        payload: const <int>[1],
        attemptCount: 1,
        nextAttemptAt: DateTime.now().toUtc().add(const Duration(hours: 1)),
        failureClass: 'retryable:503',
      );
      expect(await harness.state.leaveConversation('conv_1'), isFalse);
      expect(
        harness.state.errorFor(Ops.members),
        'Could not tell the group you are leaving. Try again.',
      );
      expect(
        crypto.leaveProofsSent,
        isEmpty,
        reason: 'no proof goes out ahead of the queued commit',
      );
      expect(api.left, isEmpty);
      // Once the queue is empty the proof goes out.
      store.queued = null;
      await harness.state.leaveConversation('conv_1');
      expect(crypto.leaveProofsSent, contains(AppPayloadType.memberLeave));
      harness.dispose();
    },
  );

  // A commit of this account's other device between the proof and the leave
  // makes members drop the proof. The server refuses such a leave, and the
  // app sends the proof again and repeats it.
  group('another device commits while a governing member leaves', () {
    Future<(_ScriptedApi, _Harness, _LeavingAdminCrypto)> start() async {
      final api = _ScriptedApi()..takesEnvelopes = true;
      final harness = await _Harness.start(
        api,
        selfUpdates: true,
        governing: true,
      );
      final crypto = harness.crypto as _LeavingAdminCrypto..encrypts = true;
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      await harness.settle();
      return (api, harness, crypto);
    }

    test('a message that failed for good long ago does not hold the leave',
        () async {
      final (api, harness, _) = await start();
      await harness.store.enqueueEnvelope(_outgoing('conv_1', 'old_failed'));
      await harness.store.recordOutboxFailure(
        'old_failed',
        failureClass: 'terminal:403:forbidden',
        terminal: true,
        nextAttemptAt: null,
      );
      expect(await harness.state.leaveConversation('conv_1'), isTrue);
      expect(api.leaveNotices, <String?>['memberLeave_1']);
      harness.dispose();
    });

    test('an undisturbed leave names its proof and goes once', () async {
      final (api, harness, crypto) = await start();
      expect(await harness.state.leaveConversation('conv_1'), isTrue);
      expect(api.leaveNotices, <String?>['memberLeave_1']);
      expect(api.posted, <String>['memberLeave_1', 'memberLeaveSigned_2']);
      expect(crypto.leaveProofsSent, hasLength(2));
      harness.dispose();
    });

    test('the proof is sent again and the leave repeated', () async {
      final (api, harness, _) = await start();
      api.staleLeaves = 1;
      final passes = api.syncCalls;
      expect(await harness.state.leaveConversation('conv_1'), isTrue);
      expect(api.leaveNotices, <String?>['memberLeave_1', 'memberLeave_3']);
      expect(api.posted, <String>[
        'memberLeave_1',
        'memberLeaveSigned_2',
        'memberLeave_3',
        'memberLeaveSigned_4',
      ]);
      expect(api.syncCalls, greaterThan(passes),
          reason: 'the other commit is fetched first');
      expect(api.left, <String>['conv_1']);
      expect(harness.state.errorFor(Ops.members), isNull);
      harness.dispose();
    });

    test('it gives up after the second try and voids the proof', () async {
      final (api, harness, crypto) = await start();
      api.staleLeaves = 1000;
      await harness.store.saveSetting(
        governanceLeaveSignedOutSetting('conv_1'),
        '1',
      );
      expect(await harness.state.leaveConversation('conv_1'), isFalse);
      expect(api.leaveNotices, hasLength(AppState.leaveAttempts));
      expect(api.left, isEmpty);
      expect(
        harness.state.errorFor(Ops.members),
        contains('Another of your devices changed this group'),
      );
      expect(
        harness.state.conversations.map((c) => c.id),
        contains('conv_1'),
        reason: 'still a member, so nothing is dropped',
      );
      await harness.waitFor(() => crypto.staged.contains('conv_1'));
      harness.dispose();
    });

    test('a proof the server will not take now is not left queued', () async {
      final (api, harness, _) = await start();
      api
        ..staleLeaves = 1
        ..envelopeLimit = 2;
      expect(await harness.state.leaveConversation('conv_1'), isFalse);
      expect(api.leaveNotices, hasLength(1));
      expect(api.left, isEmpty);
      expect(
        await harness.store.pendingEnvelopes(),
        isEmpty,
        reason: 'sent later, it would be consent to a leave given up',
      );
      harness.dispose();
    });
  });

  // The void has its own spacing: a backoff an unrelated periodic
  // self-update left behind does not hold it back (owner decision A: the
  // server lets the void past the interval).
  test(
    'a cancelled leave is voided at once despite a periodic backoff',
    () async {
      final api = _ScriptedApi()..refuseLeave = true;
      final store = MemoryLocalStore();
      final policy = MlsSelfUpdatePolicy(
        accountId: 'acct_me',
        deviceId: 'dev_me',
      )..recordBackoff('conv_1', DateTime.now(), const Duration(hours: 6));
      await store.saveSetting(
        '${MlsSelfUpdatePolicy.settingName}:dev_me',
        policy.encode(),
      );
      final harness = await _Harness.start(
        api,
        store: store,
        selfUpdates: true,
      );
      final crypto = harness.crypto as _SelfUpdatingCrypto;
      await harness.waitFor(() => harness.state.lastSyncedAt != null);
      await harness.settle();
      expect(crypto.staged, isEmpty, reason: 'the periodic backoff holds');
      await harness.store.saveSetting(
        governanceLeaveSignedOutSetting('conv_1'),
        '1',
      );
      expect(await harness.state.leaveConversation('conv_1'), isFalse);
      await harness.waitFor(() => crypto.staged.contains('conv_1'));
      harness.dispose();
    },
  );

  test('a leave the server took needs no void', () async {
    final api = _ScriptedApi();
    final harness = await _Harness.start(api, selfUpdates: true);
    final crypto = harness.crypto as _SelfUpdatingCrypto;
    await harness.waitFor(() => harness.state.lastSyncedAt != null);
    await harness.store.saveSetting(
      governanceLeaveSignedOutSetting('conv_1'),
      '1',
    );
    expect(await harness.state.leaveConversation('conv_1'), isTrue);
    // Neutralized, not left for a pass that still lists the conversation
    // (a community's shared conversation stays listed after its leave).
    expect(
      await harness.store.loadSetting(
        governanceLeaveSignedOutSetting('conv_1'),
      ),
      '',
    );
    final passes = api.syncCalls;
    harness.state.handleAppLifecycleState(AppLifecycleState.resumed);
    await harness.waitFor(() => api.syncCalls > passes);
    await harness.waitFor(() => harness.state.syncError == null);
    await harness.settle();
    expect(crypto.staged, isEmpty);
    harness.dispose();
  });

  test(
    'a group over its size limit stops sync and offers to leave it',
    () async {
      final api = _ScriptedApi()
        ..events = <SyncEvent>[
          _envelopeEvent(4, 'm_big'),
          _envelopeEvent(5, 'm_other', conversationId: 'conv_2'),
        ];
      final harness = await _Harness.start(
        api,
        configure: (crypto) => crypto.applyErrors['m_big'] =
            const CryptoRecordLimitExceeded(conversationId: 'conv_1'),
      );
      final state = harness.state;
      await harness.waitFor(() => state.syncRecovery != null);
      final recovery = state.syncRecovery!;
      expect(recovery.kind, SyncFailureKind.recordLimit);
      expect(recovery.conversationId, 'conv_1');
      expect(recovery.eventId, 4);
      expect(recovery.choices, contains(SyncRecoveryChoice.leaveConversation));
      expect(state.syncError, state.l10n.syncErrorRecordLimit);
      // Fail closed: nothing after the stopped event was applied.
      expect(await harness.store.loadSyncCursor(), 0);
      expect(harness.crypto.applied, <String>['m_big']);
      // The record survives a restart.
      expect(
        (await harness.store.loadSyncRecovery())!.kind,
        SyncFailureKind.recordLimit,
      );

      // Leaving needs confirmation.
      expect(
        () => state.leaveConversationAfterSyncRecovery(confirmed: false),
        throwsArgumentError,
      );
      // The server no longer sends the left conversation's events.
      api.onLeave = (id) => api.events = api.events
          .where((event) => event.conversationId != id)
          .toList(growable: false);
      expect(
        await state.leaveConversationAfterSyncRecovery(confirmed: true),
        isTrue,
      );
      await harness.waitFor(
        () async => await harness.store.loadSyncCursor() == 5,
      );
      await harness.waitFor(() => state.syncRecovery == null);
      expect(harness.crypto.deleted, <String>['conv_1']);
      expect(harness.crypto.applied, <String>['m_big', 'm_other']);
      expect(await harness.store.loadSyncRecovery(), isNull);
      harness.dispose();
    },
  );

  test('the device record over its limit offers no leave', () async {
    final api = _ScriptedApi()..events = <SyncEvent>[_envelopeEvent(4, 'm1')];
    final harness = await _Harness.start(
      api,
      configure: (crypto) =>
          crypto.applyErrors['m1'] = const CryptoRecordLimitExceeded(),
    );
    final state = harness.state;
    await harness.waitFor(() => state.syncRecovery != null);
    expect(state.syncRecovery!.kind, SyncFailureKind.recordLimit);
    expect(state.syncRecovery!.conversationId, isNull);
    expect(
      state.syncRecovery!.choices,
      isNot(contains(SyncRecoveryChoice.leaveConversation)),
    );
    expect(state.syncError, state.l10n.syncErrorRecordLimitDevice);
    expect(
      await state.leaveConversationAfterSyncRecovery(confirmed: true),
      isFalse,
    );
    expect(api.left, isEmpty);
    harness.dispose();
  });

  test('a record over its limit reads as a localized message', () {
    final locales = <Locale>[
      const Locale('en'),
      const Locale('sr'),
      const Locale.fromSubtags(languageCode: 'sr', scriptCode: 'Latn'),
    ];
    final seen = <String>{};
    for (final locale in locales) {
      final l10n = lookupAppLocalizations(locale);
      final group = describeError(
        const CryptoRecordLimitExceeded(conversationId: 'conv_1'),
        l10n,
        false,
      );
      final device = describeError(
        const CryptoRecordLimitExceeded(),
        l10n,
        false,
      );
      expect(group, l10n.errorConversationTooLarge);
      expect(device, l10n.errorCryptoRecordLimit);
      expect(group, isNot(l10n.errorGeneric));
      expect(seen.add(group), isTrue, reason: '$locale');
      final recovery = SyncRecovery(
        kind: SyncFailureKind.recordLimit,
        recordedAt: DateTime.utc(2026, 11, 1),
        eventId: 4,
        conversationId: 'conv_1',
      );
      expect(recovery.localizedMessage(l10n), l10n.syncErrorRecordLimit);
      // The record round-trips.
      expect(
        SyncRecovery.decode(recovery.encode())!.kind,
        SyncFailureKind.recordLimit,
      );
    }
    // The message names no id, and neither does the exception's text.
    expect(
      const CryptoRecordLimitExceeded(conversationId: 'conv_secret').toString(),
      isNot(contains('conv_secret')),
    );
  });

  test('the native error maps to the app error, naming only a group', () {
    expect(
      recordLimitFromNative(
        NativeRecordLimitException(2, 'conv_1'.codeUnits),
      ).conversationId,
      'conv_1',
    );
    expect(
      recordLimitFromNative(
        const NativeRecordLimitException(1, <int>[]),
      ).conversationId,
      isNull,
    );
    expect(
      recordLimitFromNative(
        const NativeRecordLimitException(3, <int>[7, 8]),
      ).conversationId,
      isNull,
    );
  });
}

MessageEnvelope _outgoing(String conversationId, String key) => MessageEnvelope(
      conversationId: conversationId,
      idempotencyKey: key,
      ciphertext: const <int>[1, 2, 3],
      cryptoProtocol: 'mls10-openmls-v1',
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
          ciphertext: const <int>[1],
          cryptoProtocol: 'mls10-openmls-v1',
          createdAt: DateTime.utc(2026, 9, 24, 0, 0, id),
        ).toJson(),
      },
      createdAt: DateTime.utc(2026, 9, 24),
    );

SyncEvent _welcomeEvent(int id, String conversationId) => SyncEvent(
      id: id,
      type: 'mls.message.created',
      conversationId: conversationId,
      payload: <String, Object?>{'mls_message_id': 'mls_$id'},
      createdAt: DateTime.utc(2026, 9, 24),
    );

class _Harness {
  _Harness(this.state, this.store, this.crypto);

  final AppState state;
  final LocalStore store;
  final _FakeMlsCrypto crypto;

  static Future<_Harness> start(
    _ScriptedApi api, {
    void Function(_FakeMlsCrypto crypto)? configure,
    MemoryLocalStore? store,
    bool selfUpdates = false,
    bool governing = false,
  }) async {
    final local = store ?? MemoryLocalStore();
    await local.saveSession(_session);
    final crypto = governing
        ? _LeavingAdminCrypto(local)
        : selfUpdates
            ? _SelfUpdatingCrypto(local)
            : _FakeMlsCrypto(local);
    configure?.call(crypto);
    final state = AppState(
      apiClientFactory: (_) => api,
      cryptoService: crypto,
      localStore: local,
      syncServiceFactory: (_, __) => _QuietSync(),
    );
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

/// A store whose leave-note writes fail [failNoteWrites] times once
/// [allowNoteWrites] more have gone through.
class _NoteStore extends MemoryLocalStore {
  int failNoteWrites = 0;
  int allowNoteWrites = 0;

  @override
  Future<void> saveSetting(String name, String value) async {
    if (name == 'mls.left_conversations' && failNoteWrites > 0) {
      if (allowNoteWrites > 0) {
        allowNoteWrites--;
      } else {
        failNoteWrites--;
        throw const FileSystemException('refused', '', OSError('refused', 13));
      }
    }
    return super.saveSetting(name, value);
  }
}

class _ScriptedApi extends ApiClient with LegacySyncPageFake {
  _ScriptedApi() : super(baseUrl: 'https://localhost:8080');

  List<SyncEvent> events = <SyncEvent>[];
  int syncCalls = 0;

  /// What the server reports as its newest event, once a leave is taken
  /// (the leave's own event included). Unset, it is the newest listed event.
  int? latestEventId;
  bool latestFails = false;

  /// The leaver's own `membership.left` event id the leave response
  /// reports (`event_id`). Unset, the server is an older one that says none.
  int? leaveEventId;

  /// While set, [mlsMessages] waits for it: a pass is held after fetching
  /// its page and before applying the Welcome in it.
  Completer<void>? mlsGate;
  final Completer<void> mlsGateReached = Completer<void>();
  bool refuseLeave = false;

  /// Leaves still to be answered 409 `leave_notice_stale`: another device of
  /// this account committed after the notice.
  int staleLeaves = 0;

  /// The notice each leave named.
  final List<String?> leaveNotices = <String?>[];

  /// Whether the server takes messages, and how many at most.
  bool takesEnvelopes = false;
  int? envelopeLimit;
  final List<String> posted = <String>[];

  /// While set, a leave waits for it after [leaveReached] completes.
  Completer<void>? leaveGate;
  final Completer<void> leaveReached = Completer<void>();
  final List<String> left = <String>[];
  void Function(String conversationId)? onLeave;

  @override
  Future<List<Conversation>> conversations(String token) async =>
      <Conversation>[
        for (final id in <String>['conv_1', 'conv_2'])
          if (!left.contains(id)) Conversation(id: id, kind: 'group'),
      ];

  @override
  Future<List<Device>> devices(String token) async => const <Device>[];

  @override
  Future<List<MlsRevocation>> mlsRevocations(String token) async =>
      const <MlsRevocation>[];

  @override
  Future<Map<String, Object?>> pushConfig(String token) async =>
      const <String, Object?>{'enabled': false};

  @override
  Future<List<SyncEvent>> syncEvents(
    String token, {
    int after = 0,
    int limit = 100,
  }) async {
    syncCalls++;
    return events
        .where((event) => event.id > after)
        .take(limit)
        .toList(growable: false);
  }

  @override
  Future<int> syncLatestEventId(String token) async {
    if (latestFails) throw ApiException(503, '{"error":"unavailable"}');
    return latestEventId ??
        events.fold<int>(0, (top, event) => event.id > top ? event.id : top);
  }

  @override
  Future<int?> removeConversationMember(
    String token,
    String conversationId,
    String accountId, {
    String? leaveNotice,
  }) async {
    final gate = leaveGate;
    if (gate != null) {
      if (!leaveReached.isCompleted) leaveReached.complete();
      await gate.future;
    }
    if (refuseLeave) throw ApiException(403, '{"error":"forbidden"}');
    expect(accountId, 'me');
    leaveNotices.add(leaveNotice);
    if (staleLeaves > 0) {
      staleLeaves--;
      throw ApiException(409, '{"error":"leave_notice_stale"}');
    }
    left.add(conversationId);
    onLeave?.call(conversationId);
    return leaveEventId;
  }

  @override
  Future<void> sendEnvelope(String token, MessageEnvelope envelope) async {
    if (!takesEnvelopes) throw ApiException(503, '{"error":"unavailable"}');
    // A real request takes time: the leave waits for the answer.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final limit = envelopeLimit;
    if (limit != null && posted.length >= limit) {
      throw ApiException(429, '{"error":"leave_notice_limited"}');
    }
    posted.add(envelope.idempotencyKey);
  }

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
        kind: 'welcome',
        payload: const <int>[1],
        idempotencyKey: 'idem_${event.id}',
        syncEventId: event.id,
        createdAt: DateTime.utc(2026, 9, 24),
        recipientDeviceId: _session.deviceId,
      );

  @override
  Future<List<MlsMessage>> mlsMessages(
    String token, {
    int after = 0,
    int limit = 100,
  }) async {
    final gate = mlsGate;
    if (gate != null) {
      if (!mlsGateReached.isCompleted) mlsGateReached.complete();
      await gate.future;
    }
    return <MlsMessage>[
      for (final event in events)
        if (event.type == 'mls.message.created' && event.id > after)
          _mls(event),
    ].take(limit).toList(growable: false);
  }

  @override
  Future<MlsMessage> mlsMessage(String token, String messageId) async => _mls(
        events.firstWhere(
          (event) =>
              event.type == 'mls.message.created' &&
              (event.payload as Map)['mls_message_id'] == messageId,
        ),
      );
}

class _FakeMlsCrypto
    implements MlsConversationCryptoService, MlsStateMaintenanceCryptoService {
  _FakeMlsCrypto(this.store);

  final LocalStore store;
  final List<String> applied = <String>[];
  final Map<String, Object> applyErrors = <String, Object>{};
  final List<String> deleted = <String>[];
  int deleteAttempts = 0;
  int deleteFailures = 0;
  int prunes = 0;
  Object? pruneError;

  @override
  Future<void> activateSession(Session session) async {}

  @override
  Future<List<int>?> processApplicationMessage(
    ReceivedMessageEnvelope envelope,
    int syncEventId,
  ) async {
    applied.add(envelope.id);
    final error = applyErrors.remove(envelope.id);
    if (error != null) throw error;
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

  final List<String> joined = <String>[];

  /// Groups this device stores. A Welcome for one of them is refused, as
  /// the core refuses to replace an active group.
  final Set<String> groups = <String>{'conv_1', 'conv_2'};

  /// Welcomes (by message id) for a key package this device lacks (D74):
  /// committed past, nothing joined.
  final Set<String> unavailableWelcomes = <String>{};

  @override
  Future<void> processMlsMessage(MlsMessage message) async {
    if (!unavailableWelcomes.contains(message.id)) {
      if (groups.contains(message.conversationId)) {
        throw StateError('active group is never replaced');
      }
      groups.add(message.conversationId);
      joined.add(message.conversationId);
    }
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
  Future<int> pruneExpiredKeyPackages(DateTime now) async {
    prunes++;
    final error = pruneError;
    if (error != null) throw error;
    return 0;
  }

  @override
  Future<bool> deleteConversationState(String conversationId) async {
    deleteAttempts++;
    if (deleteFailures > 0) {
      deleteFailures--;
      throw StateError('delete');
    }
    deleted.add(conversationId);
    return groups.remove(conversationId);
  }

  @override
  Future<({int epoch, bool pending})?> groupEpoch(
    String conversationId,
  ) async =>
      null;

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

/// The fake that also stages self-updates, recording each one.
class _SelfUpdatingCrypto extends _FakeMlsCrypto
    implements MlsSelfUpdateCryptoService {
  _SelfUpdatingCrypto(super.store);

  final List<String> staged = <String>[];

  @override
  Future<void> stageSelfUpdate(String conversationId) async =>
      staged.add(conversationId);
}

/// An admin of conv_1's record (its leave needs a proof) whose leave proofs
/// are recorded, then refused (the test needs only the attempt).
class _LeavingAdminCrypto extends _SelfUpdatingCrypto
    implements RoleCommandCryptoService {
  _LeavingAdminCrypto(super.store);

  final List<AppPayloadType> leaveProofsSent = <AppPayloadType>[];

  /// Whether [encryptPayload] gives an envelope back.
  bool encrypts = false;

  @override
  Future<GovernanceView?> governanceView(String groupId) async =>
      GovernanceView(
        record: GovernanceState(
          rev: 2,
          owner: 'acct_owner',
          ownerRev: 1,
          admins: const {'acct_me': 1},
        ),
        roster: const {'acct_owner', 'acct_me'},
        observations: null,
      );

  @override
  Future<void> stageRoleChange(
    String groupId,
    GovernanceState Function(
      GovernanceCommands commands,
      GovernanceObservations? observed,
      DateTime now,
    ) build,
  ) async =>
      throw UnimplementedError('stageRoleChange');

  @override
  Future<MessageEnvelope> encryptPayload(
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body, {
    List<String> attachmentRefs = const <String>[],
    String? draftText,
  }) async {
    leaveProofsSent.add(type);
    if (!encrypts) throw StateError('not sent in this test');
    return _outgoing(conversationId, '${type.name}_${leaveProofsSent.length}');
  }
}

/// A store that reports [queued] as an MLS outbox item not yet due.
class _QueueStore extends MemoryLocalStore {
  PendingMlsMessage? queued;

  @override
  Future<List<PendingMlsMessage>> pendingMlsMessages() async =>
      <PendingMlsMessage>[
        ...await super.pendingMlsMessages(),
        if (queued != null) queued!,
      ];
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
