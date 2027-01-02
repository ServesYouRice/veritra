import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/core/api_client.dart';
import 'package:private_messenger/core/app_state.dart';
import 'package:private_messenger/core/errors.dart';
import 'package:private_messenger/l10n/l10n.dart';
import 'package:private_messenger/core/models.dart';
import 'package:private_messenger/core/roles/governance.dart';
import 'package:private_messenger/features/communities/membership_screens.dart';
import 'package:private_messenger/features/communities/moderation_screen.dart';
import 'package:private_messenger/storage/local_store.dart';
import 'package:private_messenger/sync/sync_service.dart';

import 'invite_binding_fixtures.dart';
import 'test_crypto_service.dart';

const _origin = 'https://localhost:8080';

void main() {
  group('join by link', () {
    testWidgets('a link of another server is refused without echoing it',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      final foreign = newInviteLink(origin: 'https://evil.test');
      await tester.pumpWidget(_app(JoinByLinkScreen(state: state)));
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), foreign.url);
      await tester.pump();
      await tester.tap(find.text('Check link'));
      await tester.pumpAndSettle();

      expect(find.text('This is not an invitation link for this server.'),
          findsOneWidget);
      expect(find.textContaining('evil.test'), findsOneWidget,
          reason: 'only the text field holds what was typed');
      expect(api.previewed, isEmpty);
      expect(find.text('Ask to join'), findsNothing);
    });

    testWidgets('preview, ask to join, then the request is listed',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      final link = newInviteLink(origin: _origin);
      api.link = link;
      await tester.pumpWidget(_app(JoinByLinkScreen(state: state)));
      await tester.pumpAndSettle();
      expect(find.text('No requests yet.'), findsOneWidget);

      // U32: a pasted link checks itself; no button press is needed.
      await tester.enterText(find.byType(TextField), link.url);
      await tester.pumpAndSettle();

      expect(find.text('Hikers'), findsOneWidget);
      expect(find.text('Invited by alice'), findsOneWidget);
      expect(find.text('Ask to join'), findsOneWidget);
      expect(api.previewed, <String>[link.locator]);

      await tester.tap(find.text('Ask to join'));
      await tester.pumpAndSettle();

      expect(api.requested, <String>[link.locator]);
      expect(
          find.text(
              'Request sent. It stays under Your requests until someone decides.'),
          findsOneWidget);
      expect(find.text('Waiting for approval'), findsOneWidget);
      expect(find.text('Ask to join'), findsNothing);
      // The secret is dropped from the field once the request is made.
      expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
          isEmpty);
    });

    testWidgets('a link checks itself when pasted, and only once',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      final link = newInviteLink(origin: _origin);
      api.link = link;
      await tester.pumpWidget(_app(JoinByLinkScreen(state: state)));
      await tester.pumpAndSettle();

      // Typing a few characters by hand does not check anything.
      await tester.enterText(find.byType(TextField), 'htt');
      await tester.pumpAndSettle();
      expect(api.previewed, isEmpty);

      await tester.enterText(find.byType(TextField), link.url);
      await tester.pumpAndSettle();
      expect(api.previewed, <String>[link.locator]);
      expect(find.text('Ask to join'), findsOneWidget);
    });

    testWidgets('pasted text that is not a link says so under the field',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      await tester.pumpWidget(_app(JoinByLinkScreen(state: state)));
      await tester.pumpAndSettle();
      await tester.enterText(
          find.byType(TextField), 'see you at the trailhead on saturday');
      await tester.pumpAndSettle();
      expect(find.text('This is not an invitation link for this server.'),
          findsOneWidget);
      expect(api.previewed, isEmpty);
    });

    testWidgets('a dead link says so, and a member is told they are in',
        (tester) async {
      final api = _Api()..previewDead = true;
      final state = _state(api);
      final link = newInviteLink(origin: _origin);
      api.link = link;
      await tester.pumpWidget(_app(JoinByLinkScreen(state: state)));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), link.url);
      await tester.pump();
      await tester.tap(find.text('Check link'));
      await tester.pumpAndSettle();
      expect(find.text('This link no longer works. Ask for a new one.'),
          findsOneWidget);

      api
        ..previewDead = false
        ..alreadyMember = true;
      await tester.tap(find.text('Check link'));
      await tester.pumpAndSettle();
      expect(find.text('You are already a member.'), findsOneWidget);
      expect(find.text('Ask to join'), findsNothing);
    });
  });

  group('invitations and requests', () {
    testWidgets('a created link is shown once and can be copied',
        (tester) async {
      final api = _Api();
      // v3: the community's shared group, which this device is in.
      final state = _state(api)
        ..communities = <Community>[
          Community(
              id: 'comm_1', name: 'Club', sharedConversationId: 'conv_s1'),
        ];
      (state.cryptoService as TestOnlyCryptoService)
          .memberKeys['conv_s1|acct_owner|dev_owner'] = testDeviceSigningKey;
      String? copied;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData') {
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null));
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          child: MembershipInvitesPanel(
            state: state,
            kind: InviteTargetKind.community,
            targetId: 'comm_1',
          ),
        ),
      )));
      await tester.pumpAndSettle();
      expect(find.text('No active links.'), findsOneWidget);

      await tester.tap(find.text('Create invitation link'));
      await tester.pumpAndSettle();

      final url = api.createdLocators.single;
      expect(url, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(find.textContaining('Copy this link now. It is not stored'),
          findsOneWidget);
      final shown = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .single
          .data!;
      expect(shown, startsWith('$_origin/join#v3.'));
      final made =
          MembershipInviteLink.tryParse(shown, expectedOrigin: _origin)!;
      expect(made.locator, url);
      // The binding sent with the link verifies against it, for this account
      // and device and the key the engine reports.
      final sent = api.createdBindings.single;
      expect(sent.signingKey, testDeviceSigningKey);
      expect(
          made.bindingTag(
            kind: InviteTargetKind.community,
            targetId: 'comm_1',
            anchorGroupId: 'conv_s1',
            inviterAccountId: 'acct_owner',
            inviterDeviceId: 'dev_owner',
            inviterSigningKey: testDeviceSigningKey,
          ),
          sent.tag);
      expect(
          sent.signature,
          fakeInviteSignature(
            testDeviceSigningKey,
            made.bindingMessage(
              kind: InviteTargetKind.community,
              targetId: 'comm_1',
              anchorGroupId: 'conv_s1',
              inviterAccountId: 'acct_owner',
              inviterDeviceId: 'dev_owner',
              inviterSigningKey: testDeviceSigningKey,
            ),
          ));

      await tester.tap(find.byTooltip('Copy link'));
      await tester.pump();
      expect(copied, shown);
    });

    testWidgets('turning a link off is a labelled button and asks first',
        (tester) async {
      final api = _Api()
        ..invites.add(MembershipInvite(
          id: 'minv_1',
          maxUses: 10,
          uses: 3,
          expiresAt: DateTime.utc(2026, 11, 20),
        ));
      final state = _state(api);
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          child: MembershipInvitesPanel(
            state: state,
            kind: InviteTargetKind.community,
            targetId: 'comm_1',
          ),
        ),
      )));
      await tester.pumpAndSettle();

      expect(find.text('Turn off'), findsOneWidget);
      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();
      // Cancelling changes nothing.
      expect(find.text('Turn off this link?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(api.revokedInvites, isEmpty);

      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Turn off'));
      await tester.pumpAndSettle();
      expect(api.revokedInvites, <String>['minv_1']);
    });

    testWidgets('an admin approves or declines a request by username',
        (tester) async {
      final api = _Api()
        ..pending = <JoinRequest>[
          JoinRequest(
            id: 'jreq_1',
            kind: InviteTargetKind.group,
            status: JoinRequestStatus.pending,
            createdAt: DateTime.utc(2026, 11, 7),
            targetId: 'conv_1',
            accountId: 'acct_alice',
            username: 'alice',
          ),
          JoinRequest(
            id: 'jreq_2',
            kind: InviteTargetKind.group,
            status: JoinRequestStatus.pending,
            createdAt: DateTime.utc(2026, 11, 7),
            targetId: 'conv_1',
            accountId: 'acct_bob',
            username: 'bob',
          ),
        ];
      final state = _state(api)
        ..conversations = <Conversation>[
          Conversation(id: 'conv_1', kind: 'group', currentRole: 'owner'),
        ];
      await tester.pumpWidget(_app(Scaffold(
        body: SingleChildScrollView(
          child: JoinRequestsPanel(
            state: state,
            kind: InviteTargetKind.group,
            targetId: 'conv_1',
          ),
        ),
      )));
      await tester.pumpAndSettle();
      expect(find.text('@alice'), findsOneWidget);
      expect(find.text('@bob'), findsOneWidget);

      // U16: labelled buttons, not bare icons.
      expect(find.text('Approve'), findsNWidgets(2));
      expect(find.text('Decline'), findsNWidgets(2));
      await tester
          .tap(find.byKey(const ValueKey<String>('join-approve-jreq_1')));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey<String>('join-decline-jreq_2')));
      await tester.pumpAndSettle();

      expect(api.decisions, <String>['jreq_1:approve', 'jreq_2:reject']);
      expect(find.text('No one is waiting.'), findsOneWidget);
    });
  });

  // Owner decision 2026-11-21: while invitations are paused the requests are
  // listed; Approve is off and Decline still works.
  testWidgets('paused invitations: requests listed, Decline only',
      (tester) async {
    final api = _Api()
      ..pausedUntil = DateTime.utc(2030)
      ..pending = <JoinRequest>[
        JoinRequest(
          id: 'jreq_1',
          kind: InviteTargetKind.community,
          status: JoinRequestStatus.pending,
          createdAt: DateTime.utc(2026, 11, 7),
          targetId: 'comm_1',
          accountId: 'acct_alice',
          username: 'alice',
        ),
      ];
    final state = _state(api);
    await tester.pumpWidget(_app(Scaffold(
      body: SingleChildScrollView(
        child: JoinRequestsPanel(
          state: state,
          kind: InviteTargetKind.community,
          targetId: 'comm_1',
        ),
      ),
    )));
    await tester.pumpAndSettle();
    expect(find.text('@alice'), findsOneWidget);
    expect(
      find.text('Invitations are paused. You can decline requests now and '
          'approve them once the pause ends.'),
      findsOneWidget,
    );
    final approve = tester.widget<FilledButton>(
        find.byKey(const ValueKey<String>('join-approve-jreq_1')));
    expect(approve.onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey<String>('join-approve-jreq_1')));
    await tester.pumpAndSettle();
    expect(api.decisions, isEmpty);

    await tester.tap(find.byKey(const ValueKey<String>('join-decline-jreq_1')));
    await tester.pumpAndSettle();
    expect(api.decisions, <String>['jreq_1:reject']);
    expect(find.text('No one is waiting.'), findsOneWidget);
  });

  group('moderation (C5)', () {
    // Owner decision 2026-11-21: admins lift the timeout of someone who left.
    testWidgets('an admin lifts the timeout of someone who left',
        (tester) async {
      final api = _Api()
        ..departed = <CommunityTimeout>[
          CommunityTimeout(
            accountId: 'acct_carol',
            username: 'carol',
            timeoutUntil: DateTime.utc(2030),
          ),
          // A current member's timeout (C5 rejoin gap) is the member
          // screen's, never listed as "after leaving".
          CommunityTimeout(
            accountId: 'acct_dave',
            username: 'dave',
            timeoutUntil: DateTime.utc(2030),
            member: true,
          ),
        ];
      final state = _state(api);
      await tester.pumpWidget(_app(ModerationScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
        canManageInvites: true,
      )));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Timed out after leaving'.toUpperCase()),
        200,
      );
      expect(find.text('@carol'), findsOneWidget);
      expect(find.text('@dave'), findsNothing);
      await tester.tap(find.byTooltip('Lift timeout for @carol'));
      await tester.pumpAndSettle();
      expect(api.moderation, <String>['timeout:comm_1:acct_carol:0']);
      expect(find.text('@carol'), findsNothing);
      expect(find.text('@dave'), findsNothing);
      expect(find.text('No one who left is timed out.'), findsOneWidget);
    });

    testWidgets('a failed read of departed timeouts fails the screen',
        (tester) async {
      final api = _Api()..failDeparted = true;
      final state = _state(api);
      await tester.pumpWidget(_app(ModerationScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
        canManageInvites: true,
      )));
      await tester.pumpAndSettle();
      expect(find.text('Could not load'), findsOneWidget);
      expect(find.text('No one who left is timed out.'), findsNothing);
    });

    // U5: a failed read never shows as an empty or default state.
    testWidgets(
        'when moderation fails to load it says so with Retry and guesses nothing',
        (tester) async {
      final api = _Api()..failModeration = true;
      final state = _state(api);
      await tester.pumpWidget(_app(ModerationScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
        canManageInvites: true,
      )));
      // Before the read finishes: a spinner, none of the defaults.
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Nobody is banned.'), findsNothing);
      expect(find.text('Off'), findsNothing);
      expect(find.text('Invitation links work normally.'), findsNothing);
      await tester.pumpAndSettle();

      expect(find.text('Could not load'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(find.text('Nobody is banned.'), findsNothing);
      expect(find.text('Off'), findsNothing);
      expect(find.text('Invitation links work normally.'), findsNothing);
      expect(find.text('Nothing yet.'), findsNothing);

      api.failModeration = false;
      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(find.text('Could not load'), findsNothing);
      expect(find.text('Invitation links work normally.'), findsOneWidget);
      expect(find.text('@owner banned @bob'), findsOneWidget);
    });

    testWidgets('a failed activity log is not "Nothing yet." for an admin',
        (tester) async {
      final api = _Api()..failEvents = true;
      final state = _state(api);
      await tester.pumpWidget(_app(ModerationScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
        canManageInvites: true,
      )));
      await tester.pumpAndSettle();
      expect(find.text('Could not load'), findsOneWidget);
      expect(find.text('Nothing yet.'), findsNothing);
      expect(find.text('Nobody is banned.'), findsNothing);
    });

    testWidgets(
        'an owner bans from the member menu and times out with a length',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      // U9: "Lift timeout" is offered only while the shared record shows a
      // running timeout for the member.
      var timedOut = false;
      state.governanceOverrideForTesting = (_) => timedOut
          ? GovernanceState(
              rev: 3,
              owner: 'acct_owner',
              ownerRev: 1,
              joined: const {'acct_owner': 1, 'acct_alice': 2},
              timeouts: {
                'acct_alice': MemberTimeout(
                    epoch: 4,
                    fromMs: DateTime.now().millisecondsSinceEpoch,
                    untilMs: DateTime.now()
                        .add(const Duration(hours: 1))
                        .millisecondsSinceEpoch),
              },
            )
          : null;
      await tester.pumpWidget(_app(CommunityDetailsScreen(
        state: state,
        community: Community(
            id: 'comm_1', name: 'Club', sharedConversationId: 'shared'),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      expect(find.text('Lift timeout'), findsNothing);
      await tester.tap(find.text('Time out…'));
      await tester.pumpAndSettle();
      timedOut = true; // the record shows it once the screen reloads
      await tester.tap(find.text('1 hour'));
      await tester.pumpAndSettle();
      expect(api.moderation, <String>['timeout:comm_1:acct_alice:3600']);

      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lift timeout'));
      await tester.pumpAndSettle();
      expect(api.moderation.last, 'timeout:comm_1:acct_alice:0');

      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ban…'));
      await tester.pumpAndSettle();
      expect(find.text('Ban @alice?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Ban'));
      await tester.pumpAndSettle();
      expect(api.moderation.last, 'ban:comm_1:acct_alice');
      expect(find.byTooltip('Moderate @alice'), findsNothing);
      // The banned account leaves the channel's local roster, as for a removal.
      state.membersByConversation['conv_chan']
          ?.forEach((m) => expect(m.accountId, isNot('acct_alice')));
    });

    testWidgets('a timeout offers Undo, which lifts it; a ban offers none',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      await tester.pumpWidget(_app(CommunityDetailsScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
      )));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Time out…'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 hour'));
      await tester.pumpAndSettle();
      expect(find.text('Timeout set.'), findsOneWidget);
      await tester.tap(find.text('Undo'));
      await tester.pumpAndSettle();
      expect(api.moderation, <String>[
        'timeout:comm_1:acct_alice:3600',
        'timeout:comm_1:acct_alice:0',
      ]);

      // Banning ends access; nothing offers to take that back.
      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ban…'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Ban'));
      await tester.pumpAndSettle();
      expect(find.text('Undo'), findsNothing);
    });

    testWidgets('a moderator can ban but not lift bans or pause invitations',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      state.channelsByCommunity = <String, List<Channel>>{};
      await tester.pumpWidget(_app(ModerationScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
      )));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Lift ban for @bob'), findsNothing);
      expect(find.text('Pause invitations'), findsNothing);
      expect(find.text('ACTIVITY LOG'), findsNothing);
      expect(find.text('BANNED ACCOUNTS'), findsOneWidget);
    });

    testWidgets('a plain member sees no moderation entry', (tester) async {
      final api = _Api()..me = 'acct_alice';
      final state = _state(api);
      state.session = const Session(
        baseUrl: _origin,
        token: 'tok',
        accountId: 'acct_alice',
        deviceId: 'dev_alice',
        username: 'alice',
      );
      await tester.pumpWidget(_app(CommunityDetailsScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
      )));
      await tester.pumpAndSettle();
      expect(find.text('Moderation'), findsNothing);
    });

    testWidgets('the moderation screen lists bans, slow mode and the log',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      state.channelsByCommunity = <String, List<Channel>>{
        'comm_1': <Channel>[
          Channel(
              id: 'chan_1',
              communityId: 'comm_1',
              name: 'general',
              kind: 'open'),
        ],
      };
      await tester.pumpWidget(_app(ModerationScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
        canManageInvites: true,
      )));
      await tester.pumpAndSettle();

      expect(find.text('@bob'), findsWidgets);
      expect(find.text('One message every 30 seconds'), findsOneWidget);
      expect(find.text('@owner banned @bob'), findsOneWidget);
      expect(find.text('Invitation links work normally.'), findsOneWidget);

      // C3 step 4: the server's plaintext channel name is never shown; with
      // no accepted encrypted record the channel shows the placeholder.
      expect(find.text('general'), findsNothing);
      expect(find.text('Channel'), findsOneWidget);
      await tester.tap(find.text('Channel'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('5 minutes'));
      await tester.pumpAndSettle();
      expect(api.moderation, <String>['slow:comm_1:chan_1:300']);

      await tester.tap(find.text('Pause invitations'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1 day'));
      await tester.pumpAndSettle();
      expect(api.moderation.last, 'pause:comm_1:86400');

      await tester.tap(find.byTooltip('Lift ban for @bob'));
      await tester.pumpAndSettle();
      expect(api.moderation.last, 'unban:comm_1:acct_bob');
      expect(find.text('Nobody is banned.'), findsOneWidget);
    });
  });

  // U4: a failed leave, revoke, remove or decline keeps its message on the
  // page after the panels reload, shown once.
  group('errors stay on the community page (U4)', () {
    final failure = describeError(
        ApiException(500, '{"error":"internal"}'), englishL10n, false);

    Future<void> openOwnerPage(WidgetTester tester, _Api api) async {
      final state = _state(api);
      await tester.pumpWidget(_app(CommunityDetailsScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
      )));
      await tester.pumpAndSettle();
    }

    Future<void> expectStays(WidgetTester tester) async {
      // The panels reload after a failed action; the message must outlast it.
      await tester.pump(const Duration(milliseconds: 50));
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text(failure), findsOneWidget);
    }

    testWidgets('a failed removal', (tester) async {
      final api = _Api();
      await openOwnerPage(tester, api);
      api.failWrites = true;
      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await expectStays(tester);
      expect(api.removed, isEmpty);
    });

    testWidgets('a failed revoke', (tester) async {
      final api = _Api()
        ..invites.add(MembershipInvite(
            id: 'minv_1',
            maxUses: 10,
            uses: 0,
            expiresAt: DateTime.utc(2026, 11, 14)));
      await openOwnerPage(tester, api);
      api.failWrites = true;
      await tester.tap(find.text('Invites'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Turn off'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Turn off'));
      await expectStays(tester);
      // Leaving the tab and coming back keeps the message: the page is kept.
      await tester.tap(find.text('Members'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Invites'));
      await tester.pumpAndSettle();
      expect(find.text(failure), findsOneWidget);
    });

    testWidgets('a failed decline', (tester) async {
      final api = _Api()
        ..pending = <JoinRequest>[
          JoinRequest(
            id: 'jreq_1',
            kind: InviteTargetKind.community,
            status: JoinRequestStatus.pending,
            createdAt: DateTime.utc(2026, 11, 7),
            targetId: 'comm_1',
            accountId: 'acct_bob',
            username: 'bob',
          ),
        ];
      await openOwnerPage(tester, api);
      api.failWrites = true;
      await tester.tap(find.text('Requests'));
      await tester.pumpAndSettle();
      await tester
          .tap(find.byKey(const ValueKey<String>('join-decline-jreq_1')));
      await expectStays(tester);
      expect(find.text('@bob'), findsOneWidget,
          reason: 'the request is still waiting');
    });

    testWidgets('a failed leave', (tester) async {
      final api = _Api()..me = 'acct_alice';
      final state = _state(api)
        ..session = const Session(
          baseUrl: _origin,
          token: 'tok',
          accountId: 'acct_alice',
          deviceId: 'dev_alice',
          username: 'alice',
        );
      await tester.pumpWidget(_app(CommunityDetailsScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
      )));
      await tester.pumpAndSettle();
      api.failWrites = true;
      await tester.scrollUntilVisible(find.text('Leave community'), 200);
      await tester.tap(find.text('Leave community'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Leave'));
      await expectStays(tester);
    });

    testWidgets('the message clears when the next action starts',
        (tester) async {
      final api = _Api();
      await openOwnerPage(tester, api);
      api.failWrites = true;
      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await expectStays(tester);

      api.failWrites = false;
      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(find.text(failure), findsNothing);
    });
  });

  group('community details', () {
    testWidgets('an owner sees usernames, roles, removal, invitations',
        (tester) async {
      final api = _Api();
      final state = _state(api);
      await tester.pumpWidget(_app(CommunityDetailsScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
      )));
      await tester.pumpAndSettle();

      expect(find.text('@owner'), findsOneWidget);
      expect(find.text('@alice'), findsOneWidget);
      expect(find.byTooltip('Moderate @alice'), findsOneWidget);
      expect(find.byTooltip('Moderate @owner'), findsNothing);
      // U31: Members, Invites and Requests are tabs of the community page.
      expect(find.widgetWithText(Tab, 'Members'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Invites'), findsOneWidget);
      expect(find.widgetWithText(Tab, 'Requests'), findsOneWidget);
      expect(find.text('INVITATION LINKS'), findsNothing);
      await tester.tap(find.text('Invites'));
      await tester.pumpAndSettle();
      expect(find.text('INVITATION LINKS'), findsOneWidget);
      await tester.tap(find.text('Requests'));
      await tester.pumpAndSettle();
      expect(find.text('JOIN REQUESTS'), findsOneWidget);
      await tester.tap(find.text('Members'));
      await tester.pumpAndSettle();
      // The tab pages scroll up and down; the pager itself sideways.
      final page = find
          .byWidgetPredicate((w) => w is Scrollable && w.axis == Axis.vertical)
          .first;
      await tester.scrollUntilVisible(find.text('Leave community'), 200,
          scrollable: page);
      expect(find.text('Leave community'), findsOneWidget);
      await tester.scrollUntilVisible(find.byTooltip('Moderate @alice'), -200,
          scrollable: page);

      await tester.tap(find.byTooltip('Moderate @alice'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Remove @alice from the community?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Remove'));
      await tester.pumpAndSettle();
      expect(api.removed, <String>['comm_1:acct_alice']);
      expect(find.byTooltip('Moderate @alice'), findsNothing);
    });

    testWidgets('a plain member can only leave', (tester) async {
      final api = _Api()..me = 'acct_alice';
      final state = _state(api);
      state.session = const Session(
        baseUrl: _origin,
        token: 'tok',
        accountId: 'acct_alice',
        deviceId: 'dev_alice',
        username: 'alice',
      );
      await tester.pumpWidget(_app(CommunityDetailsScreen(
        state: state,
        community: Community(id: 'comm_1', name: 'Club'),
      )));
      await tester.pumpAndSettle();

      expect(find.byTooltip('Moderate @owner'), findsNothing);
      expect(find.byType(TabBar), findsNothing);
      expect(find.text('INVITATION LINKS'), findsNothing);
      expect(find.text('JOIN REQUESTS'), findsNothing);
      expect(find.text('Leave community'), findsOneWidget);
    });
  });
}

Widget _app(Widget child) => MaterialApp(home: child);

AppState _state(ApiClient api) {
  return AppState(
    apiClientFactory: (_) => api,
    cryptoService: TestOnlyCryptoService(),
    localStore: MemoryLocalStore(),
    syncServiceFactory: (_, __) => _SyncService(),
  )
    ..api = api
    ..session = const Session(
      baseUrl: _origin,
      token: 'owner-token',
      accountId: 'acct_owner',
      deviceId: 'dev_owner',
      username: 'owner',
    );
}

class _Api extends ApiClient {
  _Api() : super(baseUrl: _origin);

  final List<String> createdLocators = <String>[];
  final List<({List<int> signingKey, String tag, List<int> signature})>
      createdBindings =
      <({List<int> signingKey, String tag, List<int> signature})>[];
  MembershipInviteLink? link;
  final List<String> previewed = <String>[];
  final List<String> requested = <String>[];
  final List<String> decisions = <String>[];
  final List<String> removed = <String>[];
  List<JoinRequest> pending = <JoinRequest>[];
  final List<JoinRequest> own = <JoinRequest>[];
  final List<MembershipInvite> invites = <MembershipInvite>[];
  bool previewDead = false;
  bool alreadyMember = false;
  String me = 'acct_owner';
  final Set<String> gone = <String>{};
  bool failModeration = false;
  bool failWrites = false;
  bool failEvents = false;
  final List<String> revokedInvites = <String>[];

  @override
  Future<MembershipInvite> createMembershipInvite(
    String token,
    InviteTargetKind kind,
    String targetId, {
    required String locator,
    required String anchorGroupId,
    required List<int> signingKey,
    required String bindingTag,
    required List<int> bindingSignature,
    int maxUses = 10,
    Duration lifetime = const Duration(days: 7),
  }) async {
    createdLocators.add(locator);
    createdBindings.add((
      signingKey: signingKey,
      tag: bindingTag,
      signature: bindingSignature,
    ));
    final invite = MembershipInvite(
      id: 'minv_${invites.length + 1}',
      maxUses: maxUses,
      uses: 0,
      expiresAt: DateTime.utc(2026, 11, 14),
    );
    invites.add(invite);
    return invite;
  }

  @override
  Future<List<MembershipInvite>> listMembershipInvites(
    String token,
    InviteTargetKind kind,
    String targetId,
  ) async =>
      List<MembershipInvite>.of(invites);

  @override
  Future<InvitePreview> previewMembershipInvite(
    String token,
    String locator,
  ) async {
    previewed.add(locator);
    if (previewDead) throw ApiException(404, '{"error":"not_found"}');
    return InvitePreview(
      kind: InviteTargetKind.group,
      targetName: 'Hikers',
      inviterUsername: 'alice',
      expiresAt: DateTime.utc(2026, 11, 14),
      alreadyMember: alreadyMember,
      binding: honestBinding(link!),
    );
  }

  @override
  Future<JoinRequest> requestToJoin(String token, String locator) async {
    requested.add(locator);
    final request = JoinRequest(
      id: 'jreq_${own.length + 1}',
      kind: InviteTargetKind.group,
      status: JoinRequestStatus.pending,
      createdAt: DateTime.utc(2026, 11, 7),
      targetName: 'Hikers',
      binding: honestBinding(link!),
    );
    own.add(request);
    return request;
  }

  @override
  Future<List<JoinRequest>> listOwnJoinRequests(String token) async =>
      List<JoinRequest>.of(own);

  DateTime? pausedUntil;
  List<CommunityTimeout> departed = <CommunityTimeout>[];
  bool failDeparted = false;

  @override
  Future<List<JoinRequest>> listJoinRequests(
    String token,
    InviteTargetKind kind,
    String targetId,
  ) async =>
      JoinRequestList(
        List<JoinRequest>.of(pending),
        invitesPausedUntil: pausedUntil,
      );

  @override
  Future<List<CommunityTimeout>> communityTimeouts(
    String token,
    String communityId,
  ) async {
    if (failDeparted) throw ApiException(500, '{"error":"internal"}');
    return List<CommunityTimeout>.of(departed);
  }

  @override
  Future<void> revokeMembershipInvite(String token, String inviteId) async {
    if (failWrites) throw ApiException(500, '{"error":"internal"}');
    revokedInvites.add(inviteId);
    invites.removeWhere((invite) => invite.id == inviteId);
  }

  @override
  Future<JoinRequest> decideJoinRequest(
    String token,
    String requestId, {
    required bool approve,
  }) async {
    if (failWrites) throw ApiException(500, '{"error":"internal"}');
    decisions.add('$requestId:${approve ? 'approve' : 'reject'}');
    final request = pending.firstWhere((r) => r.id == requestId);
    pending = pending.where((r) => r.id != requestId).toList();
    return request;
  }

  @override
  Future<List<ConversationMember>> communityMembers(
    String token,
    String communityId,
  ) async =>
      <ConversationMember>[
        ConversationMember(
            accountId: 'acct_owner', role: 'owner', username: 'owner'),
        if (!gone.contains('acct_alice'))
          ConversationMember(
              accountId: 'acct_alice', role: 'member', username: 'alice'),
      ];

  final List<String> moderation = <String>[];
  bool bobBanned = true;

  @override
  Future<CommunityRemoval> banCommunityMember(
      String token, String communityId, String accountId) async {
    moderation.add('ban:$communityId:$accountId');
    gone.add(accountId);
    return const CommunityRemoval(<({String conversationId, int? eventId})>[
      (conversationId: 'conv_chan', eventId: 9),
    ]);
  }

  @override
  Future<CommunityRemoval> kickCommunityMember(
      String token, String communityId, String accountId) async {
    moderation.add('kick:$communityId:$accountId');
    gone.add(accountId);
    return const CommunityRemoval(<({String conversationId, int? eventId})>[]);
  }

  @override
  Future<void> unbanCommunityMember(
      String token, String communityId, String accountId) async {
    moderation.add('unban:$communityId:$accountId');
    bobBanned = false;
  }

  @override
  Future<DateTime?> setMemberTimeout(
      String token, String communityId, String accountId, int seconds) async {
    moderation.add('timeout:$communityId:$accountId:$seconds');
    if (seconds == 0) {
      departed = departed.where((d) => d.accountId != accountId).toList();
    }
    return null;
  }

  @override
  Future<void> setChannelSlowMode(
      String token, String communityId, String channelId, int seconds) async {
    moderation.add('slow:$communityId:$channelId:$seconds');
  }

  @override
  Future<void> setInvitesPaused(
      String token, String communityId, int seconds) async {
    moderation.add('pause:$communityId:$seconds');
  }

  @override
  Future<List<CommunityBan>> communityBans(
          String token, String communityId) async =>
      <CommunityBan>[
        if (bobBanned)
          CommunityBan(
            accountId: 'acct_bob',
            username: 'bob',
            bannedBy: 'acct_owner',
            createdAt: DateTime.utc(2026, 11, 7),
          ),
      ];

  @override
  Future<ModerationState> moderationState(
      String token, String communityId) async {
    if (failModeration) throw ApiException(500, '{"error":"internal"}');
    return const ModerationState(
      invitesPausedUntil: null,
      slowModeSeconds: <String, int>{'chan_1': 30},
    );
  }

  @override
  Future<List<ModerationEvent>> moderationEvents(
      String token, String communityId) async {
    if (failEvents) throw ApiException(500, '{"error":"internal"}');
    return <ModerationEvent>[
      ModerationEvent(
        id: 'mod_1',
        actor: 'acct_owner',
        target: 'acct_bob',
        channelId: null,
        action: 'ban',
        createdAt: DateTime.utc(2026, 11, 7),
      ),
    ];
  }

  @override
  Future<CommunityRemoval> removeCommunityMember(
    String token,
    String communityId,
    String accountId, {
    String? leaveNotice,
  }) async {
    if (failWrites) throw ApiException(500, '{"error":"internal"}');
    removed.add('$communityId:$accountId');
    gone.add(accountId);
    return const CommunityRemoval(<({String conversationId, int? eventId})>[]);
  }
}

class _SyncService implements SyncService {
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
