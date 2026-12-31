import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/service_account_models.dart';
import 'package:private_messenger/core/transport_policy.dart';

/// When creating a bot may have made a code that never arrived, against real
/// sockets: only then is it a [ServiceCodeLostException].
void main() {
  Future<Object> failureFrom(
    Future<void> Function(HttpRequest request) answer,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen((request) async {
      await request.drain<void>();
      await answer(request);
    });
    return _failure(server.port);
  }

  Future<void> Function(HttpRequest) reply(int status, String body) =>
      (request) async {
        request.response
          ..statusCode = status
          ..write(body);
        await request.response.close();
      };

  test('lost: the connection breaks after the request was sent', () async {
    final failure = await failureFrom((request) async {
      final socket = await request.response.detachSocket(writeHeaders: false);
      socket.destroy();
    });
    expect(failure, isA<ServiceCodeLostException>());
  });

  for (final (status, body) in <(int, String)>[
    (201, 'not json'),
    (201, ''),
    (201, '{"expires_at":"2030-01-01T00:00:00Z"}'),
    (502, '<html>bad gateway</html>'),
    (504, ''),
    (500, '{"error":"some_new_code"}'),
  ]) {
    test('lost: $status "$body"', () async {
      expect(
        await failureFrom(reply(status, body)),
        isA<ServiceCodeLostException>(),
      );
    });
  }

  for (final (status, code) in <(int, String)>[
    (503, 'session_check_unavailable'),
    (500, 'storage_error'),
    (507, 'server_storage_low'),
    (409, 'username_taken'),
    (403, 'recent_auth_required'),
  ]) {
    test('refused, not lost: $status $code', () async {
      expect(
        await failureFrom(reply(status, '{"error":"$code"}')),
        isA<ApiException>().having((e) => e.serverCode, 'code', code),
      );
    });
  }

  Future<ServiceAccountList> listing(String body) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    server.listen(reply(200, body));
    return _client(server.port).listServiceAccounts('token');
  }

  test('a listing holds the open codes, the owner and the cut', () async {
    final list = await listing(
      '{"service_accounts":[{"id":"acct_1","username":"alerts",'
      '"owner_account_id":"acct_2","status":"active","owner_suspended":true,'
      '"devices":[]}],"enrollment_codes":[{"id":"svcenr_1","username":"new",'
      '"owner_account_id":"acct_2","created_at":"2026-12-31T10:00:00Z",'
      '"expires_at":"2027-01-01T10:00:00Z"}],"truncated":true}',
    );
    expect(list.bots.single.ownerSuspended, isTrue);
    expect(list.openCodes.single.id, 'svcenr_1');
    expect(list.openCodes.single.expiresAt, DateTime.utc(2027, 1, 1, 10));
    expect(list.truncated, isTrue);
  });

  test('a server from before open codes were listed still reads', () async {
    final list = await listing('{"service_accounts":[]}');
    expect(list.openCodes, isEmpty);
    expect(list.truncated, isFalse);
  });

  test('refused, not lost: nothing listens', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    expect(await _failure(port), isA<SocketException>());
  });
}

ApiClient _client(int port) => ApiClient(
      baseUrl: 'http://127.0.0.1:$port',
      transport: TransportPolicy.demo,
    );

Future<Object> _failure(int port) async {
  try {
    await _client(port).createServiceAccount('token', 'alerts');
  } catch (err) {
    return err;
  }
  fail('expected a failure');
}
