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

  test('refused, not lost: nothing listens', () async {
    final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = server.port;
    await server.close();
    expect(await _failure(port), isA<SocketException>());
  });
}

Future<Object> _failure(int port) async {
  final client = ApiClient(
    baseUrl: 'http://127.0.0.1:$port',
    transport: TransportPolicy.demo,
  );
  try {
    await client.createServiceAccount('token', 'alerts');
  } catch (err) {
    return err;
  }
  fail('expected a failure');
}
