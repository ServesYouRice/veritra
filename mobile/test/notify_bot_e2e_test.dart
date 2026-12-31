import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/service_account_models.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:private_messenger/storage/encrypted_database.dart';

import 'live_e2e_harness.dart';

/// M7 (D139): the `veritra-notify` bot end to end against the demo stack.
/// The bot enrols as a service account the owner made; the owner's demo
/// client adds it to "Server alerts"; it relays a recorded Grafana alert, a
/// GitHub "alert" issue and a Healthchecks "down" check once each; a storm
/// of 50 alerts arrives as at most N messages with one summary; the owner
/// decrypts them and sees the service label; revoking the bot stops
/// delivery; and the bot's logs hold no message text or token.
///
/// Run by `scripts/test-demo-e2e.sh`, which builds the bot with its
/// unreviewed-demo gate and sets VERITRA_NOTIFY_BIN. The sources are a local
/// fake serving recorded responses (`testing/fixtures/notify/`).
void main() {
  final env = LiveE2eEnv.load();
  final bot = Platform.environment['VERITRA_NOTIFY_BIN'];
  final skip = env.skip != false
      ? env.skip
      : bot == null
          ? 'run scripts/test-demo-e2e.sh (needs VERITRA_NOTIFY_BIN)'
          : false;
  const maxPerWindow = 8;
  const secrets = <String>[
    'grafana-token-SECRET-1f2e',
    'github-token-SECRET-9a8b',
    'healthchecks-key-SECRET-77',
  ];

  test(
    'M7: veritra-notify relays each source once, guards a storm, '
    'shows as a service, and stops when revoked',
    () async {
      final server = LiveServer(
        env.serverPath!,
        '${env.dataDir}/notify',
        env.portBase + 40,
      );
      addTearDown(server.stop);
      await server.start();
      final baseUrl = server.baseUrl;
      final bindings = NativeCryptoBindings.open(env.libraryPath!);
      final scratch = Directory.systemTemp.createTempSync('veritra-notify-');
      addTearDown(() => scratch.deleteSync(recursive: true));
      final fixtures = Directory('../testing/fixtures/notify');

      // The fake sources: recorded responses, swapped by the test.
      var grafana =
          File('${fixtures.path}/grafana-alerts.json').readAsStringSync();
      var deadmanPings = 0;
      final sources = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => sources.close(force: true));
      unawaited(
        sources.forEach((request) async {
          final path = request.uri.path;
          final auth = request.headers.value('authorization') ?? '';
          final key = request.headers.value('x-api-key') ?? '';
          String? body;
          if (path == '/grafana/api/v2/alerts' &&
              auth == 'Bearer ${secrets[0]}') {
            body = grafana;
          } else if (path.startsWith('/github/') &&
              auth == 'Bearer ${secrets[1]}') {
            if (path == '/github/repos/owner/infra/issues') {
              body = File('${fixtures.path}/github-issues.json')
                  .readAsStringSync();
            } else if (path == '/github/repos/owner/infra/issues/7/comments') {
              body = '[]';
            } else if (path == '/github/repos/owner/infra/pulls') {
              body = '[]';
            }
          } else if (path == '/hc/api/v3/checks/' && key == secrets[2]) {
            body = File('${fixtures.path}/healthchecks-checks.json')
                .readAsStringSync();
          } else if (path == '/deadman') {
            deadmanPings++;
            body = 'OK';
          }
          request.response.statusCode = body == null ? 404 : 200;
          request.response.write(body ?? '');
          await request.response.close();
        }),
      );
      final sourceBase = 'http://127.0.0.1:${sources.port}';

      File secretFile(String name, String value) =>
          File('${scratch.path}/$name')..writeAsStringSync(value);
      final keyFile = secretFile('state.key', 'a1' * 32);
      final environment = <String, String>{
        'VERITRA_NOTIFY_ACCEPT_UNREVIEWED': '1',
        'VERITRA_NOTIFY_SERVER': baseUrl,
        'VERITRA_NOTIFY_STATE_DIR': '${scratch.path}/state',
        'VERITRA_NOTIFY_STATE_KEY_FILE': keyFile.path,
        'VERITRA_NOTIFY_MAX_PER_WINDOW': '$maxPerWindow',
        'VERITRA_NOTIFY_GRAFANA_ALERTS_URL':
            '$sourceBase/grafana/api/v2/alerts',
        'VERITRA_NOTIFY_GRAFANA_TOKEN_FILE':
            secretFile('grafana', secrets[0]).path,
        'VERITRA_NOTIFY_GITHUB_API': '$sourceBase/github',
        'VERITRA_NOTIFY_GITHUB_REPO': 'owner/infra',
        'VERITRA_NOTIFY_GITHUB_TOKEN_FILE':
            secretFile('github', secrets[1]).path,
        'VERITRA_NOTIFY_GITHUB_HEALTH_ISSUE': '7',
        'VERITRA_NOTIFY_HEALTHCHECKS_API': '$sourceBase/hc',
        'VERITRA_NOTIFY_HEALTHCHECKS_KEY_FILE':
            secretFile('hc', secrets[2]).path,
        'VERITRA_NOTIFY_DEADMAN_URL_FILE':
            secretFile('deadman', '$sourceBase/deadman').path,
      };
      final logs = StringBuffer();
      Future<ProcessResult> runBot(
        List<String> args, {
        Map<String, String> extra = const <String, String>{},
      }) async {
        final result = await Process.run(
          bot!,
          args,
          environment: <String, String>{...environment, ...extra},
          includeParentEnvironment: false,
        );
        logs
          ..write(result.stdout)
          ..write(result.stderr);
        return result;
      }

      // The owner, signed in moments ago (service accounts need recent
      // authentication).
      final owner = LiveClient(bindings, baseUrl);
      addTearDown(owner.dispose);
      await owner.state.createOwner(
        baseUrl,
        'notifyowner',
        'owner-password-123',
        liveSetupToken,
      );
      owner.expectOk();
      expect(await owner.state.reauthenticate('owner-password-123'), isTrue);

      final http = HttpClient();
      addTearDown(() => http.close(force: true));
      // 1. The owner makes the service account; the bot enrols with the
      // one-time code (read from a file) and signs in by challenge.
      // Through the calls of the app's Bots screen.
      final made = await owner.state.api!
          .createServiceAccount(owner.state.session!.token, 'alerts');
      expect(made.expiresAt.isAfter(DateTime.now()), isTrue);
      final code = made.code;
      Future<ServiceAccountList> listing() =>
          owner.state.api!.listServiceAccounts(owner.state.session!.token);
      Future<List<ServiceAccount>> bots() async => (await listing()).bots;
      expect(await bots(), isEmpty, reason: 'listed only once it enrolled');
      expect((await listing()).openCodes.single.username, 'alerts');
      // A code made by mistake goes again.
      await owner.state.api!
          .createServiceAccount(owner.state.session!.token, 'mistake');
      await owner.state.api!.cancelServiceCode(
        owner.state.session!.token,
        (await listing())
            .openCodes
            .singleWhere((open) => open.username == 'mistake')
            .id,
      );
      expect((await listing()).openCodes.single.username, 'alerts');
      // The key that can end the bot: made offline, kept by the owner.
      final keyMade = await Process.run(
        bot!,
        <String>['owner-key'],
        environment: <String, String>{'VERITRA_NOTIFY_ACCEPT_UNREVIEWED': '1'},
        includeParentEnvironment: false,
      );
      expect(keyMade.exitCode, 0, reason: '${keyMade.stderr}');
      final ownerKey =
          jsonDecode(keyMade.stdout as String) as Map<String, Object?>;
      final enrol = await runBot(
        <String>['enrol'],
        extra: <String, String>{
          'VERITRA_NOTIFY_ENROLLMENT_CODE_FILE': secretFile('code', code).path,
          'VERITRA_NOTIFY_OWNER_KEY': ownerKey['owner_public']! as String,
        },
      );
      expect(enrol.exitCode, 0, reason: '${enrol.stderr}');
      final enrolled =
          jsonDecode((enrol.stdout as String).trim()) as Map<String, Object?>;
      final botAccount = enrolled['account_id']! as String;
      final botDevice = enrolled['device_id']! as String;
      final listed = (await bots()).single;
      expect(listed.id, botAccount);
      expect(listed.username, 'alerts');
      expect(listed.ownerAccountId, owner.state.session!.accountId);
      expect(listed.liveDevices.single.id, botDevice);

      // A DM with a service account is refused (D106/D142).
      final dm = await owner.state.startConversation(
        kind: 'dm',
        memberAccountIds: <String>[botAccount],
      );
      expect(dm, isNull);

      // 2. The owner adds it to "Server alerts".
      final group = await owner.state.startConversation(
        kind: 'group',
        title: 'Server alerts',
        memberAccountIds: <String>[botAccount],
      );
      owner.expectOk();

      Future<List<LocalMessage>> fromBot() async => [
            for (final m in await owner.store.loadMessages(group!.id))
              if (m.senderAccountId == botAccount && m.body != null) m,
          ];

      // 3. The bot runs as it does in a pod: one long-lived process, a
      // short poll, /healthz on a loopback port. It signs in once and joins
      // the group on its first cycles.
      final healthPort = env.portBase + 41;
      final running = await Process.start(
        bot,
        <String>['run'],
        environment: <String, String>{
          ...environment,
          'VERITRA_NOTIFY_POLL_SECONDS': '5',
          'VERITRA_NOTIFY_HEALTH_ADDR': '127.0.0.1:$healthPort',
        },
        includeParentEnvironment: false,
      );
      final exited = Completer<int>();
      unawaited(running.exitCode.then(exited.complete));
      addTearDown(() {
        if (!exited.isCompleted) running.kill();
      });
      final runOut = running.stdout.transform(utf8.decoder).listen(logs.write);
      final runErr = running.stderr.transform(utf8.decoder).listen(logs.write);
      addTearDown(runOut.cancel);
      addTearDown(runErr.cancel);

      // Each source once.
      await owner.waitUntil(
        () async => (await fromBot()).length >= 3,
        timeout: const Duration(seconds: 120),
      );
      final first = (await fromBot()).map((m) => m.body!).toList();
      // Severity first, then the service, then the line, then the link.
      expect(
        first.where((b) => b.startsWith('[CRITICAL] api: Disk on vps-1')),
        hasLength(1),
        reason: '$first',
      );
      expect(
        first.where((b) => b.startsWith('[WARNING] backup: Nightly backup')),
        hasLength(1),
        reason: '$first',
      );
      expect(
        first.where((b) => b.startsWith('[CRITICAL] restic-nightly: ')),
        hasLength(1),
        reason: '$first',
      );
      // Hostile alert text arrives plain: no control or bidi characters.
      expect(
        first.every((b) => !b.contains('\u202e') && !b.contains('\u0000')),
        isTrue,
      );
      // Three more cycles: nothing new (each once).
      await Future<void>.delayed(const Duration(seconds: 16));
      expect(await fromBot(), hasLength(3));
      expect(deadmanPings, greaterThan(0));
      expect(exited.isCompleted, isFalse, reason: logs.toString());

      // /healthz answers on the configured address only.
      final health = await http.getUrl(
        Uri.parse('http://127.0.0.1:$healthPort/healthz'),
      );
      final healthResponse = await health.close();
      await healthResponse.drain<void>();
      expect(healthResponse.statusCode, 200);

      // 4. The service label: server-authored, on the roster.
      expect(await owner.state.loadConversationMembers(group!.id), isTrue);
      final botMember = owner.state
          .membersFor(group.id)
          .singleWhere((m) => m.accountId == botAccount);
      expect(botMember.isService, isTrue);

      // 5. A storm of 50 alerts: at most N messages in the window, one of
      // them a summary.
      grafana = jsonEncode([
        for (var i = 0; i < 50; i++)
          <String, Object?>{
            'fingerprint': 'storm$i',
            'labels': <String, Object?>{
              'alertname': 'Storm$i',
              'severity': 'warning',
              'service': 'web',
            },
            'annotations': <String, Object?>{'summary': 'storm alert $i'},
            'status': <String, Object?>{'state': 'active'},
            'generatorURL': 'https://grafana.example/alerting/$i',
          },
      ]);
      await owner.waitUntil(
        () async =>
            (await fromBot()).any((m) => m.body!.startsWith('[SUMMARY]')),
        timeout: const Duration(seconds: 120),
      );
      // Two more cycles inside the window: nothing more gets through.
      await Future<void>.delayed(const Duration(seconds: 12));
      final afterStorm = await fromBot();
      // The first 3 share the 10-minute window: N in all.
      expect(
        afterStorm.length,
        lessThanOrEqualTo(maxPerWindow),
        reason: afterStorm.map((m) => m.body).join('\n'),
      );
      expect(afterStorm.length, greaterThan(3));
      expect(
        afterStorm.where((m) => m.body!.startsWith('[SUMMARY]')),
        hasLength(1),
      );

      // 6. Revoking the bot stops delivery: its next sign-in or call is
      // refused and it exits with code 3.
      expect(await owner.state.reauthenticate('owner-password-123'), isTrue);
      await owner.state.api!.revokeServiceDevice(
        owner.state.session!.token,
        botAccount,
        botDevice,
      );
      expect((await bots()).single.revoked, isTrue);
      grafana =
          File('${fixtures.path}/grafana-after-revoke.json').readAsStringSync();
      expect(
        await exited.future.timeout(const Duration(seconds: 60)),
        3,
        reason: logs.toString(),
      );
      await Future<void>.delayed(const Duration(seconds: 5));
      expect(
        (await fromBot()).any((m) => m.body!.contains('after revoke')),
        isFalse,
      );
      // A restart cannot sign in again either.
      final again = await runBot(<String>['run', '--once']);
      expect(again.exitCode, 3, reason: '${again.stderr}');

      // The app has no screen for the retirement, so these are plain calls.
      Future<(int, Map<String, Object?>)> ownerCall(
        String method,
        String path, [
        Map<String, Object?>? body,
      ]) async {
        final request = await http.openUrl(method, Uri.parse('$baseUrl$path'));
        request.headers
          ..set('Authorization', 'Bearer ${owner.state.session!.token}')
          ..contentType = ContentType.json;
        if (body != null) request.write(jsonEncode(body));
        final response = await request.close();
        final text = await response.transform(utf8.decoder).join();
        return (
          response.statusCode,
          text.isEmpty
              ? <String, Object?>{}
              : jsonDecode(text) as Map<String, Object?>,
        );
      }

      // The owner makes it final: signs the retirement offline and posts it.
      // Until then the bot's own list still names its device.
      expect(
        (await owner.store.loadDeviceListPin(botAccount))?.retired,
        isFalse,
      );
      final (listStatus, listBody) = await ownerCall(
        'GET',
        '/api/v1/accounts/$botAccount/device-list?after=0',
      );
      expect(listStatus, 200, reason: '$listBody');
      final signing = await Process.start(
        bot,
        <String>['retire', botAccount],
        environment: <String, String>{
          'VERITRA_NOTIFY_ACCEPT_UNREVIEWED': '1',
          'VERITRA_NOTIFY_OWNER_SECRET_FILE':
              secretFile('owner', ownerKey['owner_secret']! as String).path,
        },
        includeParentEnvironment: false,
      );
      signing.stdin.write(jsonEncode(listBody));
      await signing.stdin.close();
      final signed = await signing.stdout.transform(utf8.decoder).join();
      expect(
        await signing.exitCode,
        0,
        reason: await signing.stderr.transform(utf8.decoder).join(),
      );
      expect(await owner.state.reauthenticate('owner-password-123'), isTrue);
      final (retired, retiredBody) = await ownerCall(
        'POST',
        '/api/v1/service-accounts/$botAccount/retire',
        jsonDecode(signed) as Map<String, Object?>,
      );
      expect(retired, 204, reason: '$retiredBody');
      // The app learns it the next time it looks the bot up.
      await owner.state.startConversation(
        kind: 'group',
        title: 'Alerts again',
        memberAccountIds: <String>[botAccount],
      );
      await owner.waitUntil(
        () async =>
            (await owner.store.loadDeviceListPin(botAccount))?.retired ?? false,
        timeout: const Duration(seconds: 120),
      );

      // 7. The bot's logs hold no message text, token or code.
      final logText = logs.toString();
      for (final secret in <String>[...secrets, code]) {
        expect(logText.contains(secret), isFalse, reason: 'leaked a secret');
      }
      for (final text in <String>[
        'Disk on vps-1',
        'Nightly backup',
        'storm alert',
        'after revoke',
        'restic-nightly',
      ]) {
        expect(logText.contains(text), isFalse, reason: 'leaked "$text"');
      }
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 10)),
  );
}
