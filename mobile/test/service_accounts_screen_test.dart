import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/core/service_account_models.dart';
import 'package:private_messenger/features/settings/service_accounts_screen.dart';
import 'package:private_messenger/features/settings/settings_screen.dart';
import 'package:private_messenger/features/settings/stacked_trailing_tile.dart';
import 'package:private_messenger/l10n/app_localizations.dart';
import 'package:private_messenger/l10n/l10n.dart' show englishL10n;
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';
import 'package:private_messenger/ui/secret_clipboard.dart';

import 'test_crypto_service.dart';

const _code = 'SETUP-CODE-1234';

class _BotsApi extends ApiClient {
  _BotsApi() : super(baseUrl: 'https://example.test');

  bool needsReauth = false;
  bool failList = false;
  Object? createError;
  ApiException? revokeError;
  Completer<void>? holdCreate;

  /// Every token a create or revoke was sent with.
  final List<String> tokens = <String>[];
  final List<String> created = <String>[];
  final List<String> revoked = <String>[];
  int lists = 0;

  List<ServiceAccount> bots = <ServiceAccount>[
    _bot('live', 'alerts', device: 'dev_1'),
    _bot('gone', 'old-alerts', device: 'dev_2', revoked: true),
    _bot('held', 'paused', device: 'dev_3', status: 'suspended'),
  ];

  void _checkRecent() {
    if (needsReauth) {
      throw ApiException(403, '{"error":"recent_auth_required"}');
    }
  }

  @override
  Future<String?> reauthenticate(
    String token,
    String password,
    String deviceSecret,
  ) async =>
      null;

  @override
  Future<ServiceAccountList> listServiceAccounts(String token) async {
    lists++;
    if (failList) throw const SocketException('offline');
    return ServiceAccountList(
      bots: bots,
      openCodes: codes,
      truncated: truncated,
    );
  }

  List<OpenServiceCode> codes = <OpenServiceCode>[];
  bool truncated = false;
  final List<String> cancelled = <String>[];
  ApiException? cancelError;

  @override
  Future<void> cancelServiceCode(String token, String codeId) async {
    tokens.add(token);
    cancelled.add(codeId);
    _checkRecent();
    if (cancelError case final error?) throw error;
    codes = <OpenServiceCode>[
      for (final code in codes)
        if (code.id != codeId) code,
    ];
  }

  @override
  Future<ServiceEnrollmentCode> createServiceAccount(
    String token,
    String username,
  ) async {
    tokens.add(token);
    created.add(username);
    _checkRecent();
    await holdCreate?.future;
    if (createError case final error?) throw error;
    return ServiceEnrollmentCode(
      code: _code,
      expiresAt: DateTime.utc(2030, 1, 2, 12),
    );
  }

  @override
  Future<void> revokeServiceDevice(
    String token,
    String accountId,
    String deviceId,
  ) async {
    tokens.add(token);
    revoked.add('$accountId/$deviceId');
    _checkRecent();
    if (revokeError case final error?) throw error;
    bots = <ServiceAccount>[
      for (final bot in bots)
        bot.id == accountId
            ? _bot(bot.id, bot.username, device: deviceId, revoked: true)
            : bot,
    ];
  }
}

/// The system clipboard. [text] is what it holds and [writes] every write;
/// [readable] false is an app Android does not let read it.
class _Clipboard {
  _Clipboard(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') {
        text = (call.arguments as Map)['text'] as String;
        writes.add(text!);
      }
      if (call.method == 'Clipboard.getData' && readable && text != null) {
        return <String, Object?>{'text': text};
      }
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }

  final List<String> writes = <String>[];
  String? text;
  bool readable = true;
}

class _NoSync implements SyncService {
  @override
  Stream<Map<String, Object?>> get events => const Stream.empty();

  @override
  Future<void> connect() async {}

  @override
  Future<void> dispose() async {}
}

ServiceAccount _bot(
  String id,
  String name, {
  required String device,
  bool revoked = false,
  String status = 'active',
  bool ownerSuspended = false,
}) =>
    ServiceAccount(
      ownerSuspended: ownerSuspended,
      id: id,
      username: name,
      ownerAccountId: id == 'live' ? 'acct_me' : 'acct_other',
      status: status,
      createdAt: DateTime.utc(2026, 12),
      devices: <ServiceAccountDevice>[
        ServiceAccountDevice(id: device, revoked: revoked),
      ],
    );

OpenServiceCode _openCode(String id, String name) => OpenServiceCode(
      id: id,
      username: name,
      ownerAccountId: 'acct_other',
      expiresAt: DateTime.utc(2030, 1, 2, 12),
    );

AppState _state(ApiClient api, {String role = 'admin'}) => AppState(
      apiClientFactory: (_) => api,
      cryptoService: TestOnlyCryptoService(),
      localStore: MemoryLocalStore(),
      syncServiceFactory: (_, __) => _NoSync(),
    )
      ..api = api
      ..session = _session(role: role);

Session _session({String token = 'token', String role = 'admin'}) => Session(
      baseUrl: 'https://example.test',
      token: token,
      accountId: 'acct_me',
      deviceId: 'dev_current',
      deviceSecret: 'secret',
      username: 'alice',
      role: role,
    );

Widget _app(Widget home, {Locale? locale}) => MaterialApp(
      locale: locale,
      localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: AppLocalizations.supportedLocales,
      home: home,
    );

void main() {
  final l10n = englishL10n;
  final create = find.byKey(const Key('bot-create'));
  final name = find.byKey(const Key('bot-name'));
  Finder revokeOf(String id) => find.byKey(ValueKey<String>('bot-revoke-$id'));

  /// Opens the screen on top of a home page. Returns how often it asked for
  /// the password; [password] false is the person cancelling.
  Future<List<int>> open(
    WidgetTester tester,
    _BotsApi api, {
    bool password = true,
    bool endSession = false,
    Locale? locale,
    Size size = const Size(600, 1200),
    double scale = 1,
  }) async {
    tester.view.devicePixelRatio = 2;
    tester.view.physicalSize = size * 2;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    addTearDown(tester.view.reset);
    final asked = <int>[];
    final state = _state(api);
    addTearDown(state.dispose);
    await tester.pumpWidget(
      _app(
        Builder(
          builder: (context) => TextButton(
            onPressed: () => Navigator.of(context).push<void>(
              MaterialPageRoute<void>(
                builder: (_) => ServiceAccountsScreen(
                  state: state,
                  reauthenticate: (_) async {
                    asked.add(1);
                    if (password) {
                      api.needsReauth = false;
                      // As the server does: the old token stops working.
                      state.session = _session(token: 'token2');
                    }
                    if (endSession) state.session = null;
                    return password;
                  },
                ),
              ),
            ),
            child: const Text('open'),
          ),
        ),
        locale: locale,
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    return asked;
  }

  testWidgets('creates a bot after the password and shows the code once',
      (tester) async {
    final copied = _Clipboard(tester).writes;
    final api = _BotsApi()..needsReauth = true;
    final asked = await open(tester, api);

    await tester.enterText(name, ' New-Alerts ');
    await tester.tap(create);
    await tester.pumpAndSettle();

    expect(asked, hasLength(1));
    expect(api.created, <String>['new-alerts', 'new-alerts']);
    expect(api.tokens, <String>['token', 'token2']);
    expect(find.text(_code), findsOneWidget);
    expect(find.text(l10n.botsCodeTitle('new-alerts')), findsOneWidget);
    await tester.tap(find.byKey(const Key('bot-code-copy')));
    await tester.pumpAndSettle();
    expect(copied, <String>[_code]);
    // Said in the dialog and to a screen reader, not behind it.
    expect(find.byType(SnackBar), findsNothing);
    expect(
      tester.getSemantics(find.text(l10n.botsCodeCopied)),
      isSemantics(isLiveRegion: true),
    );
    // The system menu's Copy and Share would go round the clearing.
    expect(find.byType(SelectableText), findsNothing);

    // A stray tap beside the dialog or a back gesture does not lose it.
    await tester.tapAt(const Offset(5, 5));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text(_code), findsOneWidget);

    final lists = api.lists;
    await tester.tap(find.byKey(const Key('bot-code-done')));
    await tester.pumpAndSettle();
    expect(find.text(_code), findsNothing);
    expect(copied, <String>[_code], reason: 'still there to paste');
    expect(api.lists, lists + 1);
    expect(tester.widget<TextField>(name).controller!.text, isEmpty);
    // Leaving the screen does not take it away either; time does.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(ServiceAccountsScreen), findsNothing);
    expect(copied, <String>[_code]);
    await tester.pump(const Duration(seconds: 90));
    expect(copied, <String>[_code, '']);
  });

  testWidgets('an older code never clears a newer one', (tester) async {
    final clipboard = _Clipboard(tester);
    await SecretClipboard.instance.copy('code 1');
    await tester.pump(const Duration(seconds: 80));
    await SecretClipboard.instance.copy('code 2');
    await tester.pump(const Duration(seconds: 89));
    expect(clipboard.text, 'code 2');
    await tester.pump(const Duration(seconds: 1));
    expect(clipboard.text, '');
  });

  testWidgets('something else copied meanwhile stays', (tester) async {
    final clipboard = _Clipboard(tester);
    await SecretClipboard.instance.copy('code 1');
    clipboard.text = 'a shopping list';
    await tester.pump(const Duration(seconds: 200));
    expect(clipboard.text, 'a shopping list');
    expect(clipboard.writes, <String>['code 1']);
  });

  testWidgets('a clipboard it may not read is cleared on return',
      (tester) async {
    final clipboard = _Clipboard(tester);
    await SecretClipboard.instance.copy('code 1');
    void go(AppLifecycleState state) =>
        tester.binding.handleAppLifecycleStateChanged(state);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.hidden);
    go(AppLifecycleState.paused);
    clipboard.readable = false;
    await tester.pump(const Duration(seconds: 90));
    expect(clipboard.text, 'code 1');
    clipboard.readable = true;
    go(AppLifecycleState.hidden);
    go(AppLifecycleState.inactive);
    go(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(clipboard.text, '');
  });

  testWidgets('a lost answer to create says what may have happened',
      (tester) async {
    final api = _BotsApi()..createError = const ServiceCodeLostException();
    await open(tester, api);
    await tester.enterText(name, 'alerts2');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text(l10n.botsCreateUnsure('alerts2')), findsOneWidget);
    // Any other failure is certain: nothing was made, and it says why.
    for (final (failure, said) in <(Object, String)>[
      (const SocketException('refused'), l10n.errorUnreachable),
      (
        ApiException(503, '{"error":"session_check_unavailable"}'),
        ApiException(503, '{"error":"session_check_unavailable"}').message,
      ),
    ]) {
      api.createError = failure;
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(find.text(l10n.botsCreateUnsure('alerts2')), findsNothing);
      expect(find.text(said), findsOneWidget);
      ScaffoldMessenger.of(tester.element(create)).clearSnackBars();
      await tester.pumpAndSettle();
    }
  });

  testWidgets('Copy answers where it was tapped, on a small screen too',
      (tester) async {
    _Clipboard(tester);
    await open(tester, _BotsApi(), size: const Size(360, 568), scale: 1.3);
    await tester.enterText(name, 'alerts2');
    await tester.pumpAndSettle();
    await tester.ensureVisible(create);
    await tester.pumpAndSettle();
    await tester.tap(create);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('bot-code-copy')));
    await tester.pump();
    expect(find.text(l10n.botsCodeCopiedShort).hitTestable(), findsOneWidget);
    expect(find.text(l10n.commonCopy), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    expect(find.text(l10n.commonCopy).hitTestable(), findsOneWidget);
    // Closing the dialog while the button still says so is fine.
    await tester.tap(find.byKey(const Key('bot-code-copy')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('bot-code-done')));
    await tester.pumpAndSettle();
    await tester.pump(SecretClipboard.lifetime);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a session that ends during the password is said',
      (tester) async {
    final api = _BotsApi()..needsReauth = true;
    await open(tester, api, password: false, endSession: true);
    await tester.enterText(name, 'alerts2');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text(l10n.apiErrorSessionInvalid), findsOneWidget);
    expect(api.created, hasLength(1));
  });

  testWidgets('a list without a session says so, not a spinner',
      (tester) async {
    final api = _BotsApi();
    final state = _state(api)..session = null;
    addTearDown(state.dispose);
    await tester.pumpWidget(
      _app(
        ServiceAccountsScreen(state: state, reauthenticate: (_) async => true),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.apiErrorSessionInvalid), findsOneWidget);
    expect(api.lists, 0);
  });

  testWidgets('an ended session is said, not met with silence', (tester) async {
    final api = _BotsApi();
    await open(tester, api);
    tester
        .widget<ServiceAccountsScreen>(find.byType(ServiceAccountsScreen))
        .state
        .session = null;
    await tester.enterText(name, 'alerts2');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text(l10n.apiErrorSessionInvalid), findsOneWidget);
    expect(api.created, isEmpty);
  });

  for (final (locale, width, scale) in <(Locale, double, double)>[
    (const Locale('en'), 360, 1),
    (const Locale('en'), 360, 1.5),
    (const Locale('en'), 360, 2),
    (const Locale('en'), 320, 2),
    (const Locale('sr'), 320, 1),
    (const Locale('sr'), 320, 2),
  ]) {
    testWidgets('rows and the code fit: $locale $width x$scale',
        (tester) async {
      await open(
        tester,
        _BotsApi()
          ..truncated = true
          ..codes = <OpenServiceCode>[_openCode('svcenr_1', 'new-one')],
        locale: locale,
        size: Size(width, 3000),
        scale: scale,
      );
      for (final (id, label) in <(String, String)>[
        ('live', '@alerts'),
        ('held', '@paused'),
        ('gone', '@old-alerts'),
        ('code-svcenr_1', '@new-one'),
      ]) {
        final row = find.byKey(ValueKey<String>('bot-$id'));
        final text = tester.renderObject<RenderParagraph>(
          find.descendant(of: row, matching: find.text(label)),
        );
        // The room the name is given, whatever its own length.
        expect(
          text.constraints.maxWidth,
          greaterThanOrEqualTo(kMinRowTextWidth),
          reason: label,
        );
      }
      await tester.enterText(name, 'alerts2');
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(find.text(_code), findsOneWidget);
      await tester.tap(find.byKey(const Key('bot-code-done')));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('says to make the owner key first and that Revoke is not Retire',
      (tester) async {
    for (final (locale, words) in <(Locale, List<String>)>[
      (const Locale('en'), ['owner key', 'Revoke only', 'retiring']),
      (const Locale('sr'), ['власнички кључ', 'Опозив само', 'повлачење']),
      (
        const Locale.fromSubtags(languageCode: 'sr', scriptCode: 'Latn'),
        ['vlasnički ključ', 'Opoziv samo', 'povlačenje'],
      ),
    ]) {
      await open(tester, _BotsApi(), locale: locale);
      for (final word in words) {
        expect(find.textContaining(word), findsOneWidget, reason: '$locale');
      }
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('each Revoke button is read with its bot', (tester) async {
    await open(tester, _BotsApi());
    expect(find.bySemanticsLabel(l10n.botsRevokeNamed('alerts')), findsOne);
    expect(find.bySemanticsLabel(l10n.botsRevokeNamed('paused')), findsOne);
  });

  testWidgets('nothing is made when the password is not given', (tester) async {
    final api = _BotsApi()..needsReauth = true;
    final asked = await open(tester, api, password: false);
    await tester.enterText(name, 'alerts2');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(asked, hasLength(1));
    expect(api.created, hasLength(1), reason: 'refused, and not retried');
    expect(find.text(_code), findsNothing);
    expect(tester.widget<TextField>(name).controller!.text, 'alerts2');
  });

  testWidgets('a name the server would refuse is refused before any call',
      (tester) async {
    final api = _BotsApi();
    await open(tester, api);
    for (final bad in <String>['', 'ab', 'has space', 'ботови', 'a' * 33]) {
      await tester.enterText(name, bad);
      await tester.tap(create);
      await tester.pumpAndSettle();
      expect(find.text(l10n.connectUsernameInvalid), findsOneWidget);
    }
    expect(api.created, isEmpty);
  });

  testWidgets('a taken name is said under the field', (tester) async {
    final api = _BotsApi()
      ..createError = ApiException(409, '{"error":"username_taken"}');
    await open(tester, api);
    await tester.enterText(name, 'alerts');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text(l10n.botsNameTaken), findsOneWidget);
    expect(find.text(_code), findsNothing);
  });

  testWidgets('the screen stays open while a code is on its way',
      (tester) async {
    final api = _BotsApi()..holdCreate = Completer<void>();
    await open(tester, api);
    await tester.enterText(name, 'alerts2');
    await tester.tap(create);
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pump();
    api.holdCreate!.complete();
    await tester.pumpAndSettle();
    expect(find.text(_code), findsOneWidget);
  });

  testWidgets('lists bots with their state; only a live one can be revoked',
      (tester) async {
    await open(tester, _BotsApi());
    expect(find.text('@alerts'), findsOneWidget);
    expect(find.text('@old-alerts'), findsOneWidget);
    expect(find.text('REVOKED'), findsOneWidget);
    expect(find.text('SUSPENDED'), findsOneWidget);
    expect(find.textContaining(l10n.botsAddedByYou), findsOneWidget);
    expect(find.textContaining(l10n.botsAddedByOther), findsNWidgets(2));
    expect(revokeOf('live'), findsOneWidget);
    expect(revokeOf('held'), findsOneWidget);
    expect(revokeOf('gone'), findsNothing);
  });

  testWidgets('revokes the chosen bot after a confirm and the password',
      (tester) async {
    final api = _BotsApi()..needsReauth = true;
    final asked = await open(tester, api);

    await tester.tap(revokeOf('live'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.commonCancel));
    await tester.pumpAndSettle();
    expect(api.revoked, isEmpty);

    await tester.tap(revokeOf('live'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.botsRevoke));
    await tester.pumpAndSettle();
    expect(asked, hasLength(1));
    expect(api.revoked, <String>['live/dev_1', 'live/dev_1']);
    expect(api.tokens, <String>['token', 'token2']);
    expect(find.text('REVOKED'), findsNWidgets(2));
    expect(revokeOf('live'), findsNothing);
  });

  testWidgets('no password, no revoke', (tester) async {
    final api = _BotsApi()..needsReauth = true;
    await open(tester, api, password: false);
    await tester.tap(revokeOf('live'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.botsRevoke));
    await tester.pumpAndSettle();
    expect(api.revoked, hasLength(1), reason: 'refused, and not retried');
    expect(revokeOf('live'), findsOneWidget);
  });

  testWidgets('a revoked bot reads as revoked when the reload fails',
      (tester) async {
    final api = _BotsApi();
    await open(tester, api);
    api.failList = true;
    await tester.tap(revokeOf('live'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.botsRevoke));
    await tester.pumpAndSettle();
    expect(find.text(l10n.errorUnreachable), findsOneWidget);
    expect(find.text('REVOKED'), findsNWidgets(2));
    expect(revokeOf('live'), findsNothing);
  });

  testWidgets('a failed revoke is said and the bot stays live', (tester) async {
    final api = _BotsApi()
      ..revokeError = ApiException(403, '{"error":"forbidden"}');
    await open(tester, api);
    await tester.tap(revokeOf('live'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.botsRevoke));
    await tester.pumpAndSettle();
    expect(find.byType(SnackBar), findsOneWidget);
    expect(revokeOf('live'), findsOneWidget);
  });

  Finder cancelOf(String id) =>
      find.byKey(ValueKey<String>('bot-code-cancel-$id'));

  testWidgets('an unused code is listed and cancelled after the password',
      (tester) async {
    final api = _BotsApi()
      ..needsReauth = true
      ..codes = <OpenServiceCode>[
        _openCode('svcenr_1', 'leaked'),
        _openCode('svcenr_2', 'kept'),
      ];
    final asked = await open(tester, api);
    expect(find.text(l10n.botsOpenCodes.toUpperCase()), findsOneWidget);
    expect(find.text('@leaked'), findsOneWidget);

    // Backing out leaves it alone; the button says so without a second
    // "Cancel".
    await tester.tap(cancelOf('svcenr_1'));
    await tester.pumpAndSettle();
    expect(
      find.text(l10n.botsCancelCodeMessage('leaked')),
      findsOneWidget,
    );
    await tester.tap(find.text(l10n.botsKeepCode));
    await tester.pumpAndSettle();
    expect(api.cancelled, isEmpty);

    // A failed reload does not bring it back.
    await tester.tap(cancelOf('svcenr_1'));
    await tester.pumpAndSettle();
    api.failList = true;
    await tester.tap(find.widgetWithText(FilledButton, l10n.botsCancelCode));
    await tester.pumpAndSettle();
    expect(asked, hasLength(1));
    expect(api.cancelled, <String>['svcenr_1', 'svcenr_1']);
    expect(find.text('@leaked'), findsNothing);
    expect(find.text('@kept'), findsOneWidget);
  });

  testWidgets('a code used meanwhile is said, and its bot appears',
      (tester) async {
    final api = _BotsApi()
      ..codes = <OpenServiceCode>[_openCode('svcenr_1', 'leaked')]
      ..cancelError = ApiException(404, '{"error":"not_found"}');
    await open(tester, api);
    await tester.tap(cancelOf('svcenr_1'));
    await tester.pumpAndSettle();
    api
      ..codes = <OpenServiceCode>[]
      ..bots = <ServiceAccount>[_bot('new', 'leaked', device: 'dev_9')];
    await tester.tap(find.widgetWithText(FilledButton, l10n.botsCancelCode));
    await tester.pumpAndSettle();
    expect(find.text(l10n.botsCodeGone), findsOneWidget);
    expect(revokeOf('new'), findsOneWidget);
  });

  testWidgets('a lost code shows up to be cancelled', (tester) async {
    final api = _BotsApi()..createError = const ServiceCodeLostException();
    await open(tester, api);
    api.codes = <OpenServiceCode>[_openCode('svcenr_1', 'alerts2')];
    await tester.enterText(name, 'alerts2');
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text(l10n.botsCreateUnsure('alerts2')), findsOneWidget);
    expect(cancelOf('svcenr_1'), findsOneWidget);
  });

  testWidgets('a list the server cut is said', (tester) async {
    await open(tester, _BotsApi()..truncated = true);
    expect(find.text(l10n.botsListCut), findsOneWidget);
  });

  testWidgets('a bot stopped with its owner does not read as working',
      (tester) async {
    final api = _BotsApi()
      ..bots = <ServiceAccount>[
        _bot('held', 'alerts', device: 'dev_1', ownerSuspended: true),
      ];
    await open(tester, api);
    expect(
      find.text(l10n.botsOwnerStoppedPill.toUpperCase()),
      findsOneWidget,
    );
    // It can still be revoked for good.
    expect(revokeOf('held'), findsOneWidget);
    expect(find.text(l10n.botsListCut), findsNothing);
  });

  testWidgets('a failed load is not an empty list', (tester) async {
    final api = _BotsApi()..failList = true;
    await open(tester, api);
    expect(find.text(l10n.errorUnreachable), findsOneWidget);
    expect(find.text(l10n.botsEmptyTitle), findsNothing);
    api
      ..failList = false
      ..bots = <ServiceAccount>[];
    await tester.tap(find.text(l10n.commonRetry));
    await tester.pumpAndSettle();
    expect(find.text(l10n.errorUnreachable), findsNothing);
    expect(find.text(l10n.botsEmptyTitle), findsOneWidget);
  });

  test('a row without its devices is refused, not read as revoked', () {
    expect(
      () => ServiceAccount.fromJson(<String, Object?>{
        'id': 'a',
        'username': 'b',
        'owner_account_id': 'c',
        'status': 'active',
      }),
      throwsA(isA<TypeError>()),
    );
  });

  for (final (role, shown) in <(String, bool)>[
    ('owner', true),
    ('admin', true),
    ('moderator', false),
    ('member', false),
  ]) {
    testWidgets('settings: Bots for $role: $shown, password first',
        (tester) async {
      tester.view.physicalSize = const Size(1200, 12000);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      final state = _state(_BotsApi(), role: role);
      addTearDown(state.dispose);
      await tester.pumpWidget(_app(SettingsScreen(state: state)));
      await tester.pumpAndSettle();
      final tile = find.text(l10n.settingsBots);
      expect(tile, shown ? findsOneWidget : findsNothing);
      if (!shown) return;
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.text(l10n.settingsReauthTitle), findsOneWidget);
      expect(find.byType(ServiceAccountsScreen), findsNothing);
      await tester.tap(find.text(l10n.commonCancel));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceAccountsScreen), findsNothing);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'password');
      await tester.tap(find.text(l10n.commonContinue));
      await tester.pumpAndSettle();
      expect(find.byType(ServiceAccountsScreen), findsOneWidget);
    });
  }
}
