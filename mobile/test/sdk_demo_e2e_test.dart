import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';

import 'live_e2e_harness.dart';

/// SDK M3 acceptance (docs/sdk.md §7, D139): the Rust SDK test client
/// (`sdk/testclient`, built with the unreviewed-demo gate open) and the
/// Flutter demo client exchange text in one MLS group, live against the
/// real server binary. Run by `scripts/test-demo-e2e.sh`, which builds both
/// and sets VERITRA_SDK_TESTCLIENT.
void main() {
  final env = LiveE2eEnv.load();
  final testClient = Platform.environment['VERITRA_SDK_TESTCLIENT'];
  final skip = env.skip != false
      ? env.skip
      : testClient == null
          ? 'run scripts/test-demo-e2e.sh (needs VERITRA_SDK_TESTCLIENT)'
          : false;

  test(
    'M3: the Rust SDK and the Flutter app exchange text in a group',
    () async {
      final server = LiveServer(
        env.serverPath!,
        '${env.dataDir}/sdk-m3',
        env.portBase + 30,
      );
      addTearDown(server.stop);
      await server.start();
      final baseUrl = server.baseUrl;
      final bindings = NativeCryptoBindings.open(env.libraryPath!);
      final scratch = Directory.systemTemp.createTempSync('veritra-sdk-m3-');
      addTearDown(() => scratch.deleteSync(recursive: true));

      Future<Map<String, Object?>> rust(List<String> args) async {
        final result = await Process.run(
          testClient!,
          <String>[
            ...args,
            '--server',
            baseUrl,
            '--state',
            '${scratch.path}/state',
            '--key',
            '${scratch.path}/state.key',
          ],
          environment: const <String, String>{
            'VERITRA_TESTCLIENT_PASSWORD': 'sdkbob-password-123',
          },
        );
        expect(
          result.exitCode,
          0,
          reason: 'testclient ${args.first}: ${result.stderr}',
        );
        final lines = (result.stdout as String).trim().split('\n');
        return jsonDecode(lines.last) as Map<String, Object?>;
      }

      final owner = LiveClient(bindings, baseUrl);
      addTearDown(owner.dispose);
      await owner.state.createOwner(
        baseUrl,
        'sdkowner',
        'owner-password-123',
        liveSetupToken,
      );
      owner.expectOk();

      // The Rust client enrols as a person with an invite, with its own
      // signed L1 genesis list, so the app approves and adds its device.
      final invite = await owner.state.createInvite();
      owner.expectOk();
      final registered = await rust(<String>[
        'register',
        '--invite',
        invite!.code,
        '--username',
        'sdkbob',
      ]);
      final bobId = registered['account_id']! as String;

      final group = await owner.state.startConversation(
        kind: 'group',
        title: 'SDK M3',
        memberAccountIds: <String>[bobId],
      );
      owner.expectOk();

      // The Welcome reaches the Rust device through sync.
      final joined = await rust(<String>['wait-joined', '--timeout', '120']);
      expect(joined['conversation_id'], group!.id);

      // App to SDK.
      expect(
        await owner.state.sendMessageTo(group.id, 'hello from flutter'),
        isTrue,
      );
      final received = await rust(<String>[
        'wait-text',
        '--conversation',
        group.id,
        '--text',
        'hello from flutter',
        '--timeout',
        '120',
      ]);
      expect(received['sender_account_id'], owner.accountId);
      expect(received['sender_device_id'], owner.deviceId);

      // SDK to app: the app decrypts it, binds it to the Rust device and
      // shows it as an approved member's message.
      await rust(<String>[
        'send',
        '--conversation',
        group.id,
        '--text',
        'hello from rust',
      ]);
      final seen = await owner.waitFor(
        group.id,
        (m) => m.body == 'hello from rust',
        timeout: const Duration(seconds: 120),
      );
      expect(seen.senderAccountId, bobId);

      // A resumed Rust session (sealed state reopened, signed in again)
      // keeps receiving.
      expect(
        await owner.state.sendMessageTo(group.id, 'second from flutter'),
        isTrue,
      );
      await rust(<String>[
        'wait-text',
        '--conversation',
        group.id,
        '--text',
        'second from flutter',
        '--timeout',
        '120',
      ]);
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 8)),
  );
}
