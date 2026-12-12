import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/client_config.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/features/auth/connect_screen.dart';
import 'package:private_messenger/l10n/l10n.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';
import 'package:private_messenger/ui/app_shell.dart';
import 'package:private_messenger/ui/theme.dart';
import 'package:private_messenger/ui/tokens.dart';
import 'package:private_messenger/ui/widgets/demo_banner.dart';
import 'package:private_messenger/ui/widgets/empty_state.dart';
import 'package:private_messenger/ui/widgets/section_header.dart';
import 'package:private_messenger/ui/widgets/status_pill.dart';
import 'package:private_messenger/ui/widgets/veritra_mark.dart';

import 'test_crypto_service.dart';

void main() {
  test('tabs keep their word from 320dp up to text scale 1.3 (U11)', () {
    expect(shouldShowFloatingNavLabels(width: 319, textScale: 1), isFalse);
    expect(shouldShowFloatingNavLabels(width: 320, textScale: 1), isTrue);
    expect(shouldShowFloatingNavLabels(width: 320, textScale: 1.3), isTrue);
    expect(shouldShowFloatingNavLabels(width: 500, textScale: 1.31), isFalse);
  });

  testWidgets('the demo banner clears when the workspace opens',
      (tester) async {
    final state = AppState(
      apiClientFactory: (_) => ApiClient(baseUrl: 'https://localhost:8080'),
      cryptoService: TestOnlyCryptoService(),
      localStore: MemoryLocalStore(),
      syncServiceFactory: (_, __) => _TestSyncService(),
      config: const ClientConfig(demo: true),
    )..lifecycle = SessionLifecycle.initializing;
    addTearDown(state.dispose);

    Widget surface() => MaterialApp(home: AppShell(state: state));
    await tester.pumpWidget(surface());
    expect(find.byType(DemoBanner), findsOneWidget);

    state
      ..lifecycle = SessionLifecycle.ready
      ..session = const Session(
        baseUrl: 'https://localhost:8080',
        token: 'owner-token',
        accountId: 'acct_owner',
        deviceId: 'dev_owner',
        username: 'owner',
      )
      ..conversationsLoaded = true;
    await tester.pumpWidget(surface());
    expect(find.byType(DemoBanner), findsNothing);
    expect(find.byType(EmptyState), findsOneWidget);
  });

  testWidgets('empty states place the icon beside a wrapping heading', (
    tester,
  ) async {
    const title = 'No conversations yet';
    await tester.pumpWidget(
      MaterialApp(
        home: const Scaffold(
          body: Center(
            child: SizedBox(
              width: 280,
              child: EmptyState(
                icon: Icons.forum_outlined,
                title: title,
                message: 'Start a chat.',
              ),
            ),
          ),
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: const TextScaler.linear(2.5),
          ),
          child: child!,
        ),
      ),
    );

    final mark = tester.getRect(find.byType(VeritraMark));
    final icon = tester.getRect(find.byIcon(Icons.forum_outlined));
    final heading = tester.getRect(find.text(title));
    expect(mark.bottom, lessThan(icon.top));
    expect(icon.right, lessThan(heading.left));
    expect(icon.center.dy, closeTo(heading.center.dy, 0.1));
    expect(tester.takeException(), isNull);
  });

  testWidgets('tabs show their word at 320dp and text scale 1.3 (U11)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final state = AppState(
      apiClientFactory: (_) => ApiClient(baseUrl: 'https://localhost:8080'),
      cryptoService: TestOnlyCryptoService(),
      localStore: MemoryLocalStore(),
      syncServiceFactory: (_, __) => _TestSyncService(),
    )
      ..lifecycle = SessionLifecycle.ready
      ..session = const Session(
        baseUrl: 'https://localhost:8080',
        token: 'owner-token',
        accountId: 'acct_owner',
        deviceId: 'dev_owner',
        username: 'owner',
      );
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: veritraLightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: const TextScaler.linear(1.3)),
          child: child!,
        ),
        home: AppShell(state: state),
      ),
    );
    await tester.pump();

    expect(tester.takeException(), isNull);
    for (final word in <String>['Chats', 'Communities', 'Settings']) {
      final label = find.descendant(
        of: find.byType(FittedBox),
        matching: find.text(word),
      );
      expect(label, findsOneWidget, reason: '$word should show as a tab word');
      final paragraph = tester.renderObject<RenderParagraph>(
        find.descendant(of: label, matching: find.byType(RichText)),
      );
      expect(paragraph.didExceedMaxLines, isFalse, reason: word);
    }
  });

  testWidgets('a tab with unread messages says so to a screen reader', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    final state = AppState(
      apiClientFactory: (_) => ApiClient(baseUrl: 'https://localhost:8080'),
      cryptoService: TestOnlyCryptoService(),
      localStore: MemoryLocalStore(),
      syncServiceFactory: (_, __) => _TestSyncService(),
    )
      ..lifecycle = SessionLifecycle.ready
      ..session = const Session(
        baseUrl: 'https://localhost:8080',
        token: 'owner-token',
        accountId: 'acct_owner',
        deviceId: 'dev_owner',
        username: 'owner',
      )
      ..conversations = <Conversation>[
        Conversation(
          id: 'conv_channel',
          kind: 'community_channel',
          channelId: 'chan_1',
          unreadCount: 2,
        ),
      ];
    addTearDown(state.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: veritraLightTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: AppShell(state: state),
      ),
    );
    await tester.pump();

    expect(find.bySemanticsLabel(RegExp('Unread messages')), findsOneWidget);
    semantics.dispose();
  });

  test('the micro type remains readable at the accessibility floor', () {
    expect(BoneType.micro.fontSize, 12.5);
  });

  testWidgets('shared headings and pills expose stable semantic labels', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    await tester.pumpWidget(
      MaterialApp(
        theme: veritraLightTheme(),
        home: const Column(
          children: <Widget>[
            SectionHeader('Notifications'),
            StatusPill(label: '1d', semanticsLabel: 'Expires after 1 day'),
          ],
        ),
      ),
    );

    expect(find.bySemanticsLabel('NOTIFICATIONS'), findsWidgets);
    expect(find.bySemanticsLabel('Expires after 1 day'), findsWidgets);
    semantics.dispose();
  });

  testWidgets('connect fields expose labels independent of their hints', (
    tester,
  ) async {
    final semantics = tester.ensureSemantics();
    // ConnectScreen's form is a lazy ListView. On the default 800x600 test
    // surface the credential fields fall below the fold and are never built,
    // so give the test enough height to lay the whole form out.
    tester.view.physicalSize = const Size(1200, 3000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    final state = AppState(
      apiClientFactory: (_) => ApiClient(baseUrl: 'https://chat.example.org'),
      cryptoService: TestOnlyCryptoService(),
      localStore: MemoryLocalStore(),
      syncServiceFactory: (_, __) => _TestSyncService(),
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: veritraLightTheme(),
        home: ConnectScreen(state: state),
      ),
    );
    // U20: the form opens behind "I already have an account".
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey<String>('welcome-account')));
    await tester.pumpAndSettle();
    await tester.tap(
      find.byKey(const ValueKey<String>('welcome-signed-in-before')),
    );
    await tester.pumpAndSettle();

    expect(find.bySemanticsLabel(RegExp('Username')), findsWidgets);
    expect(find.bySemanticsLabel(RegExp('Password')), findsWidgets);
    semantics.dispose();
    state.dispose();
  });

  testWidgets('shared text surfaces build at 320dp and 200 percent text', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const column = Key('surfaces');
    await tester.pumpWidget(
      MaterialApp(
        theme: veritraLightTheme(),
        home: Builder(
          // Only the text scale is overridden; the size comes from the view.
          builder: (context) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(2.0)),
            child: const Column(
              key: column,
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                SectionHeader('A very long settings section'),
                StatusPill(label: 'Verified device'),
              ],
            ),
          ),
        ),
      ),
    );

    expect(tester.getSize(find.byKey(column)).width, 320);
    expect(
      MediaQuery.of(
        tester.element(find.byType(SectionHeader)),
      ).textScaler.scale(10),
      20,
    );
    expect(tester.takeException(), isNull);
  });
}

class _TestSyncService implements SyncService {
  final _events = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get events => _events.stream;

  @override
  Future<void> connect() async {}

  @override
  Future<void> dispose() async {
    _events.close();
  }
}
