import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/features/chat/chat_list_screen.dart';
import 'package:private_messenger/features/chat/chat_screen.dart';
import 'package:private_messenger/features/chat/conversation_details_screen.dart';
import 'package:private_messenger/features/settings/blocked_accounts_screen.dart';
import 'package:private_messenger/l10n/l10n.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';
import 'package:private_messenger/ui/format.dart';
import 'package:private_messenger/ui/widgets/connection_banner.dart';

import 'test_crypto_service.dart';

void main() {
  group('DM identity', () {
    test('a DM is titled by its peer, not by its kind', () {
      final alice = Conversation(
        id: 'conv_1',
        kind: 'dm',
        peerAccountId: 'acct_alice',
        peerUsername: 'alice',
      );
      final bob = Conversation(
        id: 'conv_2',
        kind: 'dm',
        peerAccountId: 'acct_bob',
        peerUsername: 'bob',
      );
      expect(conversationTitle(englishL10n, alice), '@alice');
      expect(conversationTitle(englishL10n, bob), '@bob');
      expect(
        conversationTitle(englishL10n, alice),
        isNot(conversationTitle(englishL10n, bob)),
      );
    });

    test('a DM without a username still distinguishes the peer', () {
      final one = Conversation(
        id: 'conv_1',
        kind: 'dm',
        peerAccountId: 'acct_0000000000000001',
      );
      final two = Conversation(
        id: 'conv_2',
        kind: 'dm',
        peerAccountId: 'acct_0000000000000002',
      );
      expect(conversationTitle(englishL10n, one), isNot('Direct message'));
      expect(
        conversationTitle(englishL10n, one),
        isNot(conversationTitle(englishL10n, two)),
      );
    });

    test('peer identity survives a snapshot round trip', () {
      final original = Conversation(
        id: 'conv_1',
        kind: 'dm',
        peerAccountId: 'acct_alice',
        peerUsername: 'alice',
      );
      final restored = Conversation.fromJson(original.toJson());
      expect(restored.peerAccountId, 'acct_alice');
      expect(restored.peerUsername, 'alice');
    });

    test('an empty server-supplied username is not shown as a blank name', () {
      final conversation = Conversation.fromJson(<String, Object?>{
        'id': 'conv_1',
        'kind': 'dm',
        'peer_account_id': 'acct_alice',
        'peer_username': '',
      });
      expect(conversation.peerUsername, isNull);
      expect(conversationTitle(englishL10n, conversation), contains('acct_'));
    });

    testWidgets('the chat list renders distinct rows for two DMs', (
      tester,
    ) async {
      final state = _connectedState(_FakeApi())
        ..conversations = <Conversation>[
          Conversation(
            id: 'conv_1',
            kind: 'dm',
            peerAccountId: 'acct_alice',
            peerUsername: 'alice',
          ),
          Conversation(
            id: 'conv_2',
            kind: 'dm',
            peerAccountId: 'acct_bob',
            peerUsername: 'bob',
          ),
        ]
        ..conversationsLoaded = true;

      await tester.pumpWidget(_app(ChatListScreen(state: state)));

      expect(find.text('@alice'), findsOneWidget);
      expect(find.text('@bob'), findsOneWidget);
      expect(find.text('Direct message'), findsNothing);
    });

    test(
      'starting a DM reuses the existing conversation with that peer',
      () async {
        final api = _FakeApi();
        final state = _connectedState(api)
          ..conversations = <Conversation>[
            Conversation(
              id: 'conv_1',
              kind: 'dm',
              peerAccountId: 'acct_alice',
              peerUsername: 'alice',
            ),
          ];

        final result = await state.startConversation(
          kind: 'dm',
          memberAccountIds: <String>['acct_alice'],
        );

        expect(result?.id, 'conv_1');
        expect(api.createdConversations, isEmpty);
        expect(state.conversations, hasLength(1));
      },
    );
  });

  group('message history', () {
    test(
      'the newest page records the cursor and older pages prepend',
      () async {
        final api = _FakeApi()
          ..pages = <String?, MessagePage>{
            null: MessagePage(
              messages: <ReceivedMessageEnvelope>[
                _message('m_30', '2026-06-03T12:00:00Z'),
                _message('m_29', '2026-06-03T11:00:00Z'),
              ],
              nextBefore: 'm_29',
            ),
            'm_29': MessagePage(
              messages: <ReceivedMessageEnvelope>[
                _message('m_28', '2026-06-03T10:00:00Z'),
              ],
            ),
          };
        final state = _connectedState(api)
          ..conversations = <Conversation>[
            Conversation(id: 'conv_1', kind: 'group'),
          ];

        await state.loadMessages('conv_1');
        expect(state.hasMoreHistory('conv_1'), isTrue);
        expect(state.messagesFor('conv_1').map((m) => m.id), <String>[
          'm_30',
          'm_29',
        ]);

        await state.loadOlderMessages('conv_1');

        expect(state.messagesFor('conv_1').map((m) => m.id), <String>[
          'm_30',
          'm_29',
          'm_28',
        ]);
        // The server reported no further cursor, so the UI can stop offering
        // "load older" instead of looping forever.
        expect(state.hasMoreHistory('conv_1'), isFalse);

        await state.loadOlderMessages('conv_1');
        expect(api.pageRequests, <String?>[null, 'm_29']);
      },
    );

    test('a repeated older page does not duplicate messages', () async {
      final api = _FakeApi()
        ..pages = <String?, MessagePage>{
          null: MessagePage(
            messages: <ReceivedMessageEnvelope>[
              _message('m_2', '2026-06-03T12:00:00Z'),
            ],
            nextBefore: 'm_2',
          ),
          'm_2': MessagePage(
            messages: <ReceivedMessageEnvelope>[
              _message('m_2', '2026-06-03T12:00:00Z'),
              _message('m_1', '2026-06-03T11:00:00Z'),
            ],
          ),
        };
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group'),
        ];

      await state.loadMessages('conv_1');
      await state.loadOlderMessages('conv_1');

      expect(state.messagesFor('conv_1').map((m) => m.id), <String>[
        'm_2',
        'm_1',
      ]);
    });

    test(
      'refetching the newest page keeps already-loaded older history',
      () async {
        final api = _FakeApi()
          ..pages = <String?, MessagePage>{
            null: MessagePage(
              messages: <ReceivedMessageEnvelope>[
                _message('m_2', '2026-06-03T12:00:00Z'),
              ],
              nextBefore: 'm_2',
            ),
            'm_2': MessagePage(
              messages: <ReceivedMessageEnvelope>[
                _message('m_1', '2026-06-03T11:00:00Z'),
              ],
            ),
          };
        final state = _connectedState(api)
          ..conversations = <Conversation>[
            Conversation(id: 'conv_1', kind: 'group'),
          ];

        await state.loadMessages('conv_1');
        await state.loadOlderMessages('conv_1');
        await state.loadMessages('conv_1');

        expect(state.messagesFor('conv_1').map((m) => m.id), <String>[
          'm_2',
          'm_1',
        ]);
      },
    );

    test(
      'a failed older page is reported and does not consume the cursor',
      () async {
        final api = _FakeApi()
          ..pages = <String?, MessagePage>{
            null: MessagePage(
              messages: <ReceivedMessageEnvelope>[
                _message('m_2', '2026-06-03T12:00:00Z'),
              ],
              nextBefore: 'm_2',
            ),
          }
          ..failPages = <String?>{'m_2'};
        final state = _connectedState(api)
          ..conversations = <Conversation>[
            Conversation(id: 'conv_1', kind: 'group'),
          ];

        await state.loadMessages('conv_1');
        await state.loadOlderMessages('conv_1');

        expect(state.messageLoadError('conv_1'), isNotNull);
        expect(state.hasMoreHistory('conv_1'), isTrue);
        expect(state.isLoadingOlder('conv_1'), isFalse);
      },
    );
  });

  group('membership', () {
    testWidgets('a DM leads with the person: no roster, roles or add-member', (
      tester,
    ) async {
      final api = _FakeApi()
        ..members = <ConversationMember>[
          ConversationMember(
            accountId: 'acct_owner',
            role: 'owner',
            username: 'owner',
          ),
          ConversationMember(
            accountId: 'acct_alice',
            role: 'member',
            username: 'alice',
          ),
        ];
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(
            id: 'conv_1',
            kind: 'dm',
            currentRole: 'owner',
            peerAccountId: 'acct_alice',
            peerUsername: 'alice',
          ),
        ];

      await tester.pumpWidget(
        _app(ConversationDetailsScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pumpAndSettle();

      // The page opens on the other person; a chat of two lists no members and
      // shows no roles (U30).
      expect(find.text('@alice'), findsWidgets);
      expect(find.text('@owner'), findsNothing);
      expect(find.text('Members'), findsNothing);
      expect(find.text('OWNER'), findsNothing);
      // A DM is a fixed pair; offering "Add member" here silently converts it
      // into a group.
      expect(find.text('Add member'), findsNothing);
    });

    testWidgets('a remove control is hidden when the actor cannot use it', (
      tester,
    ) async {
      // The signed-in account (acct_owner) is a moderator here. The roster
      // names its role too: C4 reads the actor's role from it (roleOf) ahead
      // of the conversation's currentRole.
      final api = _FakeApi()
        ..members = <ConversationMember>[
          ConversationMember(
            accountId: 'acct_owner',
            role: 'moderator',
            username: 'me',
          ),
          ConversationMember(
            accountId: 'acct_boss',
            role: 'owner',
            username: 'owner',
          ),
          ConversationMember(
            accountId: 'acct_alice',
            role: 'admin',
            username: 'alice',
          ),
        ];
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group', currentRole: 'moderator'),
        ];

      await tester.pumpWidget(
        _app(ConversationDetailsScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pumpAndSettle();

      // A moderator outranks neither an owner nor an admin, and never
      // removes itself here.
      expect(find.text('@owner'), findsOneWidget);
      expect(find.byTooltip('Moderate @alice'), findsNothing);
      expect(find.byTooltip('Moderate @owner'), findsNothing);
      expect(find.byTooltip('Moderate @me'), findsNothing);
    });

    testWidgets('an owner can remove a ranked-below member', (tester) async {
      final api = _FakeApi()
        ..members = <ConversationMember>[
          ConversationMember(
            accountId: 'acct_owner',
            role: 'owner',
            username: 'owner',
          ),
          ConversationMember(
            accountId: 'acct_alice',
            role: 'member',
            username: 'alice',
          ),
        ];
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group', currentRole: 'owner'),
        ];

      await tester.pumpWidget(
        _app(ConversationDetailsScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pumpAndSettle();

      // U15: the role is written under the name, and Remove sits in a
      // per-member menu that ends in a red confirmation.
      expect(find.textContaining('Member'), findsWidgets);
      expect(find.byTooltip('Moderate @alice'), findsOneWidget);
      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.widgetWithText(PopupMenuItem<VoidCallback>, 'Remove'),
      );
      await tester.pumpAndSettle();
      final confirm = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Remove'),
      );
      expect(
        confirm.style?.backgroundColor?.resolve(<WidgetState>{}),
        Theme.of(tester.element(find.byType(AlertDialog))).colorScheme.error,
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();

      expect(api.removedMembers, <String>['acct_alice']);
      expect(state.membersFor('conv_1').map((m) => m.accountId), <String>[
        'acct_owner',
      ]);
    });

    test('leaving drops the conversation and its local state', () async {
      final api = _FakeApi();
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group'),
          Conversation(id: 'conv_2', kind: 'group'),
        ]
        ..selectedConversationId = 'conv_1';
      state.messagesByConversation['conv_1'] = <ReceivedMessageEnvelope>[
        _message('m_1', '2026-06-03T11:00:00Z'),
      ];

      final ok = await state.leaveConversation('conv_1');

      expect(ok, isTrue);
      expect(api.removedMembers, <String>['me']);
      expect(state.conversations.map((c) => c.id), <String>['conv_2']);
      expect(state.messagesByConversation.containsKey('conv_1'), isFalse);
      expect(state.selectedConversationId, isNull);
    });

    test(
      'a failed leave keeps the conversation and reports scoped error',
      () async {
        final api = _FakeApi()..failMemberWrites = true;
        final state = _connectedState(api)
          ..conversations = <Conversation>[
            Conversation(id: 'conv_1', kind: 'group'),
          ];

        final ok = await state.leaveConversation('conv_1');

        expect(ok, isFalse);
        expect(state.conversations, hasLength(1));
        expect(state.errorFor(Ops.members), isNotNull);
        // The failure is scoped: unrelated controls stay usable.
        expect(state.errorFor(Ops.send), isNull);
        expect(state.busy, isFalse);
      },
    );
  });

  group('blocking', () {
    test('blocking and unblocking update local block state', () async {
      final api = _FakeApi();
      final state = _connectedState(api);

      expect(state.isBlocked('acct_alice'), isFalse);
      expect(await state.blockAccount('acct_alice'), isTrue);
      expect(state.isBlocked('acct_alice'), isTrue);

      expect(await state.unblockAccount('acct_alice'), isTrue);
      expect(state.isBlocked('acct_alice'), isFalse);
    });

    testWidgets('a DM exposes a block action naming the peer', (tester) async {
      final dm = Conversation(
        id: 'conv_1',
        kind: 'dm',
        currentRole: 'owner',
        peerAccountId: 'acct_alice',
        peerUsername: 'alice',
      );
      final api = _FakeApi()..conversationList = <Conversation>[dm];
      final state = _connectedState(api)..conversations = <Conversation>[dm];

      await tester.pumpWidget(
        _app(ConversationDetailsScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pumpAndSettle();

      await tester.scrollUntilVisible(
        find.text('Block @alice'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Block @alice'), findsOneWidget);
      await tester.tap(find.text('Block @alice'));
      await tester.pumpAndSettle();
      // U16: blocking asks first; nothing is sent until it is confirmed.
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(api.blocked, isEmpty);
      await tester.tap(find.widgetWithText(FilledButton, 'Block'));
      await tester.pumpAndSettle();

      expect(api.blocked, <String>['acct_alice']);
      expect(find.text('Unblock @alice'), findsOneWidget);

      // ...and the snackbar offers Undo, which unblocks again.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(api.unblocked, <String>['acct_alice']);
      expect(find.text('Block @alice'), findsOneWidget);
    });

    testWidgets('the blocked-accounts screen lists blocks and unblocks them', (
      tester,
    ) async {
      final api = _FakeApi()
        ..blocks = <BlockedAccount>[
          BlockedAccount(accountId: 'acct_alice', username: 'alice'),
        ];
      final state = _connectedState(api);

      await tester.pumpWidget(_app(BlockedAccountsScreen(state: state)));
      await tester.pumpAndSettle();

      expect(find.text('@alice'), findsOneWidget);
      await tester.tap(find.text('Unblock'));
      await tester.pumpAndSettle();

      expect(api.unblocked, <String>['acct_alice']);
      expect(find.text('No blocked accounts'), findsOneWidget);

      // U16: the snackbar offers Undo, which blocks them again.
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(api.blocked, <String>['acct_alice']);
      expect(find.text('No blocked accounts'), findsNothing);
    });
  });

  group('notification mute', () {
    testWidgets('the mute switch reflects and updates server state', (
      tester,
    ) async {
      final api = _FakeApi();
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group', currentRole: 'owner'),
        ];

      await tester.pumpWidget(
        _app(ConversationDetailsScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pumpAndSettle();

      expect(state.isMuted('conv_1'), isFalse);
      await tester.tap(find.byKey(const Key('details-mute')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('For 8 hours'));
      await tester.pumpAndSettle();

      expect(api.mutedConversations['conv_1'], isTrue);
      expect(api.lastMuteUntil, isNotNull);
      expect(state.mutedUntil('conv_1'), isNotNull);
      expect(state.isMuted('conv_1'), isTrue);
      // A timed mute arms a timer that a test may not leave pending.
      await state.setConversationMute('conv_1', MuteDuration.off);
      expect(state.isMuted('conv_1'), isFalse);
    });
  });

  group('connection state', () {
    testWidgets('the banner is hidden while online and shown when offline', (
      tester,
    ) async {
      final state = _connectedState(_FakeApi())
        ..connectionStatus = ConnectionStatus.online;

      await tester.pumpWidget(_app(ConnectionBanner(state: state)));
      expect(find.text('Offline'), findsNothing);

      state.connectionStatus = ConnectionStatus.offline;
      await tester.pumpWidget(_app(ConnectionBanner(state: state)));
      await tester.pump();

      expect(find.text('Offline'), findsOneWidget);
      expect(find.textContaining('queued on this device'), findsOneWidget);
    });
  });

  group('composer', () {
    testWidgets('an unrelated busy operation does not disable sending', (
      tester,
    ) async {
      final api = _FakeApi();
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group'),
        ]
        // A long-running unrelated action used to disable every control.
        ..busy = true;

      await tester.pumpWidget(
        _app(ChatScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pumpAndSettle();

      final sendButton = tester.widget<IconButton>(
        find.ancestor(
          of: find.byIcon(Icons.send),
          matching: find.byType(IconButton),
        ),
      );
      expect(sendButton.onPressed, isNotNull);
    });

    testWidgets('decrypted history replaces the bars', (tester) async {
      final api = _FakeApi();
      final store = MemoryLocalStore();
      final state = AppState(
        apiClientFactory: (_) => api,
        cryptoService: TestOnlyCryptoService(),
        localStore: store,
        syncServiceFactory: (_, __) => _FakeSyncService(),
      )
        ..api = api
        ..session = const Session(
          baseUrl: 'https://localhost:8080',
          token: 'owner-token',
          accountId: 'acct_owner',
          deviceId: 'dev_owner',
        )
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group'),
        ]
        ..messagesByConversation = <String, List<ReceivedMessageEnvelope>>{
          'conv_1': <ReceivedMessageEnvelope>[
            _message('m3', '2026-09-24T10:02:00Z'),
            _message('m2', '2026-09-24T10:01:00Z'),
            _message('m1', '2026-09-24T10:00:00Z'),
          ],
        };
      await store.saveCryptoState(
        StoredCryptoState(
          counter: 1,
          stateKey: List<int>.filled(32, 1),
          sealedState: <int>[1],
        ),
        0,
      );
      await store.commitMlsTransition(
        MlsStateTransition(
          messageId: 'event:1',
          conversationId: 'conv_1',
          expectedCounter: 1,
          expectedCursor: 0,
          state: StoredCryptoState(
            counter: 2,
            stateKey: List<int>.filled(32, 1),
            sealedState: <int>[2],
          ),
          cursor: 1,
          messageEffects: const <MessageEffect>[
            InsertMessageEffect(
              key: 'dev_other:m1',
              conversationId: 'conv_1',
              senderAccountId: 'acct_other',
              senderDeviceId: 'dev_other',
              kind: LocalMessageKind.text,
              body: 'decrypted hello',
              createdAt: 1,
              state: LocalMessageState.received,
            ),
            InsertMessageEffect(
              key: 'dev_other:m2',
              conversationId: 'conv_1',
              senderAccountId: 'acct_other',
              senderDeviceId: 'dev_other',
              kind: LocalMessageKind.action,
              createdAt: 2,
              state: LocalMessageState.received,
            ),
            ReactionEffect(
              targetKey: 'dev_other:m1',
              reactorAccountId: 'acct_owner',
              reaction: '🎉',
              at: 2,
            ),
          ],
        ),
      );
      await state.refreshHistory('conv_1');

      await tester.pumpWidget(
        _app(ChatScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pump();

      expect(find.text('decrypted hello'), findsOneWidget);
      expect(find.text('🎉'), findsOneWidget);
      // m2 is an action and draws nothing; m3 has no local record and keeps
      // its bars, so exactly two message bubbles remain.
      Finder bubbleLabelled(String prefix) => find.byWidgetPredicate(
            (widget) =>
                widget is Semantics &&
                (widget.properties.label?.startsWith(prefix) ?? false),
          );
      expect(bubbleLabelled('Message from'), findsOneWidget);
      expect(bubbleLabelled('Encrypted message from'), findsOneWidget);
    });

    testWidgets('Enter sends on desktop and Shift+Enter does not', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final api = _FakeApi();
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group'),
        ];
      await tester.pumpWidget(
        _app(ChatScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'line one');
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
      String composerText() =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;
      expect(composerText(), startsWith('line one'));

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(composerText(), isEmpty);
      debugDefaultTargetPlatformOverride = null;
    });

    testWidgets('the composer clears after durable acceptance', (tester) async {
      final api = _FakeApi()..holdSend = Completer<void>();
      final state = _connectedState(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group'),
        ];

      await tester.pumpWidget(
        _app(ChatScreen(state: state, conversationId: 'conv_1')),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'first');
      await tester.tap(find.byIcon(Icons.send));
      await tester.pump();

      // The field is empty; the text now lives in the pending bubble.
      String composerText() =>
          tester.widget<TextField>(find.byType(TextField)).controller!.text;
      expect(composerText(), isEmpty);
      expect(
        find.descendant(
          of: find.byType(TextField),
          matching: find.text('first'),
        ),
        findsNothing,
      );

      api.holdSend!.complete();
      await tester.pumpAndSettle();
      expect(composerText(), isEmpty);
    });
  });

  group('account labels', () {
    test('a username wins over the account id, which is the fallback', () {
      expect(accountLabel('acct_00000000000001', 'alice'), '@alice');
      expect(accountLabel('acct_00000000000001', null), contains('acct_'));
      expect(accountLabel('acct_00000000000001', ''), contains('acct_'));
    });

    test('initials never invent a letter for an unknown account', () {
      expect(accountInitials('acct_1', 'alice'), 'AL');
      expect(accountInitials('____', null), '?');
    });
  });
}

Widget _app(Widget child) => MaterialApp(home: child);

ReceivedMessageEnvelope _message(String id, String createdAt) {
  return ReceivedMessageEnvelope.fromJson(<String, Object?>{
    'id': id,
    'conversation_id': 'conv_1',
    'sender_account_id': 'acct_other',
    'sender_device_id': 'dev_other',
    'idempotency_key': id,
    'ciphertext': '',
    'crypto_protocol': 'test',
    'created_at': createdAt,
  });
}

AppState _connectedState(ApiClient api) {
  return AppState(
    apiClientFactory: (_) => api,
    cryptoService: TestOnlyCryptoService(),
    localStore: MemoryLocalStore(),
    syncServiceFactory: (_, __) => _FakeSyncService(),
  )
    ..api = api
    ..session = const Session(
      baseUrl: 'https://localhost:8080',
      token: 'owner-token',
      accountId: 'acct_owner',
      deviceId: 'dev_owner',
      username: 'owner',
    );
}

class _FakeApi extends ApiClient {
  _FakeApi() : super(baseUrl: 'https://localhost:8080');

  Map<String?, MessagePage> pages = <String?, MessagePage>{};
  Set<String?> failPages = <String?>{};
  List<String?> pageRequests = <String?>[];
  List<ConversationMember> members = <ConversationMember>[];
  List<BlockedAccount> blocks = <BlockedAccount>[];
  List<String> removedMembers = <String>[];
  List<String> blocked = <String>[];
  List<String> unblocked = <String>[];
  List<String> createdConversations = <String>[];
  Map<String, bool> mutedConversations = <String, bool>{};
  DateTime? lastMuteUntil;
  bool failMemberWrites = false;
  Completer<void>? holdSend;

  @override
  Future<MessagePage> listMessagePage(
    String token,
    String conversationId, {
    int limit = 50,
    String? before,
  }) async {
    pageRequests.add(before);
    if (failPages.contains(before)) {
      throw ApiException(503, 'unavailable');
    }
    return pages[before] ??
        const MessagePage(messages: <ReceivedMessageEnvelope>[]);
  }

  @override
  Future<List<ConversationMember>> conversationMembers(
    String token,
    String conversationId,
  ) async =>
      members;

  @override
  Future<int?> removeConversationMember(
    String token,
    String conversationId,
    String accountId, {
    String? leaveNotice,
  }) async {
    if (failMemberWrites) {
      throw ApiException(503, 'unavailable');
    }
    removedMembers.add(accountId);
    return null;
  }

  @override
  Future<List<BlockedAccount>> listBlocks(String token) async => blocks;

  @override
  Future<BlockedAccount> blockAccount(String token, String accountId) async {
    blocked.add(accountId);
    final block = BlockedAccount(accountId: accountId);
    blocks = <BlockedAccount>[block, ...blocks];
    return block;
  }

  @override
  Future<void> unblockAccount(String token, String accountId) async {
    unblocked.add(accountId);
    blocks = blocks.where((block) => block.accountId != accountId).toList();
  }

  @override
  Future<ConversationMute> conversationMute(
    String token,
    String conversationId,
  ) async =>
      ConversationMute(muted: mutedConversations[conversationId] ?? false);

  @override
  Future<ConversationMute> setConversationMute(
    String token,
    String conversationId, {
    required bool muted,
    Duration? forDuration,
  }) async {
    final until =
        forDuration == null ? null : DateTime.now().toUtc().add(forDuration);
    mutedConversations[conversationId] = muted;
    lastMuteUntil = until;
    return ConversationMute(muted: muted, until: until);
  }

  @override
  Future<Conversation> createConversationDetailed(
    String token, {
    required String kind,
    String? title,
    String? communityId,
    String? channelId,
    List<String> memberAccountIds = const <String>[],
    int? retentionSeconds,
  }) async {
    final id = 'conv_new_${createdConversations.length}';
    createdConversations.add(id);
    return Conversation(id: id, kind: kind, title: title);
  }

  @override
  Future<void> sendEnvelope(String token, MessageEnvelope envelope) async {
    await holdSend?.future;
  }

  /// What a conversation refresh returns. Block/unblock refresh the list, so
  /// tests that keep a screen mounted across a block must keep it populated.
  List<Conversation> conversationList = <Conversation>[];

  @override
  Future<List<Conversation>> conversations(String token) async =>
      conversationList;

  @override
  Future<void> markRead(
    String token,
    String conversationId,
    String messageId,
  ) async {}
}

class _FakeSyncService implements SyncService {
  final _controller = StreamController<Map<String, Object?>>.broadcast();

  @override
  Stream<Map<String, Object?>> get events => _controller.stream;

  @override
  Future<void> connect() async {}

  @override
  Future<void> dispose() async {
    _controller.close();
  }
}
