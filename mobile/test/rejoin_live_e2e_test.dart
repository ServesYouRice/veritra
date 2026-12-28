import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';

import 'live_e2e_harness.dart';

/// A phone that was offline while its user was taken out of a chat and added
/// again (docs/crypto.md, "Rejoining a conversation"): real clients and real
/// OpenMLS against a real server. It must first apply its removal, then take
/// the new Welcome, and read what comes after it. Run by
/// `scripts/test-live-e2e.sh`.
void main() {
  final env = LiveE2eEnv.load();

  Future<
      ({
        LiveClient owner,
        LiveClient bob,
        LiveClient carol,
        String conv,
      })> start(String name, int port) async {
    final server = LiveServer(
      env.serverPath!,
      '${env.dataDir}/rejoin-$name',
      env.portBase + port,
    );
    addTearDown(server.stop);
    await server.start();
    final bindings = NativeCryptoBindings.open(env.libraryPath!);
    final owner = LiveClient(bindings, server.baseUrl);
    addTearDown(owner.dispose);
    await owner.state.createOwner(
      server.baseUrl,
      'rejoinowner',
      'owner-password-123',
      liveSetupToken,
    );
    owner.expectOk();
    final bob = await owner.invite('rejoinbob');
    addTearDown(bob.dispose);
    final carol = await owner.invite('rejoincarol');
    addTearDown(carol.dispose);
    final group = await owner.state.startConversation(
      kind: 'group',
      title: 'Rejoin',
      memberAccountIds: <String>[bob.accountId, carol.accountId],
    );
    owner.expectOk();
    final conv = group!.id;
    for (final client in [owner, bob, carol]) {
      await client.waitUntil(() async => await client.epoch(conv) != null);
    }
    expect(await owner.state.sendMessageTo(conv, 'before'), isTrue);
    for (final client in [bob, carol]) {
      await client.waitFor(conv, (m) => m.body == 'before');
    }
    return (owner: owner, bob: bob, carol: carol, conv: conv);
  }

  /// Waits until every device in the chat is past [epoch].
  Future<int> past(int epoch, String conv, List<LiveClient> clients) async {
    var reached = 0;
    for (final client in clients) {
      await client.waitUntil(() async {
        reached = await client.epoch(conv) ?? 0;
        return reached > epoch;
      });
    }
    return reached;
  }

  test(
    'removed and added again while offline, twice',
    () async {
      final w = await start('removed', 50);
      final (:owner, :bob, :carol, :conv) = w;
      final old = (await bob.epoch(conv))!;
      final bobAccount = bob.accountId;
      bob.dispose();

      var epoch = (await owner.epoch(conv))!;
      for (var round = 0; round < 2; round++) {
        expect(
          await owner.state.removeConversationMember(conv, bobAccount),
          isTrue,
        );
        epoch = await past(epoch, conv, [owner, carol]);
        expect(
          await owner.state.sendMessageTo(conv, 'without bob $round'),
          isTrue,
        );
        await carol.waitFor(conv, (m) => m.body == 'without bob $round');
        expect(
          await owner.state.addConversationMember(conv, bobAccount),
          isTrue,
        );
        epoch = await past(epoch, conv, [owner, carol]);
      }
      expect(await owner.state.sendMessageTo(conv, 'welcome back'), isTrue);

      final back = await bob.restart();
      addTearDown(back.dispose);
      await back.waitFor(conv, (m) => m.body == 'welcome back');
      expect(back.state.conversationPauses, isEmpty);
      expect(await back.epoch(conv), epoch);
      expect(epoch, greaterThan(old));
      // What was sent while he was out never reaches him.
      expect(
        (await back.bodies(conv)).whereType<String>(),
        isNot(contains(startsWith('without bob'))),
      );
      // The members who stayed lost nothing, and both ways work.
      expect(await back.state.sendMessageTo(conv, 'here again'), isTrue);
      for (final client in [owner, carol]) {
        await client.waitFor(conv, (m) => m.body == 'here again');
      }
      expect(
        (await carol.bodies(conv)).whereType<String>(),
        containsAll(<String>[
          'before',
          'without bob 0',
          'without bob 1',
          'welcome back',
          'here again',
        ]),
      );
      // Once more after another restart: nothing is applied twice.
      final again = await back.restart();
      addTearDown(again.dispose);
      expect(await owner.state.sendMessageTo(conv, 'still fine'), isTrue);
      await again.waitFor(conv, (m) => m.body == 'still fine');
      expect(again.state.conversationPauses, isEmpty);
    },
    skip: env.skip,
    timeout: const Timeout(Duration(minutes: 6)),
  );

  test(
    'left on this phone, then added again before it came back online',
    () async {
      final w = await start('left', 51);
      final (:owner, :bob, :carol, :conv) = w;
      final bobAccount = bob.accountId;
      final epoch = (await owner.epoch(conv))!;
      expect(await bob.state.leaveConversation(conv), isTrue);
      bob.dispose();

      final out = await past(epoch, conv, [owner, carol]);
      expect(await owner.state.addConversationMember(conv, bobAccount), isTrue);
      await past(out, conv, [owner, carol]);
      expect(await owner.state.sendMessageTo(conv, 'welcome back'), isTrue);

      // The phone dropped its group when he left, so the removal has nothing
      // to apply to; the Welcome is what counts.
      final back = await bob.restart();
      addTearDown(back.dispose);
      await back.waitFor(conv, (m) => m.body == 'welcome back');
      expect(back.state.conversationPauses, isEmpty);
      expect(await back.state.sendMessageTo(conv, 'here again'), isTrue);
      for (final client in [owner, carol]) {
        await client.waitFor(conv, (m) => m.body == 'here again');
      }
    },
    skip: env.skip,
    timeout: const Timeout(Duration(minutes: 6)),
  );

  // The members' apps are closed from before he goes until after he is back,
  // so nobody can commit his removal in between.
  for (final leaves in [true, false]) {
    test(
      leaves
          ? 'left and added again before the removal was committed'
          : 'removed and added again before the removal was committed',
      () async {
        final w = await start(
            leaves ? 'early-left' : 'early-removed', leaves ? 52 : 53);
        final (:owner, :bob, :carol, :conv) = w;
        final bobAccount = bob.accountId;
        final old = (await owner.epoch(conv))!;
        final api = owner.state.api!;
        final token = owner.state.session!.token;
        owner.dispose();
        carol.dispose();
        if (leaves) {
          expect(await bob.state.leaveConversation(conv), isTrue);
        } else {
          await api.removeConversationMember(token, conv, bobAccount);
          await bob.waitUntil(
            () async => !bob.state.conversations.any((c) => c.id == conv),
          );
        }
        await api.addConversationMember(token, conv, bobAccount);
        await bob.waitUntil(
          () async => bob.state.conversations.any((c) => c.id == conv),
        );
        if (leaves) {
          // His phone dropped the group, and he is told so.
          await bob.waitUntil(() async => await bob.epoch(conv) == null);
          await bob.waitUntil(
            () async => bob.state.waitingToBeAddedAgain(conv),
          );
        }

        final ownerBack = await owner.restart();
        addTearDown(ownerBack.dispose);
        final carolBack = await carol.restart();
        addTearDown(carolBack.dispose);
        // Out and in again, two commits, without the fallback's 3 minutes.
        final epoch = await past(old + 1, conv, [ownerBack, carolBack, bob]);
        expect(
          await ownerBack.state.sendMessageTo(conv, 'welcome back'),
          isTrue,
        );
        await bob.waitFor(conv, (m) => m.body == 'welcome back');
        expect(await bob.epoch(conv), greaterThanOrEqualTo(epoch));
        expect(bob.state.conversationPauses, isEmpty);
        expect(bob.state.waitingToBeAddedAgain(conv), isFalse);
        expect(await bob.state.sendMessageTo(conv, 'here again'), isTrue);
        for (final client in [ownerBack, carolBack]) {
          await client.waitFor(conv, (m) => m.body == 'here again');
        }
      },
      skip: env.skip,
      timeout: const Timeout(Duration(minutes: 6)),
    );
  }

  test(
    'removed and added again while online, twice',
    () async {
      final w = await start('online', 54);
      final (:owner, :bob, :carol, :conv) = w;
      final bobAccount = bob.accountId;
      var epoch = (await owner.epoch(conv))!;
      for (var round = 0; round < 2; round++) {
        expect(
          await owner.state.removeConversationMember(conv, bobAccount),
          isTrue,
        );
        epoch = await past(epoch, conv, [owner, carol]);
        // His phone reads on past the commit it is not shown.
        final other = await owner.state.startConversation(
          kind: 'group',
          title: 'Other $round',
          memberAccountIds: <String>[bobAccount],
        );
        await bob.waitUntil(() async => await bob.epoch(other!.id) != null);
        expect(
          await owner.state.sendMessageTo(conv, 'without bob $round'),
          isTrue,
        );
        expect(
          await owner.state.addConversationMember(conv, bobAccount),
          isTrue,
        );
        epoch = await past(epoch, conv, [owner, carol, bob]);
        expect(
          await owner.state.sendMessageTo(conv, 'welcome back $round'),
          isTrue,
        );
        await bob.waitFor(conv, (m) => m.body == 'welcome back $round');
        expect(bob.state.conversationPauses, isEmpty);
      }
      expect(
        (await bob.bodies(conv)).whereType<String>(),
        isNot(contains(startsWith('without bob'))),
      );
      expect(await bob.state.sendMessageTo(conv, 'here again'), isTrue);
      for (final client in [owner, carol]) {
        await client.waitFor(conv, (m) => m.body == 'here again');
      }
      final again = await bob.restart();
      addTearDown(again.dispose);
      expect(await owner.state.sendMessageTo(conv, 'still fine'), isTrue);
      await again.waitFor(conv, (m) => m.body == 'still fine');
      expect(again.state.conversationPauses, isEmpty);
    },
    skip: env.skip,
    timeout: const Timeout(Duration(minutes: 6)),
  );

  test(
    'two came back while the only other member is away',
    () async {
      final w = await start('two-back', 55);
      final (:owner, :bob, :carol, :conv) = w;
      final accounts = [bob.accountId, carol.accountId];
      final old = (await owner.epoch(conv))!;
      final api = owner.state.api!;
      final token = owner.state.session!.token;
      owner.dispose();
      // Carol leaves the change to others for now.
      carol.state.reconcileFallback = const Duration(minutes: 30);
      for (final account in accounts) {
        await api.removeConversationMember(token, conv, account);
      }
      for (final client in [bob, carol]) {
        await client.waitUntil(
          () async => !client.state.conversations.any((c) => c.id == conv),
        );
      }
      for (final account in accounts) {
        await api.addConversationMember(token, conv, account);
      }
      for (final client in [bob, carol]) {
        await client.waitUntil(
          () async => client.state.conversations.any((c) => c.id == conv),
        );
      }
      await carol.waitUntil(() async => carol.state.sendHeldForRemoval(conv));
      // Written while the old leaves are still there: it waits for Bob's,
      // and then for her own way back in.
      final held = carol.state.sendMessageTo(conv, 'held by carol');

      // The coordinator is away, so Bob steps in for Carol's leaf, and she,
      // with a new one, for his.
      bob.state
        ..reconcileFallback = const Duration(seconds: 1)
        ..reconcileSpread = 0;
      await bob.waitUntil(() async {
        bob.state.handleAppLifecycleState(AppLifecycleState.resumed);
        return (await bob.epoch(conv) ?? 0) > old;
      });
      expect(await held.timeout(const Duration(minutes: 2)), isTrue);
      await bob.waitFor(conv, (m) => m.body == 'held by carol');
      carol.state
        ..reconcileFallback = const Duration(seconds: 1)
        ..reconcileSpread = 0;
      // Two commits for each of them: the old leaf out, the new one in.
      // Counted from the start, as Carol's device may be the coordinator
      // by now (ids are random) and have made hers already.
      await carol.waitUntil(() async {
        // The wait was shortened after her app had planned its next look.
        carol.state.handleAppLifecycleState(AppLifecycleState.resumed);
        return (await carol.epoch(conv) ?? 0) >= old + 4;
      });
      await past(old + 3, conv, [bob, carol]);
      expect(await bob.state.sendMessageTo(conv, 'here again'), isTrue);
      await carol.waitFor(conv, (m) => m.body == 'here again');

      final back = await owner.restart();
      addTearDown(back.dispose);
      await back.waitFor(conv, (m) => m.body == 'here again');
      await back.waitFor(conv, (m) => m.body == 'held by carol');
      for (final client in [back, bob, carol]) {
        expect(client.state.conversationPauses, isEmpty);
      }
    },
    skip: env.skip,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
