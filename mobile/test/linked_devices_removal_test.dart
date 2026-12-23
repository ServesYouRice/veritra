import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/features/settings/linked_devices_screen.dart';
import 'package:private_messenger/l10n/l10n.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';

/// A device that could not be signed out is said on the devices screen, where
/// the person tried it.
void main() {
  for (final message in <String?>[
    'it did not work',
    null,
  ]) {
    testWidgets('signing a device out says: ${message ?? 'nothing'}',
        (tester) async {
      final state = _State(message);
      addTearDown(state.dispose);
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: LinkedDevicesScreen(state: state),
        ),
      );
      await tester.tap(
        find.byKey(const ValueKey<String>('device-sign-out-dev_phone')),
      );
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(
          FilledButton,
          englishL10n.settingsSignOutDeviceButton,
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'password');
      await tester.tap(find.text(englishL10n.commonContinue));
      await tester.pumpAndSettle();
      expect(state.revoked, <String>['dev_phone']);
      expect(
        find.byType(SnackBar),
        message == null ? findsNothing : findsOneWidget,
      );
      if (message != null) expect(find.text(message), findsOneWidget);
    });
  }
}

class _NoCrypto implements CryptoService {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

class _QuietSync implements SyncService {
  @override
  Stream<Map<String, Object?>> get events => const Stream.empty();

  @override
  Future<void> connect() async {}

  @override
  Future<void> dispose() async {}
}

class _State extends AppState {
  _State(this.message)
      : super(
          apiClientFactory: (url) => ApiClient(baseUrl: url),
          cryptoService: _NoCrypto(),
          localStore: MemoryLocalStore(),
          syncServiceFactory: (_, __) => _QuietSync(),
        ) {
    session = const Session(
      baseUrl: 'https://example.test',
      token: 'token',
      accountId: 'alice',
      deviceId: 'dev_alice',
    );
    devicesLoaded = true;
    devices = <Device>[
      for (final name in ['alice', 'phone'])
        Device(
          id: 'dev_$name',
          accountId: 'alice',
          name: name,
          createdAt: DateTime.utc(2026),
        ),
    ];
  }

  final String? message;
  final List<String> revoked = <String>[];

  @override
  Future<bool> reauthenticate(String password) async => true;

  @override
  Future<void> revokeDevice(String deviceId) async {
    revoked.add(deviceId);
    error = message;
  }
}
