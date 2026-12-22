import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';

import 'live_e2e_harness.dart';

/// Live against the real server (docs/designs/L1-approved-device-list.md,
/// "After a server restore"): the server is backed up, the owner then removes
/// a device, and the backup is restored. The restored server has the removed
/// device signed in again and an older list, so the owner's contact opens no
/// new chat with them. The owner's app brings the list back by itself.
void main() {
  final env = LiveE2eEnv.load();

  test('the owner\'s app brings its device list back after a restore',
      () async {
    final server = LiveServer(
      env.serverPath!,
      '${env.dataDir}/l1-restore',
      env.portBase + 6,
    );
    addTearDown(server.stop);
    await server.start();
    final baseUrl = server.baseUrl;
    final bindings = NativeCryptoBindings.open(env.libraryPath!);
    const password = 'owner-password-123';

    // The credential budget of the one address (10 a minute) is shared.
    Future<void> paced(LiveClient client, Future<bool> Function() step) =>
        client.waitUntil(() async {
          if (await step()) return true;
          await Future<void>.delayed(const Duration(seconds: 5));
          return false;
        }, timeout: const Duration(seconds: 150));

    final owner = LiveClient(bindings, baseUrl);
    addTearDown(owner.dispose);
    await owner.state.createOwner(
      baseUrl,
      'l1owner',
      password,
      liveSetupToken,
    );
    owner.expectOk();
    final alice = await owner.invite('l1alice');
    addTearDown(alice.dispose);
    final ownerId = owner.accountId;
    final dm = await owner.state.startConversation(
      kind: 'dm',
      memberAccountIds: <String>[alice.accountId],
    );
    owner.expectOk();
    final conv = dm!.id;
    expect(await owner.state.sendMessageTo(conv, 'hello'), isTrue);
    await alice.waitFor(conv, (m) => m.body == 'hello');
    expect(await alice.state.acceptMessageRequest(conv), isTrue);

    final second = LiveClient(bindings, baseUrl);
    addTearDown(second.dispose);
    await paced(owner, () => owner.state.reauthenticate(password));
    await owner.state.createDeviceLink();
    expect(owner.state.errorFor(Ops.deviceLink), isNull);
    await second.state.claimDeviceLink(
      baseUrl,
      owner.state.activeDeviceLinkCode!,
    );
    second.expectOk();
    await owner.state.refreshActiveDeviceLink();
    await second.state.completeDeviceLinkClaim();
    second.expectOk();
    await owner.state.approveActiveDeviceLink(
      second.state.pendingDeviceLinkClaim!.verificationCode,
    );
    expect(owner.state.errorFor(Ops.deviceLink), isNull);
    await second.state.completeDeviceLinkClaim();
    second.expectOk();
    final lost = second.deviceId;

    Future<int> serverHead() async => (await owner.state.api!.fetchDeviceList(
          owner.state.session!.token,
          ownerId,
          after: 0,
        ))!
            .headVersion;
    Future<bool> lostIsSignedOut() async =>
        (await owner.state.api!.devices(owner.state.session!.token))
            .singleWhere((device) => device.id == lost)
            .revokedAt !=
        null;
    Future<int?> pinned(LiveClient client) async =>
        (await client.store.loadDeviceListPin(ownerId))?.version;

    expect(await serverHead(), 2);
    await owner.waitUntil(() async => await pinned(owner) == 2);

    // The backup, with the second device on the list and signed in.
    final backup = '${env.dataDir}/l1-restore-backup';
    await server.stop();
    final saved = await server.runOffline(<String>['backup', backup]);
    expect(saved.exitCode, 0, reason: '${saved.stderr}');
    await server.start();

    // After it, the owner removes that device; the contact's app sees it.
    await paced(owner, () => owner.state.reauthenticate(password));
    await owner.state.revokeDevice(lost);
    owner.expectOk();
    expect(await serverHead(), 3);
    await owner.waitUntil(() async {
      await owner.state.refreshDevices();
      return await pinned(owner) == 3;
    });
    await alice.waitUntil(
      () async =>
          await alice.state.sendMessageTo(conv, 'after the removal') &&
          await pinned(alice) == 3,
    );

    await server.stop();
    final restored = await server.runOffline(<String>['restore', backup]);
    expect(restored.exitCode, 0, reason: '${restored.stderr}');
    await server.start();

    // The password gave the owner a session the backup does not have, so the
    // app asks for it once more. Nothing else is asked.
    await paced(owner, () async {
      if (owner.state.session != null) return false;
      await owner.state.login(baseUrl, 'l1owner', password);
      return owner.state.session != null;
    });
    await owner.waitUntil(() async => await serverHead() == 3);
    expect(await lostIsSignedOut(), isTrue);
    expect(await pinned(owner), 3);

    // The contact opens a new chat with the owner again.
    await alice.waitUntil(() async {
      final chat = await alice.state.startConversation(
        kind: 'group',
        title: 'Again',
        memberAccountIds: <String>[ownerId],
      );
      return chat != null;
    });
  }, skip: env.skip, timeout: const Timeout(Duration(minutes: 8)));
}
