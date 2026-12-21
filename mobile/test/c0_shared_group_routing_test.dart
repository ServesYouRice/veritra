import 'dart:async';
import 'dart:io';
import 'package:private_messenger/core/link_preview_service.dart';
import 'package:private_messenger/crypto/link_preview.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:private_messenger/crypto/attachment_crypto.dart';
import 'package:private_messenger/crypto/native_crypto_bindings.dart';
import 'package:flutter/semantics.dart' show SemanticsAction;
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/composer_drafts.dart';
import 'package:private_messenger/features/chat/chat_screen.dart';
import 'package:private_messenger/l10n/l10n.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/crypto/app_payload.dart';
import 'package:private_messenger/crypto/crypto_service.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';

const _owner = Session(
  baseUrl: 'https://example.test',
  token: 'token',
  accountId: 'alice',
  deviceId: 'dev',
);
const _elsewhere = Session(
  baseUrl: 'https://example.test',
  token: 'other-token',
  accountId: 'bob',
  deviceId: 'other',
);

Channel _channel(String id, String kind, {int generation = 1}) => Channel(
      id: id,
      communityId: 'comm',
      name: id,
      kind: kind,
      conversationId: kind == 'private' ? 'private_conv' : 'shared',
      layoutGeneration: generation,
    );

AppState _state(_Mls crypto) {
  final state = AppState(
    apiClientFactory: (_) => _Api(),
    syncServiceFactory: (_, __) => _QuietSync(),
    localStore: MemoryLocalStore(),
    cryptoService: crypto,
  );
  state.session = _owner;
  state.api = _Api();
  state.conversations = [
    Conversation(
      id: 'shared',
      kind: 'community_shared',
      communityId: 'comm',
      createdBy: 'alice',
    ),
    Conversation(id: 'group', kind: 'group', createdBy: 'alice'),
  ];
  state.channelsByCommunity = {
    'comm': [
      _channel('chan_a', 'open'),
      _channel('chan_b', 'announcement'),
      _channel('chan_p', 'private'),
    ],
  };
  // Stop each send at the encrypt call: the test looks at what reached it.
  crypto.afterEncrypt = () => state.session = _elsewhere;
  return state;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('a send waiting on its link preview', () {
    test('keeps the channel it was sent from', () async {
      final crypto = _Mls();
      final state = _state(crypto);
      addTearDown(state.dispose);
      final previews = _Previews();
      state.linkPreviews = previews;
      state.channelsByCommunity = {
        'comm': [_channel('chan_a', 'open'), _channel('chan_b', 'open')]
      };
      state.selectChannel('shared', 'chan_a');
      final sent = state.sendMessageTo('shared', 'see https://github.com/a/b');
      expect(previews.texts, hasLength(1));
      state.selectChannel('shared', 'chan_b');
      previews.gate.complete(null);
      await sent;
      expect(crypto.routed, [('shared', 'chan_a', 1)]);
    });

    test('a reply keeps the channel it was sent from', () async {
      final crypto = _Mls();
      final state = _state(crypto);
      addTearDown(state.dispose);
      final previews = _Previews();
      state.linkPreviews = previews;
      state.channelsByCommunity = {
        'comm': [_channel('chan_a', 'open'), _channel('chan_b', 'open')]
      };
      state.selectChannel('shared', 'chan_a');
      final sent = state.replyTo('shared', 'k', 'see https://github.com/a/b');
      state.selectChannel('shared', 'chan_b');
      previews.gate.complete(null);
      await sent;
      expect(crypto.routed, [('shared', 'chan_a', 1)]);
    });

    test('is refused, keeping the draft, when the layout changed', () async {
      final crypto = _Mls();
      final state = _state(crypto);
      addTearDown(state.dispose);
      final previews = _Previews();
      state.linkPreviews = previews;
      state.channelsByCommunity = {
        'comm': [_channel('chan_a', 'open')]
      };
      state.selectChannel('shared', 'chan_a');
      final sent = state.sendMessageTo('shared', 'see https://github.com/a/b');
      state.channelsByCommunity = {
        'comm': [_channel('chan_a', 'open', generation: 2)]
      };
      previews.gate.complete(null);
      expect(await sent, isFalse);
      expect(crypto.routed, isEmpty);
      expect(state.errorFor(Ops.send), contains('channel changed'));
    });
  });

  test('posting rights are checked again when a waiting send is queued',
      () async {
    final crypto = _Mls();
    final state = _state(crypto);
    addTearDown(state.dispose);
    // Alice is a plain member here, so a restricted channel refuses her.
    state.conversations = [
      Conversation(
        id: 'shared',
        kind: 'community_shared',
        communityId: 'comm',
        createdBy: 'carol',
      ),
    ];
    state.channelsByCommunity = {
      'comm': [_channel('chan_a', 'open')]
    };
    crypto.afterEncrypt = () => state.channelsByCommunity = {
          'comm': [_channel('chan_a', 'announcement')]
        };
    state.selectChannel('shared', 'chan_a');
    final first = state.sendMessageTo('shared', 'one');
    final second = state.sendMessageTo('shared', 'two');
    expect(await first, isTrue);
    expect(await second, isFalse);
    expect(crypto.routed, [('shared', 'chan_a', 1)]);
    expect(state.errorFor(Ops.send), 'Only admins can post');
  });

  test('a refused send speaks the app\'s language', () async {
    final sr = lookupAppLocalizations(const Locale('sr'));
    final crypto = _Mls();
    final state = _state(crypto)..l10n = sr;
    addTearDown(state.dispose);
    state.conversations = [
      Conversation(
        id: 'shared',
        kind: 'community_shared',
        communityId: 'comm',
        createdBy: 'carol',
      ),
    ];
    state.channelsByCommunity = {
      'comm': [_channel('chan_b', 'announcement')]
    };
    state.selectChannel('shared', 'chan_b');
    expect(await state.sendMessageTo('shared', 'news'), isFalse);
    expect(state.errorFor(Ops.send), sr.chatPostingRestricted);

    state.channelsByCommunity = {
      'comm': [_channel('chan_a', 'open')]
    };
    state.selectChannel('shared', 'chan_gone');
    expect(await state.sendMessageTo('shared', 'hello'), isFalse);
    expect(state.errorFor(Ops.send), sr.chatChannelChanged);
  });

  group('drafts per channel', () {
    AppState twoChannels() {
      final state = _state(_Mls());
      state.channelsByCommunity = {
        'comm': [_channel('chan_a', 'open'), _channel('chan_b', 'open')]
      };
      state.selectChannel('shared', 'chan_a');
      return state;
    }

    Widget chat(
      AppState state, {
      double textScale = 1,
      ThemeMode themeMode = ThemeMode.light,
    }) =>
        MaterialApp(
          theme: ThemeData.light(),
          darkTheme: ThemeData.dark(),
          themeMode: themeMode,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(textScale)),
              child: ChatScreen(state: state, conversationId: 'shared'),
            ),
          ),
        );

    /// A narrow phone. At 200% text a chat needs about 680 dp of height
    /// before these lines are added (a separate fault); 800 dp has room.
    void phone(WidgetTester tester) {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
    }

    testWidgets('a draft stays in its own channel', (tester) async {
      final state = twoChannels();
      addTearDown(state.dispose);
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextField).last, 'local draft for first channel');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      state.selectChannel('shared', 'chan_b');
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      final inB = find.text('local draft for first channel').evaluate().length;
      // Back in A, its draft is there again.
      await tester.pumpWidget(const SizedBox());
      state.selectChannel('shared', 'chan_a');
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      final inA = find.text('local draft for first channel').evaluate().length;
      await tester.pumpWidget(const SizedBox());
      expect(inB, 0);
      expect(inA, 1);
    });

    testWidgets('changing channel with the chat open swaps the draft',
        (tester) async {
      final state = twoChannels();
      addTearDown(state.dispose);
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'only for A');
      state.selectChannel('shared', 'chan_b');
      await tester.pumpAndSettle();
      final inB = find.text('only for A').evaluate().length;
      state.selectChannel('shared', 'chan_a');
      await tester.pumpAndSettle();
      final inA = find.text('only for A').evaluate().length;
      await tester.pumpWidget(const SizedBox());
      expect(inB, 0);
      expect(inA, 1);
    });

    testWidgets('files waiting in one channel never wait in another',
        (tester) async {
      final crypto = _Mls();
      final state = AppState(
        apiClientFactory: (_) => _Api(),
        syncServiceFactory: (_, __) => _QuietSync(),
        localStore: MemoryLocalStore(),
        cryptoService: crypto,
        attachmentService: AttachmentCryptoService(_NoBindings()),
      )
        ..session = _owner
        ..api = _Api()
        ..conversations = [
          Conversation(
            id: 'shared',
            kind: 'community_shared',
            communityId: 'comm',
            createdBy: 'alice',
          ),
        ]
        ..channelsByCommunity = {
          'comm': [_channel('chan_a', 'open'), _channel('chan_b', 'open')]
        };
      addTearDown(state.dispose);
      // Pasting files into the composer is a desktop feature.
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      state.selectChannel('shared', 'chan_a');
      final dir = Directory.systemTemp.createTempSync('c0_tray_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/report-for-a.txt')..writeAsStringSync('a');
      const pasteboard = MethodChannel('pasteboard');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(pasteboard,
          (call) async => call.method == 'files' ? <String>[file.path] : null);
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(pasteboard, null));
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      final field = tester.element(find.byType(EditableText).last);
      await tester.runAsync(() async {
        Actions.invoke(
            field, const PasteTextIntent(SelectionChangedCause.keyboard));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      expect(find.textContaining('report-for-a'), findsOneWidget);

      state.selectChannel('shared', 'chan_b');
      await tester.pump();
      final inB = find.textContaining('report-for-a').evaluate().length;
      state.selectChannel('shared', 'chan_a');
      await tester.pump();
      final backInA = find.textContaining('report-for-a').evaluate().length;
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
      expect(inB, 0);
      expect(backInA, 1);
    });

    testWidgets(
        'second review: a paste still being read when the channel changes '
        'lands in the channel it was made in', (tester) async {
      final crypto = _Mls();
      final state = AppState(
        apiClientFactory: (_) => _Api(),
        syncServiceFactory: (_, __) => _QuietSync(),
        localStore: MemoryLocalStore(),
        cryptoService: crypto,
        attachmentService: AttachmentCryptoService(_NoBindings()),
      )
        ..session = _owner
        ..api = _Api()
        ..conversations = [
          Conversation(
            id: 'shared',
            kind: 'community_shared',
            communityId: 'comm',
            createdBy: 'alice',
          ),
        ]
        ..channelsByCommunity = {
          'comm': [_channel('chan_a', 'open'), _channel('chan_b', 'open')]
        };
      addTearDown(state.dispose);
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      state.selectChannel('shared', 'chan_a');
      final dir = Directory.systemTemp.createTempSync('c0_tray_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final file = File('${dir.path}/slow-for-a.txt')..writeAsStringSync('a');
      final release = Completer<void>();
      const pasteboard = MethodChannel('pasteboard');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(pasteboard,
          (call) async {
        if (call.method != 'files') return null;
        await release.future;
        return <String>[file.path];
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(pasteboard, null));
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      final field = tester.element(find.byType(EditableText).last);
      await tester.runAsync(() async {
        Actions.invoke(
            field, const PasteTextIntent(SelectionChangedCause.keyboard));
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      // The channel changes while the clipboard is still being read.
      state.selectChannel('shared', 'chan_b');
      await tester.pump();
      await tester.runAsync(() async {
        release.complete();
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await tester.pump();
      final inB = find.textContaining('slow-for-a').evaluate().length;
      state.selectChannel('shared', 'chan_a');
      await tester.pump();
      final inA = find.textContaining('slow-for-a').evaluate().length;
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
      expect(inB, 0);
      expect(inA, 1);
    });

    testWidgets(
        'a voice note still being finished when the channel changes lands in '
        'the channel it was recorded in', (tester) async {
      final state = AppState(
        apiClientFactory: (_) => _Api(),
        syncServiceFactory: (_, __) => _QuietSync(),
        localStore: MemoryLocalStore(),
        cryptoService: _Mls(),
        attachmentService: AttachmentCryptoService(_NoBindings()),
      )
        ..session = _owner
        ..api = _Api()
        ..conversations = [
          Conversation(
            id: 'shared',
            kind: 'community_shared',
            communityId: 'comm',
            createdBy: 'alice',
          ),
        ]
        ..channelsByCommunity = {
          'comm': [_channel('chan_a', 'open'), _channel('chan_b', 'open')]
        };
      addTearDown(state.dispose);
      state.selectChannel('shared', 'chan_a');
      final dir = Directory.systemTemp.createTempSync('c0_voice_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final messenger = tester.binding.defaultBinaryMessenger;
      const paths = MethodChannel('plugins.flutter.io/path_provider');
      messenger.setMockMethodCallHandler(paths, (_) async => dir.path);
      addTearDown(() => messenger.setMockMethodCallHandler(paths, null));
      // The microphone: a recorder that takes its time to finish the file.
      const recorder = MethodChannel('com.llfbandit.record/messages');
      final stopping = Completer<void>();
      final release = Completer<void>();
      String? recording;
      messenger.setMockMethodCallHandler(recorder, (call) async {
        final arguments = call.arguments as Map<Object?, Object?>;
        switch (call.method) {
          case 'create':
            messenger.setMockStreamHandler(
              EventChannel(
                'com.llfbandit.record/events/${arguments['recorderId']}',
              ),
              MockStreamHandler.inline(onListen: (_, __) {}),
            );
          case 'hasPermission' || 'isEncoderSupported':
            return true;
          case 'start':
            recording = arguments['path']! as String;
            File(recording!).writeAsBytesSync(const [1, 2, 3]);
          case 'stop':
            stopping.complete();
            await release.future;
            return recording;
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(recorder, null));
      Future<void> settle(bool Function() done) async {
        for (var i = 0; i < 100 && !done(); i++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump();
        }
        expect(done(), isTrue);
      }

      final voiceNote = find.textContaining(RegExp(r'^voice-\d'));
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('composer-mic')));
      final stop = find.byTooltip(englishL10n.voiceNoteStop);
      await settle(() => stop.evaluate().isNotEmpty);
      await tester.tap(stop);
      await settle(() => stopping.isCompleted);
      // The channel changes while the recorder is still finishing the file.
      state.selectChannel('shared', 'chan_b');
      await tester.pump();
      expect(voiceNote, findsNothing);
      release.complete();
      // The finished file is renamed, read and put on a tray: a few steps,
      // each waiting for the disk.
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)));
        await tester.pump();
      }
      final inB = voiceNote.evaluate().length;
      state.selectChannel('shared', 'chan_a');
      await tester.pump();
      final inA = voiceNote.evaluate().length;
      await tester.pumpWidget(const SizedBox());
      expect(inB, 0);
      expect(inA, 1);
    });

    testWidgets('an old draft cannot be moved where posting is restricted',
        (tester) async {
      phone(tester);
      final state = _state(_Mls());
      addTearDown(state.dispose);
      // Alice is a plain member, and chan_b is an announcement channel.
      state.conversations = [
        Conversation(
          id: 'shared',
          kind: 'community_shared',
          communityId: 'comm',
          createdBy: 'carol',
        ),
      ];
      state.channelsByCommunity = {
        'comm': [_channel('chan_b', 'announcement')]
      };
      state.selectChannel('shared', 'chan_b');
      state.composerDrafts.setText('shared', 'typed before channels');
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat-unsent-draft')), findsOneWidget);
      expect(find.byTooltip('Use here'), findsNothing);
      expect(state.composerDrafts.textFor('shared'), 'typed before channels');
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('a channel draft stays while the group is briefly unknown',
        (tester) async {
      final state = twoChannels();
      addTearDown(state.dispose);
      state.composerDrafts.setText('shared', 'group-wide text');
      await tester.pumpWidget(chat(state));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'only for A');
      // A refresh that drops the group for a moment.
      final all = state.conversations;
      state.conversations = const [];
      state.selectChannel('shared', 'chan_b');
      state.selectChannel('shared', 'chan_a');
      await tester.pump();
      final field = find.byType(TextField).last;
      expect(tester.widget<TextField>(field).controller!.text, 'only for A');
      state.conversations = all;
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
      expect(state.composerDrafts.textFor('shared'), 'group-wide text');
    });

    for (final mode in [ThemeMode.light, ThemeMode.dark]) {
      testWidgets('the channel is named above the composer ($mode)',
          (tester) async {
        phone(tester);
        final state = twoChannels();
        addTearDown(state.dispose);
        await tester.pumpWidget(chat(state, textScale: 2, themeMode: mode));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('chat-channel-line')), findsOneWidget);
        expect(find.textContaining('Posting in #'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      });
    }

    testWidgets('no channel line outside a shared group', (tester) async {
      final state = twoChannels();
      addTearDown(state.dispose);
      await tester.pumpWidget(MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: ChatScreen(state: state, conversationId: 'group'),
      ));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('chat-channel-line')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('an old group-wide draft waits in a tray, not in a channel',
        (tester) async {
      phone(tester);
      final state = twoChannels();
      addTearDown(state.dispose);
      state.composerDrafts.setText('shared', 'typed before channels');
      await tester.pumpWidget(chat(state, textScale: 2));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final field = find.byType(TextField).last;
      expect(tester.widget<TextField>(field).controller!.text, isEmpty);
      expect(find.byKey(const Key('chat-unsent-draft')), findsOneWidget);
      final semantics = tester.ensureSemantics();
      await tester.pump();
      // A screen reader announces each button by its tooltip.
      for (final name in ['Use here', 'Discard']) {
        final node = tester.getSemantics(find.byTooltip(name));
        expect(node.tooltip, name);
        expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
      }
      semantics.dispose();
      await tester.tap(find.byTooltip('Use here'));
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(field).controller!.text,
          'typed before channels');
      expect(find.byKey(const Key('chat-unsent-draft')), findsNothing);
      expect(state.composerDrafts.textFor('shared'), isEmpty);
      expect(state.composerDrafts.textFor(draftKeyFor('shared', 'chan_a')),
          'typed before channels');
      // Lets the debounced draft save run.
      await tester.pump(const Duration(seconds: 1));
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('models', () {
    test('a community with the shared layout names its group', () {
      final shared = Community.fromJson(<String, Object?>{
        'id': 'comm',
        'name': 'Club',
        'layout_version': 1,
        'layout_generation': 1,
        'shared_conversation_id': 'conv_shared',
      });
      expect(shared.sharedConversationId, 'conv_shared');
      final legacy = Community.fromJson(<String, Object?>{
        'id': 'c',
        'name': 'Old',
      });
      expect(legacy.sharedConversationId, isNull);
    });

    test('a routed channel carries its group and generation', () {
      final routed = Channel.fromJson(<String, Object?>{
        'id': 'chan',
        'community_id': 'comm',
        'name': 'general',
        'kind': 'open',
        'conversation_id': 'conv_shared',
        'layout_version': 1,
        'layout_generation': 2,
      });
      expect(routed.isRouted, isTrue);
      expect(routed.conversationId, 'conv_shared');
      expect(routed.layoutGeneration, 2);
      final legacy = Channel.fromJson(<String, Object?>{
        'id': 'chan',
        'community_id': 'comm',
        'name': 'general',
        'kind': 'private',
      });
      expect(legacy.isRouted, isFalse);
    });

    test('the shared group reads as a channel conversation', () {
      final shared = Conversation(
        id: 'c',
        kind: 'community_shared',
        createdBy: 'a',
      );
      expect(shared.isCommunityShared, isTrue);
      expect(shared.isChannel, isTrue);
      final legacy = Conversation(
        id: 'c',
        kind: 'community_channel',
        createdBy: 'a',
      );
      expect(legacy.isCommunityShared, isFalse);
      expect(legacy.isChannel, isTrue);
    });
  });

  test(
    'C7 hands over the shared group\'s routed channels, never a private one',
    () {
      final state = _state(_Mls());
      expect(state.c7Channels('shared'), ['chan_a', 'chan_b']);
      expect(state.c7Channels('private_conv'), isEmpty);
      expect(state.c7Channels('group'), isEmpty);
    },
  );

  group('sending into a shared group', () {
    test('nothing is sent until a channel is chosen', () async {
      final crypto = _Mls();
      final state = _state(crypto);
      addTearDown(state.dispose);
      expect(await state.sendMessageTo('shared', 'hello'), false);
      expect(crypto.routed, isEmpty);
      expect(crypto.plain, isEmpty);
    });

    test('a post names the chosen channel and the layout generation', () async {
      final crypto = _Mls();
      final state = _state(crypto);
      addTearDown(state.dispose);
      state.selectChannel('shared', 'chan_a');
      await state.sendMessageTo('shared', 'hello');
      expect(
        crypto.plain,
        isEmpty,
        reason: 'a shared group never uses the channel-less call',
      );
      expect(crypto.routed, [('shared', 'chan_a', 1)]);
    });

    test('an announcement channel is posted to the same group', () async {
      final crypto = _Mls();
      final state = _state(crypto);
      addTearDown(state.dispose);
      state.channelsByCommunity = {
        'comm': [_channel('chan_b', 'announcement', generation: 3)],
      };
      state.selectChannel('shared', 'chan_b');
      await state.sendMessageTo('shared', 'news');
      expect(crypto.routed, [('shared', 'chan_b', 3)]);
    });

    test(
      'a private or unknown channel is never posted to through the group',
      () async {
        final crypto = _Mls();
        final state = _state(crypto);
        addTearDown(state.dispose);
        for (final channel in ['chan_p', 'chan_missing']) {
          state.selectChannel('shared', channel);
          expect(await state.sendMessageTo('shared', 'hello'), false);
        }
        expect(crypto.routed, isEmpty);
        expect(crypto.plain, isEmpty);
      },
    );

    test(
      'leaving for another channel does not redirect a send already made',
      () async {
        final crypto = _Mls();
        final state = _state(crypto);
        addTearDown(state.dispose);
        state.selectChannel('shared', 'chan_a');
        final sent = state.sendMessageTo('shared', 'hello');
        state.selectChannel('shared', 'chan_b');
        await sent;
        expect(crypto.routed, [('shared', 'chan_a', 1)]);
      },
    );

    test('other conversations keep the channel-less call', () async {
      final crypto = _Mls();
      final state = _state(crypto);
      addTearDown(state.dispose);
      await state.sendMessageTo('group', 'hello');
      expect(crypto.plain, ['group']);
      expect(crypto.routed, isEmpty);
    });
  });

  group('showing a channel', () {
    ReceivedMessageEnvelope post(String id, String? channel) =>
        ReceivedMessageEnvelope(
          id: id,
          conversationId: 'shared',
          senderAccountId: 'bob',
          senderDeviceId: 'other',
          idempotencyKey: id,
          ciphertext: const <int>[],
          cryptoProtocol: 'mls10-openmls-v1',
          createdAt: DateTime.utc(2026, 1, 1),
          cryptoMetadata: <String, Object?>{
            if (channel != null) 'channel_id': channel,
          },
        );

    test('the timeline lists only the selected channel', () {
      final state = _state(_Mls());
      addTearDown(state.dispose);
      state.messagesByConversation = {
        'shared': [
          post('m1', 'chan_a'),
          post('m2', 'chan_b'),
          post('m3', null),
        ],
      };
      expect(
        state.timelineFor('shared').map((e) => e.id),
        unorderedEquals(['m1', 'm2', 'm3']),
      );
      state.selectChannel('shared', 'chan_a');
      expect(state.timelineFor('shared').map((e) => e.id), ['m1']);
      state.selectChannel('shared', 'chan_b');
      expect(state.timelineFor('shared').map((e) => e.id), ['m2']);
    });

    test('a pending post shows only in its own channel', () {
      final state = _state(_Mls());
      addTearDown(state.dispose);
      MessageEnvelope pending(String key, String channel) => MessageEnvelope(
            conversationId: 'shared',
            idempotencyKey: key,
            ciphertext: const <int>[1],
            cryptoProtocol: 'mls10-openmls-v1',
            cryptoMetadata: <String, Object?>{'channel_id': channel},
          );
      state.pendingOutbox = [pending('k1', 'chan_a'), pending('k2', 'chan_b')];
      state.selectChannel('shared', 'chan_b');
      expect(state.pendingFor('shared').map((e) => e.idempotencyKey), ['k2']);
    });
  });
}

class _Api extends ApiClient {
  _Api() : super(baseUrl: 'https://example.test');
  @override
  Future<void> sendEnvelope(String token, MessageEnvelope envelope) async {}
}

class _Mls implements MlsConversationCryptoService, ChannelRoutedCryptoService {
  final List<String> plain = [];
  final List<(String, String, int)> routed = [];
  void Function()? afterEncrypt;

  MessageEnvelope _envelope(String conversationId) => MessageEnvelope(
        conversationId: conversationId,
        idempotencyKey: 'action-${plain.length + routed.length}',
        ciphertext: [1],
        cryptoProtocol: 'test',
      );

  @override
  Future<MessageEnvelope> encryptPayload(
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body, {
    List<String> attachmentRefs = const [],
    String? draftText,
  }) async {
    plain.add(conversationId);
    afterEncrypt?.call();
    return _envelope(conversationId);
  }

  @override
  Future<MessageEnvelope> encryptChannelPayload(
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body, {
    required String channelId,
    required int layoutGeneration,
    List<String> attachmentRefs = const [],
    String? draftText,
  }) async {
    routed.add((conversationId, channelId, layoutGeneration));
    afterEncrypt?.call();
    return _envelope(conversationId);
  }

  @override
  Future<void> dispose() async {}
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

class _Previews extends LinkPreviewService {
  final List<String> texts = <String>[];
  final List<LinkPreviewMode> modes = <LinkPreviewMode>[];
  final Completer<LinkPreview?> gate = Completer<LinkPreview?>();

  @override
  Future<LinkPreview?> build(String text, LinkPreviewMode mode) {
    texts.add(text);
    modes.add(mode);
    return gate.future;
  }
}

class _NoBindings implements NativeCryptoBindings {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
