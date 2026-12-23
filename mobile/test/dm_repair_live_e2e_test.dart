import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';

import 'live_e2e_harness.dart';

/// A DM the server has and nobody set up (the answer to "create" was lost),
/// against the real server: the person's next try sets it up, the contact may
/// do it instead, and when several devices do it at the same moment the real
/// server takes one and the others end up in that one's group.
void main() {
  final env = LiveE2eEnv.load();

  test(
    'a DM nobody set up is repaired: by its maker, by the contact, by both '
    'at once, and by two devices of one person at once',
    () async {
      final server = LiveServer(
        env.serverPath!,
        '${env.dataDir}/dm-repair',
        env.portBase + 9,
      );
      addTearDown(server.stop);
      await server.start();
      final bindings = NativeCryptoBindings.open(env.libraryPath!);

      var owner = LiveClient(bindings, server.baseUrl);
      addTearDown(() => owner.dispose());
      await owner.state.createOwner(
        server.baseUrl,
        'owner',
        'owner-password-123',
        liveSetupToken,
      );
      owner.expectOk();

      /// Every client is on one address, and signing up, signing in again and
      /// linking share that address's fixed budget: a refused step is tried
      /// again once the window has moved on.
      Future<void> paced(LiveClient client, Future<bool> Function() step) =>
          client.waitUntil(() async {
            if (await step()) return true;
            await Future<void>.delayed(const Duration(seconds: 5));
            return false;
          }, timeout: const Duration(seconds: 150));

      Future<LiveClient> join(String username) async {
        final invite = await owner.state.createInvite();
        owner.expectOk();
        final client = LiveClient(bindings, server.baseUrl);
        addTearDown(client.dispose);
        await paced(client, () async {
          await client.state.registerWithInvite(
            server.baseUrl,
            invite!.code,
            username,
            '$username-password-123',
          );
          return client.state.error == null;
        });
        return client;
      }

      /// The server makes the DM and the app never learns of it: only the
      /// request is sent, as when its answer is lost.
      Future<String> lostChat(LiveClient other) async {
        final made = await owner.state.api!.createConversationDetailed(
          owner.state.session!.token,
          kind: 'dm',
          memberAccountIds: <String>[other.accountId],
        );
        for (final client in <LiveClient>[owner, other]) {
          await client.state.refreshConversations();
          expect(
            client.state.conversations.map((c) => c.id),
            contains(made.id),
          );
          expect(await client.epoch(made.id), isNull);
        }
        return made.id;
      }

      Future<Set<String>> devices(LiveClient client, String conv) async => {
            for (final leaf
                in await client.crypto.debugGroupLeaves(conv) ?? const {})
              leaf.deviceId,
          };

      /// Every one of [clients] is in one group with exactly those devices,
      /// has nothing left to send, and reads what each of the others writes.
      Future<void> together(String conv, List<LiveClient> clients) async {
        final all = {for (final client in clients) client.deviceId};
        for (final client in clients) {
          await client.waitUntil(
            () async => (await devices(client, conv)).containsAll(all),
            timeout: const Duration(minutes: 4),
          );
          expect(await devices(client, conv), all);
          await client.waitUntil(
            () async => (await client.store.pendingMlsMessages()).isEmpty,
          );
          expect(client.state.conversationSyncPaused(conv), isFalse);
        }
        for (final from in clients) {
          final text = 'from ${from.deviceId}';
          await from.waitUntil(() => from.state.sendMessageTo(conv, text));
          for (final to in clients) {
            await to.waitFor(conv, (m) => m.body == text);
          }
        }
        for (final client in clients) {
          await client.state.refreshApprovalHoldSummary(conv);
          expect(client.state.approvalHoldAccounts(conv), isEmpty);
        }
      }

      // 1. The maker tries again, after the app was killed as well.
      final alice = await join('alice');
      final first = await lostChat(alice);
      owner = await owner.restart();
      await owner.state.refreshConversations();
      await owner.state.refreshApprovalHoldSummary(first);
      expect(
        owner.state.approvalHoldAccounts(first).single.reason,
        ApprovalHoldReason.notSetUp,
      );
      expect(await owner.state.sendMessageTo(first, 'lost'), isFalse);
      final again = await owner.state.startConversation(
        kind: 'dm',
        memberAccountIds: <String>[alice.accountId],
      );
      owner.expectOk();
      expect(again!.id, first);
      await alice.waitUntil(() async => await alice.epoch(first) != null);
      expect(await alice.state.acceptMessageRequest(first), isTrue);
      await together(first, <LiveClient>[owner, alice]);

      // 2. The contact finishes it; the maker, asking later, only opens it.
      final bob = await join('bob');
      final second = await lostChat(bob);
      expect(await bob.state.acceptMessageRequest(second), isTrue);
      await bob.state.finishChatSetup(second);
      expect(bob.state.errorFor(Ops.send), isNull);
      await owner.state.finishChatSetup(second);
      expect(owner.state.errorFor(Ops.send), isNull);
      await together(second, <LiveClient>[owner, bob]);

      /// Holds every first commit until all of [clients] have made theirs,
      /// so the server gets them together and takes one.
      void meet(String conv, List<LiveClient> clients) {
        final arrived = <LiveClient>{};
        final all = Completer<void>();
        for (final client in clients) {
          client.beforeCommit = (id) async {
            if (id != conv || all.isCompleted) return;
            arrived.add(client);
            if (arrived.length == clients.length) all.complete();
            await all.future.timeout(const Duration(seconds: 30));
          };
        }
      }

      /// The server took one of the first commits and refused the others.
      void expectOneTaken(String conv, List<LiveClient> clients) => expect(
            [
              for (final client in clients)
                for (final (id, code) in client.refusedCommits)
                  if (id == conv) code,
            ],
            allOf(
              hasLength(clients.length - 1),
              everyElement(
                anyOf('mls_not_in_group', 'mls_epoch_conflict'),
              ),
            ),
          );

      // 3. Both people at the same moment, several times: either may win.
      for (var round = 0; round < 3; round++) {
        final carol = await join('carol$round');
        final conv = await lostChat(carol);
        expect(await carol.state.acceptMessageRequest(conv), isTrue);
        final both = <LiveClient>[owner, carol];
        meet(conv, both);
        await Future.wait(<Future<void>>[
          for (final client in both) client.state.finishChatSetup(conv),
        ]);
        for (final client in both) {
          expect(client.state.errorFor(Ops.send), isNull);
        }
        expectOneTaken(conv, both);
        await together(conv, both);
      }

      // 4. Two devices of one person, and the contact, at the same moment.
      final phone = LiveClient(bindings, server.baseUrl);
      addTearDown(phone.dispose);
      await paced(
        owner,
        () => owner.state.reauthenticate('owner-password-123'),
      );
      await owner.state.createDeviceLink();
      expect(owner.state.errorFor(Ops.deviceLink), isNull);
      await paced(phone, () async {
        await phone.state.claimDeviceLink(
          server.baseUrl,
          owner.state.activeDeviceLinkCode!,
        );
        return phone.state.error == null;
      });
      await owner.state.refreshActiveDeviceLink();
      await phone.state.completeDeviceLinkClaim();
      phone.expectOk();
      await owner.state.approveActiveDeviceLink(
        phone.state.pendingDeviceLinkClaim!.verificationCode,
      );
      expect(owner.state.errorFor(Ops.deviceLink), isNull);
      await phone.state.completeDeviceLinkClaim();
      phone.expectOk();

      final dave = await join('dave');
      final last = await lostChat(dave);
      await phone.state.refreshConversations();
      expect(await dave.state.acceptMessageRequest(last), isTrue);
      final three = <LiveClient>[owner, phone, dave];
      meet(last, three);
      await Future.wait(<Future<void>>[
        for (final client in three) client.state.finishChatSetup(last),
      ]);
      for (final client in three) {
        expect(client.state.errorFor(Ops.send), isNull);
      }
      expectOneTaken(last, three);
      await together(last, three);
    },
    skip: env.skip,
    timeout: const Timeout(Duration(minutes: 16)),
  );
}
