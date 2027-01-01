import 'dart:async';
import 'dart:developer' as developer;
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter/foundation.dart'
    show
        defaultTargetPlatform,
        listEquals,
        mapEquals,
        setEquals,
        visibleForTesting;
import 'package:path_provider/path_provider.dart';

import '../crypto/app_payload.dart';
import '../crypto/community_info_codec.dart';
import '../crypto/poll.dart';
import '../crypto/link_preview.dart';
import '../crypto/message_format.dart';
import '../crypto/device_link_code.dart';
import '../crypto/history_transfer_service.dart';
import '../crypto/k2_transfer_crypto.dart';
import '../crypto/native_crypto_bindings.dart'
    show
        DeviceListBody,
        DeviceListFrankKey,
        DeviceListChange,
        DeviceListPair,
        K2LinkContext,
        K2TransferId,
        K2Verification,
        NativeCryptoException,
        idBytes;
import 'device_lists.dart';
import 'own_device_list_history.dart';
import 'community_info_book.dart';
import 'community_info_service.dart';
import 'community_name_search.dart';
import 'k1_restore.dart';
import 'k1_second_copy.dart';
import '../crypto/sha256.dart';
import '../crypto/k2_transcript.dart';
import '../crypto/attachment_crypto.dart';
import '../crypto/mls_commit_bundle.dart';
import '../crypto/crypto_service.dart';
import '../crypto/c7_move.dart'
    show C7Move, c7MovedCursorCount, c7MovedWalkPages;
import '../crypto/c7_import.dart'
    show c7FirstPageBytes, c7FirstPagePosts, c7HistoryRequestLimit;
import 'mls_self_update_policy.dart';
import '../push/push_service.dart';
import '../push/background_wake_runner.dart';
import '../push/notice_decisions.dart';
import '../push/wake_worker_bridge.dart' show WakeNoticeResult;
import '../storage/history_snapshot.dart'
    show HistoryConversation, HistoryImportContext, HistorySnapshot;
import '../storage/local_store.dart';
import '../sync/conversation_pause.dart';
import '../sync/sync_recovery.dart';
import '../sync/sync_service.dart';
import '../calls/call_controller.dart';
import '../calls/call_service.dart' show isTerminalCallState;
import '../calls/room/room_engine.dart' show RoomSession;
import 'api_client.dart';
import 'sealed_sender.dart';
import 'roles/ban_verdict.dart';
import 'roles/governance.dart';
import 'roles/governance_commands.dart';
import 'roles/posting_verdict.dart';
import 'roles/private_channel_membership.dart';
import 'roles/record_timeout_gap.dart';
import 'attachments.dart';
import 'client_config.dart';
import 'device_link_v3_models.dart';
import 'history_transfer_client.dart';
import 'composer_drafts.dart';
import 'errors.dart';
import 'membership_invite_link.dart';
import 'membership_models.dart';
import 'link_preview_service.dart';
import 'link_preview_thumbnail.dart';
import '../storage/message_search.dart';
import 'message_history.dart';
import '../storage/encrypted_database.dart'
    show
        LocalMessageKind,
        LocalMessage,
        LocalPin,
        LocalConversationPref,
        HistoryTransferProgress,
        HistoryTransferStage,
        historyTransferIncoming,
        localStorageErrorCode;
import 'models.dart';
import 'profile_models.dart';
import 'profile_service.dart';
import '../crypto/profile_record_codec.dart'
    show ProfileRecordException, ProfilePhoto;
import 'passkeys.dart';
import 'receipts_state.dart';
import 'report_key_announcer.dart';
import 'report_models.dart' show ReportInbox;
import '../crypto/franking.dart' show reportInboxInstanceOwner;
import '../crypto/owner_key_watch.dart';
import '../crypto/owner_proof_pins.dart';
import 'report_seed_store.dart';
import 'reports_service.dart';
import 'typing_state.dart';
import '../l10n/l10n.dart';
import 'account_recovery.dart';
import 'k1_backup.dart';
import 'screen_guard.dart';

export 'account_recovery.dart';
export 'membership_invite_link.dart';
export 'membership_models.dart';
export 'screen_guard.dart';

part 'app_state_membership.dart';
part 'app_state_reports.dart';
part 'app_state_passkeys.dart';
part 'app_state_recovery.dart';
part 'app_state_k1_backup.dart';
part 'app_state_k1_restore.dart';
part 'app_state_link_v3.dart';
part 'app_state_device_list.dart';
part 'app_state_l1_joins.dart';
part 'app_state_direct_chats.dart';
part 'app_state_l1_holds.dart';
part 'app_state_community_info.dart';
part 'app_state_profiles.dart';
part 'app_state_roles.dart';
part 'app_state_previews.dart';
part 'app_state_private_channels.dart';
part 'app_state_posting.dart';
part 'app_state_record_v3.dart';

typedef ApiClientFactory = ApiClient Function(String baseUrl);
typedef SyncServiceFactory = SyncService Function(String baseUrl, String token);

/// Whether the app can currently reach the server. Derived from sync
/// outcomes — a completed catch-up or a delivered realtime event — rather
/// than from optimistic socket state, so "Online" never claims more than the
/// app has actually observed.
enum ConnectionStatus { connecting, online, offline }

enum SessionLifecycle { initializing, ready, recoveryRequired }

enum PeerVerificationStatus { unverified, verified, changed }

enum SetupProbeState {
  idle,
  probing,
  reachable,
  invalidOrigin,
  insecureTransport,
  dnsFailure,
  tlsFailure,
  timedOut,
  notVeritra,
  unavailable,
}

class SetupProbeResult {
  const SetupProbeResult({
    required this.state,
    this.setupRequired,
    this.instanceName,
    this.passkeys,
    this.origin,
    this.accountRecovery,
  });

  const SetupProbeResult.idle() : this(state: SetupProbeState.idle);

  const SetupProbeResult.probing() : this(state: SetupProbeState.probing);

  final SetupProbeState state;
  final bool? setupRequired;
  final String? instanceName;

  /// What the server says about passkeys; null when off or not said (B7).
  final PasskeyServerInfo? passkeys;

  /// The canonical origin that was probed.
  final String? origin;

  /// Whether the server can recover a lost account (C12); null when an older
  /// server does not say.
  final bool? accountRecovery;

  bool get isReachable => state == SetupProbeState.reachable;

  /// The probe outcome in English; see [localizedMessage].
  String get message => localizedMessage(englishL10n);

  /// The probe outcome as a sentence for the connect screen.
  String localizedMessage(AppLocalizations l10n) {
    switch (state) {
      case SetupProbeState.idle:
        return '';
      case SetupProbeState.probing:
        return l10n.probeChecking;
      case SetupProbeState.reachable:
        final name = instanceName?.trim();
        return name == null || name.isEmpty
            ? l10n.probeReached
            : l10n.probeConnectedTo(name);
      case SetupProbeState.invalidOrigin:
        return l10n.probeInvalidOrigin;
      case SetupProbeState.insecureTransport:
        return l10n.probeInsecure;
      case SetupProbeState.dnsFailure:
        return l10n.probeDnsFailure;
      case SetupProbeState.tlsFailure:
        return l10n.probeTlsFailure;
      case SetupProbeState.timedOut:
        return l10n.probeTimedOut;
      case SetupProbeState.notVeritra:
        return l10n.probeNotVeritra;
      case SetupProbeState.unavailable:
        return l10n.probeUnavailable;
    }
  }
}

class IncomingCallSignal {
  const IncomingCallSignal(this.call, this.signal);
  final CallSession call;
  final Map<String, Object?> signal;
}

/// Operation keys for scoped busy/error state. A failure or in-flight request
/// for one operation must not disable unrelated controls.
/// Where push stands for this device (card I41).
enum PushState {
  /// Not started yet, or signed out.
  unknown,

  /// The server offers no push provider.
  serverDisabled,

  /// Waiting for the platform to hand over a token or endpoint.
  registering,

  /// No UnifiedPush distributor answered (Android without FCM).
  noDistributor,

  /// The platform or the server refused the registration.
  registrationFailed,

  /// The server accepted this device's registration.
  registered,
}

class Ops {
  static const send = 'send';

  /// D134: Retry or Discard of a paused conversation's stuck encryption
  /// update. Apart from [send], so the composer stays as it is.
  static const mlsUpdate = 'mls_update';
  static const attachment = 'attachment';
  static const pushTest = 'push_test';
  static const members = 'members';

  /// C1: invitations, join requests and community membership.
  static const membership = 'membership';

  /// C3: background community info sends (keys, requests, announcements).
  static const communityInfo = 'community_info';

  /// C6: background moderator report key announcements and requests.
  static const reportKeys = 'report_keys';
  static const blocks = 'blocks';
  static const profile = 'profile';
  static const mute = 'mute';

  /// K0: setting the recovery key (R3), and a recovery claim or its cancel
  /// (R4).
  static const recoveryKey = 'recovery_key';
  static const accountRecovery = 'account_recovery';

  /// B7: the passkey list and its changes.
  static const passkeys = 'passkeys';

  /// K2: the link screen of the existing device, and the claim form of the
  /// new one.
  static const deviceLink = 'device_link';
  static const deviceLinkClaim = 'device_link_claim';

  /// Refresh failures of the conversation and device lists. The lists keep
  /// their last good contents while this holds an error (card T44A).
  static const conversations = 'conversations';
  static const devices = 'devices';
  static String conversation(String id) => 'conversation:$id';
}

enum RequestBucket { chat, request, hidden }

/// D134: the control message that pauses a conversation, as the last MLS
/// outbox pass found it: its key, and whether the person may discard it.
typedef PausedMlsUpdate = ({String idempotencyKey, bool discardable});

/// D134: what [AppState.discardMlsUpdate] did.
enum MlsUpdateDiscard {
  /// Nothing: the update was no longer the one shown, or it was refused.
  notDone,

  /// The update was dropped.
  discarded,

  /// The update was dropped, and with it a role change, which is not made.
  roleChangeNotMade,
}

/// Why the stored message-request state is not in use: the read failed
/// (tried again later) or the value could not be decoded.
enum _RequestStateFault { unreadable, undecodable }

/// The newest event id a sync pass fetched, as a floor for a leave that
/// cannot be dated by the server (D70). It counts only for the session
/// generation it was recorded under: a value from another session's pass
/// says nothing about this one's events, so it is 0 then.
@visibleForTesting
int passFetchedFloor({
  required int fetchedThrough,
  required int fetchedGeneration,
  required int sessionGeneration,
}) =>
    fetchedGeneration == sessionGeneration ? fetchedThrough : 0;

/// C3 conversion: the stored event, ids only, that tells the members of
/// both conversations a channel moved (server `ChannelMovedEventType`).
const String channelMovedEventType = 'conversation.channel_moved';

/// One `conversation.channel_moved` event: ids and the new access mode.
typedef _ChannelMove = ({
  String channel,
  String from,
  String to,
  String access,
  String? movedBy,
});

extension on _ChannelMove {
  bool get private => access == 'private';
}

/// What a device owes the server in key packages (see
/// [AppState._keyPackageNeedSetting]): the count, the last Welcome counted,
/// and the refills after low-supply hints since [refillsFrom] (milliseconds).
typedef _KeyPackageNeed = ({
  int need,
  String? welcome,
  int refills,
  int refillsFrom,
});

class AppState extends ChangeNotifier
    implements
        ConversationAuthority,
        ConversationCommunitySource,
        DirectChatSource,
        VerifiedRoleSource,
        C7ChannelListSource {
  AppState({
    required this.apiClientFactory,
    required this.cryptoService,
    required this.localStore,
    required this.syncServiceFactory,
    MobilePushService? pushService,
    this.attachmentService,
    this.config = ClientConfig.production,
    ReceiptPreferences? receiptPreferences,
    ReportSeedStore? reportSeedStore,
    this.passkeyClient = const UnsupportedPasskeyClient(),
    PasskeyPlatform? passkeyPlatform,
    List<String>? passkeyAppleDomains,
    ScreenGuard? screenGuard,
  })  : reportSeedStore = reportSeedStore ?? MemoryReportSeedStore(),
        passkeyPlatform =
            passkeyPlatform ?? passkeyPlatformOf(defaultTargetPlatform),
        passkeyAppleDomains = passkeyAppleDomains ??
            parsePasskeyDomains(passkeyAppleDomainsDefine),
        pushService = pushService ?? DisabledMobilePushService(),
        receiptPreferences = receiptPreferences ??
            ReceiptPreferences(MemoryReceiptPreferenceStore()),
        screenGuard = screenGuard ?? const PlatformScreenGuard() {
    composerDrafts.onChanged = _draftChanged;
    if (cryptoService case final ConversationAuthorityConsumer consumer) {
      consumer.conversationAuthority = this;
    }
    // L1 (D94): the pins the native add gate and leaf judge use.
    if (cryptoService case final DeviceListCryptoService lists) {
      final pins = DeviceListPins(
        store: localStore,
        source: _AppDeviceListSource(this),
        verifier: lists,
        onSendersMarked: _sendersMarked,
      );
      _deviceListPins = pins;
      _ownListHistory = OwnDeviceListHistory(pins);
      lists.deviceListPins = pins;
    }
    // Read the saved switch now so the settings screen shows it at once.
    unawaited(this.receiptPreferences.loaded);
  }

  /// The "send read receipts" switch (W5).
  final ReceiptPreferences receiptPreferences;

  /// The platform's passkey ceremonies (B7); Linux and tests use the
  /// unsupported one.
  final PasskeyClient passkeyClient;
  final PasskeyPlatform passkeyPlatform;

  /// Screen guard service (e.g. Android FLAG_SECURE).
  final ScreenGuard screenGuard;

  /// Hostnames compiled into the build's associated domains (iOS, macOS).
  final List<String> passkeyAppleDomains;

  /// Passkeys of the signed-in account, as last read.
  List<PasskeyRecord> passkeyList = const <PasskeyRecord>[];
  bool passkeysLoaded = false;

  /// A passkey was added to or removed from this account somewhere else.
  PasskeyNotice? passkeyNotice;

  /// Passkey row IDs this device changed itself, so its own sync events do
  /// not raise a notice.
  final Set<String> _ownPasskeyChanges = <String>{};

  /// The approved-device list pins (L1); null without an L1 engine.
  DeviceListPins? _deviceListPins;

  /// This account's own list versions, kept for a server that loses them.
  OwnDeviceListHistory? _ownListHistory;
  Future<void>? _ownListTending;

  /// The read of this account's own list under way ([_readOwnList]).
  ({Session owner, Future<DeviceListStatus> status})? _ownListRead;

  /// What the server last refused to take back, so the same is not sent
  /// again before something changes ([_sendLostListVersions]).
  ({String token, int server, int own})? _ownListRefused;
  DateTime? _ownListSentAt;

  /// The shortest gap between two background tries.
  @visibleForTesting
  Duration ownListRestoreInterval = const Duration(minutes: 1);

  /// This account has no approved-device list yet (from before L1): its
  /// devices are added to no chat until the user reviews them once.
  bool ownDeviceListMissing = false;

  /// This account's verified head names no recovery key (L1 design,
  /// "Existing accounts"). With a key the server reports configured, that
  /// key is from before L1 and must be typed once (see
  /// [AppStateDeviceList.recoveryKeyNeedsConfirmation]).
  bool _ownHeadWithoutRecoveryKey = false;

  /// This device was enrolled by recovery, its own verified pin does not
  /// list it, and no signed recovery version waits to be posted: the held
  /// seed is gone or does not match, so the recovery key must be typed again
  /// (L1 design, "Recovery when every device is lost", step 4).
  bool recoveryListNeedsRetype = false;

  /// The last restore list held old-format (VBK2) copies, which are never
  /// opened (K1-6). Only the screen's note reads it.
  bool k1LegacyBackupsRefused = false;

  /// Delivery and read cursors of the other members (W5).
  final ReceiptsState receipts = ReceiptsState();

  /// Who is typing (W5). Ephemeral, memory only.
  final TypingState typing = TypingState();

  /// Where an instance owner's report-key seed is kept (C6, D95). Memory only
  /// unless the build passes protected storage.
  final ReportSeedStore reportSeedStore;

  /// Encrypts and decrypts attachment files; only demo builds have it.
  final AttachmentCryptoService? attachmentService;

  final ApiClientFactory apiClientFactory;
  final ClientConfig config;
  final CryptoService cryptoService;
  final LocalStore localStore;
  final SyncServiceFactory syncServiceFactory;
  final MobilePushService pushService;

  /// Strings for the messages AppState stores for the UI (errors, recovery
  /// and probe text). `AppShell` sets it to the app's locale (T44C); English
  /// before the shell first builds and where no shell is built. Text already
  /// stored keeps its language. Push data never carries any of it.
  AppLocalizations l10n = englishL10n;

  /// How long sign-out waits for the server to revoke the token before it
  /// gives up. The local wipe never waits on it: the device is signed out
  /// either way, and an unrevoked token expires on its own.
  @visibleForTesting
  Duration signOutRevokeTimeout = const Duration(seconds: 5);

  Session? session;
  ApiClient? api;

  /// L2-3: the sealed sender state for [api]'s origin, while the crypto
  /// service can send and open sealed messages; and the client that posts
  /// them, which never carries the session.
  SealedSender? sealedSender;
  SealedPostClient? _sealedPost;

  /// L2-3: the owner report key differences waiting for the person (a key
  /// changed, an owner added or gone), as last read from this device's
  /// proof recipients and the server's latest listing. Until accepted,
  /// sealed messages are tagged only to the proof recipients from before. Settings shows a warning
  /// while it is not empty.
  List<OwnerKeyReviewItem> ownerKeyReview = const <OwnerKeyReviewItem>[];
  SyncService? sync;
  StreamSubscription<Map<String, Object?>>? _syncSubscription;
  StreamSubscription<PushEvent>? _pushSubscription;
  String? _pushSubscriptionId;
  String? _pushInstance;
  bool pushConfigured = false;

  /// The conversations as they are shown: a direct chat is always with the
  /// person this device knows it to be with, whatever the server lists.
  List<Conversation> get conversations => _conversations;
  set conversations(List<Conversation> list) {
    _conversations = _withDirectPeople(list, _conversations);
    _noteRenamedChats();
  }

  List<Conversation> _conversations = <Conversation>[];

  /// As what each conversation was last shown, also one that is not listed now.
  final Map<String, ({bool direct, String? person})> _shownAs =
      <String, ({bool direct, String? person})>{};

  /// Direct chats shown with another person, or as a group, since they were
  /// last opened: nothing is sent in them until the person opened them again.
  final Set<String> _renamedChats = <String>{};

  /// Whom the message being encrypted now was written to, by conversation: a
  /// send can wait or upload for long, and goes to that person or nobody.
  final Map<String, String?> _sendingTo = <String, String?>{};
  List<Device> devices = <Device>[];
  // Hydrated from the server list endpoints after auth; also updated
  // locally when records are created from this device.
  List<Community> communities = <Community>[];
  Map<String, List<Channel>> channelsByCommunity = <String, List<Channel>>{};

  /// C1 v3: communities the server lists but [refreshCommunities] hides
  /// because their shared group is not the one a verified invitation pinned.
  /// Hidden is not gone: nothing that cleans up after a left community runs
  /// for them.
  Set<String> inviteAnchorHiddenCommunities = <String>{};
  List<Invite> invites = <Invite>[];
  Map<String, List<ReceivedMessageEnvelope>> messagesByConversation =
      <String, List<ReceivedMessageEnvelope>>{};
  List<MessageEnvelope> pendingOutbox = <MessageEnvelope>[];
  final Map<String, ConversationHistory> _history =
      <String, ConversationHistory>{};
  final Map<String, OutboxDeliveryState> _outboxStates =
      <String, OutboxDeliveryState>{};
  final Map<String, PendingEnvelopeRecord> _outboxRecords =
      <String, PendingEnvelopeRecord>{};
  String? selectedConversationId;

  /// Unsent composer text and reply targets, in memory only (T49C-4). Not
  /// part of what [notifyListeners] reports; cleared when the session ends.
  final ComposerDrafts composerDrafts = ComposerDrafts();

  /// K2 device link v3 (app_state_link_v3.dart). [activeDeviceLink] is the
  /// link this device made; [pendingDeviceLinkClaim] is this device's own
  /// waiting claim; [historyTransferStatus] is the history copy, if one is
  /// open.
  DeviceLinkV3View? activeDeviceLink;
  DeviceLinkV3Record? _activeLinkRecord;
  _PendingLinkV3? _pendingLink;
  Timer? _linkPollTimer;
  Timer? _transferTimer;
  bool _transfersRunning = false;
  HistoryTransferStatus? historyTransferStatus;

  /// Where the history copy keeps its ciphertext files; the app's private
  /// support directory unless a test provides one.
  Future<String> Function()? historyTransferDirectory;

  /// The transport of the history copy; the real client unless a test
  /// provides one.
  HistoryTransferTransport Function(String origin)?
      historyTransferTransportFactory;
  Map<String, LocalConversationPref> conversationPrefs = {};
  final Map<String, List<LocalPin>> _pins = {};

  /// The channel the open chat is showing, for a community's shared group
  /// (C0): that group holds every open channel, so which one a post goes to,
  /// and which posts are listed, comes from here. Set by the chat screen.
  final Map<String, String> _selectedChannels = {};

  /// C4: the owner's automatic election cancels waiting out their random
  /// delay, by record group ([RoleActions]).
  final Map<String, Timer> _ownerCancelTimers = <String, Timer>{};

  /// C4 leave proof in the commit: record groups this device is leaving
  /// right now (between its signed leave statement and the server's
  /// answer), which the sync pass must not void with a self-update.
  final Set<String> _leavingRecordGroups = <String>{};

  /// C4: when each group's next void of a cancelled leave may be tried
  /// (`_voidCancelledLeaves`). In memory: a restart tries again at once.
  final Map<String, DateTime> _leaveVoidNotBefore = <String, DateTime>{};

  /// The spacing between two tries to void one cancelled leave.
  static const leaveVoidRetry = Duration(minutes: 10);

  /// How often one leave sends its proof: once, and once more when another
  /// device of this account changed the group between the proof and the
  /// leave ([_leaveWithProof]). The server takes two leaves' notices an hour.
  static const leaveAttempts = 2;

  /// Record groups whose leave the server just refused because the proof
  /// was no longer good (409 `leave_notice_stale`).
  final Set<String> _staleLeaves = <String>{};

  /// C6: this account's report public key on this device (canonical base64,
  /// '' when it holds no seed), cached per server and account so a sync
  /// pass reads the keystore once. Cleared when the seed changes.
  ({String baseUrl, String accountId, String key})? _reportKeyMemo;

  /// C6: record groups where the server does not list this device's key as
  /// this account's moderator inbox, by key: nothing is announced there
  /// until the seed changes (one lookup per session, not per pass).
  final Map<String, String> _reportKeyUnlisted = <String, String>{};
  bool _reportKeyAnnouncing = false;
  final Random _ownerCancelRandom = Random.secure();

  /// C4 server succession: when this device last asked the server to make
  /// it the owner of a record group it owns by the record ([RoleActions]).
  final Map<String, DateTime> _successionAskedAt = <String, DateTime>{};

  /// Kinds of conversations whose MLS group this device is creating before
  /// they are in [conversations] (C4: the creator's own kind decides
  /// whether the group carries a role record).
  final Map<String, String> _creatingKinds = <String, String>{};

  // C3 (app_state_community_info.dart).
  CommunityInfoService? _infoService;
  String? _infoServiceOwner;
  Session? _infoServiceSession;
  bool _infoRefreshRunning = false;
  bool _infoRefreshAgain = false;
  DateTime? _lastInfoRefresh;
  final Map<String, bool> _infoAdminOf = {};
  final Map<String, Future<void>> _infoPublishing = {};

  /// Private channels' conversations with a key renewal that no member can
  /// run: no verified owner or admin is in the channel (C3, D115).
  Set<String> _infoRenewalStuck = const <String>{};

  /// Wakes the info pass when a deferred remote-removal rotation's turn
  /// comes (C3, "Remote removals: who rotates"). Foreground only.
  Timer? _infoRotationTimer;

  /// The verified C4 role source for community info until the C4 client
  /// wiring makes this class one; tests set it.
  @visibleForTesting
  VerifiedRoleSource? debugInfoRoleSource;
  Set<String> starredMessages = {};

  /// Conversation descriptors copied from another device (K2). Historical
  /// metadata only: never a live conversation, member list or permission.
  Map<String, HistoryConversation> _copiedHistory = {};
  bool mentionsInMutedChats = true;

  /// Whether Android FLAG_SECURE protects chats against AI-assistant screen
  /// reading and screenshots. Stored under `screen_guard_chats`. Defaults to true.
  bool screenGuardChats = true;

  /// Whether chat rows quote the last message (U12, D131). Stored under
  /// `u12.chat_previews`. Defaults to true.
  bool showChatPreviews = true;

  /// Whether calls may connect directly (D56/D134). Off by default: calls
  /// relay through TURN and the other side never sees this device's network
  /// address. Stored under `d134.direct_calls`.
  bool allowDirectCalls = false;

  /// Whether a community invitation from someone this account shares no
  /// group or conversation with is refused (owner decision 2026-11-21). Off
  /// by default. Stored per server and account
  /// (`loadCommunityInvitesSharedOnly`).
  bool communityInvitesSharedOnly = false;

  /// A new join request is waiting for this account as an owner or admin
  /// (`account.join_request`, owner decision 2026-11-21). The event names no
  /// one: the notice says only "New join request".
  bool joinRequestNotice = false;

  /// The message each chat row quotes, by conversation. `source` is the
  /// history it was taken from (null: read straight from the local store), so
  /// a newer history is noticed by identity.
  final Map<String, ({ConversationHistory? source, LocalMessage? row})>
      _previewMemo = {};
  final Set<String> _previewLoading = <String>{};

  int _activeChatViews = 0;

  /// Whether the screen guard is currently active (setting enabled and at least
  /// one chat view active).
  bool get isScreenGuardActive => screenGuardChats && _activeChatViews > 0;

  @visibleForTesting
  int get activeChatViewsForTesting => _activeChatViews;

  /// Which links this device may fetch to build a preview for a message it
  /// sends (B2). Receivers never fetch. Stored under `b2.link_preview`.
  LinkPreviewMode linkPreviewMode = LinkPreviewMode.allowListed;

  /// Replaceable in tests; the default builds previews over HTTPS.
  LinkPreviewService linkPreviews = LinkPreviewService(
    thumbnailEncoder: encodePngThumbnail,
  );
  final Set<String> _previewPending = <String>{};
  @override
  String? roleOf(String conversationId, String accountId) {
    // C4: a verified record names the role; the server's word is a hint
    // only for a group without one.
    final record = governanceOf(conversationId);
    if (record != null) return record.roleOf(accountId).name;
    final memberRole = membersFor(
      conversationId,
    ).where((m) => m.accountId == accountId).firstOrNull?.role;
    if (memberRole != null) return memberRole;
    final conv = conversations.where((c) => c.id == conversationId).firstOrNull;
    if (conv != null) {
      if (conv.createdBy != null && conv.createdBy == accountId) return 'owner';
      if (conv.communityId != null) {
        final comm =
            communities.where((c) => c.id == conv.communityId).firstOrNull;
        if (comm?.createdBy != null && comm!.createdBy == accountId) {
          return 'owner';
        }
      }
      if (accountId == session?.accountId) {
        if (conv.currentRole != null) return conv.currentRole;
        if (conv.communityId != null) {
          final commRole = communityRole(conv.communityId!);
          if (commRole != null) return commRole;
        }
      }
    }
    return null;
  }

  @visibleForTesting
  GovernanceState? Function(String conversationId)?
      governanceOverrideForTesting;

  @override
  GovernanceState? governanceOf(String conversationId) {
    if (governanceOverrideForTesting != null) {
      final override = governanceOverrideForTesting!(conversationId);
      if (override != null) return override;
    }
    try {
      // A community channel is judged by its shared group's record (C0).
      return cryptoService.governanceOf(
        recordGroupFor(conversationId) ?? conversationId,
      );
    } catch (_) {
      return null;
    }
  }

  Channel? _findChannel(String? channelId) {
    if (channelId == null) return null;
    for (final list in channelsByCommunity.values) {
      for (final ch in list) {
        if (ch.id == channelId) return ch;
      }
    }
    return null;
  }

  @override
  bool serverRestrictsPosting(String conversationId, String? channelId) {
    final conv = conversations.where((c) => c.id == conversationId).firstOrNull;
    if (conv != null && conv.postingRestricted) return true;
    final chId = channelId ?? conv?.channelId;
    if (chId != null) {
      final ch = _findChannel(chId);
      if (ch != null && ch.kind == 'announcement') return true;
    }
    return false;
  }

  /// C2: reports whether the signed-in user may post in [conversationId]
  /// (and optional [channelId]). When posting is restricted (announcement
  /// channel or admin-only posting), only owners and admins may post.
  bool mayPost(String conversationId, {String? channelId}) {
    final localAccount = session?.accountId;
    if (localAccount == null) return true;
    final record = governanceOf(conversationId);
    final serverRestricted = serverRestrictsPosting(conversationId, channelId);
    final restricted = (record?.isRestricted(channelId: channelId) ?? false) ||
        serverRestricted;
    if (!restricted) return true;

    // Restricted: only owner and admin may post.
    if (record != null) {
      return record.rankOf(localAccount) >= BuiltInRole.admin.rank;
    }
    final role = roleOf(conversationId, localAccount);
    return role == 'owner' || role == 'admin';
  }

  /// The local account's role in [communityId].
  String? communityRole(String communityId) {
    final community = communities.where((c) => c.id == communityId).firstOrNull;
    if (community != null &&
        community.createdBy != null &&
        community.createdBy == session?.accountId) {
      return 'owner';
    }
    if (community?.sharedConversationId != null) {
      final shared = conversations
          .where((c) => c.id == community!.sharedConversationId)
          .firstOrNull;
      if (shared?.currentRole != null) return shared!.currentRole;
    }
    for (final c in conversations) {
      if (c.communityId == communityId && c.currentRole != null) {
        return c.currentRole;
      }
    }
    return null;
  }

  /// Reports whether the signed-in user may create channels in [communityId].
  /// Only owners and admins may create channels (owner decision).
  bool canCreateChannel(String communityId) {
    final localAccount = session?.accountId;
    if (localAccount == null) return false;
    final community = communities.where((c) => c.id == communityId).firstOrNull;
    if (community?.sharedConversationId != null) {
      final record = governanceOf(community!.sharedConversationId!);
      if (record != null) {
        return record.rankOf(localAccount) >= BuiltInRole.admin.rank;
      }
    }
    // No verified record: a server hint for availability only (the server
    // checks every write). The refreshed roster is the fresher hint; the
    // conversation's role stands in until it has loaded.
    if (_channelCreationAccessKnown(communityId)) {
      return mayCreateCommunityChannel(communityId);
    }
    final role = communityRole(communityId);
    return role == 'owner' || role == 'admin';
  }

  @override
  Set<String> memberAccounts(String conversationId) =>
      membersFor(conversationId).map((m) => m.accountId).toSet();
  @override
  String? conversationKind(String conversationId) =>
      _creatingKinds[conversationId] ??
      conversations.where((c) => c.id == conversationId).firstOrNull?.kind;
  @override
  String? shownDirectPerson(String conversationId) =>
      _sendingTo.containsKey(conversationId)
          ? _sendingTo[conversationId]
          : _shownPerson(conversationId);
  @override
  bool nameOutOfDate(String conversationId) =>
      _renamedChats.contains(conversationId);
  @override
  void directPersonLearned(String conversationId) => _announceDirectPeople();
  @override
  String? conversationChannel(String conversationId) =>
      conversations.where((c) => c.id == conversationId).firstOrNull?.channelId;

  /// The community's open and announcement channels routed through
  /// [conversationId] (C7: the channels a `history_sync` names and a
  /// newcomer adopts). The server's list: a channel it leaves out is not
  /// handed over (fails closed); one it adds gets a zero slot.
  @override
  List<String> c7Channels(String conversationId) => <String>[
        for (final channels in channelsByCommunity.values)
          for (final channel in channels)
            if (channel.kind != 'private' &&
                channel.isRouted &&
                channel.conversationId == conversationId)
              channel.id,
      ];

  @override
  String? privateGroupChannel(String conversationId) {
    for (final channels in channelsByCommunity.values) {
      for (final channel in channels) {
        if (channel.kind == 'private' &&
            channel.isRouted &&
            channel.conversationId == conversationId) {
          return channel.id;
        }
      }
    }
    return null;
  }

  @override
  String? conversationCommunity(String conversationId) => conversations
      .where((c) => c.id == conversationId)
      .firstOrNull
      ?.communityId;
  bool isArchived(String id) => conversationPrefs[id]?.archivedAt != null;
  bool isChatPinned(String id) => conversationPrefs[id]?.pinnedAt != null;
  List<LocalPin> pinsFor(String id) {
    final channel = selectedChannelFor(id);
    return (_pins[id] ?? const <LocalPin>[])
        .where(
          (p) =>
              p.expiresAt > DateTime.now().millisecondsSinceEpoch &&
              (channel == null || p.channelId == channel),
        )
        .toList();
  }

  bool canPinMessages(String id) => pinAllowed(
        kind: conversationKind(id),
        role: roleOf(id, session?.accountId ?? ''),
        // W8: the admin-only switch in the verified record (format 3).
        adminsOnly: governanceOf(id)?.adminsOnlyPins ?? false,
      );

  Future<void> setMentionsInMutedChats(bool value) async {
    mentionsInMutedChats = value;
    await localStore.saveSetting('w8.mentions_muted', '$value');
    notifyListeners();
  }

  Future<void> setAllowDirectCalls(bool value) async {
    allowDirectCalls = value;
    await localStore.saveSetting(directCallsSetting, '$value');
    notifyListeners();
  }

  Future<void> setScreenGuardChats(bool value) async {
    screenGuardChats = value;
    await localStore.saveSetting('screen_guard_chats', '$value');
    _updateScreenGuard();
    notifyListeners();
  }

  void enterChatView() {
    _activeChatViews++;
    _updateScreenGuard();
  }

  void leaveChatView() {
    if (_activeChatViews > 0) {
      _activeChatViews--;
      _updateScreenGuard();
    }
  }

  void _updateScreenGuard() {
    unawaited(screenGuard.setSecure(isScreenGuardActive));
  }

  Future<void> setLinkPreviewMode(LinkPreviewMode mode) async {
    linkPreviewMode = mode;
    await localStore.saveSetting('b2.link_preview', mode.name);
    notifyListeners();
  }

  Future<void> setConversationArchived(String id, bool archived) async {
    final old = conversationPrefs[id];
    await _saveConversationPref(
      LocalConversationPref(
        conversationId: id,
        archivedAt: archived ? DateTime.now().millisecondsSinceEpoch : null,
        pinnedAt: old?.pinnedAt,
      ),
    );
  }

  Future<void> setChatPinned(String id, bool pinned) async {
    final old = conversationPrefs[id];
    await _saveConversationPref(
      LocalConversationPref(
        conversationId: id,
        archivedAt: old?.archivedAt,
        pinnedAt: pinned ? DateTime.now().millisecondsSinceEpoch : null,
      ),
    );
  }

  Future<void> _saveConversationPref(LocalConversationPref pref) async {
    await localStore.saveConversationPref(pref);
    conversationPrefs = {...conversationPrefs, pref.conversationId: pref};
    notifyListeners();
  }

  Future<void> toggleMessageStar(LocalMessage message) async {
    await localStore.setStarred(
      message.key,
      !starredMessages.contains(message.key),
    );
    starredMessages = await localStore.loadStarred();
    notifyListeners();
  }

  /// How long the chat offers Undo after "Delete for me" (U16, D133).
  static const deleteForMeUndoShown = Duration(seconds: 8);

  /// When a hide becomes final if the chat's Undo snackbar never reported
  /// closing. Normally its closing makes the hide final first.
  @visibleForTesting
  Duration deleteForMeUndoWindow = const Duration(seconds: 10);

  /// Hides whose Undo is still offered, by message key, each with the timer
  /// that makes it final.
  final Map<String, Timer> _undoableHides = <String, Timer>{};

  /// "Delete for me" (U16, D133): the message leaves every view at once and
  /// is deleted for good when the Undo window closes ([finishDeleteForMe]),
  /// or on the next start if the app is stopped first. Returns whether it
  /// was hidden.
  Future<bool> deleteMessageForMe(LocalMessage message) async {
    final hidden =
        await localStore.hideMessage(message.conversationId, message.key);
    if (hidden) {
      final key = message.key;
      _undoableHides.remove(key)?.cancel();
      _undoableHides[key] =
          Timer(deleteForMeUndoWindow, () => unawaited(finishDeleteForMe(key)));
    }
    await refreshHistory(message.conversationId);
    return hidden;
  }

  /// Undo for [deleteMessageForMe] while its window is open. Returns false
  /// when the window has closed or the message changed in the meantime (an
  /// edit, a delete for everyone, an expiry): it then stays deleted.
  Future<bool> undoDeleteForMe(LocalMessage message) async {
    final timer = _undoableHides.remove(message.key);
    if (timer == null) return false;
    timer.cancel();
    var restored = false;
    try {
      restored = await localStore.unhideMessage(message.key);
    } catch (_) {
      // It stays hidden; the next start makes the hide final.
    }
    _previewMemo.remove(message.conversationId);
    await refreshHistory(message.conversationId);
    return restored;
  }

  /// Closes the Undo window of [key]: the hide becomes final now.
  Future<void> finishDeleteForMe(String key) async {
    _undoableHides.remove(key)?.cancel();
    try {
      await localStore.finishHiddenMessages(only: {key});
    } catch (_) {
      // The message stays hidden; the next start finishes it.
    }
  }

  /// Makes every open Undo window final (a session ends or the app closes).
  /// Best effort: the next start finishes whatever this misses.
  void _finishUndoableHides() {
    if (_undoableHides.isEmpty) return;
    final keys = _undoableHides.keys.toSet();
    for (final timer in _undoableHides.values) {
      timer.cancel();
    }
    _undoableHides.clear();
    unawaited(
        localStore.finishHiddenMessages(only: keys).catchError((Object _) {}));
  }

  Future<void> _ensureConversationAuthority(
    String id, {
    ApiClient? client,
  }) async {
    if (cryptoService is! ConversationAuthorityConsumer) return;
    if (membersByConversation.containsKey(id)) return;
    final current = session;
    client ??= api;
    if (current == null || client == null) return;
    final members = await client.conversationMembers(current.token, id);
    membersByConversation = {...membersByConversation, id: members};
    _noteRosterPeers(id);
  }

  List<int>? _activeLinkSecret;
  // L1-3: the random this device committed to when it made the link; it is
  // revealed only after the native accept of the claim.
  List<int>? _activeLinkSourceRandom;
  void _clearLinkSecret() {
    _activeLinkSecret?.fillRange(0, _activeLinkSecret!.length, 0);
    _activeLinkSecret = null;
    _activeLinkSourceRandom?.fillRange(0, _activeLinkSourceRandom!.length, 0);
    _activeLinkSourceRandom = null;
  }

  DeviceLinkClaimView? pendingDeviceLinkClaim;

  /// K0 recovery (app_state_recovery.dart). [recoveryKeyStatus] is the
  /// server's view of this account's recovery key and any waiting recovery;
  /// [pendingAccountRecovery] is this device's own waiting claim;
  /// [recoveryFollowUp] is the step a recovered device must finish before
  /// its chats open.
  RecoveryKeyStatus? recoveryKeyStatus;
  PendingAccountRecovery? pendingAccountRecovery;
  RecoveryFollowUpStep? recoveryFollowUp;
  // U23: whether this device's follow-up began with the restore step, as
  // stored when the recovery finished; null when nothing was stored (a
  // follow-up begun by an earlier build).
  bool? _recoveryFollowUpWithRestore;
  String? _passwordLeakDay;
  // K0 step 8: whether this device came from a completed recovery, and the
  // conversations it was last found to have no MLS group for.
  bool _recoveredDevice = false;
  // The session generation [_recoveredDevice] was read for; until it is the
  // current one, sends wait for the read (and refuse if it fails).
  int _recoveredMarkGeneration = -1;
  Future<void>? _recoveredMarkLoad;
  final Set<String> _grouplessConversations = <String>{};
  // Conversations whose group was read once; the list refresh reads only
  // new ones, and a Welcome clears the group-less mark.
  final Set<String> _grouplessChecked = <String>{};
  // The last loaded member list said no other account: kept while a
  // membership event drops the list until it is read again.
  final Set<String> _lastKnownNoPeer = <String>{};

  // See [AccountRecoveryActions.waitingToBeAddedAgain]: the conversations it holds
  // for, and those already read since they were last listed.
  final Set<String> _waitingForReadd = <String>{};
  final Set<String> _readdChecked = <String>{};

  /// Conversations with a send held until then ([sendHeldForReadd]).
  final Set<String> _heldForReadd = <String>{};
  Timer? _recoveryPollTimer;

  /// K1 automatic backups (app_state_k1_backup.dart): this device's state,
  /// whether a run is under way, and the desktop hourly check.
  K1BackupState? _k1State;
  bool _k1Running = false;
  bool _k1RerunRequested = false;
  Timer? _k1Timer;

  /// Where the second copy goes (K1-5): a desktop folder, or an Android
  /// document tree through the channel. Tests replace it.
  @visibleForTesting
  K1SecondCopyWriter k1SecondCopyWriter = const PlatformK1SecondCopyWriter();

  /// The phone second-copy channel (Android folder pick, iOS export).
  @visibleForTesting
  K1SecondCopyChannel k1SecondCopyChannel = const K1SecondCopyChannel();

  /// The clock K1 schedules read; tests move it.
  @visibleForTesting
  DateTime Function() k1Clock = () => DateTime.now().toUtc();

  /// Desktop apps keep running in the tray (W4), so they check hourly;
  /// phones run when the app is opened (D91, until D52).
  @visibleForTesting
  bool k1DesktopTimerEnabled =
      Platform.isLinux || Platform.isWindows || Platform.isMacOS;
  DateTime? _recoveryStatusReadAt;
  String? error;
  bool busy = false;
  // Distinguishes "still fetching the first page" from "genuinely empty" so
  // the UI doesn't show a misleading empty state during cold start. Each list
  // hydrated after auth carries its own flag so screens can show a spinner
  // until their first fetch resolves.
  bool conversationsLoaded = false;
  bool communitiesLoaded = false;
  final Map<String, bool> _channelCreationAccess = {};
  Session? _channelCreationSession;
  int _channelCreationGeneration = 0;
  int _communityRefreshRequest = 0;

  bool invitesLoaded = false;

  /// True when the last [refreshInvites] could not list the invites. The
  /// listing stays best-effort for everyone else, but the invite screen says
  /// so instead of showing an empty list.
  bool invitesLoadFailed = false;
  bool devicesLoaded = false;
  final Set<String> _loadingMessageConversations = <String>{};
  final Map<String, String> _messageLoadErrors = <String, String>{};
  AccountSyncEngine? _syncOwner;
  LocalSyncLease? _syncLease;
  int _sessionGeneration = 0;
  int _sessionEnds = 0;

  /// Bumped as the first step of every local sign-out, before any await,
  /// and by nothing else. `session` stays set for several awaits while the
  /// sign-out runs; work that captured this value under the old session and
  /// sees it changed must drop its result. Unlike the private session
  /// generation it does not move when sync restarts, so it never drops
  /// work of a session that is still running.
  int get sessionEndGeneration => _sessionEnds;

  int _sessionsEnding = 0;

  /// True while a local sign-out runs. `session` is still set then, but it
  /// already belongs to the past: nothing may be shown or stored for it.
  /// Covers work that starts inside the window, which a value captured from
  /// [sessionEndGeneration] at its start cannot see.
  bool get sessionEnding => _sessionsEnding > 0;

  AttachmentOrphanSweeper? _orphanSweeper;

  /// Removes attachment working files a crash left behind, now and every
  /// hour until [dispose] (TASK-050). Only the UI process calls it. It keeps
  /// running across sign-out: the working directory belongs to the device,
  /// not the account, and files left from before a sign-out are exactly what
  /// it removes.
  void startAttachmentOrphanSweep({
    Future<void> Function(Duration minAge)? alsoSweep,
  }) {
    final service = attachmentService;
    if (service == null || _disposed || _orphanSweeper != null) return;
    _orphanSweeper =
        AttachmentOrphanSweeper(service.workingDirectory, alsoSweep: alsoSweep)
          ..start();
  }

  // D52 bounded background work (phones). Off unless the demo entry point
  // installs the native worker; release builds never construct it.
  WakeRunContext? _wakeRun;
  ApiClient? _wakeApi;
  bool _wakePassComplete = false;
  bool _refreshAfterWake = false;
  bool _replenishAfterWake = false;

  /// Revokes native background work (permits, scheduled jobs) before this
  /// device's private notice state is cleared: logout, relink, identity
  /// change. Set only by the demo entry point that installed the worker.
  Future<void> Function()? beforeLocalSessionClear;

  /// Demo-only phone notices (D52). The demo entry point sets
  /// [phoneNoticeInstaller]; it installs the native worker for the signed-in
  /// account and reports whether native allows phone wakes. Only then is
  /// notice capture switched on and the push registration asked for
  /// `local_decrypt_v1`. Release builds never set it, so both stay off.
  Future<bool> Function()? phoneNoticeInstaller;
  bool phoneNoticesAllowed = false;

  /// A background process installs its worker before the wake runs; it calls
  /// this once native said opt-in is allowed.
  void allowPhoneNotices() => phoneNoticesAllowed = true;

  void _applyNoticeCapture() {
    final crypto = cryptoService;
    if (crypto is! NoticeCaptureConsumer) return;
    final consumer = crypto as NoticeCaptureConsumer;
    try {
      consumer.noticeCaptureEnabled = phoneNoticesAllowed;
    } catch (_) {
      // No active existing identity: no capture, and no opt-in registration.
      phoneNoticesAllowed = false;
    }
  }

  AppLifecycleState _lifecycleState = AppLifecycleState.resumed;
  int _pendingWakeGeneration = 0;

  // Backward pagination. A conversation is absent from _historyCursors until
  // its first page lands; a null value means the server reported no older
  // history, which is what lets the chat view say "beginning of conversation"
  // instead of showing an endless loader.
  final Map<String, String?> _historyCursors = <String, String?>{};
  final Set<String> _loadingOlder = <String>{};

  /// Server-recorded membership per conversation. Populated on demand by the
  /// details screen; never presented as the MLS roster.
  /// W11: encrypted display names and photos. Null in a build without the
  /// native library, and until a session has started.
  ProfileService? profiles;
  Timer? _profileTimer;

  /// Whether `conversations` came from the server this session. Before that
  /// it may be empty only because nothing was read yet.
  bool _conversationsFromServer = false;

  Map<String, List<ConversationMember>> membersByConversation =
      <String, List<ConversationMember>>{};
  List<BlockedAccount> blockedAccounts = <BlockedAccount>[];
  bool blocksLoaded = false;
  // Muted conversations with the end of each mute; null means no end. A mute
  // whose end has passed no longer counts (W6).
  final Map<String, DateTime?> _mutes = <String, DateTime?>{};
  Timer? _muteTimer;
  final Map<String, Timer> _draftTimers = <String, Timer>{};

  ConnectionStatus connectionStatus = ConnectionStatus.connecting;
  DateTime? lastSyncedAt;
  // Why the last background sync failed. Kept apart from [error] so a
  // connection problem is never reported as the result of a user action.
  String? syncError;
  bool deviceRecoveryRequired = false;

  /// Why sync stopped, when it did (I33). Kept durably by the local store.
  SyncRecovery? syncRecovery;

  /// Conversations paused by their own MLS failure, by conversation id (C1
  /// prerequisite 1). Sync goes on for every other conversation. Kept
  /// durably by the local store; loaded at the start of each sync pass.
  Map<String, ConversationPause> conversationPauses =
      const <String, ConversationPause>{};

  /// Whether [conversationId] is paused by a sync failure of its own.
  bool conversationSyncPaused(String conversationId) =>
      conversationPauses.containsKey(conversationId);

  /// The pause of [conversationId], or null.
  ConversationPause? conversationPauseFor(String conversationId) =>
      conversationPauses[conversationId];

  /// Conversations whose user asked for a retry; the next foreground pass
  /// replays them before it reads the global stream.
  final Set<String> _pauseReplayRequests = <String>{};
  SessionLifecycle lifecycle = SessionLifecycle.initializing;
  String? recoveryMessage;

  final Set<String> _busyOps = <String>{};
  final Map<String, String> _opErrors = <String, String>{};
  final StreamController<IncomingCallSignal> _callSignals =
      StreamController<IncomingCallSignal>.broadcast();
  bool _disposed = false;
  bool _flushingOutbox = false;
  bool _flushOutboxRequested = false;

  /// Completes when the outbox pass running now (with the repeats asked for
  /// while it ran) ends; null while none runs.
  Completer<void>? _outboxPassDone;
  String? _manualRetryKey;
  Timer? _outboxRetryTimer;
  bool _flushingMlsOutbox = false;
  bool _flushMlsOutboxRequested = false;

  /// Completes when the MLS outbox pass running now (with the repeats asked
  /// for while it ran) ends; null while none runs.
  Completer<void>? _mlsOutboxPassDone;
  Timer? _mlsOutboxRetryTimer;
  Timer? _catchUpRetryTimer;

  /// C7: wakes the work pass when the next `history_sync` duty or request
  /// falls due (foreground only).
  Timer? _c7Timer;

  /// C7: per conversation, the record messages drawn as system lines
  /// (local message key to `true` for `full`), from [C7HistoryService].
  Map<String, Map<String, bool>> _c7Lines = <String, Map<String, bool>>{};

  /// C7: per conversation, the channels "Load earlier posts" applies to
  /// (`full` here, with older posts on the server), with the history
  /// message to page before.
  Map<String, Map<String, String>> _c7Earlier = <String, Map<String, String>>{};

  /// C7: a newcomer import that failed is not fetched again (up to
  /// [c7FirstPageBytes] per channel) before its time: per conversation, the
  /// failures in a row and when the next try may start. In memory only, so
  /// an app restart tries once at once.
  final Map<String, ({int failures, DateTime nextAt})> _c7ImportBackoff =
      <String, ({int failures, DateTime nextAt})>{};

  /// The first wait after a failed C7 import; it doubles up to
  /// [c7ImportBackoffCap].
  static const Duration c7ImportBackoffBase = Duration(minutes: 1);
  static const Duration c7ImportBackoffCap = Duration(hours: 1);

  /// The wait after the server refused an import's routes (403 or 404,
  /// review L-5): access lost or nothing there, which a retry within the
  /// hour would only ask again.
  static const Duration c7ImportRefusedWait = Duration(days: 1);

  /// Records the failure of the C7 import [id] after [wait].
  void _c7ImportFailed(
    String id,
    ({int failures, DateTime nextAt})? wait,
    Object err,
  ) {
    final failures = (wait?.failures ?? 0) + 1;
    final Duration delay;
    if (err is ApiException &&
        (err.statusCode == 403 || err.statusCode == 404)) {
      delay = c7ImportRefusedWait;
    } else {
      // Retried once the wait is over: 1 min, doubling to 1 h.
      final doubled = c7ImportBackoffBase * (1 << min(failures - 1, 6));
      delay = doubled > c7ImportBackoffCap ? c7ImportBackoffCap : doubled;
    }
    _c7ImportBackoff[id] = (failures: failures, nextAt: c7Clock().add(delay));
  }

  /// The pause between two pages of a moved channel's earlier posts.
  static const c7MovedPageGap = Duration(seconds: 1);

  /// The clock the C7 import backoff reads; tests move it.
  @visibleForTesting
  DateTime Function() c7Clock = () => DateTime.now().toUtc();
  Timer? _expiryTimer;
  bool _purgingExpired = false;
  Duration _expiryBackoff = Duration.zero;

  static Duration _nextExpiryBackoff(Duration current) {
    if (current < const Duration(seconds: 1)) {
      return const Duration(seconds: 1);
    }
    final doubled = current * 2;
    return doubled > const Duration(minutes: 5)
        ? const Duration(minutes: 5)
        : doubled;
  }

  int _catchUpRetryAttempt = 0;

  /// Conversations paused by a control message that failed for good (I34),
  /// each with that message's key and whether it may be discarded (D134).
  final Map<String, PausedMlsUpdate> _failedMlsConversations =
      <String, PausedMlsUpdate>{};
  final Map<String, DateTime> _mlsPendingSeen = <String, DateTime>{};

  /// When this device first saw each pending revocation it left to its
  /// coordinator. The server opens one to every group device after a while,
  /// so a pass has to run then.
  final Map<String, DateTime> _revocationSeen = <String, DateTime>{};

  /// Accounts whose device a background pass saw revoked; the foreground
  /// reads their device lists ([_refreshRevokedLists]).
  final Set<String> _revokedListsDue = <String>{};

  /// Additions this device left waiting when it committed the removals of
  /// the same change, by conversation: they keep the time they were seen.
  final Map<String, ({DateTime since, Set<String> devices})> _mlsAddsLeft = {};

  /// L1 complete-adds audit and incomplete-join clocks (app_state_l1_joins).
  final _L1JoinAudit _l1Joins = _L1JoinAudit();

  /// L1 approval holds as shown in chats (app_state_l1_holds).
  final _L1HoldState _l1Holds = _L1HoldState();

  /// How often one held group is audited for approved devices that are not
  /// leaves when the server reports no change for it (L1).
  @visibleForTesting
  Duration l1JoinAuditInterval = const Duration(minutes: 15);

  /// How long an approved device may stay out of a group before the chat
  /// says so (L1 design, "Sending adds").
  @visibleForTesting
  Duration l1IncompleteJoinGrace = const Duration(hours: 1);
  final Set<String> _mlsReconcileNow = <String>{};

  /// D146: conversations whose last bundle the server refused as over its
  /// leaf limit (`mls_group_full`) although it also removed devices. The
  /// server takes or refuses a bundle whole, so the next one carries the
  /// removals alone: they free the leaves the additions wait for.
  final Set<String> _mlsRemovalsFirst = <String>{};
  bool _mlsReconcileRequested = true;

  /// D68: conversations whose application sends wait, unencrypted, until
  /// the MLS commit removing a member is applied locally. Kept in a local
  /// setting per device, so a restart keeps this device's own removals
  /// held before the server's pending-changes list is read again.
  final Map<String, _RemovalHold> _removalHolds = <String, _RemovalHold>{};

  /// Bumped whenever a hold is set; a pending-changes read releases only
  /// holds set before it started (D68).
  int _removalHoldSeq = 0;

  /// The session generation whose stored holds were loaded.
  int? _removalHoldsLoaded;

  /// Pending-changes reads applied to the holds so far (D68).
  int _removalReadCount = 0;

  /// The highest [_removalReadCount] a complete sync fetch started after.
  /// Every commit the server held at that read has then been applied: the
  /// server writes a commit's sync event, its roster change and the new
  /// epoch in one transaction, and an MLS control message that cannot be
  /// applied stops sync at its event (I33), so that fetch never completes.
  int _removalFetchedAfterRead = 0;

  /// Completed and replaced whenever [_removalHolds], a paused conversation
  /// or the session changes, so waiting sends look again. Never polled.
  Completer<void> _removalHoldsChanged = Completer<void>();

  /// Per conversation, the latest send waiting on a removal hold: a later
  /// send queues behind it, so held sends go out in the order made.
  final Map<String, Future<void>> _heldSendTails = <String, Future<void>>{};

  /// Periodic self-update state (MlsSelfUpdatePolicy), loaded for the
  /// session's account and device on first use.
  MlsSelfUpdatePolicy? _selfUpdatePolicy;

  /// Groups with a pending revocation, from the latest revocation pass. A
  /// self-update never competes with the revocation commit.
  final Set<String> _revocationPendingGroups = <String>{};
  DateTime? _lastSelfUpdateStagedAt;

  /// At most one self-update is staged per pass, and none closer than this
  /// to the previous one, so a device catching up on many chats spreads
  /// them out.
  static const _selfUpdateSpacing = Duration(minutes: 1);
  Future<void> _sessionTransitionTail = Future<void>.value();
  Stream<IncomingCallSignal> get callSignals => _callSignals.stream;

  /// The signed-in session's call controller, set by the call host in demo
  /// builds (B5); null otherwise, so release builds show no call controls.
  final ValueNotifier<CallController?> callController =
      ValueNotifier<CallController?>(null);

  /// The group-call room engine (B6), set by the demo host like
  /// [callController]; null otherwise, so release builds show no group-call
  /// controls. The factory builds the engine for one conversation.
  final ValueNotifier<RoomSession?> roomSession = ValueNotifier<RoomSession?>(
    null,
  );

  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  bool get connected => session != null;

  bool get _isForeground => _isForegroundState(_lifecycleState);

  bool _isForegroundState(AppLifecycleState state) =>
      state == AppLifecycleState.resumed ||
      (config.syncWhileUnfocused &&
          (state == AppLifecycleState.inactive ||
              state == AppLifecycleState.hidden));

  /// The UI forwards lifecycle changes here so background push remains a
  /// durable wake marker and the foreground sync owner is the only consumer.
  void handleAppLifecycleState(AppLifecycleState state) {
    final wasForeground = _isForeground;
    _lifecycleState = state;
    if (state != AppLifecycleState.resumed) flushDrafts();
    if (state == AppLifecycleState.resumed ||
        (!wasForeground && _isForeground)) {
      unawaited(_resumeForegroundSync());
      _resumeAccountRecovery();
      unawaited(runK1BackupIfDue());
    }
  }

  MlsConversationCryptoService? get _mlsCrypto =>
      cryptoService is MlsConversationCryptoService
          ? cryptoService as MlsConversationCryptoService
          : null;

  /// True once a push endpoint has actually been registered with the server.
  /// [pushConfigured] only means the server offers push; without this, the
  /// settings screen would claim notifications work when no distributor ever
  /// answered.
  bool get pushRegistered => _pushSubscriptionId != null;

  /// Adding members and linking devices work in every build since card I51:
  /// group devices add new member devices to the MLS group themselves.
  bool get membershipChangesAvailable => true;

  /// Reply, edit, delete and reactions need the MLS service (D22).
  bool get messageActionsAvailable => _mlsCrypto != null;

  /// Safety numbers come from the MLS group, so only builds with the MLS
  /// path (demo builds, D11) can show them.
  bool get safetyNumbersAvailable => _mlsCrypto != null;

  /// Attachments travel as MLS manifest messages, so they need the MLS
  /// path and the native attachment crypto (demo builds, D11).
  bool get attachmentsAvailable =>
      attachmentService != null && _mlsCrypto != null;

  /// Scoped busy/error state. Callers pass an [Ops] key so one slow or failed
  /// action leaves every unrelated control usable.
  bool isBusy(String op) =>
      _busyOps.contains(op) || (op == Ops.send && _previewPending.isNotEmpty);
  String? errorFor(String op) => _opErrors[op];
  void clearError(String op) {
    if (_opErrors.remove(op) != null) {
      notifyListeners();
    }
  }

  /// True while an older page is being fetched for [conversationId].
  bool isLoadingOlder(String conversationId) =>
      _loadingOlder.contains(conversationId);

  /// True when the server has told us older history exists. False both when
  /// history is exhausted and before the first page has loaded.
  bool hasMoreHistory(String conversationId) =>
      _historyCursors[conversationId] != null;

  /// Heard with each batch of received messages once they are decrypted,
  /// stored and shown. The desktop shell uses it to raise notifications
  /// (W3); it gets copies and cannot change the list.
  void Function(List<ReceivedMessageEnvelope> received)? onMessagesPublished;

  bool isMuted(String conversationId) {
    if (!_mutes.containsKey(conversationId)) return false;
    final until = _mutes[conversationId];
    return until == null || until.isAfter(DateTime.now());
  }

  /// When the current mute of [conversationId] ends; null when it is not muted
  /// or the mute has no end.
  DateTime? mutedUntil(String conversationId) =>
      isMuted(conversationId) ? _mutes[conversationId] : null;

  bool isBlocked(String accountId) =>
      (_blockedIds?.contains(accountId) ?? false) ||
      blockedAccounts.any((block) => block.accountId == accountId);

  /// The block list this device last knew, kept in the encrypted store: the
  /// server cannot hide a sealed sender, so the app must know whom to hide
  /// before it hears from the server, and when it does not. Null until a
  /// list was read once.
  Set<String>? _blockedIds;

  /// Whether this device ever read the account's block list. Until then a
  /// sealed message raises no notification: its sender may be blocked.
  bool get blocksKnown => _blockedIds != null || blocksLoaded;

  // Message requests (B8). A DM or group that someone else started, whose
  // starter this account has not accepted, waits as a request: no read
  // receipt, no attachment download, no notification. Acceptance is local to
  // this device (syncing it across devices is later work); the accepted peers,
  // accepted groups and declined conversations live in the encrypted local
  // settings, never on the server.
  //
  // The server refuses to remove a member from a DM, so Delete and Block on a
  // DM cannot leave it. They record the conversation as declined instead; it
  // is hidden, and returns as a request only on newer activity from a peer
  // who is not blocked.
  static const String _requestSettingName = 'message_requests';
  Set<String>? _acceptedPeers;
  final Set<String> _acceptedGroups = <String>{};
  final Map<String, DateTime> _declined = <String, DateTime>{};

  /// Whether the request state has been read. Until then nothing from a
  /// stranger is treated as accepted, and the chat list shows no rows.
  bool get requestStateLoaded => _acceptedPeers != null;

  /// Where a conversation belongs: the chat list, the Requests section, or
  /// nowhere (declined, or from a blocked account).
  RequestBucket requestBucket(Conversation conversation) {
    final me = session?.accountId;
    final creator = conversation.createdBy;
    final isDm = conversation.isDm;
    if (me == null ||
        !(isDm || conversation.isGroup) ||
        creator == null ||
        creator == me) {
      return RequestBucket.chat;
    }
    final sender = isDm ? conversation.peerAccountId : creator;
    if (sender == null) return RequestBucket.chat;
    final accepted = _acceptedPeers;
    if (accepted != null &&
        (isDm
            ? accepted.contains(sender)
            : accepted.contains(creator) ||
                _acceptedGroups.contains(conversation.id))) {
      return RequestBucket.chat;
    }
    if (isBlocked(sender)) return RequestBucket.hidden;
    final declinedAt = _declined[conversation.id];
    if (declinedAt != null) {
      final activity = conversation.lastActivityAt;
      if (activity == null || !activity.isAfter(declinedAt)) {
        return RequestBucket.hidden;
      }
    }
    return RequestBucket.request;
  }

  bool isMessageRequest(Conversation conversation) =>
      requestBucket(conversation) == RequestBucket.request;

  bool isMessageRequestId(String conversationId) {
    final conversation =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    return conversation != null && isMessageRequest(conversation);
  }

  /// Whether nothing may be fetched or acknowledged for the conversation: a
  /// request, a hidden one, or one not in the list (which may well be a
  /// stranger's that the list has not caught up with).
  bool _heldBack(String conversationId) => !conversationOpen(conversationId);

  /// Whether the conversation's content may be shown, read or fetched.
  /// Unknown conversations are not.
  bool conversationOpen(String conversationId) {
    final conversation =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    return conversation != null &&
        requestBucket(conversation) == RequestBucket.chat;
  }

  /// Loads (or, on first run, creates) the request state. Only an upgrade
  /// ([grandfather]: an earlier local snapshot exists) accepts the
  /// conversations already there, so an update never turns existing chats
  /// into requests. A fresh device (link, reinstall, restore) starts with
  /// only what this account created accepted.
  ///
  /// Only an absent value (or one written for another account) is a first
  /// run. A value that cannot be read or decoded fails closed: every DM and
  /// group from someone else is held back as a request, nothing is
  /// grandfathered, and the stored value is not overwritten. A read error is
  /// tried again on the next load; decisions made meanwhile are kept in
  /// memory and merged in then.
  Future<void> _loadRequestState({required bool grandfather}) async {
    final me = session?.accountId;
    if (me == null) return;
    if (_acceptedPeers == null) {
      // A fresh session's state: nothing carries over from an earlier one.
      _requestStateFault = null;
      _requestGrandfatherPending = null;
      _requestUndeclinedPending.clear();
      _requestDecisionsPending = false;
    } else if (_requestStateFault != _RequestStateFault.unreadable) {
      return;
    }
    final generation = _sessionGeneration;
    bool owned() =>
        generation == _sessionGeneration && session?.accountId == me;
    final accepted = <String>{};
    final groups = <String>{};
    final declined = <String, DateTime>{};
    var known = false;
    _RequestStateFault? fault;
    String? raw;
    try {
      raw = await localStore.loadSetting(_requestSettingName);
    } catch (_) {
      fault = _RequestStateFault.unreadable;
    }
    if (!owned()) return;
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          fault = _RequestStateFault.undecodable;
        } else if (decoded['account'] == me) {
          known = true;
          final peers = decoded['accepted'];
          if (peers is List) accepted.addAll(peers.whereType<String>());
          final acceptedGroups = decoded['groups'];
          if (acceptedGroups is List) {
            groups.addAll(acceptedGroups.whereType<String>());
          }
          final gone = decoded['declined'];
          if (gone is Map) {
            for (final entry in gone.entries) {
              final at = DateTime.tryParse('${entry.value}');
              if (entry.key is String && at != null) {
                declined[entry.key as String] = at;
              }
            }
          }
        }
      } catch (_) {
        fault = _RequestStateFault.undecodable;
      }
    }
    if (fault != null) {
      // Fail closed: hold back what is not this account's own, keep any
      // decision already made in this run, and write nothing.
      if (grandfather) {
        _requestGrandfatherPending ??= List.of(conversations);
      }
      _requestStateFault = fault;
      _acceptedPeers ??= <String>{};
      return;
    }
    // Decisions made while the value could not be read are newer than it.
    final pending = _acceptedPeers;
    final save = !known || _requestDecisionsPending;
    if (pending != null) {
      accepted.addAll(pending);
      groups.addAll(_acceptedGroups);
      declined
        ..removeWhere((id, _) => _requestUndeclinedPending.contains(id))
        ..addAll(_declined);
    }
    if (!known) {
      final earlier = _requestGrandfatherPending;
      if (grandfather || earlier != null) {
        for (final conversation in earlier ?? conversations) {
          final peer = conversation.peerAccountId;
          if (conversation.isDm && peer != null) accepted.add(peer);
          if (conversation.isGroup) groups.add(conversation.id);
        }
      }
    }
    if (save) {
      await _saveRequestState(me, accepted, groups, declined);
      if (!owned()) return;
    }
    _requestStateFault = null;
    _requestGrandfatherPending = null;
    _requestUndeclinedPending.clear();
    _requestDecisionsPending = false;
    _acceptedPeers = accepted;
    _acceptedGroups
      ..clear()
      ..addAll(groups);
    _declined
      ..clear()
      ..addAll(declined);
  }

  /// Why the stored request state could not be used, or null when it was.
  _RequestStateFault? _requestStateFault;

  /// The conversations a failed upgrade load would have grandfathered, kept
  /// for the retry so it does not turn existing chats into requests.
  List<Conversation>? _requestGrandfatherPending;

  /// Conversations accepted while the stored value could not be read: their
  /// stored declines are cleared when it is merged.
  final Set<String> _requestUndeclinedPending = <String>{};

  /// A decision was made while the stored value could not be read.
  bool _requestDecisionsPending = false;

  /// Saves the request state after a user decision. While the stored value
  /// cannot be read, the decision is kept for the merge on the next good
  /// read instead, so nothing stored is lost. A value that cannot be decoded
  /// is replaced only here, by the user's own decision.
  Future<void> _persistRequestState() async {
    final me = session?.accountId;
    final accepted = _acceptedPeers;
    if (me == null || accepted == null) return;
    if (_requestStateFault == _RequestStateFault.unreadable) {
      _requestDecisionsPending = true;
      return;
    }
    await _saveRequestState(me, accepted, _acceptedGroups, _declined);
    if (session?.accountId == me) _requestStateFault = null;
  }

  Future<void> _saveRequestState(
    String me,
    Set<String> accepted,
    Set<String> groups,
    Map<String, DateTime> declined,
  ) =>
      localStore.saveSetting(
        _requestSettingName,
        jsonEncode(<String, Object?>{
          'account': me,
          'accepted': accepted.toList()..sort(),
          'groups': groups.toList()..sort(),
          'declined': <String, String>{
            for (final entry in declined.entries)
              entry.key: entry.value.toUtc().toIso8601String(),
          },
        }),
      );

  String? _requestSender(Conversation conversation) =>
      conversation.isDm ? conversation.peerAccountId : conversation.createdBy;

  /// Accepts [conversation]'s sender (a DM's peer, or a group) and clears any
  /// earlier decline. Starting or replying in a conversation counts as
  /// accepting it.
  Future<bool> _acceptConversation(Conversation conversation) async {
    final accepted = _acceptedPeers;
    final sender = _requestSender(conversation);
    if (accepted == null || sender == null || isBlocked(sender)) return false;
    if (conversation.isGroup) {
      _acceptedGroups.add(conversation.id);
    } else {
      accepted.add(sender);
    }
    _declined.remove(conversation.id);
    if (_requestStateFault == _RequestStateFault.unreadable) {
      _requestUndeclinedPending.add(conversation.id);
    }
    await _persistRequestState();
    notifyListeners();
    return true;
  }

  /// Accepts a request. False when nothing was accepted (unknown
  /// conversation, state not loaded, or a blocked sender), or when it is no
  /// longer from [from], whom the person saw when they accepted.
  Future<bool> acceptMessageRequest(
    String conversationId, {
    String? from,
  }) async {
    final conversation =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    if (conversation == null) return false;
    if (from != null && from != _requestSender(conversation)) return false;
    final wasRequest = isMessageRequest(conversation);
    if (!await _acceptConversation(conversation)) return false;
    if (wasRequest && selectedConversationId == conversationId) {
      unawaited(loadMessages(conversationId));
    }
    return true;
  }

  Future<bool> _decline(Conversation conversation) async {
    _declined[conversation.id] = DateTime.now().toUtc();
    await _persistRequestState();
    if (selectedConversationId == conversation.id) {
      selectedConversationId = null;
    }
    notifyListeners();
    return true;
  }

  /// Drops the request: a DM cannot be left (the server refuses), so it is
  /// declined; a group is left for real.
  Future<bool> _dropRequest(Conversation conversation) => conversation.isGroup
      ? leaveConversation(conversation.id)
      : _decline(conversation);

  /// Blocks the sender, then drops the request. [from] as for
  /// [acceptMessageRequest].
  Future<bool> blockMessageRequest(
    String conversationId, {
    String? from,
  }) async {
    final conversation =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    final sender = conversation == null ? null : _requestSender(conversation);
    if (conversation == null || sender == null) return false;
    if (from != null && from != sender) return false;
    if (!await blockAccount(sender)) return false;
    return _dropRequest(conversation);
  }

  /// Drops the request without blocking.
  Future<bool> deleteMessageRequest(String conversationId) async {
    final conversation =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    if (conversation == null) return false;
    return _dropRequest(conversation);
  }

  List<ConversationMember> membersFor(String conversationId) =>
      membersByConversation[conversationId] ?? const <ConversationMember>[];
  bool isLoadingMessages(String conversationId) =>
      _loadingMessageConversations.contains(conversationId);
  String? messageLoadError(String conversationId) =>
      _messageLoadErrors[conversationId];
  Conversation? get selectedConversation =>
      conversations.where((c) => c.id == selectedConversationId).firstOrNull;
  List<ReceivedMessageEnvelope> get selectedMessages {
    final id = selectedConversationId;
    if (id == null) {
      return const <ReceivedMessageEnvelope>[];
    }
    return messagesByConversation[id] ?? const <ReceivedMessageEnvelope>[];
  }

  /// Decrypted text for the envelopes of [conversationId] (D23).
  ConversationHistory historyFor(String conversationId) =>
      _history[conversationId] ?? ConversationHistory.empty(conversationId);

  /// Rereads decrypted history for one conversation from the local store.
  /// Copied conversations this device cannot open live: not in the server's
  /// conversation list and not in a joined community. Empty until the live
  /// list is known (community channels: until communities are known too), so
  /// a live chat is never shown as read-only history.
  List<HistoryConversation> get historyOnlyConversations {
    if (!conversationsLoaded || _copiedHistory.isEmpty) return const [];
    final live = {for (final c in conversations) c.id};
    final joined = {for (final c in communities) c.id};
    return [
      for (final c in _copiedHistory.values)
        if (!live.contains(c.id) &&
            (c.communityId == null ||
                (communitiesLoaded && !joined.contains(c.communityId))))
          c,
    ]..sort((a, b) => (a.title ?? '').compareTo(b.title ?? ''));
  }

  bool isHistoryOnly(String conversationId) =>
      historyOnlyConversations.any((c) => c.id == conversationId);

  /// Rereads the copied-history descriptors after a restore or import.
  Future<void> refreshCopiedHistory() async {
    final generation = _sessionGeneration;
    final namespace = await localStore.loadHistoryNamespace();
    if (generation != _sessionGeneration || session == null) return;
    _copiedHistory = Map.of(namespace.conversations);
    notifyListeners();
  }

  /// The visible copied messages of a history-only conversation, oldest
  /// first. Read from this device's encrypted store only: nothing is
  /// fetched, sent, downloaded or looked up. Expired, hidden and deleted
  /// rows are left out.
  Future<List<LocalMessage>> historyOnlyMessages(
    String conversationId, {
    DateTime? now,
  }) async {
    if (!isHistoryOnly(conversationId)) return const [];
    final at = (now ?? DateTime.now()).millisecondsSinceEpoch;
    final rows = await localStore.loadMessages(conversationId);
    if (!isHistoryOnly(conversationId)) return const [];
    return [
      for (final m in rows)
        if (const {
              LocalMessageKind.text,
              LocalMessageKind.attachment,
              LocalMessageKind.unsupported,
            }.contains(m.kind) &&
            m.hiddenAt == null &&
            m.deletedAt == null &&
            m.senderHidden != true &&
            (m.expiresAt == null || m.expiresAt! > at))
          m,
    ]..sort((a, b) => a.createdAt.compareTo(b.createdAt));
  }

  Future<void> refreshHistory(String conversationId) async {
    _history[conversationId] = await _loadHistory(conversationId);
    notifyListeners();
  }

  Future<ConversationHistory> _loadHistory(String conversationId) async {
    _pins[conversationId] = await localStore.loadPins(conversationId);
    final stars = await localStore.loadStarred();
    if (!setEquals(starredMessages, stars)) starredMessages = stars;
    final messages = await localStore.loadMessages(conversationId);
    final reactions = await localStore.loadReactions(conversationId);
    return ConversationHistory(
      conversationId: conversationId,
      messages: messages,
      reactions: reactions,
      copiedKeys:
          (await localStore.loadHistoryNamespace()).provenance.keys.toSet(),
      sealedKeys: await localStore.loadSealedMessageKeys(conversationId),
    );
  }

  /// What the chat shows, newest first (Stage 4). With MLS, decrypted local
  /// history is the source of truth, so every message this device has read
  /// or sent is shown even when the server is unreachable or the envelope
  /// left the local cache. Server envelopes without a local record (sent
  /// before this device joined, say) still appear, as redacted bars.
  List<ReceivedMessageEnvelope> timelineFor(String conversationId) {
    // L2-3: the server hides a blocked account's identified posts, but it
    // cannot tell who sent a sealed one; the app hides those itself, by the
    // sender MLS named.
    final all = _timelineForConversation(conversationId)
        .where(
          (envelope) =>
              !(envelope.sealed && isBlocked(envelope.senderAccountId)),
        )
        .toList(growable: false);
    final channel = _selectedChannels[conversationId];
    if (channel == null) return all;
    // A shared group holds every open channel; the chat shows one of them.
    final history = historyFor(conversationId);
    return all
        .where(
          (envelope) =>
              (history.forEnvelope(envelope)?.channelId ??
                  _metadataChannel(envelope.cryptoMetadata)) ==
              channel,
        )
        .toList(growable: false);
  }

  /// The channel a server envelope names in its clear metadata.
  static String? _metadataChannel(Object? metadata) =>
      metadata is Map ? metadata['channel_id'] as String? : null;

  List<ReceivedMessageEnvelope> _timelineForConversation(
    String conversationId,
  ) {
    final envelopes = messagesFor(conversationId);
    if (_mlsCrypto == null) return envelopes;
    final history = historyFor(conversationId);
    final ownDeviceId = session?.deviceId;
    final pendingKeys = <String>{
      if (ownDeviceId != null)
        for (final envelope in pendingOutbox)
          if (envelope.conversationId == conversationId)
            ConversationHistory.keyOf(ownDeviceId, envelope.idempotencyKey),
    };
    // A row past its expiry is never shown, even while the cached history
    // still holds it (its purge or the reload after it has not landed yet).
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    bool expired(LocalMessage? local) =>
        local?.expiresAt != null && local!.expiresAt! <= nowMs;
    final byKey = <String, ReceivedMessageEnvelope>{};
    for (final envelope in envelopes) {
      // A placeholder row is keyed by its sync event, so ask the history
      // which row an envelope belongs to before using its claimed key.
      final local = history.forEnvelope(envelope);
      if (expired(local)) continue;
      byKey[local?.key ??
          ConversationHistory.keyOf(
            envelope.senderDeviceId,
            envelope.idempotencyKey,
          )] = envelope;
    }
    for (final local in history.messages) {
      if (local.kind == LocalMessageKind.action ||
          expired(local) ||
          pendingKeys.contains(local.key) ||
          byKey.containsKey(local.key)) {
        continue;
      }
      byKey[local.key] = ReceivedMessageEnvelope(
        id: local.serverMessageId ?? local.key,
        conversationId: conversationId,
        senderAccountId: local.senderAccountId,
        senderDeviceId: local.senderDeviceId,
        idempotencyKey: local.key.startsWith('${local.senderDeviceId}:')
            ? local.key.substring(local.senderDeviceId.length + 1)
            : local.key,
        ciphertext: const <int>[],
        cryptoProtocol: 'local-history',
        createdAt: DateTime.fromMillisecondsSinceEpoch(
          local.createdAt,
          isUtc: true,
        ),
        // L2-3: kept so [timelineFor] hides a blocked sender's sealed
        // message shown from local history (the server cannot hide it).
        sealed: history.isSealed(local.key),
      );
    }
    return byKey.values.toList()
      ..sort((left, right) {
        final leftLocal = history.forEnvelope(left);
        final rightLocal = history.forEnvelope(right);
        final byCreatedAt =
            (rightLocal?.createdAt ?? right.createdAt.millisecondsSinceEpoch)
                .compareTo(
          leftLocal?.createdAt ?? left.createdAt.millisecondsSinceEpoch,
        );
        return byCreatedAt != 0
            ? byCreatedAt
            : (rightLocal?.key ?? right.id)
                .compareTo(leftLocal?.key ?? left.id);
      });
  }

  List<ReceivedMessageEnvelope> messagesFor(String conversationId) =>
      messagesByConversation[conversationId] ??
      const <ReceivedMessageEnvelope>[];

  List<MessageEnvelope> pendingFor(String conversationId) {
    final channel = _selectedChannels[conversationId];
    return pendingOutbox
        .where(
          (envelope) =>
              envelope.conversationId == conversationId &&
              (channel == null ||
                  _metadataChannel(envelope.cryptoMetadata) == channel),
        )
        .toList(growable: false);
  }

  OutboxDeliveryState outboxState(String idempotencyKey) =>
      _outboxStates[idempotencyKey] ?? OutboxDeliveryState.failed;

  PendingEnvelopeRecord? outboxRecord(String idempotencyKey) =>
      _outboxRecords[idempotencyKey];

  void _setOutboxRecords(List<PendingEnvelopeRecord> records) {
    _outboxRecords
      ..clear()
      ..addEntries(
        records.map(
          (record) => MapEntry(record.envelope.idempotencyKey, record),
        ),
      );
    pendingOutbox =
        records.map((record) => record.envelope).toList(growable: false);
  }

  /// L2-3 (owner decision 2026-11-12, "Ask before re-sending"): whether
  /// [idempotencyKey] is a message the server would not take hidden, which
  /// waits for the person to send it normally or discard it.
  bool outboxNeedsSealedChoice(String idempotencyKey) {
    final record = _outboxRecords[idempotencyKey];
    return record != null && sealedNeedsResendChoice(record);
  }

  String outboxFailureMessage(String idempotencyKey) {
    if (outboxNeedsSealedChoice(idempotencyKey)) {
      return l10n.outboxSealedRefused;
    }
    final failure = _outboxRecords[idempotencyKey]?.failureClass ?? '';
    if (failure.contains('storage_quota_exceeded') ||
        failure.contains(':507:')) {
      return l10n.apiErrorStorageFull;
    }
    return l10n.outboxSendFailed;
  }

  /// Probe the instance without changing global action state. The result is
  /// typed so onboarding can distinguish invalid input, TLS, DNS, timeout,
  /// wrong-server and generic availability failures.
  Future<SetupProbeResult> probeSetup(String baseUrl) async {
    final String origin;
    try {
      origin = canonicalizeServerOrigin(baseUrl);
    } on FormatException {
      return const SetupProbeResult(state: SetupProbeState.invalidOrigin);
    }
    if (!config.transport.allows(origin)) {
      return const SetupProbeResult(state: SetupProbeState.insecureTransport);
    }

    ApiClient? client;
    try {
      client = apiClientFactory(origin);
      final status = await client.setupStatus();
      final required = status['setup_required'];
      if (required is! bool) {
        return const SetupProbeResult(state: SetupProbeState.notVeritra);
      }
      final name = status['instance_name'];
      return SetupProbeResult(
        state: SetupProbeState.reachable,
        setupRequired: required,
        instanceName: name is String ? name : null,
        passkeys: PasskeyServerInfo.fromStatus(status),
        origin: origin,
        accountRecovery: switch (status['account_recovery']) {
          final bool said => said,
          _ => null,
        },
      );
    } on HandshakeException {
      return const SetupProbeResult(state: SetupProbeState.tlsFailure);
    } on TimeoutException {
      return const SetupProbeResult(state: SetupProbeState.timedOut);
    } on SocketException catch (err) {
      final message = err.message.toLowerCase();
      final dns = message.contains('failed host lookup') ||
          message.contains('nodename') ||
          message.contains('name or service not known') ||
          message.contains('unknown host');
      return SetupProbeResult(
        state: dns ? SetupProbeState.dnsFailure : SetupProbeState.unavailable,
      );
    } on ApiException catch (err) {
      return SetupProbeResult(
        state: err.statusCode >= 400 && err.statusCode < 500
            ? SetupProbeState.notVeritra
            : SetupProbeState.unavailable,
      );
    } on FormatException {
      return const SetupProbeResult(state: SetupProbeState.notVeritra);
    } on HttpException {
      return const SetupProbeResult(state: SetupProbeState.notVeritra);
    } catch (_) {
      return const SetupProbeResult(state: SetupProbeState.unavailable);
    } finally {
      client?.close();
    }
  }

  /// Compatibility helper for non-UI callers that only need setup state.
  /// New onboarding code should use [probeSetup] to preserve failure detail.
  Future<bool?> checkSetupRequired(String baseUrl) async {
    return (await probeSetup(baseUrl)).setupRequired;
  }

  Future<bool> hasStoredDeviceIdentity() async {
    try {
      final stored = await localStore.loadSession();
      return _hasDeviceIdentity(session) || _hasDeviceIdentity(stored);
    } catch (_) {
      return false;
    }
  }

  Future<bool> hasStoredDeviceIdentityForOrigin(String baseUrl) async {
    final String origin;
    try {
      origin = canonicalizeServerOrigin(baseUrl);
    } on FormatException {
      return false;
    }
    try {
      final stored = await localStore.loadSession();
      return _hasDeviceIdentity(session, origin) ||
          _hasDeviceIdentity(stored, origin);
    } catch (_) {
      return false;
    }
  }

  bool _hasDeviceIdentity(Session? candidate, [String? origin]) {
    if (candidate == null ||
        candidate.deviceId == null ||
        candidate.deviceId!.isEmpty ||
        candidate.deviceSecret == null ||
        candidate.deviceSecret!.isEmpty) {
      return false;
    }
    if (origin == null) {
      return true;
    }
    try {
      return canonicalizeServerOrigin(candidate.baseUrl) == origin;
    } on FormatException {
      return false;
    }
  }

  /// Best-effort hydration of a previously-stored session on cold start.
  /// Failures are swallowed: a stale or unreadable session simply lands the
  /// user on the connect screen rather than crashing the app.
  Future<void> tryRestoreSession() =>
      _enqueueSessionTransition(_tryRestoreSession);

  Future<void> _tryRestoreSession() async {
    if (_disposed) return;
    final transitionGeneration = ++_sessionGeneration;
    lifecycle = SessionLifecycle.initializing;
    recoveryMessage = null;
    localStoreFailure = null;
    _localDataDamaged = false;
    notifyListeners();
    try {
      final stored = await localStore.loadSession();
      // The local database opened, so a run of failed upgrades is over.
      _storageFullFailures = 0;
      if (!_lifecycleGenerationActive(transitionGeneration)) return;
      // Expired messages go even from a device that is signed out: it keeps
      // its history for the next sign-in (W2).
      try {
        await localStore.purgeExpiredMessages();
      } catch (_) {
        // Best effort: expired text is hidden on read even if this delete
        // failed, and the timer retries. Never a reason for recovery mode.
        _expiryBackoff = _nextExpiryBackoff(_expiryBackoff);
      }
      // U16: a "Delete for me" whose Undo window was open when the app
      // stopped is final now. Its row has been hidden and scrubbed since the
      // tap; this deletes what was kept aside for Undo. A window still open
      // in this run is left alone.
      try {
        await localStore.finishHiddenMessages(
            except: _undoableHides.keys.toSet());
      } catch (_) {
        // Best effort: nothing kept aside is ever shown, and the next start
        // tries again.
      }
      if (!_lifecycleGenerationActive(transitionGeneration)) return;
      if (stored == null) {
        await _loadPendingAccountRecovery();
        await _loadPendingDeviceLink();
        lifecycle = SessionLifecycle.ready;
        notifyListeners();
        return;
      }
      final restored = Session(
        baseUrl: canonicalizeServerOrigin(stored.baseUrl),
        token: stored.token,
        accountId: stored.accountId,
        deviceId: stored.deviceId,
        username: stored.username,
        deviceSecret: stored.deviceSecret,
        role: stored.role,
      );
      if (restored.token.isEmpty) {
        await _loadPendingAccountRecovery();
        await _loadPendingDeviceLink();
        lifecycle = SessionLifecycle.ready;
        notifyListeners();
        return;
      }
      await _resumeDeviceListAnchor(restored);
      session = restored;
      _replaceApi(restored.baseUrl);
      await _resumeRecoveredIdentity(restored);
      await _mlsCrypto?.activateSession(restored);
      await _clearDeviceListAnchorJournal(restored);
      if (!_lifecycleGenerationActive(transitionGeneration)) return;
      final records = await localStore.pendingEnvelopeRecords();
      if (!_lifecycleGenerationActive(transitionGeneration)) return;
      _setOutboxRecords(records);
      for (final envelope in pendingOutbox) {
        _outboxStates[envelope.idempotencyKey] = OutboxDeliveryState.failed;
      }
      if (!_lifecycleGenerationActive(transitionGeneration)) return;
      await _reloadStoredDrafts();
      _mutes
        ..clear()
        ..addAll(await localStore.loadConversationMutes());
      conversationPrefs = {
        for (final p in await localStore.loadConversationPrefs())
          p.conversationId: p,
      };
      mentionsInMutedChats =
          await localStore.loadSetting('w8.mentions_muted') != 'false';
      linkPreviewMode = linkPreviewModeFromName(
        await localStore.loadSetting('b2.link_preview'),
      );
      screenGuardChats =
          await localStore.loadSetting('screen_guard_chats') != 'false';
      showChatPreviews =
          await localStore.loadSetting(_chatPreviewsSetting) != 'false';
      allowDirectCalls =
          await localStore.loadSetting(directCallsSetting) == 'true';
      _blockedIds = await _loadBlockedIds();
      await loadCommunityInvitesSharedOnly();
      _updateScreenGuard();
      _armMuteTimer();
      final copied = await localStore.loadHistoryNamespace();
      if (!_lifecycleGenerationActive(transitionGeneration)) return;
      // Assigned only after the generation check, so a sign-out during the
      // read never brings the previous account's titles back.
      _copiedHistory = Map.of(copied.conversations);
      final cached = await localStore.loadSnapshot();
      if (!_lifecycleGenerationActive(transitionGeneration)) return;
      if (cached != null) {
        await _learnDirectChats(cached.conversations);
        if (!_lifecycleGenerationActive(transitionGeneration)) return;
        conversations = cached.conversations;
        await _loadRequestState(grandfather: true);
        messagesByConversation = cached.messagesByConversation;
        conversationsLoaded = true;
        notifyListeners();
      }
      try {
        await _refreshConversations(notify: true);
        await _refreshDevices();
        if (!_lifecycleGenerationActive(transitionGeneration)) return;
      } on ApiException catch (err) {
        if (err.statusCode == 401) {
          await _clearLocalSession(
            preserveDeviceIdentity: true,
            keepDrafts: true,
            preserveOutbox: true,
          );
          return;
        }
        // Keep the encrypted cache available while offline.
      } catch (_) {
        // Keep the encrypted cache available while offline.
      }
      unawaited(_startSync());
      unawaited(_ensureKeyPackageSupply().catchError((Object _) {}));
      unawaited(_scheduleExpiryPurge());
      unawaited(resumeHistoryTransfers());
      await _loadSignedInRecoveryState();
      lifecycle = SessionLifecycle.ready;
      notifyListeners();
    } catch (error) {
      // Keep the encrypted database and cursor intact. Recovery is explicit so
      // a keystore/database failure cannot look like an ordinary logout.
      await _mlsCrypto?.dispose();
      api?.close();
      session = null;
      api = null;
      final previousSync = sync;
      sync = null;
      await previousSync?.dispose();
      devices = <Device>[];
      conversationsLoaded = false;
      messagesByConversation = <String, List<ReceivedMessageEnvelope>>{};
      _history.clear();
      _previewMemo.clear();
      composerDrafts.clear();
      lifecycle = SessionLifecycle.recoveryRequired;
      localStoreFailure =
          error is LocalStoreUnavailableException ? error.kind : null;
      _storageFullFailures =
          localStoreFailure == LocalStoreFailureKind.upgradeStorageFull
              ? _storageFullFailures + 1
              : 0;
      recoveryMessage = error is LocalStoreUnavailableException
          ? _localStoreFailureMessage(error.kind)
          : l10n.recoveryRestoreFailed;
      notifyListeners();
    }
  }

  /// Restores in a row whose upgrade failed for lack of space.
  int _storageFullFailures = 0;

  String _localStoreFailureMessage(LocalStoreFailureKind kind) {
    switch (kind) {
      case LocalStoreFailureKind.profileLocked:
        return l10n.recoveryProfileLocked;
      case LocalStoreFailureKind.keyUnavailable:
      case LocalStoreFailureKind.keyWriteFailed:
        return l10n.recoveryKeyUnavailable;
      case LocalStoreFailureKind.keyMissing:
      case LocalStoreFailureKind.keyMalformed:
      case LocalStoreFailureKind.keyRejected:
        return l10n.recoveryKeyMissing;
      case LocalStoreFailureKind.upgradeStorageFull:
        return _storageFullFailures > 1
            ? l10n.recoveryUpgradeStillFull
            : l10n.recoveryUpgradeFailed;
      case LocalStoreFailureKind.upgradeFailed:
        return l10n.recoveryUpgradeError;
      case LocalStoreFailureKind.sqliteFeatureMissing:
        return l10n.recoverySqliteFeatureMissing;
    }
  }

  /// Why the encrypted local database could not be opened (I39), or null.
  LocalStoreFailureKind? localStoreFailure;

  /// Sync found the open local database damaged (corrupt or not a
  /// database); see [_enterDamagedStorageRecovery].
  bool _localDataDamaged = false;

  /// Signing in cannot work while the local database is unreadable, so the
  /// recovery screen offers it only for other restore failures.
  bool get canContinueWithoutRestore =>
      localStoreFailure == null && !_localDataDamaged;

  /// A reset moves the database and its key aside (it never deletes them),
  /// so it is always reachable and the user is never stuck. An upgrade that
  /// ran out of space leaves a readable database, though, and freeing space
  /// and retrying is the fix: the reset is offered for it only once a retry
  /// has failed the same way again.
  bool get canResetLocalData {
    if (_localDataDamaged) return true;
    final failure = localStoreFailure;
    if (failure == null) return false;
    if (failure == LocalStoreFailureKind.upgradeStorageFull) {
      return _storageFullFailures > 1;
    }
    // Moving the database aside would not give this build the feature.
    return failure != LocalStoreFailureKind.sqliteFeatureMissing;
  }

  void continueWithoutRestore() {
    if (lifecycle != SessionLifecycle.recoveryRequired ||
        !canContinueWithoutRestore) {
      return;
    }
    lifecycle = SessionLifecycle.ready;
    recoveryMessage = null;
    notifyListeners();
  }

  /// The confirmed destructive reset for an unreadable local database (I39).
  /// The old database and its key are moved aside, not deleted; this device
  /// then starts empty and must be linked again.
  Future<void> resetUnreadableLocalData({required bool confirmed}) async {
    if (!confirmed) {
      throw ArgumentError.value(
        confirmed,
        'confirmed',
        'resetting local data needs explicit confirmation',
      );
    }
    if (lifecycle != SessionLifecycle.recoveryRequired || !canResetLocalData) {
      return;
    }
    await _enqueueSessionTransition(() async {
      busy = true;
      notifyListeners();
      try {
        await localStore.quarantineUnreadableDatabase(confirmed: true);
        // The MLS outbox these marks follow went with the database.
        _mlsAcceptedUnfinished.clear();
        localStoreFailure = null;
        _localDataDamaged = false;
        _storageFullFailures = 0;
        recoveryMessage = null;
        lifecycle = SessionLifecycle.ready;
      } catch (err) {
        recoveryMessage = l10n.recoveryResetFailed;
      } finally {
        busy = false;
        notifyListeners();
      }
    });
  }

  Future<void> createOwner(
    String baseUrl,
    String username,
    String password,
    String setupToken,
  ) async {
    await _run(() async {
      _replaceApi(baseUrl);
      final enrollment = await api!.reserveOwnerEnrollment(
        setupToken: setupToken,
      );
      final credential = await cryptoService.createEnrollmentCredential(
        enrollment,
      );
      Uint8List? genesis;
      final created = await api!.createOwner(
        username: username,
        password: password,
        deviceName: config.deviceName,
        enrollment: enrollment,
        credential: credential,
        setupToken: setupToken,
        deviceList: genesis = await _signGenesis(enrollment),
      );
      if (genesis != null) await _journalDeviceListAnchor(created, [genesis]);
      await _oweInitialKeyPackages(created);
      await localStore.saveSession(created);
      await _resumeDeviceListAnchor(created);
      await _mlsCrypto?.activateSession(created);
      await _clearDeviceListAnchorJournal(created);
      session = created;
      await localStore.saveSyncCursor(0);
      await _finishSignIn(() async {
        await _publishInitialMlsKeyPackages();
        await _refreshConversations(notify: true);
        await _refreshDevices();
      });
    });
  }

  Future<void> login(String baseUrl, String username, String password) async {
    await _run(() async {
      _replaceApi(baseUrl);
      final localSession = await localStore.loadSession();
      final deviceId =
          localSession?.baseUrl == api!.baseUrl ? localSession?.deviceId : null;
      final deviceSecret = localSession?.baseUrl == api!.baseUrl
          ? localSession?.deviceSecret
          : null;
      if (deviceId == null ||
          deviceId.isEmpty ||
          deviceSecret == null ||
          deviceSecret.isEmpty) {
        throw UserFacingException(l10n.errorPasswordLoginNeedsLink);
      }
      // Read before saving the new session: a different identity wipes the
      // MLS state with it.
      final hadMlsState = await localStore.loadCryptoState() != null;
      session = await api!.login(
        username: username,
        password: password,
        deviceId: deviceId,
        deviceSecret: deviceSecret,
      );
      await _finishDeviceSignIn(localSession!, hadMlsState);
    });
  }

  /// The steps after a sign-in on an enrolled device, shared by the password
  /// and the passkey paths: [session] is the server's answer, [localSession]
  /// the device identity stored before it, [hadMlsState] whether MLS state
  /// existed before the answer was saved.
  Future<void> _finishDeviceSignIn(
    Session localSession,
    bool hadMlsState,
  ) async {
    {
      final signedIn = session!;
      session = null;
      final sameIdentity = localSession.accountId != null &&
          localSession.baseUrl == signedIn.baseUrl &&
          localSession.accountId == signedIn.accountId &&
          localSession.deviceId == signedIn.deviceId;
      await localStore.saveSession(signedIn);
      await _resumeDeviceListAnchor(signedIn);
      await _reloadStoredDrafts();
      await _mlsCrypto?.activateSession(signedIn);
      await _clearDeviceListAnchorJournal(signedIn);
      // The server may have ended the old session because it went back to a
      // backup: what it said about this account's list before is not reused,
      // so the steps below find out.
      _deviceListPins?.invalidate(signedIn.accountId ?? '');
      session = signedIn;
      // The same device signing in again keeps its cursor: it was committed
      // with the MLS state, and replaying from event 0 would meet commits
      // and messages that state has already consumed (I33 stops sync on
      // them after a restore) or loop on a page of applied events.
      if (!sameIdentity || !hadMlsState) {
        await localStore.saveSyncCursor(0);
      }
      await _finishSignIn(() async {
        await _refreshConversations(notify: true);
        await _refreshDevices();
        // Send what it lost. Asked for by the person, so also what the server
        // refused a moment ago.
        unawaited(_tendOwnDeviceList(asked: true));
        await _ensureKeyPackageSupply();
      });
    }
  }

  /// The network steps after a sign-in: [steps] runs once the session is
  /// saved and MLS is active. Sync starts even when a step fails, so a
  /// signed-in app is never left without it; the error is still rethrown
  /// for [_run] to report. A rejected session (401) starts nothing: [_run]
  /// clears it.
  Future<void> _finishSignIn(Future<void> Function() steps) async {
    unawaited(_loadSignedInRecoveryState());
    unawaited(resumeHistoryTransfers());
    try {
      await steps();
    } catch (err) {
      if (err is! ApiException ||
          err.statusCode != 401 ||
          err.serverCode == 'invalid_credentials') {
        unawaited(_startSync());
      }
      rethrow;
    }
    unawaited(_startSync());
  }

  /// Puts the drafts kept through a session expiry back into the composer.
  /// A different identity never reaches here with drafts: saving its session
  /// deletes them.
  Future<void> _reloadStoredDrafts() async {
    composerDrafts.load({
      for (final entry in (await localStore.loadDrafts()).entries)
        entry.key: (text: entry.value.text, replyTo: entry.value.replyTo),
    });
  }

  /// User-initiated refresh (pull-to-refresh, refresh buttons). It never
  /// throws: a failure keeps the last good list and records a safe message
  /// under [Ops.conversations]; calling it again is the retry.
  Future<void> refreshConversations() => _refreshContained(
        Ops.conversations,
        () => _refreshConversations(notify: true),
      );

  /// Like [refreshConversations], for the device list ([Ops.devices]).
  Future<void> refreshDevices() =>
      _refreshContained(Ops.devices, _refreshDevices);

  Future<void> _refreshContained(
    String op,
    Future<void> Function() load,
  ) async {
    final current = session;
    final generation = _sessionGeneration;
    // A refresh started by a session that has since ended or been replaced
    // reports nothing to its successor, success or failure (TASK-027).
    bool owned() => current != null && _refreshOwned(current, generation);
    try {
      await load();
      if (owned() && _opErrors.remove(op) != null) notifyListeners();
    } catch (err) {
      if (!owned()) return;
      if (err is ApiException &&
          err.statusCode == 401 &&
          identical(session, current)) {
        await _enqueueSessionTransition(() async {
          if (!identical(session, current)) return;
          await _clearLocalSession(
            preserveDeviceIdentity: true,
            keepDrafts: true,
            preserveOutbox: true,
          );
        });
      }
      _opErrors[op] = describeError(err, l10n);
      notifyListeners();
    }
  }

  Future<void> _refreshDevices() async {
    final current = session;
    final client = api;
    if (current == null || client == null) {
      return;
    }
    final generation = _sessionGeneration;
    try {
      final list = await client.devices(current.token);
      if (!_refreshOwned(current, generation)) return;
      devices = list;
      _opErrors.remove(Ops.devices);
      // L1 repair: take revoked siblings off the list. Never blocks.
      unawaited(_repairDeviceList(list).catchError((Object _) {}));
      // The retype prompt is judged after the retry, which may finish it.
      unawaited(_retryRecoveryDeviceList()
          .catchError((Object _) {})
          .then((_) => _refreshOwnListState())
          .catchError((Object _) {}));
    } finally {
      if (_refreshOwned(current, generation)) devicesLoaded = true;
    }
    notifyListeners();
  }

  /// Refreshes the caller's invites from the server. Best-effort: members
  /// without invite permission get a 403, in which case whatever is held
  /// locally (usually nothing) is kept without surfacing an error.
  Future<void> refreshInvites() async {
    final current = session;
    final client = api;
    if (current == null || client == null) {
      return;
    }
    final generation = _sessionGeneration;
    // The ids this device held a code for before asking: only those may be
    // forgotten below, so an invite created while the list was on its way
    // keeps its code.
    Set<String> known = const <String>{};
    try {
      known = await _updateInviteCodes((codes) => codes.keys.toSet());
    } catch (_) {
      // Unreadable local copies: the list still loads, without codes.
    }
    List<Invite>? list;
    try {
      list = await client.listInvites(current.token);
    } catch (_) {
      // Not surfaced here: invite listing is a privilege, not a core flow.
    }
    // A reply for a session that has since ended or been replaced is
    // dropped whole, success or failure.
    if (!_refreshOwned(current, generation)) return;
    if (list != null) {
      final listed = list;
      List<Invite> merged;
      try {
        merged = await _updateInviteCodes((codes) {
          // Gone from the server (turned off, used up or expired): its
          // code can never register again, so this device forgets it.
          final live = <String>{for (final invite in listed) invite.id};
          codes
              .removeWhere((id, _) => known.contains(id) && !live.contains(id));
          return _withLocalInviteCodes(listed, codes);
        });
      } catch (_) {
        merged = _withLocalInviteCodes(listed, const <String, String>{});
      }
      if (!_refreshOwned(current, generation)) return;
      invites = merged;
    }
    invitesLoadFailed = list == null;
    invitesLoaded = true;
    notifyListeners();
  }

  /// Whether a refresh that started under [current] at [generation] may
  /// still publish: that session is the live one.
  bool _refreshOwned(Session current, int generation) =>
      !_disposed && _syncOwnerActive(current, generation);

  /// Availability only: the server checks creation rights on every write.
  /// Never use this roster hint to authenticate encrypted info records.
  bool _channelCreationAccessKnown(String communityId) =>
      _channelCreationSession != null &&
      identical(session, _channelCreationSession) &&
      _sessionGeneration == _channelCreationGeneration &&
      _channelCreationAccess.containsKey(communityId);

  bool mayCreateCommunityChannel(String communityId) =>
      _channelCreationSession != null &&
      identical(session, _channelCreationSession) &&
      _sessionGeneration == _channelCreationGeneration &&
      _channelCreationAccess[communityId] == true;

  /// Refreshes communities (and their channels) the account belongs to.
  /// Best-effort for the same reason as [refreshInvites].
  Future<void> refreshCommunities() async {
    final current = session;
    final client = api;
    if (current == null || client == null) {
      return;
    }
    final generation = _sessionGeneration;
    final request = ++_communityRefreshRequest;
    _channelCreationAccess.clear();
    _channelCreationSession = current;
    _channelCreationGeneration = generation;
    notifyListeners();
    bool active() =>
        request == _communityRefreshRequest &&
        _refreshOwned(current, generation);
    try {
      final list = await client.listCommunities(current.token);
      // C1 v3: read before the channels, so the commit below stays as it was.
      // A pin that cannot be read keeps the locally known list (the catch
      // below), as a list the server cannot send does.
      final pins = await _communityInviteAnchorsOf(list);
      final channels = <String, List<Channel>>{};
      final creationAccess = <String, bool>{};
      for (final community in list) {
        if (!active()) return;
        try {
          channels[community.id] = await client.listChannels(
            current.token,
            community.id,
          );
        } catch (_) {
          if (!active()) return;
          channels[community.id] =
              channelsByCommunity[community.id] ?? const <Channel>[];
        }
        if (!active()) return;
        try {
          final members = await client.communityMembers(
            current.token,
            community.id,
          );
          creationAccess[community.id] = members.any(
            (member) =>
                member.accountId == current.accountId &&
                (member.role == 'owner' || member.role == 'admin'),
          );
        } catch (_) {
          // Unknown rights hide the entry; refresh can try again later.
        }
      }
      // C1 v3: a community a verified invitation pinned to a shared group
      // is shown only while the server names that same group.
      final kept = <Community>[
        for (final community in list)
          if (MembershipActions._communityKeepsInviteAnchor(
            community,
            channels[community.id] ?? const <Channel>[],
            pins[community.id],
          ))
            community,
      ];
      if (!active()) return;
      inviteAnchorHiddenCommunities = <String>{
        for (final community in list)
          if (!kept.contains(community)) community.id,
      };
      communities = kept;
      channelsByCommunity = <String, List<Channel>>{
        for (final community in kept)
          community.id: channels[community.id] ?? const <Channel>[],
      };
      _channelCreationAccess.addAll(creationAccess);
      // C3: a private channel's group stays one here, whatever the server
      // labels it later.
      await _pinRoutedPrivateChannels();
    } catch (_) {
      // Keep the locally-known records if the server can't list right now.
    }
    // Nothing from a session that has since ended or been replaced.
    if (!active()) return;
    communitiesLoaded = true;
    notifyListeners();
    unawaited(refreshCommunityInfo());
  }

  Future<void> _refreshConversations({
    required bool notify,
    bool persist = true,
  }) async {
    final current = session;
    final client = api;
    if (current == null || client == null) {
      return;
    }
    final generation = _sessionGeneration;
    // Everything is read first and published only while the session that
    // asked is still the live one. A stale reply, or its error, is dropped
    // without a trace.
    final List<Conversation> list;
    final List<LocalConversationPref> prefs;
    final String? mentionsMuted;
    final String? previewMode;
    final String? screenGuardPref;
    final String? previewsPref;
    final String? directCallsPref;
    try {
      list = await client.conversations(current.token);
      prefs = await localStore.loadConversationPrefs();
      mentionsMuted = await localStore.loadSetting('w8.mentions_muted');
      previewMode = await localStore.loadSetting('b2.link_preview');
      screenGuardPref = await localStore.loadSetting('screen_guard_chats');
      previewsPref = await localStore.loadSetting(_chatPreviewsSetting);
      directCallsPref = await localStore.loadSetting(directCallsSetting);
    } catch (_) {
      if (!_refreshOwned(current, generation)) return;
      rethrow;
    }
    if (!_refreshOwned(current, generation)) return;
    await _learnDirectChats(list);
    if (!_refreshOwned(current, generation)) return;
    conversations = list;
    _conversationsFromServer = true;
    if (cryptoService is C7HistoryConsumer || sealedSender != null) {
      unawaited(_followServerSwitches(client, current));
    }
    conversationPrefs = {for (final p in prefs) p.conversationId: p};
    mentionsInMutedChats = mentionsMuted != 'false';
    linkPreviewMode = linkPreviewModeFromName(previewMode);
    screenGuardChats = screenGuardPref != 'false';
    showChatPreviews = previewsPref != 'false';
    allowDirectCalls = directCallsPref == 'true';
    _updateScreenGuard();
    await _loadRequestState(grandfather: false);
    if (!_refreshOwned(current, generation)) return;
    // The server's list is the truth: a conversation no longer in it (an
    // admin removed this account, say) keeps no draft here.
    composerDrafts.retainOnly(conversations.map((item) => item.id));
    conversationsLoaded = true;
    _opErrors.remove(Ops.conversations);
    if (_recoveredDevice) {
      await _refreshGroupless(conversations.map((item) => item.id));
      if (!_refreshOwned(current, generation)) return;
    }
    await _refreshWaitingForReadd();
    if (!_refreshOwned(current, generation)) return;
    if (persist) await _persistSnapshot();
    if (!_refreshOwned(current, generation)) return;
    if (notify) {
      notifyListeners();
    }
  }

  Future<void> refreshSelectedMessages({
    bool notify = true,
    bool persist = true,
  }) async {
    final conversationId = selectedConversationId;
    if (conversationId == null) {
      return;
    }
    await _fetchMessages(conversationId, persist: persist);
    if (notify) {
      notifyListeners();
    }
  }

  Future<void> _fetchMessages(
    String conversationId, {
    bool persist = true,
  }) async {
    final current = session;
    final client = api;
    if (current == null || client == null) {
      return;
    }
    final page = await client.listMessagePage(current.token, conversationId);
    // Refetching the newest page rebuilds the head of the list, so any older
    // pages already merged in are re-merged rather than dropped — otherwise a
    // background sync would silently discard scrolled-back history.
    final existing = messagesByConversation[conversationId] ??
        const <ReceivedMessageEnvelope>[];
    final fresh = page.messages.map((message) => message.id).toSet();
    final older = existing
        .where(
          (message) =>
              !fresh.contains(message.id) &&
              page.nextBefore != null &&
              _isOlderThanPage(message, page.messages),
        )
        .toList(growable: false);
    messagesByConversation = <String, List<ReceivedMessageEnvelope>>{
      ...messagesByConversation,
      conversationId: <ReceivedMessageEnvelope>[...page.messages, ...older],
    };
    // When the fresh page meets what is cached, the older pages already
    // merged in stay reachable, so the deepest cursor (null once history is
    // exhausted) still applies. A gap rewinds to the fresh page's cursor so
    // the missing messages are fetched.
    final overlaps = existing.any((message) => fresh.contains(message.id));
    if (!overlaps ||
        older.isEmpty ||
        !_historyCursors.containsKey(conversationId)) {
      _historyCursors[conversationId] = page.nextBefore;
    }
    // A message that just landed ends its sender's "typing…" line.
    final newest = page.messages.firstOrNull;
    if (newest != null &&
        DateTime.now().difference(newest.createdAt) < typingExpiry) {
      typing.stoppedTyping(conversationId, newest.senderAccountId);
    }
    if (persist) await _persistSnapshot();
  }

  /// Messages arrive newest-first. A cached message is "older" than a fresh
  /// page when it sorts after the page's last (oldest) entry.
  bool _isOlderThanPage(
    ReceivedMessageEnvelope message,
    List<ReceivedMessageEnvelope> page,
  ) {
    if (page.isEmpty) {
      return false;
    }
    final oldest = page.last;
    final byCreatedAt = message.createdAt.compareTo(oldest.createdAt);
    return byCreatedAt != 0
        ? byCreatedAt < 0
        : message.id.compareTo(oldest.id) < 0;
  }

  /// Fetches the next older page for [conversationId] and prepends it. Safe to
  /// call repeatedly: it no-ops while a page is in flight and once the server
  /// reports no more history.
  Future<void> loadOlderMessages(String conversationId) async {
    final cursor = _historyCursors[conversationId];
    if (cursor == null || _loadingOlder.contains(conversationId)) {
      return;
    }
    final current = session;
    final client = api;
    if (current == null || client == null) {
      return;
    }
    _loadingOlder.add(conversationId);
    notifyListeners();
    try {
      final page = await client.listMessagePage(
        current.token,
        conversationId,
        before: cursor,
      );
      final existing = messagesByConversation[conversationId] ??
          const <ReceivedMessageEnvelope>[];
      final known = existing.map((message) => message.id).toSet();
      final added = page.messages
          .where((message) => !known.contains(message.id))
          .toList(growable: false);
      messagesByConversation = <String, List<ReceivedMessageEnvelope>>{
        ...messagesByConversation,
        conversationId: <ReceivedMessageEnvelope>[...existing, ...added],
      };
      _historyCursors[conversationId] = page.nextBefore;
      await _persistSnapshot();
    } catch (err) {
      _messageLoadErrors[conversationId] = describeError(err, l10n);
    } finally {
      _loadingOlder.remove(conversationId);
      notifyListeners();
    }
  }

  /// Loads a conversation's messages with tracked loading/error state so the
  /// chat pane can show a retry affordance instead of a misleading empty
  /// state when the fetch fails.
  Future<void> loadMessages(String conversationId) async {
    _loadingMessageConversations.add(conversationId);
    _messageLoadErrors.remove(conversationId);
    notifyListeners();
    try {
      // Local history first: it needs no server, so chats open offline.
      if (_mlsCrypto != null) await refreshHistory(conversationId);
      await _fetchMessages(conversationId);
      if (_mlsCrypto != null) await refreshHistory(conversationId);
      // Read only what is on screen: not a conversation the user has since
      // left, and nothing while the app is in the background.
      if (selectedConversationId == conversationId && _isForeground) {
        unawaited(markNewestMessageRead(conversationId));
      }
    } catch (err) {
      _messageLoadErrors[conversationId] = describeError(err, l10n);
    } finally {
      _loadingMessageConversations.remove(conversationId);
      notifyListeners();
    }
  }

  Future<void> createGroup() async {
    await startConversation(kind: 'group');
  }

  /// The existing DM with [accountId], if the conversation list already
  /// names that peer. Returns null when no DM is known locally.
  /// One this device is sure is with them comes first, then one asked for as
  /// theirs, then one that only the server lists so.
  Conversation? existingDmWith(String accountId) {
    final listed = conversations.where(
      (conversation) =>
          conversation.isDm && conversation.peerAccountId == accountId,
    );
    final direct = _directChats;
    return listed
            .where((c) => direct?.directPersonChecked(c.id) ?? false)
            .firstOrNull ??
        listed
            .where((c) => direct?.directPersonFixed(c.id) ?? false)
            .firstOrNull ??
        listed.firstOrNull;
  }

  /// Creates a DM, group, or community channel conversation and selects it.
  /// [memberNames] are the members as the person sees them, by account ID,
  /// so a message about one of them can say who it means.
  Future<Conversation?> startConversation({
    required String kind,
    String? title,
    String? communityId,
    String? channelId,
    List<String> memberAccountIds = const <String>[],
    Map<String, String> memberNames = const <String, String>{},
    int? retentionSeconds,
  }) async {
    // One canonical DM per pair. The server enforces this too, but reusing
    // the known conversation avoids a pointless round trip and keeps the user
    // out of a second, indistinguishable thread with the same person.
    if (kind == 'dm' && memberAccountIds.length == 1) {
      final existing = existingDmWith(memberAccountIds.single);
      // One this device made but could not set up is no chat yet: go on and
      // set it up (the server answers with the same conversation).
      if (existing != null &&
          await _newConversations?.unfinishedNewConversation(existing.id) ==
              null) {
        // As for any other start: what an earlier try ended in is over.
        error = null;
        final peer = memberAccountIds.single;
        try {
          await _requireDirectChatWith(
            existing,
            peer,
            name: memberNames[peer],
          );
        } on UserFacingException catch (err) {
          error = err.message;
          notifyListeners();
          return null;
        }
        // Starting a conversation with the peer accepts them.
        await _acceptConversation(existing);
        // One nobody set up is set up now; any other is only opened.
        await _repairDirectChat(
          existing.id,
          asked: peer,
          name: memberNames[peer],
        );
        selectConversation(existing.id);
        return existing;
      }
    }
    Conversation? created;
    var alreadyThere = false;
    var unnamed = false;
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      // W11: a new group's name goes into its encrypted profile, not into
      // the server's plaintext `title` column.
      final groupName =
          kind == 'group' && profiles != null ? title?.trim() : null;
      final encryptedName = groupName != null && groupName.isNotEmpty;
      await _requireCheckedLists(memberAccountIds, names: memberNames);
      created = await client.createConversationDetailed(
        current.token,
        kind: kind,
        title: encryptedName ? null : title,
        communityId: communityId,
        channelId: channelId,
        memberAccountIds: memberAccountIds,
        retentionSeconds: retentionSeconds,
      );
      var conversation = created!;
      if (kind != 'dm' &&
          (conversation.isDm ||
              (_directChats?.knownDirect(conversation.id) ?? false))) {
        // Someone's direct chat is no answer to a request for a group. One
        // not listed yet is refused by [_setUpNewConversation].
        throw UserFacingException(l10n.errorUnexpectedResponse);
      }
      unnamed = conversation.peerAccountId == null;
      if (kind == 'dm' && memberAccountIds.length == 1) {
        // The answer is the server's word: one that is with someone else, or
        // that may be, is not opened, accepted or set up, and stays as it is.
        final asked = memberAccountIds.single;
        await _requireDirectChatWith(
          conversation,
          asked,
          name: memberNames[asked],
        );
        conversation = _withDirectPeople(
          <Conversation>[conversation],
          conversations,
        ).single;
        created = conversation;
      }
      // The server hands back the existing DM for a pair instead of making a
      // second one, and says so with 200 instead of 201 (D67). Its group was
      // built by whoever created it (the peer, or another device of this
      // account), and this device joins it through that Welcome; one whose
      // group this device already holds needs nothing either. Only a new
      // conversation gets a group here. The creator and local-group checks
      // stay for a server that answers 201 either way.
      // One this device made and stopped before setting up is not existing.
      final mls = _mlsCrypto;
      final unfinished =
          await _newConversations?.unfinishedNewConversation(conversation.id);
      // Nor is a DM the server calls new when this device was in it before.
      final existingDm = unfinished == null &&
          ((conversation.isDm &&
                  (conversation.existedOnServer ||
                      (conversation.createdBy != null &&
                          conversation.createdBy != current.accountId) ||
                      (mls != null &&
                          await mls.groupEpoch(conversation.id) != null))) ||
              (kind == 'dm' &&
                  (await _newConversations?.everSetUp(conversation.id) ??
                      false)));
      alreadyThere = existingDm;
      if (!existingDm) {
        // Whoever it was made with before a stop is still waited for.
        await _setUpNewConversation(
          conversation,
          <String>{...?unfinished?.accounts, ...memberAccountIds},
          dm: kind == 'dm' || (unfinished?.dm ?? false),
        );
      }
      conversations = <Conversation>[
        conversation,
        ...conversations.where((item) => item.id != conversation.id),
      ];
      if (conversation.isDm) await _acceptConversation(conversation);
      if (encryptedName && conversation.isGroup) {
        // Not awaited: the name appears when the upload is accepted, and a
        // key message that cannot be queued yet is retried by the service.
        unawaited(
          profiles!
              .saveGroupProfile(conversation.id, name: groupName)
              .catchError((Object _) {}),
        );
      }
      selectedConversationId = conversation.id;
      _renamedChats.remove(conversation.id);
      messagesByConversation.putIfAbsent(
        conversation.id,
        () => <ReceivedMessageEnvelope>[],
      );
    });
    final opened = error == null ? created : null;
    if (opened != null && alreadyThere && kind == 'dm') {
      // The server had it and the app did not list it yet: the answer to an
      // earlier "create" may have been lost before anything was set up.
      final peer = memberAccountIds.single;
      if (unnamed) await refreshConversations();
      await _repairDirectChat(
        opened.id,
        asked: peer,
        name: memberNames[peer],
      );
      await refreshApprovalHoldSummary(opened.id);
    }
    return opened;
  }

  Future<void> registerWithInvite(
    String baseUrl,
    String inviteCode,
    String username,
    String password,
  ) async {
    await _run(() async {
      _replaceApi(baseUrl);
      final enrollment = await api!.reserveRegistrationEnrollment(inviteCode);
      final credential = await cryptoService.createEnrollmentCredential(
        enrollment,
      );
      Uint8List? genesis;
      final created = await api!.register(
        inviteCode: inviteCode,
        username: username,
        password: password,
        deviceName: config.deviceName,
        enrollment: enrollment,
        credential: credential,
        deviceList: genesis = await _signGenesis(enrollment),
      );
      if (genesis != null) await _journalDeviceListAnchor(created, [genesis]);
      await _oweInitialKeyPackages(created);
      await localStore.saveSession(created);
      await _resumeDeviceListAnchor(created);
      await _mlsCrypto?.activateSession(created);
      await _clearDeviceListAnchorJournal(created);
      session = created;
      await localStore.saveSyncCursor(0);
      await _finishSignIn(() async {
        await _publishInitialMlsKeyPackages();
        await _refreshConversations(notify: true);
        await _refreshDevices();
      });
    });
  }

  Future<Invite?> createInvite({int maxUses = 1, DateTime? expiresAt}) async {
    Invite? created;
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      final invite = await client.createInvite(
        current.token,
        maxUses: maxUses,
        expiresAt: expiresAt,
      );
      created = invite;
      // The only time the server hands out the code: keep it on this device
      // so the invite can be shared again after a restart.
      if (invite.code.isNotEmpty) {
        try {
          await _updateInviteCodes((codes) => codes[invite.id] = invite.code);
        } catch (_) {
          // Shown for now all the same; after a restart it reads "Can't be
          // shared again".
        }
      }
      invites = <Invite>[invite, ...invites];
    });
    return error == null ? created : null;
  }

  Future<void> revokeInvite(String inviteId) async {
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      await client.revokeInvite(current.token, inviteId);
      invites = invites.where((invite) => invite.id != inviteId).toList();
      try {
        await _updateInviteCodes((codes) => codes.remove(inviteId));
      } catch (_) {
        // Forgotten at the next refresh, which no longer lists it.
      }
    });
  }

  /// Local setting holding the codes of the registration invites this device
  /// created, as a JSON object from invite id to code. The server keeps only
  /// a hash of each code, so this encrypted local copy is the one way to
  /// share an invite again. Codes are bearer credentials: never logged.
  static const String inviteCodesSetting = 'invites.codes';

  Future<void> _inviteCodesQueue = Future<void>.value();

  /// Runs [change] on the stored invite codes, one change at a time, and
  /// saves them when [change] altered them.
  Future<T> _updateInviteCodes<T>(
      T Function(Map<String, String> codes) change) {
    final run = _inviteCodesQueue.then((_) async {
      final codes = <String, String>{};
      final raw = await localStore.loadSetting(inviteCodesSetting);
      Object? decoded;
      try {
        decoded = raw == null ? null : jsonDecode(raw);
      } on FormatException {
        // Unreadable: start again, overwritten by the next change.
      }
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          if (entry.key is String && entry.value is String) {
            codes[entry.key as String] = entry.value as String;
          }
        }
      }
      final before = Map<String, String>.of(codes);
      final result = change(codes);
      if (!mapEquals(before, codes)) {
        await localStore.saveSetting(inviteCodesSetting, jsonEncode(codes));
      }
      return result;
    });
    _inviteCodesQueue = run.then((_) {}, onError: (Object _) {});
    return run;
  }

  /// [listed] with each invite's code from [codes] when this device has one,
  /// else the code the server sent (older servers), else none.
  static List<Invite> _withLocalInviteCodes(
    List<Invite> listed,
    Map<String, String> codes,
  ) =>
      <Invite>[
        for (final invite in listed)
          switch (codes[invite.id]) {
            final code? when code.isNotEmpty => invite.withCode(code),
            _ => invite,
          },
      ];

  Future<Community?> createCommunity(String name) async {
    Community? created;
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      created = await client.createCommunity(current.token, name);
      if (created!.createdBy == null) {
        created = Community(
          id: created!.id,
          name: created!.name,
          createdBy: current.accountId,
          createdAt: created!.createdAt,
          sharedConversationId: created!.sharedConversationId,
        );
      }
      communities = <Community>[created!, ...communities];
      // A community with the C0 layout starts with its shared group, which
      // this device creates now; channels in it need no group of their own.
      final shared = created!.sharedConversationId;
      if (shared != null) {
        await _setUpConversationGroup(shared, kind: 'community_shared');
        await refreshConversations();
      }
    });
    final made = created;
    // C3: the name also goes into the encrypted record, under a new
    // community key this device makes. Outside `_run`: it sends, and a send
    // queues behind `_run` (a deadlock inside it).
    if (error == null && made != null && made.sharedConversationId != null) {
      unawaited(publishCommunityInfo(made.id, name: name, mint: true));
    }
    if (error == null && made != null) {
      // Load the creator's roster rights too, so the first channel does not
      // require a manual refresh of the new community.
      unawaited(refreshCommunities());
    }
    return error == null ? created : null;
  }

  /// How many community members the last [createChannel] left out because
  /// they are in too many chats (D134); 0 when it failed or left none out.
  int lastChannelSkippedMembers = 0;

  /// Creates a channel and its backing conversation in one server transaction.
  Future<Channel?> createChannel(
    String communityId,
    String name, {
    String? kind,
    bool fullHistory = false,
  }) async {
    ({Channel channel, bool shared})? made;
    Channel? created;
    lastChannelSkippedMembers = 0;
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      if (!canCreateChannel(communityId)) {
        throw ApiException(
          403,
          '{"error":"forbidden","message":"Only admins can create channels"}',
        );
      }
      final sharedLayout = communities
              .where((community) => community.id == communityId)
              .firstOrNull
              ?.sharedConversationId !=
          null;
      final creation = await client.createChannel(
        current.token,
        communityId,
        name,
        kind: kind ?? (sharedLayout ? 'open' : 'private'),
      );
      created = creation.channel;
      // D134: the left-out members are not in the server roster, so the MLS
      // group set up below never gets their devices; an admin adds them
      // later through the channel's members.
      lastChannelSkippedMembers = creation.skippedMembers;
      final inSharedGroup = creation.conversation.isCommunityShared;
      // An open channel posts into the community's existing group.
      if (!inSharedGroup) {
        // C3: its creator's devices only; picked members join by commit.
        if (creation.channel.kind == 'private' && creation.channel.isRouted) {
          await _pinPrivateChannelGroup(creation.conversation.id);
        }
        await _setUpConversationGroup(
          creation.conversation.id,
          kind: creation.conversation.kind,
        );
      }
      channelsByCommunity = <String, List<Channel>>{
        ...channelsByCommunity,
        communityId: <Channel>[
          creation.channel,
          ...channelsByCommunity[communityId] ?? const <Channel>[],
        ],
      };
      // The shared group keeps the entry the list already has for it.
      final known = conversations.any(
        (item) => item.id == creation.conversation.id,
      );
      if (!inSharedGroup || !known) {
        conversations = <Conversation>[
          creation.conversation,
          ...conversations.where((item) => item.id != creation.conversation.id),
        ];
      }
      selectedConversationId = creation.conversation.id;
      if (inSharedGroup) {
        selectChannel(creation.conversation.id, creation.channel.id);
      }
      if (creation.channel.isRouted) {
        made = (channel: creation.channel, shared: inSharedGroup);
      }
      await loadMessages(creation.conversation.id);
    });
    if (error != null) lastChannelSkippedMembers = 0;
    // C3: the encrypted channel record, and for an open channel the
    // community record that lists it. Outside `_run` (see createCommunity).
    final routed = made;
    // C7: every channel creation sends a create record, in both modes
    // (decision 3); apart from the C3 sends, so one failing never skips it.
    if (error == null && routed != null) {
      unawaited(_c7CreateRecord(routed.channel, full: fullHistory));
    }
    if (error == null && routed != null) {
      unawaited(() async {
        await publishChannelInfo(routed.channel, name: name, mint: true);
        if (routed.shared) await publishCommunityInfo(communityId);
        // C4: an announcement channel is restricted in the record too,
        // retried on later sync passes until it lands (C2).
        if (routed.shared && routed.channel.kind == 'announcement') {
          await _rememberAnnouncementRecord(
            routed.channel.conversationId!,
            routed.channel.id,
          );
          await _recordAnnouncementChannel(
            routed.channel.conversationId!,
            routed.channel.id,
          );
        }
      }());
    }
    return error == null ? created : null;
  }

  Future<bool> addConversationMember(
    String conversationId,
    String accountId, {
    String role = 'member',
  }) async {
    var added = false;
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      if (!membershipChangesAvailable) {
        throw StateError('adding members is not available in this build');
      }
      // K0 step 8: an added member's devices join only through a commit by
      // a group device, and here there is none: the add would wait forever.
      final refusal = await _noPeerRefusal(conversationId);
      if (refusal != null) throw UserFacingException(refusal);
      // C3: in a private channel, only an account this user picked joins
      // by this device's commit (the server's list only proposes).
      final picked = await _isPrivateChannelGroup(conversationId);
      if (picked) await _pickPrivateChannelMember(conversationId, accountId);
      try {
        await client.addConversationMember(
          current.token,
          conversationId,
          accountId,
          role: role,
        );
      } catch (_) {
        if (picked) {
          await _unpickPrivateChannelMember(conversationId, accountId);
        }
        rethrow;
      }
      added = true;
      // Their devices join the MLS group through reconcile (card I51). The
      // change is new, so an earlier one's backoff does not hold it.
      _mlsReconcileRequested = true;
      _mlsReconcileNow.add(conversationId);
      _mlsChangeRetries.remove(conversationId);
      unawaited(_catchUpSyncEvents());
    });
    return added;
  }

  /// Loads the server-recorded roster for a conversation.
  Future<bool> loadConversationMembers(String conversationId) {
    return _runScoped(Ops.members, () async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      final members = await client.conversationMembers(
        current.token,
        conversationId,
      );
      membersByConversation = <String, List<ConversationMember>>{
        ...membersByConversation,
        conversationId: members,
      };
      _noteRosterPeers(conversationId);
    });
  }

  /// Removes another member. The server drops the membership at once; their
  /// devices leave the MLS group through a separate commit that reconcile
  /// stages and sends (card I51). Until this device has applied that commit,
  /// application sends to the conversation wait unencrypted and then go out
  /// in order (D68), so nothing is encrypted to the removed devices.
  Future<bool> removeConversationMember(
    String conversationId,
    String accountId,
  ) {
    return _runScoped(Ops.members, () async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      if (!membershipChangesAvailable) {
        throw StateError('removing members is not available in this build');
      }
      await client.removeConversationMember(
        current.token,
        conversationId,
        accountId,
      );
      await _afterMemberRemoved(conversationId, accountId);
      membersByConversation = <String, List<ConversationMember>>{
        ...membersByConversation,
        conversationId: membersFor(conversationId)
            .where((member) => member.accountId != accountId)
            .toList(growable: false),
      };
    });
  }

  /// What follows the server dropping [accountId] from [conversationId]:
  /// sends wait for the removal commit (D68) and reconcile stages it (card
  /// I51). Also used for each channel when a community removes a member.
  Future<void> _afterMemberRemoved(
    String conversationId,
    String accountId,
  ) async {
    // D68: hold sends until the removal commit is applied. Reconcile
    // releases the hold; without MLS nothing would, and nothing is
    // encrypted to a group either. The session queue keeps sends out
    // until the hold is set.
    final mls = _mlsCrypto;
    if (mls != null) {
      final generation = _sessionGeneration;
      await _loadRemovalHolds();
      ({int epoch, bool pending})? local;
      var unreadable = false;
      try {
        local = await mls.groupEpoch(conversationId);
      } catch (_) {
        // Held anyway, at epoch 0: reconcile releases it once the group
        // is readable again, or drops it when there is no local group.
        unreadable = true;
      }
      if (generation == _sessionGeneration && (local != null || unreadable)) {
        final epoch = local?.epoch ?? 0;
        final hold = _removalHolds.putIfAbsent(
          conversationId,
          () => _RemovalHold(epoch: epoch),
        );
        hold
          ..seq = ++_removalHoldSeq
          // A read before this removal proves nothing about its commit.
          ..unlistedAt = null
          ..accounts.add(accountId);
        if (epoch > hold.epoch) hold.epoch = epoch;
        await _saveRemovalHolds();
        _removalHoldsUpdated();
      }
    }
    // C3 (D80): the info key this conversation carries rotates at once,
    // after the hold above, so the new key is encrypted only after the
    // removal commit.
    await _markInfoRotation(conversationId);
    // Their devices leave the MLS group through reconcile (card I51). The
    // change is new, so an earlier one's backoff does not hold it.
    _mlsReconcileRequested = true;
    _mlsReconcileNow.add(conversationId);
    _mlsChangeRetries.remove(conversationId);
    unawaited(_catchUpSyncEvents());
  }

  /// Leaves a conversation and drops its local state.
  Future<bool> leaveConversation(String conversationId) async {
    final group = recordGroupFor(conversationId) ?? conversationId;
    _leavingRecordGroups.add(group);
    try {
      // C4: the proof goes before the leave, outside the members op.
      return await _leaveWithProof(
        conversationId,
        Ops.members,
        (notice) => _runScoped(Ops.members, () async {
          final current = session;
          final client = api;
          if (current == null || client == null) {
            return;
          }
          final leaveEventId = await _leaveOnServer(
            group,
            () => client.removeConversationMember(
              current.token,
              conversationId,
              'me',
              leaveNotice: notice,
            ),
          );
          await _dropLeftConversationLocally(
            current,
            conversationId,
            leaveEventId,
          );
          await _leaveWentThrough(group);
        }),
      );
    } finally {
      _leavingRecordGroups.remove(group);
      // A leave that did not go through voids its signed statement.
      _voidCancelledLeavesSoon();
    }
  }

  /// Drops the local state of a conversation the server has just taken this
  /// account out of: after leaving it, and after leaving its community.
  Future<void> _dropLeftConversationLocally(
    Session current,
    String conversationId,
    int? leaveEventId,
  ) async {
    // A pause (C1 P1) stays until the group is dropped, so a pass that
    // already holds later events of the conversation still holds them
    // back ([_dropLeftConversations] lifts it). Without that drop there
    // is nothing to wait for.
    if (_mlsCrypto is! MlsStateMaintenanceCryptoService) {
      await _dropConversationPause(conversationId);
    }
    conversations = conversations
        .where((conversation) => conversation.id != conversationId)
        .toList(growable: false);
    _profileConversationLeft(conversationId);
    // Sends held for a removal there (D68) end: the conversation is gone.
    if (_removalHolds.remove(conversationId) != null) {
      await _saveRemovalHolds();
    }
    _removalHoldsUpdated();
    messagesByConversation = <String, List<ReceivedMessageEnvelope>>{
      for (final entry in messagesByConversation.entries)
        if (entry.key != conversationId) entry.key: entry.value,
    };
    membersByConversation = <String, List<ConversationMember>>{
      for (final entry in membersByConversation.entries)
        if (entry.key != conversationId) entry.key: entry.value,
    };
    _historyCursors.remove(conversationId);
    _mutes.remove(conversationId);
    unawaited(
      localStore
          .saveConversationMute(conversationId, muted: false)
          .catchError((Object _) {}),
    );
    composerDrafts.remove(conversationId);
    if (selectedConversationId == conversationId) {
      selectedConversationId = null;
    }
    await _persistSnapshot();
    await _afterLeftConversation(current, conversationId, leaveEventId);
  }

  /// The user left [conversationId] (D70 S4). Its unsent messages can no
  /// longer go, so they are dropped. Its MLS group is dropped by the next
  /// foreground sync pass, before it reads events ([_dropLeftConversations]):
  /// a pass already under way may still apply events of the conversation
  /// from before the leave, and the server sends none after it. The note is
  /// durable, so a restart still drops the group. A local failure here does
  /// not undo or fail the leave.
  Future<void> _afterLeftConversation(
    Session current,
    String conversationId,
    int? leaveEventId,
  ) async {
    try {
      for (final record in await localStore.pendingEnvelopeRecords()) {
        if (record.envelope.conversationId == conversationId) {
          await _removeFromOutboxByKey(record.envelope.idempotencyKey);
        }
      }
    } catch (_) {
      // Left queued, they fail at the server, which no longer takes them.
    }
    if (_mlsCrypto is! MlsStateMaintenanceCryptoService) return;
    // Before the note, so a Welcome from before the leave that a pass
    // under way applies later already finds it ([_skipWelcomeBeforeLeave]).
    await _noteLeaveFloor(current, conversationId, leaveEventId);
    try {
      await _changeLeftConversations(
        current,
        (ids) => <String>{...ids, conversationId},
      );
    } catch (_) {
      // Not noted: the group stays until a removal commit or the user
      // leaves again. Nothing is weaker for it.
      return;
    }
    unawaited(_catchUpSyncEvents());
  }

  // Conversations the user left whose MLS group is still to be dropped
  // (D70 S4). One local setting, scoped to the origin, account and device
  // like [_keyPackageNeedSetting]; a record of another identity counts as
  // nothing. Only [leaveConversation], a user action, adds to it.
  static const _leftConversationsSetting = 'mls.left_conversations';

  /// Most conversations the record holds (D38's default conversation cap).
  static const _leftConversationsCap = 1000;
  Future<void> _leftConversationsLock = Future<void>.value();

  Future<Set<String>> _readLeftConversations(Session owner) async {
    final raw = await localStore.loadSetting(_leftConversationsSetting);
    if (raw == null || raw.isEmpty) return <String>{};
    try {
      final record = jsonDecode(raw);
      if (record is! Map || record['scope'] != _keyPackageScope(owner)) {
        return <String>{};
      }
      final ids = record['ids'];
      return ids is List
          ? <String>{...ids.whereType<String>().where((id) => id.isNotEmpty)}
          : <String>{};
    } on FormatException {
      return <String>{};
    }
  }

  /// One read-modify-write of [owner]'s record; they never interleave.
  /// Returns the set as stored.
  Future<Set<String>> _changeLeftConversations(
    Session owner,
    Set<String> Function(Set<String> ids) change,
  ) {
    final done = _leftConversationsLock.then((_) async {
      final current = await _readLeftConversations(owner);
      final next = change(current);
      if (!setEquals(current, next)) {
        await localStore.saveSetting(
          _leftConversationsSetting,
          jsonEncode(<String, Object?>{
            'scope': _keyPackageScope(owner),
            // The newest leaves are kept at the cap.
            'ids': next
                .skip(max(0, next.length - _leftConversationsCap))
                .toList(growable: false),
          }),
        );
      }
      return next;
    });
    _leftConversationsLock = done.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return done;
  }

  // The newest sync event id that came before each leave (D70 follow-up).
  // A pass may still hold, or fetch later, an add-Welcome from before the
  // leave; applying it would rejoin the group the leave dropped, with the
  // note already cleared. A Welcome at or below its conversation's floor is
  // skipped instead. Same scope rule as the note; kept in its own setting
  // because it must outlive the note, which the group drop clears.
  static const _leftFloorsSetting = 'mls.left_floors';
  Future<void> _leftFloorsLock = Future<void>.value();

  /// The newest event id the current pass has fetched (reset to the
  /// committed cursor when a pass starts). A leave that cannot ask the
  /// server uses it: the pass may hold events up to it that are not
  /// committed yet, and it is never above the leave's own event.
  int _syncFetchedThrough = 0;

  /// The [_sessionGeneration] [_syncFetchedThrough] was recorded under. A
  /// pass of another session (sign-out, account switch) says nothing about
  /// this one's events, so a mismatch ignores the value.
  int _syncFetchedGeneration = -1;

  Future<Map<String, int>> _readLeftFloors(Session owner) async {
    final raw = await localStore.loadSetting(_leftFloorsSetting);
    if (raw == null || raw.isEmpty) return <String, int>{};
    try {
      final record = jsonDecode(raw);
      if (record is! Map || record['scope'] != _keyPackageScope(owner)) {
        return <String, int>{};
      }
      final floors = record['floors'];
      if (floors is! Map) return <String, int>{};
      return <String, int>{
        for (final entry in floors.entries)
          if (entry.key is String &&
              (entry.key as String).isNotEmpty &&
              entry.value is int &&
              (entry.value as int) > 0)
            entry.key as String: entry.value as int,
      };
    } on FormatException {
      return <String, int>{};
    }
  }

  /// One read-modify-write of [owner]'s floors; they never interleave.
  /// A floor at or below the committed sync cursor is dropped: a pass skips
  /// every event at or below the cursor, so it can no longer matter.
  Future<void> _changeLeftFloors(
    Session owner,
    void Function(Map<String, int> floors) change,
  ) {
    final done = _leftFloorsLock.then((_) async {
      final current = await _readLeftFloors(owner);
      final cursor = await localStore.loadSyncCursor();
      final next = <String, int>{
        for (final entry in current.entries)
          if (entry.value > cursor) entry.key: entry.value,
      };
      change(next);
      next.removeWhere((_, floor) => floor <= cursor);
      if (!mapEquals(current, next)) {
        // The newest leaves are kept at the cap.
        final keep = next.entries
            .toList(growable: false)
            .skip(max(0, next.length - _leftConversationsCap));
        await localStore.saveSetting(
          _leftFloorsSetting,
          jsonEncode(<String, Object?>{
            'scope': _keyPackageScope(owner),
            'floors': <String, int>{
              for (final entry in keep) entry.key: entry.value,
            },
          }),
        );
      }
    });
    _leftFloorsLock = done.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return done;
  }

  /// Notes the floor for the leave of [conversationId]: the sync event id
  /// at or below which a Welcome for this device predates the leave.
  ///
  /// [leaveEventId] is the server's own id of the leaver's `membership.left`
  /// event, from the leave response. Welcomes are stored only for member
  /// devices, in the transaction that adds them, so every Welcome with a
  /// lower id came before the leave and any higher id is a real re-add: the
  /// floor is exact and a re-add is never skipped. A server that reports no
  /// id (an older one) is asked for its newest event id instead
  /// (`latest_event_id`, at or above the leave's own event, so at or above
  /// every older one; the sync cursor alone is not, a pass can hold fetched
  /// events beyond it). Where that fails too, the newest id the running pass
  /// of this session fetched stands in (covering the page it holds, not
  /// events it has yet to fetch). Best effort, like the note: a failure
  /// leaves the leave as it was.
  Future<void> _noteLeaveFloor(
    Session current,
    String conversationId,
    int? leaveEventId,
  ) async {
    try {
      int floor;
      if (leaveEventId != null && leaveEventId > 0) {
        floor = leaveEventId;
      } else {
        final fetched = passFetchedFloor(
          fetchedThrough: _syncFetchedThrough,
          fetchedGeneration: _syncFetchedGeneration,
          sessionGeneration: _sessionGeneration,
        );
        floor = max(await localStore.loadSyncCursor(), fetched);
        final client = api;
        if (client != null) {
          try {
            final latest = await client
                .syncLatestEventId(current.token)
                .timeout(const Duration(seconds: 5));
            floor = max(floor, latest);
          } catch (_) {
            // The cursor and the pass's fetched page stand in for it.
          }
        }
      }
      await _changeLeftFloors(current, (floors) {
        floors[conversationId] = max(floors[conversationId] ?? 0, floor);
      });
    } catch (_) {
      // Not noted: an older Welcome applied after the leave keeps the
      // group until the user leaves again.
    }
  }

  /// A Welcome for this device from before the user's leave of its
  /// conversation is skipped: the cursor moves past it and nothing is
  /// joined, as for a Welcome the device cannot open (D74). The key package
  /// it used is still replaced. Returns whether it was skipped.
  Future<bool> _skipWelcomeBeforeLeave(
    Session current,
    SyncEvent event,
    MlsMessage message, {
    required WakeRunContext? wake,
    required SyncEventFailure Function(SyncFailureKind kind, [Object? cause])
        failure,
  }) async {
    try {
      final floor = (await _readLeftFloors(current))[message.conversationId];
      if (floor == null || event.id > floor) return false;
      await _oweKeyPackages(current, 1, welcome: message.id);
      await localStore.commitSyncEvent(
        SyncEventCommit(
          eventKey: 'sync:${event.id}',
          conversationId: message.conversationId,
          expectedCursor: await localStore.loadSyncCursor(),
          cursor: event.id,
          checkCanCommit: wake?.checkCanCommit,
        ),
      );
    } on WakeWorkCancelled {
      rethrow;
    } catch (err) {
      if (_isTransientSyncError(err)) rethrow;
      throw failure(SyncFailureKind.localStorage, err);
    }
    if (wake != null) {
      // Publishing is an outbound write; the foreground does it.
      _replenishAfterWake = true;
    } else {
      await _replenishKeyPackage();
    }
    return true;
  }

  /// Drops the MLS group of every conversation the user left (D70 S4), and
  /// with it that conversation's queued MLS control messages. Runs inside
  /// a foreground sync pass before it reads events, so no event of the
  /// conversation is being applied meanwhile. Best effort: a failure keeps
  /// the note for the next pass and never stops sync.
  Future<void> _dropLeftConversations(
    Session current,
    int ownerGeneration,
  ) async {
    final Object? mls = _mlsCrypto;
    if (mls is! MlsStateMaintenanceCryptoService) return;
    final Set<String> left;
    try {
      left = await _readLeftConversations(current);
    } catch (_) {
      return;
    }
    for (final conversationId in left) {
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      try {
        await mls.deleteConversationState(conversationId);
        await _changeLeftConversations(
          current,
          (ids) => ids.difference(<String>{conversationId}),
        );
        // Listed again already: the account was added back meanwhile.
        if (conversations.any((item) => item.id == conversationId)) {
          await _refreshWaitingForReadd(conversationId);
        }
        // The group is gone, and the server sends nothing more for it: a
        // pause of the conversation (C1 P1) has nothing left to hold.
        await _dropConversationPause(conversationId);
      } catch (err) {
        // Body-free: no conversation id.
        developer.log(
          'mls_left_group_drop_failed ${err.runtimeType}',
          name: 'veritra.sync',
        );
      }
    }
  }

  /// A Welcome to this device for a conversation the user left whose group
  /// was not dropped yet (D70 S4): the user's own deferred leave runs first,
  /// so the old group never blocks the new join, and the note is cleared
  /// only by that drop, never by a join (a D74 Welcome joins nothing). A
  /// failed drop stops sync at this event with Retry, as a storage failure;
  /// a background pass hands the event to the foreground.
  Future<void> _dropLeftBeforeWelcome(
    Session current,
    String conversationId, {
    required WakeRunContext? wake,
    required SyncEventFailure Function(SyncFailureKind kind, [Object? cause])
        failure,
  }) async {
    final Object? mls = _mlsCrypto;
    if (mls is! MlsStateMaintenanceCryptoService) return;
    try {
      if (!(await _readLeftConversations(current)).contains(conversationId)) {
        return;
      }
      if (wake != null) throw const WakeWorkCancelled();
      await mls.deleteConversationState(conversationId);
      await _changeLeftConversations(
        current,
        (ids) => ids.difference(<String>{conversationId}),
      );
    } on WakeWorkCancelled {
      rethrow;
    } catch (err) {
      if (_isTransientSyncError(err)) rethrow;
      throw failure(SyncFailureKind.localStorage, err);
    }
  }

  /// How often a caught-up foreground pass drops expired key packages
  /// (D70 S4). They expire over days; replenishment also prunes first, so
  /// a full pool never waits for this.
  static const _keyPackagePruneInterval = Duration(hours: 6);
  DateTime? _keyPackagePruneAt;

  Future<void> _maybePruneKeyPackages() async {
    final Object? mls = _mlsCrypto;
    if (mls is! MlsStateMaintenanceCryptoService) return;
    final now = DateTime.now();
    final due = _keyPackagePruneAt;
    if (due != null && now.isBefore(due)) return;
    // Set first: a failure waits for the next interval too.
    _keyPackagePruneAt = now.add(_keyPackagePruneInterval);
    try {
      await mls.pruneExpiredKeyPackages(now);
    } catch (err) {
      developer.log(
        'mls_key_package_prune_failed ${err.runtimeType}',
        name: 'veritra.sync',
      );
    }
  }

  Future<void> refreshBlocks() async {
    final current = session;
    final client = api;
    if (current == null || client == null) {
      return;
    }
    await _runScoped(Ops.blocks, () async {
      final previous = blockedAccounts.map((block) => block.accountId).toSet();
      blockedAccounts = await client.listBlocks(current.token);
      for (final block in blockedAccounts) {
        if (!previous.contains(block.accountId)) {
          _profileAccountBlocked(block.accountId);
        }
      }
      await _keepBlockedIds(
        current,
        {for (final block in blockedAccounts) block.accountId},
      );
      // Only a list that was read counts as loaded.
      blocksLoaded = true;
    });
  }

  /// How long a failed read of the block list waits before a catch-up reads
  /// it again.
  static const _blocksRetryInterval = Duration(seconds: 30);
  DateTime? _blocksRetryAt;

  /// Reads the block list again while this session has not read it yet: the
  /// read at the start may have failed. While it fails, the retry wake
  /// ([_mlsRetryDeadlines]) makes a pass try again.
  Future<void> _retryBlocks() async {
    if (blocksLoaded) return;
    final now = DateTime.now().toUtc();
    final due = _blocksRetryAt;
    if (due != null && now.isBefore(due)) return;
    _blocksRetryAt = now.add(_blocksRetryInterval);
    if (!isBusy(Ops.blocks)) await refreshBlocks();
    if (!blocksLoaded) _armMlsRetryWake();
  }

  Future<bool> blockAccount(String accountId) {
    return _runScoped(Ops.blocks, () async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      final block = await client.blockAccount(current.token, accountId);
      blockedAccounts = <BlockedAccount>[
        block,
        ...blockedAccounts.where((item) => item.accountId != accountId),
      ];
      _profileAccountBlocked(accountId);
      if (_blockedIds case final known?) {
        await _keepBlockedIds(current, {...known, accountId});
      }
      // Blocking hides the peer's future messages server-side, so the
      // conversation list and unread counts change immediately.
      await _refreshConversations(notify: false);
    });
  }

  Future<bool> unblockAccount(String accountId) {
    return _runScoped(Ops.blocks, () async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      await client.unblockAccount(current.token, accountId);
      blockedAccounts = blockedAccounts
          .where((item) => item.accountId != accountId)
          .toList(growable: false);
      if (_blockedIds case final known?) {
        await _keepBlockedIds(current, {...known}..remove(accountId));
      }
      await _refreshConversations(notify: false);
    });
  }

  /// Messages this device holds that match [query] (W10). Answered from the
  /// encrypted local database: no request is made and nothing is sent.
  /// [conversationId] searches that one conversation only.
  Future<List<MessageSearchHit>> searchMessages(
    String query, {
    String? conversationId,
  }) =>
      localStore.searchMessages(query, conversationId: conversationId);

  /// Best-effort read of the server's mute. Silent on failure: an unknown
  /// mute state must not block opening a conversation.
  ///
  /// Returns whether the mute was read.
  Future<bool> loadConversationMuted(String conversationId) async {
    final current = session;
    final client = api;
    if (current == null || client == null || sessionEnding) {
      return false;
    }
    final ends = _sessionEnds;
    try {
      final mute = await client.conversationMute(current.token, conversationId);
      // A reply that lands during or after a sign-out belongs to the old
      // session; storing it would leave a row behind the wipe.
      if (ends != _sessionEnds || sessionEnding || session == null)
        return false;
      _setMuteLocally(conversationId, mute);
      return true;
    } catch (_) {
      // Leave the last known value; the control still reports its own errors.
      return false;
    }
  }

  Future<bool> setConversationMuted(String conversationId, bool muted) =>
      setConversationMute(
        conversationId,
        muted ? MuteDuration.always : MuteDuration.off,
      );

  /// Mutes push for [duration] (or unmutes with [MuteDuration.off]). The
  /// server ends a timed mute by itself, and so does this device.
  Future<bool> setConversationMute(
    String conversationId,
    MuteDuration duration,
  ) {
    return _runScoped(Ops.mute, () async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      final length = duration.length;
      final ends = _sessionEnds;
      final applied = await client.setConversationMute(
        current.token,
        conversationId,
        muted: duration != MuteDuration.off,
        forDuration: length,
      );
      if (ends != _sessionEnds || sessionEnding || session == null) return;
      _setMuteLocally(conversationId, applied);
    });
  }

  void _setMuteLocally(String conversationId, ConversationMute mute) {
    final before = _mutes.containsKey(conversationId)
        ? (_mutes[conversationId], true)
        : (null, false);
    if (mute.muted) {
      _mutes[conversationId] = mute.until;
    } else {
      _mutes.remove(conversationId);
    }
    final after = _mutes.containsKey(conversationId)
        ? (_mutes[conversationId], true)
        : (null, false);
    if (before != after) {
      unawaited(
        localStore
            .saveConversationMute(
              conversationId,
              muted: mute.muted,
              until: mute.until,
            )
            .catchError((Object _) {}),
      );
      _armMuteTimer();
      notifyListeners();
    }
  }

  /// Wakes the screens when the next timed mute ends, so a chat list never
  /// shows a mute that is over.
  void _armMuteTimer() {
    _muteTimer?.cancel();
    _muteTimer = null;
    final now = DateTime.now();
    DateTime? next;
    for (final until in _mutes.values) {
      if (until != null && until.isAfter(now)) {
        if (next == null || until.isBefore(next)) next = until;
      }
    }
    if (next == null) return;
    var delay = next.difference(now) + const Duration(milliseconds: 250);
    if (delay > const Duration(days: 1)) delay = const Duration(days: 1);
    _muteTimer = Timer(delay, () {
      _muteTimer = null;
      _mutes.removeWhere(
        (_, until) => until != null && !until.isAfter(DateTime.now()),
      );
      _armMuteTimer();
      notifyListeners();
    });
  }

  // ---- drafts (W6) ---------------------------------------------------------

  void _draftChanged(String conversationId) {
    _draftTimers.remove(conversationId)?.cancel();
    if (session == null) return;
    final empty = composerDrafts.textFor(conversationId).isEmpty &&
        composerDrafts.replyTargetFor(conversationId) == null;
    if (empty) {
      // Deleting needs no debounce, and must not wait behind a stale write.
      unawaited(_persistDraft(conversationId));
      return;
    }
    _draftTimers[conversationId] = Timer(const Duration(milliseconds: 500), () {
      _draftTimers.remove(conversationId);
      unawaited(_persistDraft(conversationId));
    });
  }

  Future<void> _persistDraft(String conversationId) async {
    if (session == null) return;
    final generation = _sessionGeneration;
    final text = composerDrafts.textFor(conversationId);
    final replyTo = composerDrafts.replyTargetFor(conversationId);
    try {
      if (text.isEmpty && replyTo == null) {
        await localStore.deleteDraft(conversationId);
      } else {
        if (generation != _sessionGeneration) return;
        await localStore.saveDraft(conversationId, text, replyTo: replyTo);
      }
    } catch (_) {
      // A draft that cannot be saved is still in memory; never block typing.
    }
  }

  /// Writes pending drafts now. Called when the app leaves the foreground,
  /// because a process that is stopped there may never run its timers.
  void flushDrafts() {
    final pending = _draftTimers.keys.toList(growable: false);
    for (final id in pending) {
      _draftTimers.remove(id)?.cancel();
      unawaited(_persistDraft(id));
    }
  }

  /// Writes every pending draft and waits for the writes. Runs while the
  /// session that owns the drafts is still current, before a session end
  /// clears local data (D65): an expired session keeps the newest text, and
  /// sign-out wipes it with the rest instead of a late timer writing it back.
  Future<void> _flushDraftsBeforeSessionEnd() async {
    final pending = _draftTimers.keys.toList(growable: false);
    _cancelDraftTimers();
    for (final id in pending) {
      await _persistDraft(id);
    }
  }

  void _cancelDraftTimers() {
    for (final timer in _draftTimers.values) {
      timer.cancel();
    }
    _draftTimers.clear();
  }

  Future<void> setConversationRetention(
    String conversationId,
    int? retentionSeconds,
  ) async {
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      final updated = await client.updateRetention(
        current.token,
        conversationId,
        retentionSeconds,
      );
      conversations =
          conversations.map((c) => c.id == updated.id ? updated : c).toList();
      notifyListeners();
    });
  }

  Future<void> setPostingPolicy(String conversationId, String policy) async {
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      final updated = await client.setPostingPolicy(
        current.token,
        conversationId,
        policy,
      );
      // C2: owed to the record until a sync pass finds it written.
      await _rememberPostingRecord(conversationId, policy == 'admins');
      conversations = [
        for (final c in conversations)
          if (c.id == updated.id)
            c.copyWith(postingRestricted: updated.postingRestricted)
          else
            c,
      ];
      notifyListeners();
    });
    // C4: the record restricts too, so a server that later switches the
    // setting off cannot let members' posts through (C2).
    await _recordPosting(conversationId, policy == 'admins');
  }

  /// The server's metadata search: accounts by exact username or ID only
  /// (communities and channels are searched on the device,
  /// [searchCommunityNamesLocally]). The search screen sends only a query
  /// that clearly names a person ([accountLookupQuery]), never a bare word
  /// that could be a community's name.
  Future<List<MetadataSearchResult>> searchMetadata(String query) async {
    final current = session;
    final client = api;
    if (current == null || client == null || query.trim().isEmpty) {
      return const <MetadataSearchResult>[];
    }
    try {
      return await client.searchMetadata(current.token, query.trim());
    } catch (err) {
      // The search screen shows the thrown error's text, so hand it only
      // the mapped sentence (card T44A).
      throw UserFacingException(describeError(err, l10n));
    }
  }

  /// Communities and channels whose encrypted names, as this device holds
  /// them, contain [query]. Runs on the device only: the server keeps no
  /// names (C3, migration 0082) and the query is never sent anywhere.
  List<MetadataSearchResult> searchCommunityNamesLocally(String query) =>
      searchCommunityNames(
        query,
        communities: communities,
        channelsByCommunity: channelsByCommunity,
        conversations: conversations,
        communityName: communityDisplayName,
        channelName: channelDisplayName,
      );

  /// Best-effort read receipt for the newest visible message. Failures are
  /// intentionally silent; receipts must never block reading.
  Future<void> markNewestMessageRead(String conversationId) async {
    final current = session;
    final client = api;
    if (current == null || client == null) {
      return;
    }
    // No read receipt for a request: the sender learns nothing until accepted.
    if (_heldBack(conversationId)) {
      return;
    }
    final messages = messagesByConversation[conversationId] ??
        const <ReceivedMessageEnvelope>[];
    if (messages.isEmpty) {
      return;
    }
    try {
      // With the switch off the receipt is private: the server keeps this
      // account's own cursor for the unread count and shares nothing. The
      // same holds while the saved choice cannot be read.
      await receiptPreferences.loaded;
      // The app may have gone to the background while the choice was read.
      if (!_isForeground) return;
      // L2-3: where messages go sealed the shared read cursor would move
      // right around a sealed post, so the receipt stays private there, and
      // it names the newest identified message: the server keeps no read
      // position on a sealed row.
      final sealedHere = sealedSender?.activeIn(conversationId) ?? false;
      final target = messages.where((message) => !message.sealed).firstOrNull;
      if (target == null) return;
      if (receiptPreferences.shareReadReceipts && !sealedHere) {
        await client.markRead(current.token, conversationId, target.id);
      } else {
        await client.markReadPrivate(current.token, conversationId, target.id);
      }
      // Clear the unread badge immediately rather than waiting for the next
      // conversation refresh; the receipt has landed server-side.
      var changed = false;
      conversations = conversations.map((c) {
        if (c.id == conversationId && c.unreadCount != 0) {
          changed = true;
          return c.copyWith(unreadCount: 0);
        }
        return c;
      }).toList();
      if (changed) {
        notifyListeners();
      }
    } catch (_) {
      // Ignored: read receipts are advisory.
    }
  }

  Future<void> deleteAccount() async {
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      await client.deleteAccount(current.token);
      await _clearLocalSession();
    });
  }

  /// Streams bounded server pages into a local JSON file. The file contains
  /// page objects so a large account never needs to be assembled in memory.
  /// The server's export remains ciphertext-only for message content.
  ///
  /// The paging runs outside the session queue, so sends and sign-out never
  /// wait behind it. It belongs to the session it started under: once that
  /// session ends or changes, the export stops, leaves no file and sets no
  /// error or busy state on whatever session comes next.
  Future<String?> exportAccount() async {
    final owner = session;
    final client = api;
    if (owner == null || client == null) {
      return null;
    }
    final ends = _sessionEnds;
    bool owns() =>
        !_disposed &&
        ends == _sessionEnds &&
        _sessionsEnding == 0 &&
        _sameSession(owner);
    if (!owns()) return null;
    busy = true;
    error = null;
    notifyListeners();
    try {
      return await _writeAccountExport(client, owner.token, owns);
    } catch (err) {
      if (err is ApiException && err.statusCode == 401) {
        // Cleared through the queue, and only while the session that got
        // the 401 is still the current one.
        await _enqueueSessionTransition(() async {
          if (!owns()) return;
          await _clearLocalSession(
            preserveDeviceIdentity: true,
            keepDrafts: true,
            preserveOutbox: true,
          );
          error = describeError(err, l10n);
        });
      } else if (owns()) {
        error = describeError(err, l10n);
      }
      return null;
    } finally {
      // A queued action running now owns the busy flag and clears it itself.
      if (_runsActive == 0) busy = false;
      notifyListeners();
    }
  }

  /// The paging and file work of [exportAccount]. [owns] is checked after
  /// every await, before its result is used: an export whose session ended
  /// returns null, and the finally removes its '.part' file.
  Future<String?> _writeAccountExport(
    ApiClient client,
    String token,
    bool Function() owns,
  ) async {
    final directory = await getApplicationDocumentsDirectory();
    if (!owns()) return null;
    final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(
          RegExp(r'[^0-9]'),
          '',
        );
    final file = File(
      '${directory.path}${Platform.pathSeparator}'
      'veritra-account-export-v2-$stamp.json',
    );
    final temporaryFile = File('${file.path}.part');
    IOSink? sink;
    var completed = false;
    try {
      const header = '{"manifest_version":"v2","pages":[';
      const footer = ']}';
      const maxExportBytes = 256 * 1024 * 1024;
      var totalBytes = utf8.encode(header).length;
      sink = temporaryFile.openWrite();
      sink.write(header);
      String? before;
      var firstPage = true;
      var pageCount = 0;
      while (true) {
        if (!owns()) return null;
        if (pageCount >= 2000) {
          throw StateError('Account export has too many pages');
        }
        final page = await client.exportAccountPage(
          token,
          limit: 250,
          before: before,
        );
        if (!owns()) return null;
        final encodedPage = utf8.encode(jsonEncode(page));
        final separatorBytes = firstPage ? 0 : 1;
        if (totalBytes +
                separatorBytes +
                encodedPage.length +
                utf8.encode(footer).length >
            maxExportBytes) {
          throw StateError('Account export exceeds the size limit');
        }
        if (!firstPage) {
          sink.add(const <int>[0x2c]);
        }
        sink.add(encodedPage);
        totalBytes += separatorBytes + encodedPage.length;
        firstPage = false;
        pageCount++;
        final next = page['next_before'];
        if (next == null) {
          break;
        }
        if (next is! String || next.isEmpty || next == before) {
          throw StateError('Account export cursor did not advance');
        }
        before = next;
      }
      sink.write(footer);
      await sink.flush();
      await sink.close();
      sink = null;
      if (!owns()) return null;
      await temporaryFile.rename(file.path);
      completed = true;
      if (!owns()) {
        // The session ended during the rename: its export is not kept.
        try {
          await file.delete();
        } catch (_) {}
        return null;
      }
      return file.path;
    } finally {
      await sink?.close();
      if (!completed && await temporaryFile.exists()) {
        await temporaryFile.delete();
      }
    }
  }

  Future<void> sendMessage(String plaintext) async {
    final conversationId = selectedConversationId;
    if (conversationId != null) {
      await sendMessageTo(conversationId, plaintext);
    }
  }

  /// Selecting a conversation also loads what the details and chat views need
  /// without making either of them wait on the other.
  void selectAndPrepare(String conversationId) {
    selectConversation(conversationId);
    unawaited(loadConversationMuted(conversationId));
    // The roster names message senders in group chats; a failure here only
    // falls back to shortened account IDs.
    unawaited(loadConversationMembers(conversationId));
    unawaited(_refreshGroupless(<String>[conversationId], force: true));
  }

  /// Encrypts, queues, and delivers one message. Scoped to [Ops.send] so a
  /// slow or failed send only affects the composer, and the queued envelope
  /// stays retryable from its pending bubble either way.
  Future<bool> sendMessageTo(
    String conversationId,
    String plaintext, {
    String? channelId,
  }) {
    final body = _composedBody(conversationId, plaintext);
    // The channel is fixed on Send, before the preview is awaited.
    final channel = channelId ?? _selectedChannels[conversationId];
    if (!_wantsLinkPreview(body)) {
      return _sendPayload(
        conversationId,
        AppPayloadType.text,
        body,
        draftText: plaintext,
        channelId: channel,
      );
    }
    return _sendWithLinkPreview(
      conversationId,
      AppPayloadType.text,
      body,
      plaintext,
      channel,
    );
  }

  /// Whether an outgoing body may get a link preview (B2): the setting is
  /// not off and the text contains a link at all. Nothing is fetched here,
  /// and a body that fails this goes straight to the queue.
  bool _wantsLinkPreview(Map<String, Object?> body) {
    final text = body['text'];
    return linkPreviewMode != LinkPreviewMode.off &&
        text is String &&
        firstLinkInText(text) != null;
  }

  /// Sends [body] with a link preview when one can be built. This device
  /// fetches it, here, before encryption; the server and the receivers never
  /// see or fetch the link. Any failure sends the body unchanged. A second
  /// send for the same conversation while this one is still building is
  /// refused, so a repeated tap cannot send the same text twice.
  Future<bool> _sendWithLinkPreview(
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body,
    String draftText,
    String? channelId,
  ) async {
    final owner = session;
    final generation = _sessionGeneration;
    final route = _channelRouteFor(conversationId, channelId);
    final to = (person: _shownPerson(conversationId));
    if (owner == null || !_previewPending.add(conversationId)) return false;
    notifyListeners();
    var sendable = body;
    try {
      final preview = await linkPreviews.build(
        body['text'] as String,
        linkPreviewMode,
      );
      if (preview != null) sendable = bodyWithLinkPreview(body, preview);
    } catch (_) {
      // No preview: the message goes out as written.
    } finally {
      _previewPending.remove(conversationId);
      notifyListeners();
    }
    // A sign-out or account switch during the fetch ends this send.
    if (_disposed || !_syncOwnerActive(owner, generation)) return false;
    // A channel moved, removed or re-laid out meanwhile: the draft stays.
    if (_channelRouteFor(conversationId, channelId) != route) {
      _opErrors[Ops.send] = l10n.chatChannelChanged;
      notifyListeners();
      return false;
    }
    return _sendPayload(
      conversationId,
      type,
      sendable,
      draftText: draftText,
      channelId: channelId,
      to: to,
    );
  }

  Map<String, Object?> _composedBody(String id, String text) => composeMessage(
        text,
        accountsByUsername: {
          for (final m in membersFor(id))
            if (m.username != null) m.username!: m.accountId,
        },
      );

  /// Replies to the message with local history key [targetKey] (D22).
  Future<bool> replyTo(
    String conversationId,
    String targetKey,
    String text, {
    String? channelId,
  }) {
    final body = <String, Object?>{
      ..._composedBody(conversationId, text),
      'reply_to_id': targetKey,
    };
    final channel = channelId ?? _selectedChannels[conversationId];
    if (!_wantsLinkPreview(body)) {
      return _sendPayload(
        conversationId,
        AppPayloadType.reply,
        body,
        draftText: text,
        channelId: channel,
      );
    }
    return _sendWithLinkPreview(
      conversationId,
      AppPayloadType.reply,
      body,
      text,
      channel,
    );
  }

  /// Replaces the text of one of this account's own messages.
  Future<bool> editMessage(
    String conversationId,
    String targetKey,
    String text,
  ) =>
      _sendPayload(conversationId, AppPayloadType.edit, <String, Object?>{
        'message_id': targetKey,
        ..._composedBody(conversationId, text),
      });

  Future<bool> pinMessage(
    String conversationId,
    String targetKey, {
    required bool pinned,
    int durationSeconds = 604800,
  }) async {
    await _ensureConversationAuthority(conversationId);
    if (!canPinMessages(conversationId)) return false;
    return _sendPayload(conversationId, AppPayloadType.pin, {
      'message_id': targetKey,
      'pinned': pinned,
      if (pinned) 'duration_seconds': durationSeconds,
    });
  }

  /// A forward is a fresh send, with no source identity or mention metadata.
  /// [people] is whom each direct chat of [destinations] was shown with when
  /// it was picked; nothing is sent when one of them is with someone else now.
  Future<bool> forwardMessage(
    LocalMessage source,
    List<String> destinations, {
    Map<String, String?>? people,
  }) async {
    final owner = session;
    final generation = _sessionGeneration;
    if (owner == null || !_syncOwnerActive(owner, generation)) return false;
    final live = historyFor(source.conversationId).forKey(source.key);
    if (live == null ||
        live.deletedAt != null ||
        live.hiddenAt != null ||
        (live.expiresAt != null &&
            live.expiresAt! <= DateTime.now().millisecondsSinceEpoch) ||
        !const [
          LocalMessageKind.text,
          LocalMessageKind.attachment,
        ].contains(live.kind)) return false;
    final targets = destinations.toSet();
    final hops = live.forwardHops ?? 0;
    if (targets.isEmpty || targets.length > (hops >= 5 ? 1 : 5)) return false;
    final nextHops = (hops + 1).clamp(1, 5);
    for (final id in targets) {
      // A shared group needs a channel; a forward names none.
      if (!conversations.any((c) => c.id == id) || _isSharedGroup(id)) {
        return false;
      }
    }
    final shown = <String, String?>{
      for (final id in targets) id: _shownPerson(id),
    };
    if (people != null && targets.any((id) => shown[id] != people[id])) {
      _opErrors[Ops.send] = l10n.errorDirectChatPerson;
      notifyListeners();
      return false;
    }
    try {
      for (final id in targets) {
        if (!_syncOwnerActive(owner, generation)) return false;
        if (live.kind == LocalMessageKind.text) {
          final format = decodeDecoration(live.formatJson);
          if (!await _sendPayload(id, AppPayloadType.text, {
            'text': live.body ?? '',
            if (format['entities'] != null) 'entities': format['entities'],
            'forwarded': {'hops': nextHops},
          }, to: (
            person: shown[id]
          ))) return false;
        } else {
          final attachments = AttachmentEntry.listFromBody(
            live.body,
            conversationId: live.conversationId,
          );
          if (attachments.isEmpty || attachmentService == null) return false;
          for (final attachment in attachments) {
            if (!_syncOwnerActive(owner, generation)) return false;
            final plaintext = await loadAttachment(
              attachment,
              conversationId: live.conversationId,
            );
            try {
              if (!_syncOwnerActive(owner, generation)) return false;
              if (!await _sendEncryptedAttachment(
                id,
                fileName: attachment.fileName,
                forwardedHops: nextHops,
                to: (person: shown[id]),
                prepare: (service, name, paddingLimit) => service.encryptBytes(
                  plaintext: plaintext,
                  conversationId: id,
                  attachmentActionId: _randomHexId(),
                  fileName: name,
                  mediaType: attachment.mediaType,
                  paddingLimit: paddingLimit,
                ),
              )) return false;
            } finally {
              plaintext.fillRange(0, plaintext.length, 0);
            }
          }
        }
      }
      return _syncOwnerActive(owner, generation);
    } catch (err) {
      _opErrors[Ops.send] = describeError(err, l10n);
      notifyListeners();
      return false;
    }
  }

  /// Deletes one of this account's own messages for every member, or (C5)
  /// one whose sender this account outranks as a moderator or above under
  /// the verified role record (every receiver checks that). With C7
  /// on, a community post is also marked `history_hidden`, so newcomers
  /// never fetch it (design decision 7).
  Future<bool> deleteMessage(String conversationId, String targetKey) async {
    final sent = await _sendPayload(
      conversationId,
      AppPayloadType.delete,
      <String, Object?>{'message_id': targetKey},
    );
    if (sent) await _hideFromHistory(conversationId, targetKey);
    return sent;
  }

  /// C7: the history-hide call that goes with a W7 delete. Best effort: the
  /// delete already reached every member, and a failed hide only leaves the
  /// body in the history route until retention removes it.
  Future<void> _hideFromHistory(String conversationId, String targetKey) async {
    final crypto = cryptoService;
    final client = api;
    final token = session?.token;
    if (crypto is! C7HistoryConsumer ||
        !(crypto as C7HistoryConsumer).c7SealedBodies ||
        client == null ||
        token == null) {
      return;
    }
    final kind = conversationKind(conversationId);
    if (kind != 'community_shared' && kind != 'community_channel') return;
    final serverId = historyFor(
      conversationId,
    ).forKey(targetKey)?.serverMessageId;
    if (serverId == null) return;
    try {
      await client.hideHistoryMessage(token, serverId);
    } catch (err) {
      developer.log(
        'c7_history_hide_failed ${err.runtimeType}',
        name: 'veritra.sync',
      );
    }
  }

  /// Sets this account's reaction on a message; an empty [reaction] clears it.
  Future<bool> react(
    String conversationId,
    String targetKey,
    String reaction,
  ) =>
      _sendPayload(conversationId, AppPayloadType.reaction, <String, Object?>{
        'message_id': targetKey,
        'reaction': reaction,
      });

  /// Sends a poll (B3). The question and options travel inside the MLS
  /// payload; the server sees only ciphertext. False when the poll breaks
  /// the limits in `crypto/poll.dart` or the send is refused.
  Future<bool> sendPoll(
    String conversationId, {
    required String question,
    required List<String> options,
    required bool multipleChoice,
  }) {
    final body = <String, Object?>{
      'question': question.trim(),
      'options': [for (final option in options) option.trim()],
      'multiple_choice': multipleChoice,
    };
    if (!isValidPollBody(body)) return Future<bool>.value(false);
    return _sendPayload(conversationId, AppPayloadType.poll, body);
  }

  /// Sets this account's vote on a poll; an empty [choices] takes it back. A
  /// vote the poll would not accept is not sent.
  Future<bool> votePoll(
    String conversationId,
    String pollKey,
    List<int> choices,
  ) {
    final poll = historyFor(conversationId).forKey(pollKey);
    final account = session?.accountId;
    if (account == null ||
        poll == null ||
        poll.kind != LocalMessageKind.poll ||
        poll.deletedAt != null ||
        poll.hiddenAt != null ||
        applyPollVote(poll.body, account, choices) == null) {
      return Future<bool>.value(false);
    }
    return _sendPayload(
      conversationId,
      AppPayloadType.pollVote,
      <String, Object?>{'message_id': pollKey, 'choices': choices},
    );
  }

  /// Closes a poll this account sent; later votes are ignored. False when the
  /// poll is not this account's, is already closed or is gone.
  Future<bool> closePoll(String conversationId, String pollKey) {
    final poll = historyFor(conversationId).forKey(pollKey);
    final account = session?.accountId;
    if (account == null ||
        poll == null ||
        poll.kind != LocalMessageKind.poll ||
        poll.senderAccountId != account ||
        poll.deletedAt != null ||
        poll.hiddenAt != null ||
        applyPollClose(poll.body) == null) {
      return Future<bool>.value(false);
    }
    return _sendPayload(
      conversationId,
      AppPayloadType.pollClose,
      <String, Object?>{'message_id': pollKey},
    );
  }

  /// Encrypts the file at [path] on this device, uploads only its
  /// ciphertext, then sends the key and name inside an MLS manifest message.
  /// Encryption and upload run outside the session queue so a large file
  /// never holds up other sends; only the manifest joins the outbox.
  Future<bool> sendAttachment(
    String conversationId, {
    required String path,
    required String fileName,
    String? mediaType,
    AttachmentCancellationToken? cancellation,
    int? forwardedHops,
    String? channelId,
  }) =>
      _sendEncryptedAttachment(
        conversationId,
        fileName: fileName,
        forwardedHops: forwardedHops,
        channelId: channelId,
        prepare: (service, name, paddingLimit) => service.encryptFile(
          sourcePath: path,
          conversationId: conversationId,
          attachmentActionId: _randomHexId(),
          fileName: name,
          mediaType: attachmentMediaType(name, mediaType),
          cancellation: cancellation,
          paddingLimit: paddingLimit,
        ),
      );

  Future<bool> _sendEncryptedAttachment(
    String conversationId, {
    required String fileName,
    int? forwardedHops,
    String? channelId,
    ({String? person})? to,
    required Future<PreparedEncryptedAttachment> Function(
      AttachmentCryptoService service,
      String name,
      int paddingLimit,
    ) prepare,
  }) async {
    // Upload can take long; the channel is the one open when the send began,
    // and the person the one shown then.
    channelId ??= _selectedChannels[conversationId];
    to ??= (person: _shownPerson(conversationId));
    final service = attachmentService;
    final current = session;
    final client = api;
    if (service == null || _mlsCrypto == null) return false;
    if (current == null || client == null) return false;
    if (!mayPost(conversationId, channelId: channelId)) {
      _opErrors[Ops.attachment] = l10n.chatPostingRestricted;
      notifyListeners();
      return false;
    }
    final ownerGeneration = _sessionGeneration;
    _busyOps.add(Ops.attachment);
    _opErrors.remove(Ops.attachment);
    notifyListeners();
    PreparedEncryptedAttachment? prepared;
    try {
      // K0 step 8: nothing is encrypted or uploaded for a conversation no
      // one can add this device to.
      final refusal = await _noPeerRefusal(conversationId);
      if (refusal != null) throw UserFacingException(refusal);
      final name = safeAttachmentName(fileName);
      // Padding stops at the server's cap, so a file just under it is not
      // refused for its padding (docs/crypto.md, attachment padding).
      prepared = await prepare(service, name, await attachmentSizeLimit());
      if (!_syncOwnerActive(current, ownerGeneration)) return false;
      final uploaded = await client.uploadEncryptedAttachment(
        current.token,
        conversationId,
        prepared.openRead(),
        ciphertextLength: prepared.ciphertextLength,
        cryptoMetadata: attachmentUploadMetadata,
      );
      if (!_syncOwnerActive(current, ownerGeneration)) return false;
      final sent = await _sendPayload(
        conversationId,
        AppPayloadType.attachmentManifest,
        <String, Object?>{
          if (forwardedHops != null) 'forwarded': {'hops': forwardedHops},
          'attachments': <Object?>[
            <String, Object?>{
              ...prepared.manifest,
              'id': uploaded.id,
              'ciphertext_size': prepared.ciphertextLength,
            },
          ],
        },
        attachmentRefs: <String>[uploaded.id],
        channelId: channelId,
        to: to,
      );
      if (!sent) {
        _opErrors[Ops.attachment] =
            _opErrors[Ops.send] ?? l10n.attachmentSendFailedState;
      }
      return sent;
    } catch (err) {
      _opErrors[Ops.attachment] = describeError(err, l10n);
      return false;
    } finally {
      await prepared?.cleanup();
      _busyOps.remove(Ops.attachment);
      notifyListeners();
    }
  }

  /// Downloads one attachment's ciphertext to a temporary file and decrypts
  /// it straight to bytes (D134): no plaintext file is ever created. The
  /// ciphertext temporary file is deleted in `finally`, best effort: a crash
  /// or kill before then can leave it in the working directory, where the
  /// hourly sweep removes it. The caller wipes the bytes when done.
  Future<Uint8List> loadAttachment(
    AttachmentEntry entry, {
    required String conversationId,
  }) =>
      _withAttachmentCiphertext(
        entry,
        conversationId,
        (service, ciphertext) => service.decryptBytes(
            ciphertextPath: ciphertext.path, manifest: entry.manifest),
      );

  /// Decrypts one attachment straight into [destinationPath], which must not
  /// exist yet, without holding the whole plaintext in memory. For a big
  /// file that another viewer needs as a file (D134).
  Future<void> decryptAttachmentToFile(
    AttachmentEntry entry,
    String destinationPath, {
    required String conversationId,
  }) =>
      _withAttachmentCiphertext(
        entry,
        conversationId,
        (service, ciphertext) => service.decryptFile(
          ciphertextPath: ciphertext.path,
          destinationPath: destinationPath,
          manifest: entry.manifest,
        ),
      );

  Future<T> _withAttachmentCiphertext<T>(
    AttachmentEntry entry,
    String conversationId,
    Future<T> Function(AttachmentCryptoService service, File ciphertext) use,
  ) async {
    final service = attachmentService;
    final current = session;
    final client = api;
    if (service == null || current == null || client == null) {
      throw StateError('attachments are unavailable');
    }
    // The caller's conversation decides, not the manifest's claim; the
    // manifest must still name the same conversation.
    if (entry.manifest['conversation_id'] != conversationId) {
      throw StateError('attachment belongs to another conversation');
    }
    if (!conversationOpen(conversationId)) {
      throw StateError('attachments wait until the request is accepted');
    }
    final directory = await service.workingDirectory();
    final ciphertext = File('${directory.path}${Platform.pathSeparator}'
        '.veritra-attachment-${_randomHexId()}.ciphertext');
    try {
      final stream = await client.downloadEncryptedAttachment(
        current.token,
        entry.id,
      );
      final sink = ciphertext.openWrite();
      var received = 0;
      try {
        await for (final chunk in stream) {
          received += chunk.length;
          if (received > entry.ciphertextSize) {
            throw const FormatException('attachment is larger than announced');
          }
          sink.add(chunk);
        }
      } finally {
        await sink.close();
      }
      if (received != entry.ciphertextSize) {
        throw const FormatException('attachment is smaller than announced');
      }
      return await use(service, ciphertext);
    } finally {
      try {
        if (await ciphertext.exists()) await ciphertext.delete();
      } on FileSystemException {
        // Best effort: the sweep removes it later.
      }
    }
  }

  /// Decrypts one attachment into [destinationPath], a location the user
  /// chose.
  /// C7 full mode, when the crypto service has it and the server's
  /// `c7_history` is on; null otherwise.
  C7HistoryService? get _c7 {
    final crypto = cryptoService;
    if (crypto is! C7HistoryService || crypto is! C7HistoryConsumer) {
      return null;
    }
    return (crypto as C7HistoryConsumer).c7SealedBodies
        ? crypto as C7HistoryService
        : null;
  }

  /// Whether this build and server can keep history for new members.
  bool get channelHistoryAvailable => _c7 != null;

  /// The community conversations C7 works in: shared groups and private
  /// channels' groups.
  List<String> _c7ConversationIds() => <String>{
        for (final conversation in conversations)
          if (conversation.isCommunityShared) conversation.id,
        for (final channels in channelsByCommunity.values)
          for (final channel in channels)
            if (channel.kind == 'private' && channel.isRouted)
              channel.conversationId!,
      }.toList(growable: false);

  /// The layout generation a record for [channelId] names: only a channel
  /// of a shared group names one.
  int? _c7LayoutGeneration(String conversationId, String channelId) {
    final shared = conversations
            .where((c) => c.id == conversationId)
            .firstOrNull
            ?.isCommunityShared ??
        false;
    if (!shared) return null;
    for (final channels in channelsByCommunity.values) {
      for (final channel in channels) {
        if (channel.id == channelId) return channel.layoutGeneration;
      }
    }
    return null;
  }

  Future<void> _c7CreateRecord(Channel channel, {required bool full}) async {
    final c7 = _c7;
    final conversationId = channel.conversationId;
    if (c7 == null || conversationId == null) return;
    try {
      await c7.c7ProposeRecord(
        conversationId,
        channel.id,
        full: full,
        create: true,
        layoutGeneration: _c7LayoutGeneration(conversationId, channel.id),
      );
      unawaited(_flushOutbox());
    } catch (err) {
      developer.log(
        'c7_create_record_failed ${err.runtimeType}',
        name: 'private_messenger.c7',
      );
    }
  }

  /// C7: what the work pass owes after sync (decision 5): `history_sync`
  /// duties, a newcomer's request, and own records that came back stale
  /// (proposed again with the channel's layout generation). Arms a timer
  /// for the next duty and refreshes the system lines.
  Future<void> _c7WorkPass(Session current, int ownerGeneration) async {
    final c7 = _c7;
    if (c7 == null) return;
    final ids = _c7ConversationIds();
    if (ids.isEmpty) return;
    var queued = false;
    for (final due in await c7.c7DueWork(ids)) {
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      try {
        if (due is C7DueRepropose) {
          await c7.c7ProposeRecord(
            due.conversationId,
            due.channelId,
            full: due.full,
            layoutGeneration: _c7LayoutGeneration(
              due.conversationId,
              due.channelId,
            ),
          );
          queued = true;
        } else if (due is C7DueMove) {
          // C3 conversion: the `move` record this device owes.
          queued = await c7.c7ProposeMove(
                    due,
                    layoutGeneration: _c7LayoutGeneration(
                      due.conversationId,
                      due.channelId,
                    ),
                  ) !=
                  null ||
              queued;
        } else {
          if (due is C7DueSync &&
              await _c7SyncDelivered(
                current,
                due.conversationId,
                due.forEpoch,
              )) {
            // Owner answer Q3: the newcomers already have it; members never
            // receive a history_sync, so the server says so instead.
            await c7.c7SyncDelivered(due.conversationId, due.forEpoch);
            continue;
          }
          queued = await c7.c7Send(due) != null || queued;
        }
      } on StateError {
        // No longer allowed (a role changed) or no longer owed: the next
        // pass reads the new state.
      }
    }
    // The newcomer import (decision 10): the same fetch whatever the
    // channels' modes, once this device has its handover.
    for (final id in await c7.c7ImportDue(ids)) {
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      final wait = _c7ImportBackoff[id];
      if (wait != null && c7Clock().isBefore(wait.nextAt)) continue;
      try {
        await _c7ImportFirst(current, c7, id);
        _c7ImportBackoff.remove(id);
      } catch (err) {
        if (err is ApiException && err.statusCode == 401) rethrow;
        _c7ImportFailed(id, wait, err);
        developer.log(
          'c7_import_failed ${err.runtimeType}',
          name: 'private_messenger.c7',
        );
      }
    }
    // C3 conversion: the earlier posts a move's wrap opens, fetched from
    // the old conversation up to the server's cutoff.
    for (final move in await c7.c7MovedImportsDue()) {
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      final id = 'move:${move.channelId}:${move.fromConversationId}:'
          '${move.toConversationId}';
      final wait = _c7ImportBackoff[id];
      if (wait != null && c7Clock().isBefore(wait.nextAt)) continue;
      try {
        await _c7ImportMovedPosts(current, c7, move);
        _c7ImportBackoff.remove(id);
        // One page a pass, so other sync work runs in between. The move
        // itself says where to go on ([C7Move.progress]), also after a
        // restart.
        if ((await c7.c7MovedImportsDue()).any(move.same)) {
          _c7ImportBackoff[id] = (
            failures: 0,
            nextAt: c7Clock().add(c7MovedPageGap),
          );
        }
      } catch (err) {
        if (err is ApiException && err.statusCode == 401) rethrow;
        _c7ImportFailed(id, wait, err);
        developer.log(
          'c7_moved_import_failed ${err.runtimeType}',
          name: 'private_messenger.c7',
        );
      }
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    final lines = <String, Map<String, bool>>{
      for (final id in ids) id: await c7.c7HistoryLines(id),
    };
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    await _c7RefreshImport(c7, ids);
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    _c7Lines = lines;
    if (queued) unawaited(_flushOutbox());
    var next = await c7.c7NextDueAt(ids);
    for (final wait in _c7ImportBackoff.values) {
      if (next == null || wait.nextAt.isBefore(next)) next = wait.nextAt;
    }
    _armC7Timer(next);
    notifyListeners();
  }

  /// Whether the server already holds a `history_sync` for [forEpoch] that
  /// no request reopened. Unknown (offline, an older server) counts as no:
  /// the send that follows is refused if one arrived meanwhile.
  Future<bool> _c7SyncDelivered(
    Session current,
    String conversationId,
    int forEpoch,
  ) async {
    final client = api;
    if (client == null) return false;
    try {
      return await client.historySyncDelivered(
        current.token,
        conversationId,
        forEpoch,
      );
    } on Object {
      return false;
    }
  }

  /// The channels of a community conversation C7 imports: a shared group's
  /// open channels, or a private channel's own one.
  List<String> _c7ImportChannels(String conversationId) => <String>{
        ...c7Channels(conversationId),
        if (privateGroupChannel(conversationId) case final String channel)
          channel,
      }.toList()
        ..sort();

  /// One stream of the history route, newest first (owner answer Q1): at
  /// most [c7FirstPagePosts] bodies or [c7FirstPageBytes], in requests of
  /// [c7HistoryRequestLimit]. Stops only on the count, the bytes or the end
  /// of the data, never on what opens, so the requests are the same in
  /// every mode. A malformed row is skipped.
  Future<C7HistoryPage> _c7FetchPage(
    Session current,
    String conversationId,
    String? channelId, {
    String? before,
    C7Move? moved,
  }) async {
    final client = api;
    if (client == null) throw StateError('no server');
    final rows = <C7HistoryRow>[];
    final ids = <String>[];
    var bytes = 0;
    var count = 0;
    var cursor = before;
    while (true) {
      final want = min(c7HistoryRequestLimit, c7FirstPagePosts - count);
      final batch = moved == null
          ? await client.historyBodies(
              current.token,
              conversationId,
              channelId: channelId,
              beforeId: cursor,
              limit: want,
            )
          : await client.movedHistoryBodies(
              current.token,
              moved.channelId,
              moved.fromConversationId,
              group: channelId == null,
              beforeId: cursor,
              limit: want,
            );
      for (final raw in batch) {
        count++;
        final id = raw['message_id'];
        if (id is String) {
          cursor = id;
          ids.add(id);
        }
        try {
          final row = C7HistoryRow.fromJson(raw);
          rows.add(row);
          bytes += row.body.length;
        } on FormatException {
          continue;
        }
      }
      if (batch.length < want) return C7HistoryPage(rows, complete: true);
      if (count >= c7FirstPagePosts || bytes >= c7FirstPageBytes) {
        return C7HistoryPage(
          rows,
          complete: false,
          cursors: ids.reversed.take(c7MovedCursorCount).toList(),
        );
      }
    }
  }

  /// The page of a moved channel's old stream after [progress]. A 400 says
  /// the server no longer holds the message a page would start before (it
  /// was deleted or expired): the next newer one is tried, and with none
  /// left the stream is read from its newest post again. Posts already
  /// stored are not stored twice, and the page limit bounds it.
  Future<C7HistoryPage> _c7FetchMovedPosts(
    Session current,
    C7Move move,
  ) async {
    Future<C7HistoryPage> fetch(String? before) => _c7FetchPage(
          current,
          move.fromConversationId,
          move.channelId,
          before: before,
          moved: move,
        );
    for (final cursor in move.progress?.cursors ?? const <String>[]) {
      try {
        return await fetch(cursor);
      } on ApiException catch (err) {
        if (err.statusCode != 400) rethrow;
      }
    }
    return fetch(null);
  }

  /// The old conversation's group-level stream, whose stored slots lead back
  /// to its earlier keys: up to [c7MovedWalkPages] pages.
  Future<C7HistoryPage> _c7FetchMovedSlots(
    Session current,
    C7Move move,
  ) async {
    final rows = <C7HistoryRow>[];
    String? before;
    for (var page = 1;; page++) {
      final next = await _c7FetchPage(
        current,
        move.fromConversationId,
        null,
        before: before,
        moved: move,
      );
      rows.addAll(next.rows);
      before = next.cursors.firstOrNull;
      if (next.complete || before == null || page >= c7MovedWalkPages) {
        return C7HistoryPage(rows, complete: next.complete);
      }
    }
  }

  /// The import at join: the first page of the group-level stream and of
  /// every channel, and the former-member keys, in one import.
  Future<void> _c7ImportFirst(
    Session current,
    C7HistoryService c7,
    String conversationId,
  ) async {
    final client = api;
    if (client == null) return;
    final groupLevel = await _c7FetchPage(current, conversationId, null);
    final channels = <String, C7HistoryPage>{};
    for (final channel in _c7ImportChannels(conversationId)) {
      channels[channel] = await _c7FetchPage(current, conversationId, channel);
    }
    final former = <C7FormerKey>[
      for (final raw in await client.formerMemberKeys(
        current.token,
        conversationId,
      ))
        if (C7FormerKey.tryParse(raw) case final key?) key,
    ];
    await c7.c7ImportHistory(
      conversationId,
      groupLevel: groupLevel,
      channels: channels,
      formerKeys: former,
    );
    if (_history.containsKey(conversationId)) {
      await refreshHistory(conversationId);
    }
  }

  /// C3 conversion: the next page of the old conversation's channel stream
  /// (with the first one its group-level stream too) and the keys of the
  /// devices that posted there, in one import into the new conversation.
  Future<void> _c7ImportMovedPosts(
    Session current,
    C7HistoryService c7,
    C7Move move,
  ) async {
    final client = api;
    if (client == null) return;
    final from = move.fromConversationId;
    final groupLevel = move.progress == null
        ? await _c7FetchMovedSlots(current, move)
        : const C7HistoryPage(<C7HistoryRow>[], complete: true);
    final channel = await _c7FetchMovedPosts(current, move);
    final keys = <C7FormerKey>[
      for (final raw in await client.movedMemberKeys(
        current.token,
        move.channelId,
        from,
      ))
        if (C7FormerKey.tryParse(raw) case final key?) key,
    ];
    await c7.c7ImportMoved(
      move,
      channel: channel,
      groupLevel: groupLevel,
      keys: keys,
    );
    if (_history.containsKey(move.toConversationId)) {
      await refreshHistory(move.toConversationId);
    }
  }

  /// Rereads the paging cursors for [ids]. Former-member marks are on the
  /// rows themselves (local schema 42).
  Future<void> _c7RefreshImport(
    C7HistoryService c7,
    Iterable<String> ids,
  ) async {
    final earlier = <String, Map<String, String>>{..._c7Earlier};
    for (final id in ids) {
      earlier[id] = <String, String>{
        for (final channel in _c7ImportChannels(id))
          if (await c7.c7EarlierCursor(id, channel) case final String cursor)
            channel: cursor,
      };
    }
    _c7Earlier = earlier;
  }

  /// The channel the chat shows for [conversationId]: the selected one of a
  /// shared group, or a private channel's own.
  String? _c7ShownChannel(String conversationId) =>
      _selectedChannels[conversationId] ?? privateGroupChannel(conversationId);

  /// Whether "Load earlier posts" applies to the channel shown in
  /// [conversationId] (owner answer Q1: deeper paging on demand, `full`
  /// channels only; it shows the server the channel is `full`).
  bool channelHistoryEarlier(String conversationId) {
    final channel = _c7ShownChannel(conversationId);
    return channel != null && _c7Earlier[conversationId]?[channel] != null;
  }

  /// Fetches and imports the next page of earlier posts in the channel
  /// shown in [conversationId], as the first page was fetched.
  Future<void> loadEarlierChannelPosts(String conversationId) async {
    final c7 = _c7;
    final current = session;
    final channel = _c7ShownChannel(conversationId);
    final cursor =
        channel == null ? null : _c7Earlier[conversationId]?[channel];
    if (c7 == null ||
        current == null ||
        channel == null ||
        cursor == null ||
        _loadingOlder.contains(conversationId)) {
      return;
    }
    _loadingOlder.add(conversationId);
    notifyListeners();
    try {
      final page = await _c7FetchPage(
        current,
        conversationId,
        channel,
        before: cursor,
      );
      await c7.c7ImportHistory(
        conversationId,
        groupLevel: const C7HistoryPage(<C7HistoryRow>[], complete: true),
        channels: <String, C7HistoryPage>{channel: page},
        first: false,
      );
      await _c7RefreshImport(c7, <String>[conversationId]);
      await refreshHistory(conversationId);
    } catch (err) {
      _messageLoadErrors[conversationId] = describeError(err, l10n);
    } finally {
      _loadingOlder.remove(conversationId);
      notifyListeners();
    }
  }

  /// Runs the C7 work pass now, as a finished sync pass does.
  @visibleForTesting
  Future<void> c7WorkPassForTesting() async {
    final current = session;
    if (current != null) await _c7WorkPass(current, _sessionGeneration);
  }

  /// Whether the C7 work pass has armed its timer.
  @visibleForTesting
  bool get c7TimerArmed => _c7Timer != null;

  void _armC7Timer(DateTime? at) {
    _c7Timer?.cancel();
    _c7Timer = null;
    if (at == null || _disposed) return;
    final wait = at.difference(DateTime.now().toUtc());
    _c7Timer = Timer(
      (wait.isNegative ? Duration.zero : wait) + const Duration(seconds: 1),
      () {
        _c7Timer = null;
        unawaited(_catchUpSyncEvents());
      },
    );
  }

  /// The system line for a record message (decision 1): `true` when it
  /// opened `full`, `false` when it turned history off, null for any other
  /// message.
  bool? channelHistoryLine(String conversationId, String messageKey) =>
      _c7Lines[conversationId]?[messageKey];

  /// The history setting this device holds for [channel], or null when C7
  /// is off or the channel is not routed.
  Future<C7ChannelView?> channelHistory(Channel channel) async {
    final c7 = _c7;
    final conversationId = channel.conversationId;
    if (c7 == null || conversationId == null) return null;
    return c7.c7ChannelView(conversationId, channel.id);
  }

  /// Proposes [full] for [channel] (owners and admins, D80). It applies
  /// when it comes back in sync order; until then [channelHistory] reports
  /// it pending.
  Future<bool> setChannelHistory(Channel channel, {required bool full}) async {
    final c7 = _c7;
    final conversationId = channel.conversationId;
    if (c7 == null || conversationId == null) return false;
    var sent = false;
    await _run(() async {
      final view = await c7.c7ChannelView(conversationId, channel.id);
      if (view == null) return;
      await c7.c7ProposeRecord(
        conversationId,
        channel.id,
        full: full,
        create: !view.recorded,
        layoutGeneration: _c7LayoutGeneration(conversationId, channel.id),
      );
      sent = true;
    });
    if (sent) unawaited(_flushOutbox());
    notifyListeners();
    return sent;
  }

  Future<void> saveAttachment(
    AttachmentEntry entry,
    String destinationPath, {
    required String conversationId,
  }) async {
    final bytes = await loadAttachment(entry, conversationId: conversationId);
    await File(destinationPath).writeAsBytes(bytes, flush: true);
  }

  /// C7: sends go in two parts exactly while the server reports
  /// `c7_history` (PRIVATE_MESSENGER_C7_HISTORY). A failed read keeps the
  /// last answer; the server refuses a mismatched send either way.
  ///
  /// L2-3: sealed sending follows `sealed_sender`
  /// (PRIVATE_MESSENGER_SEALED_SENDER) the same way; turning on starts a
  /// token pass when the app is in the foreground.
  Future<void> _followServerSwitches(ApiClient client, Session current) async {
    try {
      final status = await client.setupStatus();
      if (cryptoService case final C7HistoryConsumer c7) {
        c7.c7SealedBodies = status['c7_history'] == true;
      }
      final sealed = sealedSender;
      if (sealed != null && sealed.origin == client.baseUrl) {
        sealed.enabled = status['sealed_sender'] == true;
        if (sealed.enabled && _isForeground && _sameSession(current)) {
          unawaited(sealed.refresh(client, current.token, conversations));
        }
      }
    } catch (_) {
      // Keep the current setting until the next refresh.
    }
  }

  /// The most plaintext bytes the server accepts for one attachment (the
  /// operator's `PRIVATE_MESSENGER_LIMIT_ATTACHMENT_MIB`), as its setup
  /// status reports it. An older server, or one that cannot be reached,
  /// leaves the app's own ceiling.
  Future<int> attachmentSizeLimit() async {
    try {
      final status = await api?.setupStatus();
      final limit = status?['max_attachment_bytes'];
      if (limit is int && limit > 0) {
        return limit < maxPlaintextAttachmentBytes
            ? limit
            : maxPlaintextAttachmentBytes;
      }
    } catch (_) {
      // The upload itself still enforces the cap.
    }
    return maxPlaintextAttachmentBytes;
  }

  /// Whether sends to [conversationId] wait for a member's removal commit
  /// (D68). The composer offers no second send meanwhile.
  bool sendHeldForRemoval(String conversationId) =>
      _removalHolds.containsKey(conversationId) ||
      sendHeldForReadd(conversationId);

  /// Whether a send that waited for a removal now waits until this device is
  /// in the group again ([AccountRecoveryActions.waitingToBeAddedAgain]):
  /// the commit it waited for took this device out as well.
  bool sendHeldForReadd(String conversationId) =>
      _heldForReadd.contains(conversationId) &&
      waitingToBeAddedAgain(conversationId);

  /// Marks [conversationId] as a private channel whose key renewal has no
  /// admin to run it (C3, D115), for widget tests.
  @visibleForTesting
  void debugKeyRenewalStuck(Set<String> conversationIds) {
    _infoRenewalStuck = Set<String>.of(conversationIds);
    notifyListeners();
  }

  /// Looks again whether this device is in the group of [conversationId], as
  /// after a Welcome, for tests.
  @visibleForTesting
  void debugRefreshWaitingForReadd(String conversationId) =>
      unawaited(_refreshWaitingForReadd(conversationId));

  /// Holds sends to [conversationId] as a removal would, for widget tests.
  @visibleForTesting
  void debugHoldSendsForRemoval(String conversationId) {
    _removalHolds[conversationId] = _RemovalHold(epoch: 0)
      ..seq = ++_removalHoldSeq;
    _removalHoldsUpdated();
  }

  /// Sends one payload. After a member removal (D68) it first waits, before
  /// anything is encrypted, until the removal commit is applied; sends to
  /// the same conversation then go out in the order they were made.
  Future<bool> _sendPayload(
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body, {
    List<String> attachmentRefs = const <String>[],
    String? draftText,
    String? channelId,
    ({String? person})? to,
    void Function(MessageEnvelope envelope)? onQueued,
  }) async {
    final owner = session;
    final ownerGeneration = _sessionGeneration;
    if (owner == null) return false;
    // So is the person of a direct chat, as shown when the send was asked for.
    final shown = to ?? (person: _shownPerson(conversationId));
    // The channel is fixed here, before anything is awaited, so leaving the
    // chat for another channel cannot redirect a send already made. A shared
    // group without a usable channel sends nothing.
    final route = _channelRouteFor(
      conversationId,
      channelId ?? _selectedChannels[conversationId],
    );
    if (route == null && _isSharedGroup(conversationId)) {
      if (channelId != null) {
        _opErrors[Ops.send] = l10n.chatChannelChanged;
        notifyListeners();
      }
      return false;
    }
    final routeChannelId = channelId ?? _selectedChannels[conversationId];
    if (restrictedPostTypes.contains(type) &&
        !mayPost(conversationId, channelId: routeChannelId)) {
      _opErrors[Ops.send] = l10n.chatPostingRestricted;
      notifyListeners();
      return false;
    }
    // Every send takes its place in its conversation's line, and the next
    // one waits until this one is queued, refused or given up: a send held
    // inside the session queue cannot be overtaken by a later one.
    final previous = _heldSendTails[conversationId];
    final tail = Completer<void>();
    _heldSendTails[conversationId] = tail.future;
    try {
      // With no send ahead and no hold, it joins the session queue at once.
      var wait = previous != null || _removalHolds.containsKey(conversationId);
      if (previous != null) await previous;
      while (true) {
        if (wait &&
            !await _awaitRemovalHold(conversationId, owner, ownerGeneration)) {
          return false;
        }
        final sent = await _sendPayloadOnce(
          owner,
          ownerGeneration,
          conversationId,
          type,
          body,
          attachmentRefs: attachmentRefs,
          draftText: draftText,
          route: route,
          to: shown.person,
          waited: wait,
          onQueued: onQueued,
        );
        if (sent != null) return sent;
        wait = true;
      }
    } finally {
      tail.complete();
      if (identical(_heldSendTails[conversationId], tail.future)) {
        _heldSendTails.remove(conversationId);
      }
    }
  }

  /// Waits until [conversationId] has no removal hold. False when the
  /// session ended meanwhile; a paused conversation ends the wait too, and
  /// the send then reports the pause.
  Future<bool> _awaitRemovalHold(
    String conversationId,
    Session owner,
    int ownerGeneration,
  ) async {
    while (true) {
      if (_disposed || !_syncOwnerActive(owner, ownerGeneration)) return false;
      // A paused or departed conversation ends the wait; the attempt then
      // reports the pause or sends nothing.
      if (mlsConversationFailed(conversationId) ||
          conversationSyncPaused(conversationId) ||
          !conversations.any((item) => item.id == conversationId)) {
        return true;
      }
      final changed = _removalHoldsChanged.future;
      final bool held;
      try {
        held = await _heldForRemoval(conversationId);
      } catch (_) {
        // Unreadable outbox: the attempt checks again inside the session
        // queue, where the failure is reported and nothing is encrypted.
        return !_disposed && _syncOwnerActive(owner, ownerGeneration);
      }
      if (!held && !waitingToBeAddedAgain(conversationId)) {
        return !_disposed && _syncOwnerActive(owner, ownerGeneration);
      }
      await changed;
    }
  }

  /// Whether sends to [conversationId] must wait for a removal commit
  /// (D68): a removal this device made or the server lists, or a queued
  /// commit bundle that removes a member. A revocation's bundle does not
  /// hold sends: it removes a device, not a member, and is not settled
  /// through pending changes.
  Future<bool> _heldForRemoval(String conversationId) async {
    if (_mlsCrypto == null) return false;
    await _loadRemovalHolds();
    if (_removalHolds.containsKey(conversationId)) return true;
    for (final message in await localStore.pendingMlsMessages()) {
      if (message.conversationId != conversationId ||
          message.kind != MlsCommitBundle.kind) {
        continue;
      }
      final bundle = MlsCommitBundle.decode(message.payload);
      if (bundle.removed.isEmpty || bundle.revocationDeviceId != null) {
        continue;
      }
      // Released by reconcile once the commit is applied, not merely when
      // the bundle leaves the queue: a refused one leaves the removal open.
      _removalHolds[conversationId] = _RemovalHold(
        epoch: bundle.epoch,
        listed: true,
        seq: ++_removalHoldSeq,
      )..accounts.addAll(bundle.removed.map((item) => item.accountId));
      await _saveRemovalHolds();
      _removalHoldsUpdated();
      return true;
    }
    return false;
  }

  void _removalHoldsSettled() {
    final previous = _removalHoldsChanged;
    _removalHoldsChanged = Completer<void>();
    previous.complete();
  }

  /// Wakes held sends and redraws the composer after a hold changed.
  void _removalHoldsUpdated() {
    _removalHoldsSettled();
    if (!_disposed) notifyListeners();
  }

  static String _removalHoldsSetting(String deviceId) =>
      'mls_removal_holds:$deviceId';

  /// Loads this device's stored holds once per session. A stored hold
  /// counts as set now, so no read already in flight releases it.
  Future<void> _loadRemovalHolds() async {
    final owner = session;
    final generation = _sessionGeneration;
    if (owner == null || _removalHoldsLoaded == generation) return;
    String? stored;
    try {
      stored = await localStore.loadSetting(
        _removalHoldsSetting(owner.deviceId ?? ''),
      );
    } catch (_) {
      return;
    }
    if (generation != _sessionGeneration || _removalHoldsLoaded == generation) {
      return;
    }
    _removalHoldsLoaded = generation;
    if (stored == null) return;
    try {
      final decoded = jsonDecode(stored) as Map<String, Object?>;
      for (final entry in decoded.entries) {
        final hold = _RemovalHold.fromJson(entry.value as Map<String, Object?>)
          ..seq = ++_removalHoldSeq;
        _removalHolds.putIfAbsent(entry.key, () => hold);
      }
    } catch (_) {
      // An unreadable entry holds nothing; the server's list sets it again.
    }
    if (_removalHolds.isNotEmpty) _removalHoldsUpdated();
  }

  /// Best effort: a failed write only loses the restart-safety of a hold.
  Future<void> _saveRemovalHolds() async {
    final owner = session;
    if (owner == null || _removalHoldsLoaded != _sessionGeneration) return;
    try {
      await localStore.saveSetting(
        _removalHoldsSetting(owner.deviceId ?? ''),
        jsonEncode(<String, Object?>{
          for (final entry in _removalHolds.entries)
            entry.key: entry.value.toJson(),
        }),
      );
    } catch (_) {}
  }

  /// Updates the holds from one pending-changes read that started when
  /// [_removalHoldSeq] was [readSeq]. A hold set after the read started is
  /// left alone. A listed removal holds its conversation; one not listed is
  /// released when no MLS message of it is queued, no commit is staged, a
  /// complete sync fetch started after an earlier read that already left it
  /// out (so a removal commit the server held then has been applied: not
  /// being listed alone does not prove that), and either a commit was
  /// applied since the epoch it was listed at, the server never listed it
  /// (nothing to commit), or every removed account is a member again (the
  /// removal was withdrawn). A conversation that is gone, or has no local
  /// group, holds nothing. A read the server cut at its cap releases only
  /// holds of conversations that are gone.
  Future<void> _updateRemovalHolds(
    List<MlsPendingChange> changes,
    int readSeq,
    Session current,
    ApiClient client,
    MlsConversationCryptoService mls,
  ) async {
    final generation = _sessionGeneration;
    await _loadRemovalHolds();
    if (!_syncOwnerActive(current, generation)) return;
    final read = ++_removalReadCount;
    var followUp = false;
    var changed = false;
    final listed = <String, MlsPendingChange>{
      for (final change in changes)
        if (change.remove.isNotEmpty) change.conversationId: change,
    };
    for (final change in listed.values) {
      final hold = _removalHolds.putIfAbsent(change.conversationId, () {
        changed = true;
        return _RemovalHold(epoch: change.epoch);
      });
      final accounts = change.remove.map((item) => item.accountId);
      if (!hold.listed ||
          hold.epoch < change.epoch ||
          !hold.accounts.containsAll(accounts)) {
        changed = true;
      }
      hold
        ..listed = true
        ..unlistedAt = null
        // A stale read never lowers the epoch a release compares against.
        ..epoch = max(hold.epoch, change.epoch)
        ..accounts.addAll(accounts);
    }
    // A read the server cut at its overall cap may leave whole conversations
    // out: one missing from it proves nothing. The server says so in a
    // response-level flag; an item's own truncated flag may only mean that
    // conversation hit its own cap, which must not hold every other one.
    // A server without the flag flags every item of a cut read: fail closed.
    final serverCut = changes is MlsPendingChanges ? changes.cut : null;
    final cut = serverCut ??
        (changes.isNotEmpty && changes.every((item) => item.truncated));
    for (final conversationId in _removalHolds.keys.toList()) {
      if (listed.containsKey(conversationId)) continue;
      final hold = _removalHolds[conversationId];
      if (hold == null || hold.seq > readSeq) continue;
      var release = !conversations.any((item) => item.id == conversationId);
      if (!release && cut) continue;
      if (!release) {
        // The first read to leave it out asks for one more pass, whose
        // fetch then brings in any commit the server held at this read.
        final unlistedAt = hold.unlistedAt ??= read;
        if (unlistedAt == read) followUp = true;
        final ({int epoch, bool pending})? local;
        try {
          if (await _hasPendingMlsWork(conversationId)) continue;
          local = await mls.groupEpoch(conversationId);
        } catch (err) {
          // One unreadable conversation keeps its hold; the others are
          // still looked at, and the pass still asks for a follow-up.
          if (!_syncOwnerActive(current, generation)) return;
          // Body-free: no conversation, device or crypto text.
          developer.log(
            'mls_removal_hold_epoch_failed ${err.runtimeType}',
            name: 'veritra.sync',
          );
          continue;
        }
        if (local == null) {
          release = true;
        } else if (local.pending || _removalFetchedAfterRead < unlistedAt) {
          continue;
        } else if (!hold.listed || local.epoch > hold.epoch) {
          release = true;
        } else if (hold.accounts.isNotEmpty) {
          try {
            final members = await client.conversationMembers(
              current.token,
              conversationId,
            );
            release = hold.accounts.every(
              (account) => members.any((member) => member.accountId == account),
            );
          } catch (err) {
            if (err is ApiException && err.statusCode == 401) rethrow;
          }
        }
      }
      if (!_syncOwnerActive(current, generation)) return;
      // A removal made while this conversation was being looked at stays.
      if (!release ||
          !identical(_removalHolds[conversationId], hold) ||
          hold.seq > readSeq) {
        continue;
      }
      _removalHolds.remove(conversationId);
      changed = true;
    }
    // A hold still open is looked at again on the next catch-up.
    if (_removalHolds.isNotEmpty) _mlsReconcileRequested = true;
    if (followUp) _syncOwner?.markRequested();
    if (changed) {
      await _saveRemovalHolds();
      _removalHoldsUpdated();
    }
  }

  /// One attempt to encrypt and queue a payload. Null when a removal hold
  /// appeared before encryption: nothing was encrypted and the caller waits.
  Future<bool?> _sendPayloadOnce(
    Session owner,
    int ownerGeneration,
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body, {
    List<String> attachmentRefs = const <String>[],
    String? draftText,
    ({String channelId, int generation})? route,
    String? to,
    bool waited = false,
    void Function(MessageEnvelope envelope)? onQueued,
  }) {
    var queued = false;
    var held = false;
    // C3 info payloads are background work: their failures land under
    // their own op, never in the composer's send error.
    return _runScoped(
      infoPayloadTypes.contains(type)
          ? Ops.communityInfo
          : reportKeyPayloadTypes.contains(type)
              ? Ops.reportKeys
              : Ops.send,
      // L1: a send the approval hold refused updates the chat's banner now.
      () => _noticeApprovalHold(conversationId, () async {
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        final current = session;
        final client = api;
        final conversation = conversations
            .where((item) => item.id == conversationId)
            .firstOrNull;
        if (current == null || client == null || conversation == null) {
          return;
        }
        // Written to someone else: not sent, and nobody is accepted by it.
        if (nameOutOfDate(conversationId) ||
            (conversation.isDm ? conversation.peerAccountId : null) != to) {
          throw DirectChatPersonException(conversationId);
        }
        // K0 step 8: a recovered device that no one can add to this
        // conversation sends nothing, not even the acceptance below.
        final refusal = await _noPeerRefusal(conversation.id);
        if (refusal != null) throw UserFacingException(refusal);
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        // Replying counts as accepting.
        if (isMessageRequest(conversation)) {
          await _acceptConversation(conversation);
        }
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        if (!await localStore.hasOutboxCapacity()) {
          throw const OutboxFullException();
        }
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        if (mlsConversationFailed(conversation.id)) {
          throw const ConversationPausedException();
        }
        if (conversationSyncPaused(conversation.id)) {
          throw ConversationSyncPausedException(conversation.id);
        }
        final mls = _mlsCrypto;
        // D68: checked again inside the queue, right before encryption.
        if (mls != null && await _heldForRemoval(conversation.id)) {
          held = true;
          return;
        }
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        if (mls != null) {
          await _refreshWaitingForReadd(conversation.id);
          if (!_syncOwnerActive(owner, ownerGeneration)) return;
          if (waitingToBeAddedAgain(conversation.id)) {
            // One that was promised to go out waits on; a new one is refused
            // in words, and the composer keeps the draft.
            if (!waited) throw UserFacingException(l10n.chatWaitingForReadd);
            held = true;
            if (_heldForReadd.add(conversation.id)) notifyListeners();
            return;
          }
        }
        // The route and posting rights may have changed while this send
        // waited its turn; the composer keeps the draft on a refusal.
        if (route != null &&
            _channelRouteFor(conversation.id, route.channelId) != route) {
          throw UserFacingException(l10n.chatChannelChanged);
        }
        if (restrictedPostTypes.contains(type) &&
            !mayPost(conversation.id, channelId: route?.channelId)) {
          throw UserFacingException(l10n.chatPostingRestricted);
        }
        // W11: this account's profile key (and the group's, once a commit has
        // added devices) rides along with a post.
        final sent = mls == null
            ? body
            : await _withProfileSidecars(conversation.id, type, body);
        final carriesKeys = !identical(sent, body);
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        final MessageEnvelope encrypted;
        // The sender's own expiry goes inside the encrypted payload (TASK-106)
        // when the conversation has a disappearing timer and the service can
        // carry it; otherwise the payload has none and receivers fall back to
        // the server-stamped time.
        final DateTime? senderExpiry = senderExpiryFor(
          type,
          conversation.retentionSeconds,
          DateTime.now().toUtc(),
        );
        final Object? expiringService = mls;
        _sendingTo[conversation.id] = to;
        try {
          if (mls != null &&
              senderExpiry != null &&
              expiringService is ExpiringPayloadCryptoService) {
            encrypted = await expiringService.encryptExpiringPayload(
              conversation.id,
              type,
              sent,
              expiresAt: senderExpiry,
              channelId: route?.channelId,
              layoutGeneration: route?.generation,
              attachmentRefs: attachmentRefs,
              draftText: draftText,
            );
          } else if (mls != null && route != null) {
            final Object service = mls;
            if (service is! ChannelRoutedCryptoService) {
              throw StateError(
                  'this crypto service cannot post into a channel');
            }
            encrypted = await service.encryptChannelPayload(
              conversation.id,
              type,
              sent,
              channelId: route.channelId,
              layoutGeneration: route.generation,
              attachmentRefs: attachmentRefs,
              draftText: draftText,
            );
          } else if (mls != null) {
            encrypted = await mls.encryptPayload(
              conversation.id,
              type,
              sent,
              attachmentRefs: attachmentRefs,
              draftText: draftText,
            );
          } else if (type == AppPayloadType.text) {
            encrypted = await cryptoService.encrypt(
              conversation.id,
              body['text'] as String,
            );
          } else {
            throw StateError(
              'Production MLS/OpenMLS encryption is not integrated',
            );
          }
        } finally {
          _sendingTo.remove(conversation.id);
        }
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        await localStore.enqueueEnvelope(encrypted, draftText: draftText);
        queued = true;
        onQueued?.call(encrypted);
        if (carriesKeys) {
          unawaited(
            profiles?.sidecarsSent(conversation.id).catchError((Object _) {}),
          );
        }
        if (mls != null) await refreshHistory(conversation.id);
        final record = (await localStore.pendingEnvelopeRecords())
            .where(
              (item) =>
                  item.envelope.idempotencyKey == encrypted.idempotencyKey,
            )
            .firstOrNull;
        if (record != null) {
          _outboxRecords[encrypted.idempotencyKey] = record;
        }
        pendingOutbox = <MessageEnvelope>[...pendingOutbox, encrypted];
        _outboxStates[encrypted.idempotencyKey] = OutboxDeliveryState.sending;
        notifyListeners();
        // Durable acceptance is the send result. Network delivery is owned by
        // the single retry worker, so a slow connection never holds the draft.
        unawaited(_flushOutbox());
      }),
    ).then((succeeded) => succeeded && held ? null : succeeded && queued);
  }

  /// Marks [idempotencyKey] for an immediate retry and runs the delivery
  /// worker. Only the marking is queued; the network delivery runs outside
  /// the session queue, so sends and sign-out never wait on it. Completes
  /// after that flush.
  Future<void> retryEnvelope(String idempotencyKey) async {
    final owner = session;
    if (owner == null) return;
    var flush = false;
    await _runScoped(Ops.send, () async {
      if (!_sameSession(owner)) return;
      final record = _outboxRecords[idempotencyKey] ??
          (await localStore.pendingEnvelopeRecords())
              .where((item) => item.envelope.idempotencyKey == idempotencyKey)
              .firstOrNull;
      if (record == null || record.terminal || !_sameSession(owner)) {
        return;
      }
      _outboxStates[idempotencyKey] = OutboxDeliveryState.sending;
      notifyListeners();
      _manualRetryKey = idempotencyKey;
      flush = true;
    });
    if (!flush) return;
    // The worker checks its session after every request and clears it on a
    // 401 only while that session is still current. It never throws; a
    // local failure of the pass carrying this retry is reported under
    // [Ops.send] by the worker itself.
    await _flushOutbox();
  }

  /// L2-3 (owner decision 2026-11-12): "Send normally" on a message the
  /// server would not take hidden ([outboxNeedsSealedChoice]). The one path
  /// on which a message chosen to go sealed is sent identified, and only on
  /// this tap: it is encrypted afresh, identified, under the same key, in
  /// its outbox entry's place, and the outbox worker sends it once. Acts
  /// only while the entry still waits for the choice, so a second tap does
  /// nothing. Completes after that flush.
  Future<void> sendSealedNormally(String idempotencyKey) async {
    final owner = session;
    if (owner == null) return;
    final ownerGeneration = _sessionGeneration;
    var flush = false;
    await _runScoped(Ops.send, () async {
      if (!_syncOwnerActive(owner, ownerGeneration)) return;
      // Read from the store, not the cached list, so a tap that raced a
      // first one (or a discard) finds the entry already changed.
      final record = (await localStore.pendingEnvelopeRecords())
          .where((item) => item.envelope.idempotencyKey == idempotencyKey)
          .firstOrNull;
      if (record == null ||
          !sealedNeedsResendChoice(record) ||
          !_syncOwnerActive(owner, ownerGeneration)) {
        return;
      }
      final conversationId = record.envelope.conversationId;
      if (mlsConversationFailed(conversationId)) {
        throw const ConversationPausedException();
      }
      if (conversationSyncPaused(conversationId)) {
        throw ConversationSyncPausedException(conversationId);
      }
      // D68: a removal under way would let the removed member read it.
      if (_mlsCrypto != null && await _heldForRemoval(conversationId)) {
        throw UserFacingException(l10n.outboxSealedResendHeld);
      }
      final result = await reencryptSealedForResend(
        crypto: cryptoService,
        localStore: localStore,
        sealed: record.envelope,
      );
      if (!_syncOwnerActive(owner, ownerGeneration)) return;
      switch (result) {
        case SealedResend.held:
          throw UserFacingException(l10n.outboxSealedResendHeld);
        case SealedResend.unavailable:
          throw UserFacingException(l10n.outboxSealedResendUnavailable);
        case SealedResend.queued:
          break;
      }
      _setOutboxRecords(await localStore.pendingEnvelopeRecords());
      _outboxStates[idempotencyKey] = OutboxDeliveryState.sending;
      notifyListeners();
      _manualRetryKey = idempotencyKey;
      flush = true;
    });
    if (flush) await _flushOutbox();
  }

  Future<void> discardEnvelope(String idempotencyKey) async {
    final deviceId = session?.deviceId;
    if (deviceId != null)
      await localStore.discardPendingPin('$deviceId:$idempotencyKey');
    await _removeFromOutboxByKey(idempotencyKey);
  }

  void _requireLinkOrigin(Session current, ApiClient client) {
    if (canonicalizeServerOrigin(current.baseUrl) != client.baseUrl) {
      throw StateError('Device-link server was substituted');
    }
  }

  Future<void> logout() async {
    await _run(() async {
      final current = session;
      final client = api;
      await _stopPush(current, client);
      // C6: the owner's report seed goes with a deliberate sign-out; the
      // sign-out screen warned first.
      await _deleteReportSeed(current);
      final detached = await _clearLocalSession(
        preserveDeviceIdentity: true,
        keepApiOpen: true,
      );
      await _revokeAndClose(current, detached);
    });
  }

  /// Asks the server to revoke [current]'s token over [client], the client
  /// [_clearLocalSession] detached without closing, then closes it. Runs
  /// after the local wipe: the wipe is the security boundary and never waits
  /// on the network. A revoke that fails or takes longer than
  /// [signOutRevokeTimeout] is dropped, and the token expires on its own.
  Future<void> _revokeAndClose(Session? current, ApiClient? client) async {
    if (client == null) return;
    try {
      if (current != null && current.token.isNotEmpty) {
        await client.logout(current.token).timeout(signOutRevokeTimeout);
      }
    } catch (_) {
      // Offline or slow: the device is signed out either way.
    } finally {
      // Also aborts a revoke still in flight after the timeout.
      client.close();
    }
  }

  Future<void> logoutOtherDevices() async {
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      await client.logoutAll(current.token);
      await _refreshDevices();
    });
  }

  Future<bool> reauthenticate(String password) async {
    var succeeded = false;
    await _run(() async {
      final current = session;
      final client = api;
      final deviceSecret = current?.deviceSecret;
      if (current == null || client == null || deviceSecret == null) {
        throw UserFacingException(l10n.errorRelinkRequired);
      }
      final rotated = await client.reauthenticate(
        current.token,
        password,
        deviceSecret,
      );
      if (rotated != null && !identical(session, current)) {
        // The session ended or changed while the request was in flight; the
        // caller must not run a sensitive action on its behalf.
        return;
      }
      if (rotated != null) {
        // The server rotated the token (card T37C): persist it before use so
        // a restart never reloads the old one, then reconnect sync with it.
        // A failure here leaves the old token, which the server still accepts
        // for a short grace, so the user can simply retry.
        final next = Session(
          baseUrl: current.baseUrl,
          token: rotated,
          accountId: current.accountId,
          deviceId: current.deviceId,
          username: current.username,
          deviceSecret: current.deviceSecret,
          role: current.role,
        );
        await localStore.saveSession(next);
        session = next;
        unawaited(_startSync());
      }
      succeeded = true;
    });
    // A lost removal of a device is only taken just after the password.
    if (succeeded) unawaited(_tendOwnDeviceList(asked: true));
    return succeeded;
  }

  Future<void> changePassword(String newPassword) async {
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      await client.changePassword(current.token, newPassword);
      await _afterPasswordChanged();
    });
  }

  Future<void> revokeDevice(String deviceId) async {
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) {
        return;
      }
      await _revokeWithDeviceList(client, current, deviceId);
      if (deviceId == current.deviceId) {
        await _clearLocalSession();
      } else {
        await _refreshDevices();
      }
    });
  }

  Future<ConversationSafetyNumber> conversationSafetyNumber(
    String conversationId,
  ) async {
    final mls = _mlsCrypto;
    if (mls == null) throw StateError('production MLS is unavailable');
    return mls.conversationSafetyNumber(conversationId);
  }

  /// Stored verifications start with the safety-number version they were
  /// made under. Version 1 hashed the group epoch, so every one of them
  /// would now read as a false "changed"; they count as not verified.
  static const _safetyNumberVersion = 2;

  Future<void> markPeerVerified(
    String conversationId,
    String peerAccountId,
  ) async {
    final safety = await conversationSafetyNumber(conversationId);
    await localStore.savePeerVerification(conversationId, peerAccountId, <int>[
      _safetyNumberVersion,
      ...safety.transcriptHash,
    ]);
  }

  /// Stores a verification for the safety number whose code the person
  /// compared ([comparedCode]: the code shown to them, or the one they
  /// scanned), and only if that is still the conversation's number. The
  /// current number is read once and both checked and stored from that
  /// reading, so a device that joined or left since the comparison can never
  /// be recorded as verified. Returns false, storing nothing, when the number
  /// is no longer the compared one; a failure to store throws.
  Future<bool> markPeerVerifiedIfMatches(
    String conversationId,
    String peerAccountId,
    String comparedCode,
  ) async {
    final current = await conversationSafetyNumber(conversationId);
    if (!_constantTimeBytesEqual(
      utf8.encode(comparedCode.trim()),
      utf8.encode(current.qrPayload),
    )) {
      return false;
    }
    await localStore.savePeerVerification(conversationId, peerAccountId, <int>[
      _safetyNumberVersion,
      ...current.transcriptHash,
    ]);
    return true;
  }

  Future<PeerVerificationStatus> peerVerificationStatus(
    String conversationId,
    String peerAccountId,
  ) async {
    final saved = await localStore.loadPeerVerification(
      conversationId,
      peerAccountId,
    );
    if (saved == null ||
        saved.length != 33 ||
        saved.first != _safetyNumberVersion) {
      return PeerVerificationStatus.unverified;
    }
    final current = await conversationSafetyNumber(conversationId);
    return _constantTimeBytesEqual(saved.sublist(1), current.transcriptHash)
        ? PeerVerificationStatus.verified
        : PeerVerificationStatus.changed;
  }

  /// Whether a scanned safety code is exactly this device's code for the
  /// conversation. Both devices must see the same member devices.
  Future<bool> safetyCodeMatches(String conversationId, String scanned) async {
    final current = await conversationSafetyNumber(conversationId);
    return _constantTimeBytesEqual(
      utf8.encode(scanned.trim()),
      utf8.encode(current.qrPayload),
    );
  }

  /// Names the channel the chat for [conversationId] is showing, or clears it
  /// with null. Only a community's shared group has channels in it.
  void selectChannel(String conversationId, String? channelId) {
    if (_selectedChannels[conversationId] == channelId) return;
    if (channelId == null) {
      _selectedChannels.remove(conversationId);
    } else {
      _selectedChannels[conversationId] = channelId;
    }
    notifyListeners();
  }

  String? selectedChannelFor(String conversationId) =>
      _selectedChannels[conversationId];

  /// Where a post to [conversationId] goes inside it: the selected channel
  /// and the layout generation the server routes by. Null for every
  /// conversation but a shared group, and for a shared group with no usable
  /// channel selected, where nothing may be sent.
  ({String channelId, int generation})? _channelRouteFor(
    String conversationId,
    String? channelId,
  ) {
    final conversation =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    final communityId = conversation?.communityId;
    if (conversation == null ||
        !conversation.isCommunityShared ||
        channelId == null ||
        communityId == null) {
      return null;
    }
    final channel = (channelsByCommunity[communityId] ?? const <Channel>[])
        .where(
          (c) =>
              c.id == channelId &&
              c.conversationId == conversationId &&
              c.kind != 'private',
        )
        .firstOrNull;
    final generation = channel?.layoutGeneration;
    if (channel == null || generation == null) return null;
    return (channelId: channel.id, generation: generation);
  }

  bool _isSharedGroup(String conversationId) =>
      conversations
          .where((c) => c.id == conversationId)
          .firstOrNull
          ?.isCommunityShared ??
      false;

  void selectConversation(String id) {
    selectedConversationId = id;
    // Opened under the name it has now.
    _renamedChats.remove(id);
    notifyListeners();
    // A request loads nothing until it is accepted.
    if (!_heldBack(id)) {
      unawaited(loadMessages(id));
      unawaited(refreshReceipts(id));
    }
  }

  Timer? _receiptsRefreshTimer;

  /// Pause before delivery announcements are acted on (W5).
  static const Duration receiptsRefreshDebounce = Duration(milliseconds: 500);

  /// Routes the realtime frames that are not stored events (W5): typing and
  /// delivery announcements. True when the frame was one of them.
  @visibleForTesting
  bool handleEphemeralFrame(Map<String, Object?> frame) {
    final type = frame['type'];
    final conversationId = frame['conversation_id'];
    if (type == 'sync.connected') {
      // Delivery announcements are never stored, so any sent while the socket
      // was down are read again here. The catch-up still runs.
      final selected = selectedConversationId;
      if (selected != null) unawaited(refreshReceipts(selected));
      return false;
    }
    if (type != 'typing.updated' && type != 'delivery_receipt.updated') {
      return false;
    }
    if (conversationId is! String) return true;
    if (type == 'delivery_receipt.updated') {
      if (conversationId == selectedConversationId) {
        // A busy group sends one per member per message: read the cursors
        // once after the burst.
        _receiptsRefreshTimer?.cancel();
        _receiptsRefreshTimer = Timer(receiptsRefreshDebounce, () {
          if (!_disposed && conversationId == selectedConversationId) {
            unawaited(refreshReceipts(conversationId));
          }
        });
      }
      return true;
    }
    final payload = frame['payload'];
    final accountId = payload is Map ? payload['account_id'] : null;
    if (accountId is String && accountId != session?.accountId) {
      typing.remoteTyping(conversationId, accountId);
    }
    return true;
  }

  /// Bumped when this device starts and finishes changing the read-receipts
  /// switch, so a server answer read before the change never undoes it.
  int _readReceiptsChanges = 0;

  /// Adopts the account's read-receipts switch from the server, so a change
  /// made on another linked device shows here. Best effort.
  Future<void> refreshReadReceiptsSetting() async {
    final current = session;
    final client = api;
    if (current == null || client == null) return;
    final changes = _readReceiptsChanges;
    try {
      final enabled = await client.readReceiptsEnabled(current.token);
      if (_disposed || !_sameSession(current)) return;
      // The switch changed here while the answer was on its way.
      if (changes != _readReceiptsChanges) return;
      await receiptPreferences.setSendReadReceipts(enabled);
    } catch (_) {
      // The saved choice on this device stands.
    }
  }

  /// Flips the account's read-receipts switch (every linked device follows).
  /// False when the server could not be told; the switch then stays as it was.
  Future<bool> setSendReadReceipts(bool enabled) async {
    final current = session;
    final client = api;
    if (current == null || client == null) return false;
    _readReceiptsChanges++;
    try {
      await client.setReadReceiptsEnabled(current.token, enabled);
    } catch (_) {
      return false;
    } finally {
      // A refresh that started while the change was being sent may have
      // read the old value.
      _readReceiptsChanges++;
    }
    await receiptPreferences.setSendReadReceipts(enabled);
    return true;
  }

  /// Whether ticks are offered in [conversationId]: DMs and groups up to
  /// [tickMaxMembers], never community channels.
  bool ticksApply(String conversationId) {
    final conversation =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    if (conversation == null || conversation.isChannel) return false;
    final members = membersFor(conversationId).length;
    return members <= tickMaxMembers;
  }

  /// Reads the other members' delivery and read cursors. Best effort: the
  /// ticks simply stay as they were when it fails.
  Future<void> refreshReceipts(String conversationId) async {
    final current = session;
    final client = api;
    if (current == null || client == null) return;
    try {
      final list = await client.listReceipts(current.token, conversationId);
      if (_disposed || !_sameSession(current)) return;
      receipts.set(conversationId, list);
    } catch (_) {
      // Advisory only.
    }
  }

  /// Tells the other members this account is typing in [conversationId].
  /// Throttled, skipped in conversations too large for a typing line, and
  /// never retried: a missed signal is simply a missed signal.
  void notifyTyping(String conversationId) {
    final current = session;
    final client = api;
    if (current == null || client == null) return;
    final known = membersFor(conversationId).length;
    final members =
        known > 0 ? known : receipts.receiptsFor(conversationId).length + 1;
    if (members < 2 || members > typingMaxMembers) return;
    // L2-3: a server-seen typing event names the account seconds before
    // its sealed post, so none is sent where messages go sealed.
    if (sealedSender?.activeIn(conversationId) ?? false) return;
    if (!typing.takeSendSlot(conversationId)) return;
    unawaited(
      client
          .sendTyping(current.token, conversationId)
          .catchError((Object _) {}),
    );
  }

  /// Starts the sync owner and socket for the current session. Callers do
  /// not wait for it, so it never throws: a failed lease, drain or dispose
  /// step shows as offline with [syncError], and [_catchUpSyncEvents] (the
  /// retry timer, foreground resume, a push wake) starts it again.
  Future<void> _startSync() async {
    final current = session;
    if (current == null) {
      return;
    }
    final ownerGeneration = ++_sessionGeneration;
    _syncStartFailed = null;
    LocalSyncLease? acquired;
    AccountSyncEngine? installed;
    SyncService? opened;
    try {
      final previousOwner = _syncOwner;
      final previousLease = _syncLease;
      _syncOwner = null;
      _syncLease = null;
      previousOwner?.dispose();
      await previousOwner?.cancelAndDrain();
      if (previousLease != null) {
        await localStore.releaseSyncLease(previousLease);
      }
      if (ownerGeneration != _sessionGeneration || !_sameSession(current)) {
        return;
      }
      final accountId = current.accountId;
      final deviceId = current.deviceId;
      if (accountId == null || deviceId == null) return;
      final lease = LocalSyncLease(
        origin: current.baseUrl,
        accountId: accountId,
        deviceId: deviceId,
        generation: ownerGeneration,
      );
      // Noted before the await: a failure after the write still releases it.
      acquired = lease;
      await localStore.acquireSyncLease(lease);
      if (ownerGeneration != _sessionGeneration || !_sameSession(current)) {
        await localStore.releaseSyncLease(lease);
        return;
      }
      _syncLease = lease;
      _syncOwner = installed = AccountSyncEngine(
        isOwner: () =>
            ownerGeneration == _sessionGeneration && _sameSession(current),
        work: () => _runOwnedCatchUp(current, ownerGeneration),
      );
      final previousSubscription = _syncSubscription;
      _syncSubscription = null;
      await previousSubscription?.cancel();
      final previousSync = sync;
      sync = null;
      // Close the old socket before opening one for this session so two
      // authenticated sockets never overlap.
      await previousSync?.dispose();
      if (ownerGeneration != _sessionGeneration || !_sameSession(current)) {
        return;
      }
      sync = opened = syncServiceFactory(current.baseUrl, current.token);
      _setConnectionStatus(ConnectionStatus.connecting);
      _syncSubscription = opened.events.listen(
        (frame) {
          // Ephemeral frames carry nothing to catch up on.
          if (handleEphemeralFrame(frame)) return;
          unawaited(_catchUpSyncEvents());
          unawaited(_flushMlsOutbox());
        },
        onError: (_) {
          // A dropped socket alone is not proof the server is unreachable;
          // the catch-up attempt that follows decides online vs. offline.
          unawaited(_catchUpSyncEvents());
          unawaited(_flushMlsOutbox());
        },
      );
    } catch (err) {
      if (opened != null && identical(sync, opened)) {
        sync = null;
        unawaited(opened.dispose().catchError((Object _) {}));
      }
      await _abandonSyncStart(
        current,
        ownerGeneration,
        err,
        lease: acquired,
        owner: installed,
      );
      return;
    }
    unawaited(_catchUpSyncEvents());
    unawaited(_flushOutbox());
    unawaited(_flushMlsOutbox());
    unawaited(sync!.connect());
    // _startSync runs exactly once per established session, which makes it
    // the single hook for hydrating server-listed records.
    unawaited(refreshInvites());
    unawaited(refreshCommunities());
    unawaited(refreshBlocks());
    unawaited(refreshReadReceiptsSetting());
    unawaited(_startProfiles(current));
    unawaited(_startPush());
  }

  /// The session whose sync startup failed and left no owner. Only this
  /// session is started again: one that never got as far as [_startSync]
  /// (its MLS activation failed, say) stays without sync.
  Session? _syncStartFailed;
  bool _syncRestartQueued = false;

  /// Undoes a [_startSync] that threw: the owner and lease it installed go,
  /// and, while [current] is still the session, the failure shows as
  /// offline (a connection fact, not the outcome of a sign-in) and a retry
  /// is scheduled with backoff.
  Future<void> _abandonSyncStart(
    Session current,
    int ownerGeneration,
    Object err, {
    LocalSyncLease? lease,
    AccountSyncEngine? owner,
  }) async {
    if (owner != null && identical(_syncOwner, owner)) {
      _syncOwner = null;
      owner.dispose();
    }
    if (lease != null) {
      if (identical(_syncLease, lease)) _syncLease = null;
      try {
        await localStore.releaseSyncLease(lease);
      } catch (_) {
        // The next startup's lease takes its place.
      }
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    _syncStartFailed = current;
    syncError = _isTransientStorageError(err)
        ? l10n.syncErrorStorageBusy
        : describeError(err, l10n);
    _setConnectionStatus(ConnectionStatus.offline);
    notifyListeners();
    _scheduleCatchUpRetry();
  }

  /// Starts sync again for [failed], whose startup failed. Queued, so it
  /// never runs inside a session transition, which the generation bump in
  /// [_startSync] would cut short; fired and not awaited, so a caller that
  /// is itself queued cannot wait on it.
  void _restartSync(Session failed) {
    if (_syncRestartQueued) return;
    _syncRestartQueued = true;
    unawaited(
      _enqueueSessionTransition(() async {
        _syncRestartQueued = false;
        if (_disposed ||
            _syncOwner != null ||
            !identical(_syncStartFailed, failed) ||
            !_sameSession(failed)) {
          return;
        }
        await _startSync();
      }),
    );
  }

  void _setConnectionStatus(ConnectionStatus status) {
    if (connectionStatus == status) {
      return;
    }
    connectionStatus = status;
    notifyListeners();
    if (status == ConnectionStatus.online) {
      // The MLS worker hands over to the application outbox when it ends.
      unawaited(_flushMlsOutbox());
    }
  }

  bool _pushLeaving = false;
  int _pushGeneration = 0;
  final Set<Future<bool>> _pushRegistrations = <Future<bool>>{};
  final Set<Future<void>> _pushStarts = <Future<void>>{};
  bool _pushTeardownFailed = false;

  bool _pushOwnerActive(Session current, int generation, int pushGeneration) =>
      !_pushLeaving &&
      pushGeneration == _pushGeneration &&
      _syncOwnerActive(current, generation);

  Future<void> _startPush() {
    if (_pushLeaving || _disposed) return Future.value();
    final work = _startPushRun();
    _pushStarts.add(work);
    unawaited(work.then((_) => _pushStarts.remove(work)));
    return work;
  }

  Future<void> _startPushRun() async {
    if (_pushLeaving || _disposed) return;
    final pushGeneration = _pushGeneration;
    final current = session;
    final client = api;
    if (current == null || client == null) return;
    final ownerGeneration = _sessionGeneration;
    try {
      final config = await client.pushConfig(current.token);
      if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) return;
      final vapid = config['vapid_public_key'] as String? ?? '';
      final providers = (config['providers'] as List? ?? const <Object?>[])
          .whereType<String>()
          .toList(growable: false);
      if (config['enabled'] != true || providers.isEmpty) {
        pushConfigured = false;
        _setPushState(PushState.serverDisabled);
        return;
      }
      pushConfigured = true;
      pushProviders = providers;
      notificationPermission = await pushService.notificationPermission();
      if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) return;
      _setPushState(PushState.registering);
      _pushInstance = '${current.accountId}:${current.deviceId}';
      phoneNoticesAllowed = false;
      final installer = phoneNoticeInstaller;
      if (installer != null) {
        if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) return;
        // The worker must be installed, and capture on, before the server is
        // told this device decides mention notices locally.
        var allowed = false;
        try {
          allowed = await installer();
        } catch (_) {}
        if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) {
          // Installation can finish after a timed-out handoff. The callback
          // captures this slot, so it cannot uninstall a newer slot's worker.
          await beforeLocalSessionClear?.call();
          return;
        }
        phoneNoticesAllowed = allowed;
        _applyNoticeCapture();
      }
      await _pushSubscription?.cancel();
      _pushSubscription = pushService.events.listen(_handlePushEvent);
      final wakeGeneration = await pushService.pendingWakeGeneration();
      if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) return;
      if (wakeGeneration > 0) {
        _pendingWakeGeneration = max(_pendingWakeGeneration, wakeGeneration);
        unawaited(_catchUpSyncEvents());
      }
      if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) return;
      await _consumePendingEndpoint(current, client, ownerGeneration);
      if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) return;
      final instance = _pushInstance!;
      await pushService.register(
        instance: instance,
        vapid: vapid,
        providers: providers,
      );
      if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) {
        try {
          await pushService
              .unregister(instance)
              .timeout(const Duration(seconds: 5));
        } catch (_) {
          _pushTeardownFailed = true;
        }
        return;
      }
      notifyListeners();
    } catch (_) {
      // Push is optional; realtime and foreground catch-up remain available.
      if (!_disposed && !_pushLeaving && pushState == PushState.registering) {
        _setPushState(PushState.registrationFailed);
      }
    }
  }

  /// Where push stands for this device (card I41). Never claims more than
  /// was observed: "registered" only after the server accepted the token.
  PushState pushState = PushState.unknown;

  /// The providers the server offers.
  List<String> pushProviders = const <String>[];

  /// The provider this device registered with, once registered.
  String? pushProvider;
  NotificationPermission notificationPermission =
      NotificationPermission.unsupported;

  void _setPushState(PushState next) {
    if (pushState == next) return;
    pushState = next;
    notifyListeners();
  }

  /// Asks for notification permission (Android 13+, iOS).
  Future<void> requestNotificationPermission() async {
    try {
      notificationPermission =
          await pushService.requestNotificationPermission();
    } catch (_) {
      notificationPermission = NotificationPermission.unsupported;
    }
    notifyListeners();
  }

  /// Result of the last test wake, as a short sentence without identifiers.
  String? pushTestResult;

  /// Sends the generic wake to this device's own registration (card I41).
  Future<void> sendTestPush() async {
    await _runScoped(Ops.pushTest, () async {
      final current = session;
      final client = api;
      if (current == null || client == null) return;
      pushTestResult = null;
      try {
        final results = await client.sendTestPush(current.token);
        pushTestResult = results.every((result) => result == 'delivered')
            ? l10n.pushTestSent
            : results.contains('gone')
                ? l10n.pushTestGone
                : l10n.pushTestRejected;
        if (results.contains('gone')) {
          _pushSubscriptionId = null;
          pushProvider = null;
          _setPushState(PushState.registering);
          unawaited(_startPush());
        }
      } on ApiException catch (error) {
        if (error.statusCode == 401) rethrow;
        pushTestResult = error.serverCode == 'push_test_rate_limited'
            ? l10n.pushTestRateLimited
            : error.serverCode == 'no_push_subscription'
                ? l10n.pushTestNotRegistered
                : l10n.pushTestFailed;
      }
    });
  }

  Future<void> _handlePushEvent(PushEvent event) async {
    if (_pushLeaving || _disposed) return;
    final current = session;
    final client = api;
    if (current == null || client == null) return;
    final ownerGeneration = _sessionGeneration;
    if (event is PushWakeEvent) {
      if (_isForeground) {
        await _observePendingWake();
        await _catchUpSyncEvents();
      }
    } else if (event is PushEndpointEvent && event.instance == _pushInstance) {
      await _registerEndpoint(current, client, ownerGeneration, event);
    } else if (event is PushRegistrationFailedEvent &&
        event.instance == _pushInstance) {
      // A UnifiedPush failure means no distributor answered; anything else
      // is a provider refusal. Neither carries platform error text.
      _setPushState(
        event.provider == 'webpush' || event.provider == 'unifiedpush'
            ? PushState.noDistributor
            : PushState.registrationFailed,
      );
    } else if (event is PushUnregisteredEvent &&
        event.instance == _pushInstance) {
      final id = _pushSubscriptionId;
      _pushSubscriptionId = null;
      pushProvider = null;
      _setPushState(PushState.noDistributor);
      if (id != null) {
        try {
          await client.disablePush(current.token, id);
        } catch (_) {}
      }
    }
  }

  /// Registers [event] with the server and, only after that succeeded,
  /// acknowledges its native record. A failure leaves the record for the
  /// next startup or resume. Registering twice (live and pending) is safe.
  Future<bool> _registerEndpoint(
    Session current,
    ApiClient client,
    int ownerGeneration,
    PushEndpointEvent event,
  ) {
    if (_pushLeaving || _disposed) return Future.value(false);
    final work = _registerEndpointRun(
      current,
      client,
      ownerGeneration,
      _pushGeneration,
      event,
    );
    _pushRegistrations.add(work);
    unawaited(work.then((_) => _pushRegistrations.remove(work)));
    return work;
  }

  Future<bool> _registerEndpointRun(
    Session current,
    ApiClient client,
    int ownerGeneration,
    int pushGeneration,
    PushEndpointEvent event,
  ) async {
    try {
      // Every rotation carries the mode again: the server resets a
      // subscription registered without it back to the generic mode.
      final mode = phoneNoticesAllowed ? 'local_decrypt_v1' : null;
      final subscriptionId =
          (event.provider == 'webpush' || event.provider == 'unifiedpush')
              ? await client.registerWebPush(
                  current.token,
                  provider: event.provider,
                  endpoint: event.endpoint,
                  publicKey: event.publicKey,
                  authSecret: event.authSecret,
                  notificationMode: mode,
                )
              : await client.registerNativePush(
                  current.token,
                  provider: event.provider,
                  deviceToken: event.endpoint,
                  notificationMode: mode,
                );
      if (!_pushOwnerActive(current, ownerGeneration, pushGeneration)) {
        // A server registration can commit after teardown started. Use a
        // fresh transport when the old runtime has already closed its own.
        final cleanup = apiClientFactory(current.baseUrl);
        try {
          await cleanup
              .disablePush(current.token, subscriptionId)
              .timeout(const Duration(seconds: 5));
        } finally {
          cleanup.close();
        }
        return true;
      }
      _pushSubscriptionId = subscriptionId;
      pushProvider = event.provider;
      _setPushState(PushState.registered);
      notifyListeners();
    } catch (_) {
      // Re-registration on the next startup retries endpoint delivery.
      if (!_pushLeaving && !_disposed) {
        _setPushState(PushState.registrationFailed);
      }
      return false;
    }
    if (event.generation > 0) {
      try {
        await pushService.acknowledgeEndpoint(event.generation);
      } catch (_) {
        // The record stays; it is registered again, harmlessly, later.
      }
    }
    return true;
  }

  /// Pulls the native pending endpoint record. A record for another
  /// instance is stale and dropped without being uploaded.
  Future<void> _consumePendingEndpoint(
    Session current,
    ApiClient client,
    int ownerGeneration,
  ) async {
    try {
      final pending = await pushService.pendingEndpoint();
      if (pending == null || !_syncOwnerActive(current, ownerGeneration)) {
        return;
      }
      if (pending.instance != _pushInstance) {
        await pushService.acknowledgeEndpoint(pending.generation);
        return;
      }
      await _registerEndpoint(current, client, ownerGeneration, pending);
    } catch (_) {
      // Push is optional; a later startup or resume pulls the record again.
    }
  }

  Future<void> _resumeForegroundSync() async {
    if (session == null || api == null) return;
    // A background pass hands over to the foreground owner: it is cancelled
    // here, and its own atomic commit drains through the same sync owner.
    _wakeRun?.cancel();
    await _finishDeferredWakeWork();
    // Timers do not run while the app is suspended.
    await purgeExpiredMessages();
    await _observePendingWake();
    await _retryPendingEndpoint();
    await _catchUpSyncEvents();
    await _flushMlsOutbox();
  }

  Future<void> _retryPendingEndpoint() async {
    final current = session;
    final client = api;
    if (current == null || client == null || _pushInstance == null) return;
    await _consumePendingEndpoint(current, client, _sessionGeneration);
  }

  /// Whether the UI is in front; a background wake never starts then.
  bool get foregroundActive => _isForeground;

  /// D52: opens the existing protected session for one bounded background
  /// wake, through the same AppState and sync owner the UI uses. It never
  /// creates keys or state, signs in, registers push, opens the websocket,
  /// flushes an outbox or prompts. A warm process binds to its current
  /// owner. Missing or locked state, a recorded sync recovery or a foreground
  /// UI answers false, leaving the wake pending.
  Future<bool> restoreForBackgroundWake(WakeRunContext wake) async {
    var restored = false;
    await _enqueueSessionTransition(() async {
      restored = await _restoreForWake(wake);
    });
    return restored;
  }

  Future<bool> _restoreForWake(WakeRunContext wake) async {
    if (_disposed ||
        _isForeground ||
        lifecycle == SessionLifecycle.recoveryRequired) {
      return false;
    }
    final crypto = cryptoService;
    if (crypto is! BoundedMlsConversationCryptoService) return false;
    final existing = session;
    if (existing != null) {
      if (_syncOwner == null || existing.token.isEmpty) return false;
      final generation = _sessionGeneration;
      wake.bindOwner(
        () => !_isForeground && _syncOwnerActive(existing, generation),
      );
      return true;
    }
    void fence() {
      if (!wake.active) throw const WakeWorkCancelled();
    }

    final stored = await localStore.loadSession();
    if (stored == null ||
        stored.token.isEmpty ||
        stored.accountId == null ||
        stored.deviceId == null ||
        await localStore.loadSyncRecovery() != null) {
      return false;
    }
    final restored = Session(
      baseUrl: canonicalizeServerOrigin(stored.baseUrl),
      token: stored.token,
      accountId: stored.accountId,
      deviceId: stored.deviceId,
      username: stored.username,
      deviceSecret: stored.deviceSecret,
      role: stored.role,
    );
    if (!config.transport.allows(restored.baseUrl)) return false;
    await wake.check(requireOwner: false);
    await _resumeDeviceListAnchor(restored);
    fence();
    await crypto.activateExistingSessionBounded(
      restored,
      checkCanCommit: fence,
    );
    fence();
    await _clearDeviceListAnchorJournal(restored);
    fence();
    if (session != null || _isForeground) return false;
    final generation = ++_sessionGeneration;
    session = restored;
    _applyNoticeCapture();
    try {
      _replaceApi(restored.baseUrl);
      _mutes
        ..clear()
        ..addAll(await localStore.loadConversationMutes());
      conversationPrefs = {
        for (final p in await localStore.loadConversationPrefs())
          p.conversationId: p,
      };
      mentionsInMutedChats =
          await localStore.loadSetting('w8.mentions_muted') != 'false';
      linkPreviewMode = linkPreviewModeFromName(
        await localStore.loadSetting('b2.link_preview'),
      );
      screenGuardChats =
          await localStore.loadSetting('screen_guard_chats') != 'false';
      showChatPreviews =
          await localStore.loadSetting(_chatPreviewsSetting) != 'false';
      allowDirectCalls =
          await localStore.loadSetting(directCallsSetting) == 'true';
      _blockedIds = await _loadBlockedIds();
      await loadCommunityInvitesSharedOnly();
      _updateScreenGuard();
      final cached = await localStore.loadSnapshot();
      if (cached != null) {
        await _learnDirectChats(cached.conversations);
        conversations = cached.conversations;
        messagesByConversation = cached.messagesByConversation;
        conversationsLoaded = true;
        await _loadRequestState(grandfather: true);
      }
      final lease = LocalSyncLease(
        origin: restored.baseUrl,
        accountId: restored.accountId!,
        deviceId: restored.deviceId!,
        generation: generation,
      );
      await localStore.acquireSyncLease(lease);
      if (generation != _sessionGeneration || !_sameSession(restored)) {
        await localStore.releaseSyncLease(lease);
        return false;
      }
      _syncLease = lease;
      _syncOwner = AccountSyncEngine(
        isOwner: () =>
            generation == _sessionGeneration && _sameSession(restored),
        work: () => _runOwnedCatchUp(restored, generation),
      );
      wake.bindOwner(
        () => !_isForeground && _syncOwnerActive(restored, generation),
      );
      return true;
    } catch (_) {
      if (generation == _sessionGeneration && identical(session, restored)) {
        session = null;
        api?.close();
        api = null;
      }
      rethrow;
    }
  }

  /// One bounded catch-up for a background wake, then the private notice
  /// outbox. The pass runs on the existing sync owner with a job-owned HTTP
  /// client that the permit closes on cancellation. Only a complete pass with
  /// every notice decided durably lets native acknowledge the wake.
  Future<WakeCatchUpResult> catchUpForBackgroundWake(
    WakeRunContext wake,
  ) async {
    const failed = WakeCatchUpResult(
      caughtUp: false,
      decisionsDurable: false,
      changed: false,
    );
    final current = session;
    final owner = _syncOwner;
    if (current == null ||
        owner == null ||
        _wakeRun != null ||
        !wake.ownerBound ||
        _isForeground) {
      return failed;
    }
    final client = apiClientFactory(current.baseUrl);
    client.readsSealedEvents = cryptoService is SealedSendingCryptoService;
    final unregister = wake.onCancel(client.close);
    _wakeRun = wake;
    _wakeApi = client;
    _wakePassComplete = false;
    try {
      final before = await localStore.loadSyncCursor();
      await wake.check();
      await owner.request();
      if (!_wakePassComplete || !identical(_wakeRun, wake)) return failed;
      final after = await localStore.loadSyncCursor();
      await wake.check();
      final notices = await _processPendingNotices(current, client, wake);
      final joinRequest = await _presentJoinRequestPhoneNotice(current, wake);
      return WakeCatchUpResult(
        caughtUp: true,
        decisionsDurable: notices.durable && joinRequest.durable,
        changed: after != before || notices.shown > 0 || joinRequest.shown > 0,
      );
    } catch (_) {
      return failed;
    } finally {
      if (identical(_wakeRun, wake)) {
        _wakeRun = null;
        _wakeApi = null;
        _wakePassComplete = false;
      }
      unregister();
      client.close();
    }
  }

  Future<NoticePassResult> _processPendingNotices(
    Session current,
    ApiClient client,
    WakeRunContext wake,
  ) {
    return LocalNoticeProcessor(
      store: localStore,
      session: current,
      check: wake.checkCanCommit,
      policy: NoticePolicy(
        blocked: (accountId) async {
          if (!blocksLoaded) {
            try {
              await wake.check();
              blockedAccounts = await client.listBlocks(current.token);
              blocksLoaded = true;
              _blockedIds = {
                for (final block in blockedAccounts) block.accountId,
              };
            } catch (_) {
              return null;
            }
          }
          return isBlocked(accountId);
        },
        conversationAccepted: (id) =>
            !requestStateLoaded || !conversations.any((c) => c.id == id)
                ? null
                : conversationOpen(id),
        muted: (id) async {
          // A fresh server read for every decision; nothing is written back
          // from a background pass. Failure means "unknown", never unmuted.
          try {
            await wake.check();
            final mute = await client.conversationMute(current.token, id);
            final until = mute.until;
            return mute.muted &&
                (until == null || until.isAfter(DateTime.now().toUtc()));
          } catch (_) {
            return null;
          }
        },
        mentionsInMutedChats: mentionsInMutedChats,
      ),
      present: (id) async => switch (await wake.presentDecision(id)) {
        WakeNoticeResult.shown => LocalNoticeOutcome.shown,
        WakeNoticeResult.suppressed => LocalNoticeOutcome.suppressed,
        WakeNoticeResult.unavailable => LocalNoticeOutcome.unavailable,
      },
    ).run();
  }

  /// Background passes leave list/device refreshes and key-package
  /// publishing to the foreground; run them now.
  Future<void> _finishDeferredWakeWork() async {
    final current = session;
    if (current == null) return;
    final generation = _sessionGeneration;
    await _suppressForegroundNotices(current, always: true);
    if (_refreshAfterWake) {
      _refreshAfterWake = false;
      try {
        await _refreshConversations(notify: true);
        await _refreshDevices();
      } catch (_) {
        // Owed again only to the session that owed it.
        if (_refreshOwned(current, generation)) _refreshAfterWake = true;
      }
    }
    if (!_refreshOwned(current, generation)) return;
    if (_revokedListsDue.isNotEmpty) {
      final due = _revokedListsDue.toSet();
      _revokedListsDue.clear();
      await _refreshRevokedLists(due);
      if (!_refreshOwned(current, generation)) return;
    }
    if (_replenishAfterWake) {
      _replenishAfterWake = false;
      await _replenishKeyPackage();
    }
  }

  void _deferProjectionRefresh(SyncEvent event) {
    final type = event.type;
    // Local only: the status is read again on the next resume.
    if (type.startsWith('account.') && _noteAccountSyncEvent(event)) {
      _recoveryStatusReadAt = null;
    }
    if (_isMemberLinkedNotice(type)) {
      // Only a membership pass is asked for; nothing local changed.
      _mlsReconcileRequested = true;
      return;
    }
    if (type == 'device_list.updated') {
      _noteDeviceListUpdated();
      return;
    }
    if (type == 'mls.revocation.pending') {
      if (_revokedAccountOf(event) case final account?) {
        // Read by the foreground; the next decision reads it in any case.
        _deviceListPins?.invalidate(account);
        _revokedListsDue.add(account);
      }
      return;
    }
    if (type.startsWith('device.') ||
        type.startsWith('membership.') ||
        type.startsWith('conversation.')) {
      _mlsReconcileRequested = true;
    }
    if (type.startsWith('device.') ||
        type.startsWith('conversation.') ||
        type.startsWith('membership.') ||
        type == 'retention.updated') {
      // A changed roster must be read again before it authorizes anything.
      if (event.conversationId != null) {
        membersByConversation = Map.of(membersByConversation)
          ..remove(event.conversationId);
      } else if (type.startsWith('membership.')) {
        membersByConversation = {};
      }
      _refreshAfterWake = true;
    }
  }

  /// The person is looking at the app: references captured for messages
  /// already committed must never become a late phone notice.
  Future<void> _suppressForegroundNotices(
    Session current, {
    bool always = false,
  }) async {
    if (always || _isForeground) await _dropJoinRequestPhoneNotice(current);
    if (!always) {
      final capture = cryptoService;
      if (!_isForeground ||
          capture is! NoticeCaptureConsumer ||
          !(capture as NoticeCaptureConsumer).noticeCaptureEnabled) {
        return;
      }
    }
    final account = current.accountId, device = current.deviceId;
    if (account == null || device == null) return;
    try {
      await localStore.suppressNoticesThrough(
        LocalNoticeOwner(
          origin: current.baseUrl,
          accountId: account,
          deviceId: device,
        ),
        await localStore.loadSyncCursor(),
      );
    } catch (_) {
      // Stale references are also pruned after the freshness window.
    }
  }

  Future<void> _observePendingWake() async {
    if (!_isForeground) return;
    try {
      final generation = await pushService.pendingWakeGeneration();
      if (generation > _pendingWakeGeneration) {
        _pendingWakeGeneration = generation;
      }
    } catch (_) {
      // Push is optional; a later resume or wake event can observe it again.
    }
  }

  bool _sameSession(Session expected) {
    final active = session;
    return active != null &&
        active.baseUrl == expected.baseUrl &&
        active.token == expected.token &&
        active.accountId == expected.accountId &&
        active.deviceId == expected.deviceId;
  }

  bool _syncOwnerActive(Session expected, int generation) =>
      generation == _sessionGeneration && _sameSession(expected);

  bool _lifecycleGenerationActive(int generation) =>
      !_disposed && generation == _sessionGeneration;

  Future<void> _acknowledgePendingWake(
    Session owner, {
    int? ownerGeneration,
  }) async {
    if (!_isForeground ||
        !_sameSession(owner) ||
        (ownerGeneration != null &&
            !_syncOwnerActive(owner, ownerGeneration)) ||
        _pendingWakeGeneration <= 0) {
      return;
    }
    final generation = _pendingWakeGeneration;
    try {
      final acknowledged = await pushService.acknowledgeWake(generation);
      final ownerStillActive = ownerGeneration == null
          ? _sameSession(owner)
          : _syncOwnerActive(owner, ownerGeneration);
      if (!ownerStillActive) return;
      if (acknowledged) {
        _pendingWakeGeneration = 0;
        final latest = await pushService.pendingWakeGeneration();
        final latestOwnerStillActive = ownerGeneration == null
            ? _sameSession(owner)
            : _syncOwnerActive(owner, ownerGeneration);
        if (!latestOwnerStillActive) return;
        if (latest > generation) {
          _pendingWakeGeneration = latest;
          _syncOwner?.markRequested();
        }
      } else {
        await _observePendingWake();
      }
    } catch (_) {
      // A failed platform acknowledgement leaves the durable marker intact.
    }
  }

  Future<void> choosePushDistributor() async {
    if (!pushConfigured) return;
    try {
      await pushService.pickDistributor();
    } catch (_) {
      // The platform picker is optional and may have no installed provider.
    }
  }

  Future<void> _stopPush(Session? current, ApiClient? client) async {
    await _stopPushStrict(current, client, attempts: 1);
  }

  /// Takes the server subscription and the native registration down, trying
  /// each [attempts] times. Returns whether both are gone (true too when
  /// nothing was registered). The local push state is cleared either way.
  Future<bool> _stopPushStrict(
    Session? current,
    ApiClient? client, {
    required int attempts,
  }) async {
    var gone = true;
    Future<bool> attempt(Future<void> Function() action) async {
      for (var i = 0; i < attempts; i++) {
        try {
          await action().timeout(const Duration(seconds: 5));
          return true;
        } catch (_) {}
      }
      return false;
    }

    final id = _pushSubscriptionId;
    final instance = _pushInstance;
    if (id != null && current != null && client != null) {
      gone = await attempt(() => client.disablePush(current.token, id));
    }
    if (instance != null) {
      gone = await attempt(() => pushService.unregister(instance)) && gone;
    }
    await _pushSubscription?.cancel();
    _pushSubscription = null;
    _pushSubscriptionId = null;
    _pushInstance = null;
    pushConfigured = false;
    pushProvider = null;
    pushProviders = const <String>[];
    pushState = PushState.unknown;
    pushTestResult = null;
    return gone;
  }

  Future<void> _catchUpSyncEvents() async {
    if (!_isForeground) return;
    final failed = _syncStartFailed;
    if (_syncOwner == null && failed != null && _sameSession(failed)) {
      // The owner never came up; a successful start runs its own catch-up.
      _restartSync(failed);
      return;
    }
    await _syncOwner?.request();
    _retryOwedKeyPackages();
    // L2-3: tokens are fetched on the foreground pass, for every eligible
    // conversation whether or not it will send, never right before a send.
    final sealed = sealedSender, client = api, current = session;
    if (sealed != null && client != null && current != null && _isForeground) {
      unawaited(sealed.refresh(client, current.token, conversations));
    }
    // C3: keys and announcements arrive over MLS; look again at most once
    // a minute.
    final last = _lastInfoRefresh;
    if (last == null ||
        DateTime.now().difference(last) >= const Duration(minutes: 1)) {
      unawaited(refreshCommunityInfo());
    }
  }

  Future<void> _runOwnedCatchUp(Session current, int ownerGeneration) async {
    // A D52 background pass runs on this same owner, bounded by its permit,
    // instead of pretending the app is in the foreground.
    // A cancelled wake (the UI resumed mid-pass) no longer owns this run:
    // the follow-up pass the resume requested is a foreground pass.
    final pending = _wakeRun;
    final wake = pending != null && pending.active ? pending : null;
    bool mayRun() => wake != null ? wake.active : _isForeground;
    if (!mayRun() ||
        ownerGeneration != _sessionGeneration ||
        !_sameSession(current)) {
      return;
    }
    final client = wake != null ? _wakeApi : api;
    if (client == null) {
      return;
    }
    try {
      // A stopped device stays stopped until the user picks a recovery
      // choice (I33): retrying the same event on every wake would be a
      // poison loop. A storage error reading the record is handled below
      // like any other.
      var stored = await localStore.loadSyncRecovery();
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      if (stored?.kind == SyncFailureKind.applicationUndecryptable &&
          wake == null &&
          await localStore.loadSetting(_undecryptableRetrySetting) == null) {
        // Under D54 a peer message this device can never decrypt no longer
        // stops sync. A stop recorded for one before that rule is cleared,
        // once per store, so its event is applied again. If it still
        // fails, the new record stays. The record is cleared before the
        // one-time flag is saved: a failed clear must leave it to be tried
        // again, not marked done with the stop still in place.
        await localStore.saveSyncRecovery(null);
        await localStore.saveSetting(_undecryptableRetrySetting, 'done');
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        stored = null;
      }
      if (stored != null && wake == null) {
        // A stop recorded for one conversation's event, from before pauses
        // existed, becomes that conversation's pause when the server can
        // serve the event again. The cursor never passed it.
        if (await _pauseStoredRecovery(
          stored,
          current,
          client,
          ownerGeneration,
        )) {
          await localStore.saveSyncRecovery(null);
          stored = null;
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
      }
      if (stored != null) {
        _enterSyncRecovery(stored);
        return;
      }
      await _loadConversationPauses(current, ownerGeneration);
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      // Envelopes an earlier pass committed but could not show. A history
      // that still cannot be read keeps them for the next pass; it must not
      // stop this one, or one bad read would block all sync.
      try {
        await _publishReceived(
          <ReceivedMessageEnvelope>[],
          current,
          ownerGeneration,
        );
      } catch (_) {}
      if (!mayRun() || !_syncOwnerActive(current, ownerGeneration)) return;
      if (wake == null) {
        await _dropLeftConversations(current, ownerGeneration);
        if (!mayRun() || !_syncOwnerActive(current, ownerGeneration)) return;
        _queueDuePauses();
        await _replayRequestedPauses(current, client, ownerGeneration);
        if (!mayRun() || !_syncOwnerActive(current, ownerGeneration)) return;
      }
      // Pending-changes reads finished before this fetch starts (D68).
      final fetchAfterRead = _removalReadCount;
      var pageCursor = await localStore.loadSyncCursor();
      _syncFetchedThrough = pageCursor;
      _syncFetchedGeneration = ownerGeneration;
      const pageSize = 200;
      while (true) {
        if (!mayRun() || !_syncOwnerActive(current, ownerGeneration)) {
          return;
        }
        await wake?.check();
        final pageStartCursor = pageCursor;
        final syncPage = await client.syncEventsPage(
          current.token,
          after: pageCursor,
          limit: pageSize,
        );
        final events = syncPage.events;
        if (!mayRun() || !_syncOwnerActive(current, ownerGeneration)) {
          return;
        }
        // Moves the persisted cursor to the scan position the server
        // reported (TASK-209, D92): the hidden run behind the last event is
        // crossed once, not on every poll. Only once the page is fully
        // applied: the stored cursor must equal the page's last event (or
        // the cursor the page started at, when it is empty), so nothing a
        // failed or held-back event left behind is passed. Never moves back.
        Future<void> advanceToScan(int appliedThrough) async {
          final scanned = syncPage.scannedThrough;
          if (scanned == null) return;
          final stored = await localStore.loadSyncCursor();
          if (stored != appliedThrough || scanned <= stored) return;
          if (!_syncOwnerActive(current, ownerGeneration)) return;
          wake?.checkCanCommit();
          await localStore.saveSyncCursor(scanned);
          if (_syncFetchedGeneration == ownerGeneration) {
            _syncFetchedThrough = max(_syncFetchedThrough, scanned);
          }
        }

        if (events.isEmpty) {
          await advanceToScan(pageStartCursor);
          if (!_syncOwnerActive(current, ownerGeneration)) return;
          if (!syncPage.truncated) break;
          pageCursor = await localStore.loadSyncCursor();
          if (pageCursor <= pageStartCursor) {
            developer.log('sync_scan_did_not_advance', name: 'veritra.sync');
            break;
          }
          continue;
        }
        var returnedCursor = pageCursor;
        for (final event in events) {
          if (event.id <= returnedCursor) {
            throw StateError('sync events are not strictly ordered');
          }
          returnedCursor = event.id;
        }
        if (_syncFetchedGeneration == ownerGeneration) {
          _syncFetchedThrough = max(_syncFetchedThrough, returnedCursor);
        }
        final repair = _SyncPageRepair(
          client: client,
          token: current.token,
          events: events,
          processed: localStore.hasProcessedMlsMessage,
        );
        // Each event still commits on its own, but received messages reach
        // the UI in batches, together with their decrypted history. Reloading
        // a conversation's whole history after every message made a burst
        // quadratic (T49C).
        final received = <ReceivedMessageEnvelope>[];
        // Projection events only ask for a refresh. A run of them in a row
        // is refreshed once per kind, then each is committed in order, all
        // before the next crypto event is applied; a failed refresh commits
        // none of the run. Returns false once this run no longer owns sync.
        final projections = <SyncEvent>[];
        Future<bool> commitProjections() async {
          if (projections.isEmpty) return true;
          if (wake != null) {
            // A background pass makes no list/device requests; the next
            // foreground resume refreshes instead.
            projections.forEach(_deferProjectionRefresh);
            await _holdJoinRequestPhoneNotice(projections, current, wake);
          } else {
            await _refreshProjectionForSyncEvents(projections);
          }
          for (final event in projections) {
            if (!_syncOwnerActive(current, ownerGeneration)) return false;
            final expectedCursor = await localStore.loadSyncCursor();
            await localStore.commitSyncEvent(
              SyncEventCommit(
                eventKey: 'sync:${event.id}',
                conversationId: event.conversationId ?? '',
                expectedCursor: expectedCursor,
                cursor: event.id,
                checkCanCommit: wake?.checkCanCommit,
              ),
            );
          }
          projections.clear();
          notifyListeners();
          return true;
        }

        try {
          for (final event in events) {
            final committedCursor = await localStore.loadSyncCursor();
            if (event.id <= committedCursor) continue;
            if (!_syncOwnerActive(current, ownerGeneration)) return;
            await wake?.check();

            if (_heldBackByPause(event)) {
              // A paused conversation's crypto events are passed over by
              // the cursor alone (C1 P1): its group stays where the failed
              // event left it, and a replay applies them in order.
              if (!await commitProjections()) return;
              await _skipPausedEvent(event, wake);
              continue;
            }
            if (_isCryptoSyncEvent(event.type)) {
              if (!await commitProjections()) return;
              if (_mlsCrypto == null) {
                throw SyncEventFailure(
                  SyncFailureKind.cryptoUnavailable,
                  eventId: event.id,
                  eventType: event.type,
                  conversationId: event.conversationId,
                );
              }
              final ReceivedMessageEnvelope? envelope;
              try {
                envelope = await _processCryptoSyncEvent(
                  event,
                  repair,
                  wake: wake,
                  client: client,
                );
              } catch (err) {
                // One conversation's failure pauses that conversation
                // alone; anything that is not about one conversation stops
                // the device as before (I33). A background pass leaves the
                // decision to the foreground.
                if (wake != null ||
                    err is! SyncEventFailure ||
                    !failurePausesConversation(err) ||
                    !await _pauseConversationAt(
                      err,
                      current,
                      client,
                      ownerGeneration,
                    )) {
                  rethrow;
                }
                await _skipPausedEvent(event, wake);
                continue;
              }
              if (envelope != null) {
                received.add(envelope);
                if (received.length >= _receivedBatchLimit) {
                  await _publishReceived(received, current, ownerGeneration);
                }
                continue;
              }
            } else {
              // An unknown type outside the crypto namespaces only asks for
              // a refresh, so it is skipped and the cursor moves past it
              // (P5). Unknown crypto types still stop sync, at this event.
              if (!_knownProjectionEvent(event.type) &&
                  _failsClosedEvent(event.type)) {
                if (!await commitProjections()) return;
                final unsupported = SyncEventFailure(
                  SyncFailureKind.unsupportedEvent,
                  eventId: event.id,
                  eventType: event.type,
                  conversationId: event.conversationId,
                );
                if (wake != null ||
                    !failurePausesConversation(unsupported) ||
                    !await _pauseConversationAt(
                      unsupported,
                      current,
                      client,
                      ownerGeneration,
                    )) {
                  throw unsupported;
                }
                await _skipPausedEvent(event, wake);
                continue;
              }
              projections.add(event);
              continue;
            }
            notifyListeners();
          }
          if (!await commitProjections()) return;
        } catch (_) {
          // Messages committed before the failure still reach the UI (or,
          // if their history cannot be read now, the next catch-up); the
          // failure itself is what the caller handles.
          try {
            await _publishReceived(received, current, ownerGeneration);
          } catch (_) {}
          rethrow;
        }
        await _publishReceived(received, current, ownerGeneration);
        await _clearSealedResidue();
        await advanceToScan(events.last.id);
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        pageCursor = await localStore.loadSyncCursor();
        if (syncPage.truncated) {
          // The server's scan budget ended this page early, so a short page
          // is not the end. The cursor must have moved forward, or the same
          // page would be asked for again.
          if (pageCursor <= pageStartCursor) {
            developer.log('sync_scan_did_not_advance', name: 'veritra.sync');
            break;
          }
          continue;
        }
        if (events.length < pageSize) break;
      }
      if (wake == null) {
        _queueDuePauses();
        await _replayRequestedPauses(current, client, ownerGeneration);
        if (!mayRun() || !_syncOwnerActive(current, ownerGeneration)) return;
      }
      // Every event up to the end of the stream is applied.
      if (fetchAfterRead > _removalFetchedAfterRead) {
        _removalFetchedAfterRead = fetchAfterRead;
      }
      if (wake != null) {
        // Revocations and membership reconcile send commits; a background
        // pass only receives. Native acknowledges the wake from the result.
        _mlsReconcileRequested = true;
        _wakePassComplete = true;
        return;
      }
      await _suppressForegroundNotices(current);
      if (_mlsCrypto != null) {
        try {
          await _processMlsRevocations();
        } catch (err) {
          // Like reconcile below, revocations never block sync: a failure
          // is retried after its own backoff (TASK-035).
          if (err is ApiException && err.statusCode == 401) rethrow;
          if (_syncOwnerActive(current, ownerGeneration)) {
            _mlsStepSettled('revocations', failed: true);
          }
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        if (_mlsReconcileRequested || _mlsPendingSeen.isNotEmpty) {
          _mlsReconcileRequested = false;
          try {
            await _reconcileMlsMembership();
          } catch (err) {
            // Reconcile is retried after the next catch-up; it never blocks
            // sync.
            _mlsReconcileRequested = true;
            if (err is ApiException && err.statusCode == 401) rethrow;
          }
          if (!_syncOwnerActive(current, ownerGeneration)) return;
        }
        await _retryBlocks();
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        // L1: a restored server may hold an older list of this account.
        await _tendOwnDeviceList();
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        // L1: groups the server reports no change for are still checked
        // against their members' signed lists (bounded per pass).
        try {
          await _auditCompleteAdds(current, ownerGeneration);
        } catch (err) {
          if (err is ApiException && err.statusCode == 401) rethrow;
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        try {
          await _voidCancelledLeaves(current, ownerGeneration);
          await _maybeSelfUpdate(current, ownerGeneration);
          await _scheduleOwnerCancels();
          await reconcileServerOwners();
          // C2: posting settings this device still owes the record.
          await _retryPostingRecords();
          // C5: bans this device still owes the record (format 3).
          await _retryBanRecords();
          // C6: announce this moderator's report key where it is due. Not
          // awaited, like the C3 refresh: sending never holds up sync.
          unawaited(_announceReportKeys());
        } catch (err) {
          // A self-update is optional; it never blocks sync.
          if (err is ApiException && err.statusCode == 401) rethrow;
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        try {
          await _sendOwnDeviceAlerts(current, ownerGeneration);
        } catch (err) {
          // L2-5: an alert is retried on the next pass; it never blocks sync.
          if (err is ApiException && err.statusCode == 401) rethrow;
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        // L1: which accounts hold a chat, for its banner (local reads only).
        try {
          await _refreshApprovalHoldSummaries();
        } catch (_) {
          // Read again at the next pass or when the chat opens.
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        // C7: history_sync duties, a newcomer's request and stale own
        // records are sent from the foreground only (outbound writes).
        if (wake == null) {
          try {
            await _c7WorkPass(current, ownerGeneration);
          } catch (err) {
            // Retried on the next pass; it never blocks sync.
            if (err is ApiException && err.statusCode == 401) rethrow;
            developer.log(
              'c7_work_pass_failed ${err.runtimeType}',
              name: 'private_messenger.c7',
            );
          }
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        // Caught up: expired key packages may go (D70 S4).
        await _maybePruneKeyPackages();
        if (!_syncOwnerActive(current, ownerGeneration)) return;
      }
      await _acknowledgePendingWake(current, ownerGeneration: ownerGeneration);
      lastSyncedAt = DateTime.now();
      syncError = null;
      deviceRecoveryRequired = false;
      syncRecovery = null;
      _setConnectionStatus(ConnectionStatus.online);
      _cancelCatchUpRetry();
    } catch (err) {
      // A background pass never clears the session, records a recovery or
      // schedules timers: the foreground decides those with full context.
      if (wake != null) rethrow;
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      if (err is ApiException && err.statusCode == 401) {
        try {
          await _clearLocalSession(
            preserveDeviceIdentity: true,
            keepDrafts: true,
            preserveOutbox: true,
            drainSyncOwner: false,
          );
        } catch (_) {
          // Signing out failed in local storage. Callers do not await this
          // run, so nothing may escape it: stay offline and try again.
          if (!_syncOwnerActive(current, ownerGeneration)) return;
          syncError = describeError(err, l10n);
          _setConnectionStatus(ConnectionStatus.offline);
          notifyListeners();
          _scheduleCatchUpRetry();
        }
        return;
      }
      final failure = _recoveryFailureFor(err);
      if (failure != null && failure.damagedStorage) {
        // No record is written: the write would land in the damaged file,
        // or reload later as a stop that only offers Retry.
        _enterDamagedStorageRecovery();
        return;
      }
      if (failure != null) {
        final recovery = SyncRecovery.fromFailure(failure, DateTime.now());
        try {
          await localStore.saveSyncRecovery(recovery);
        } catch (_) {
          // A failing store may refuse this write too. The device still
          // stops here; the record is written when a later pass stops.
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        _enterSyncRecovery(recovery);
        return;
      }
      // Background sync failure is a connection fact, not the outcome of
      // whatever the user last tapped. Writing it to the shared [error] made
      // unrelated screens report it as their own failure, so it goes to
      // [syncError] and the offline banner instead.
      syncError = _isTransientStorageError(err)
          ? l10n.syncErrorStorageBusy
          : describeError(err, l10n);
      _setConnectionStatus(ConnectionStatus.offline);
      notifyListeners();
      _scheduleCatchUpRetry(
        retryAfter: err is ApiException ? err.retryAfter : null,
      );
    } finally {
      // Review L1: a page that opened a sealed message and then threw or
      // returned early skipped its own clear; the pass clears it here.
      await _clearSealedResidue();
    }
  }

  /// Set once a stop recorded for an undecryptable message has been cleared
  /// for D54 (see [_runOwnedCatchUp]).
  static const _undecryptableRetrySetting = 'sync.d54_undecryptable_retried';

  /// A catch-up that failed for a reason that passes (no connection, a
  /// rate limit, a server error) is tried again with backoff, so the device
  /// does not stay behind until the next socket event or wake. A rate limit
  /// names when its window resets; waiting exactly that long, plus a second
  /// for clock rounding, keeps a late backoff step (up to a minute) from
  /// missing the reset by a few seconds and doubling the wait.
  void _scheduleCatchUpRetry({Duration? retryAfter}) {
    if (_disposed) return;
    _catchUpRetryTimer?.cancel();
    final delay = retryAfter != null
        ? retryAfter + const Duration(seconds: 1)
        : Duration(seconds: min(60, 2 << min(_catchUpRetryAttempt, 5)));
    _catchUpRetryAttempt++;
    _catchUpRetryTimer = Timer(delay, () {
      _catchUpRetryTimer = null;
      unawaited(_catchUpSyncEvents());
    });
  }

  void _cancelCatchUpRetry() {
    _catchUpRetryTimer?.cancel();
    _catchUpRetryTimer = null;
    _catchUpRetryAttempt = 0;
  }

  /// The failure to record as a durable recovery, or null when [err] is a
  /// connection problem that sync simply retries later.
  SyncEventFailure? _recoveryFailureFor(Object err) {
    if (err is SyncEventFailure) {
      return err.kind == SyncFailureKind.transient ||
              err.kind == SyncFailureKind.auth
          ? null
          : err;
    }
    if (err is ApiException &&
        (err.serverCode == 'device_recovery_required' ||
            err.serverCode == 'full_resync_required')) {
      return const SyncEventFailure(SyncFailureKind.cursorExpired);
    }
    if (_isDurableStorageError(err)) {
      return SyncEventFailure(
        SyncFailureKind.localStorage,
        damagedStorage: _isDamagedStorage(err),
      );
    }
    // Anything else happened outside one event's processing (a page or a
    // projection refresh failed) and is retried on the next wake. Event
    // processing failures arrive here already typed.
    return null;
  }

  void _enterSyncRecovery(SyncRecovery recovery) {
    syncRecovery = recovery;
    deviceRecoveryRequired = true;
    syncError = recovery.localizedMessage(l10n);
    _setConnectionStatus(ConnectionStatus.offline);
    notifyListeners();
  }

  // ---------------------------------------------------------------------
  // Per-conversation MLS failure isolation (C1 prerequisite 1)
  //
  // A failure that belongs to one conversation's event pauses that
  // conversation, not the device: the failure is recorded durably with the
  // event it stopped at, the global cursor moves past that conversation's
  // later crypto events without applying them, and every other
  // conversation keeps syncing. Nothing is dropped. A retry replays the
  // conversation's own stream (`GET /conversations/{id}/sync-events`) in
  // order up to the global cursor and lifts the pause. A failure that is
  // not about one conversation (storage, no crypto, an expired cursor, a
  // failed restore of the native handle, no way to fetch the event again)
  // still stops the device, as before.
  // ---------------------------------------------------------------------

  /// Whether [event] belongs to a paused conversation and would change its
  /// MLS state. Projection events (a refresh request) are not held back.
  bool _heldBackByPause(SyncEvent event) {
    final conversationId = event.conversationId;
    if (conversationId == null) return false;
    if (!conversationPauses.containsKey(conversationId)) return false;
    return _isCryptoSyncEvent(event.type) ||
        (!_knownProjectionEvent(event.type) && _failsClosedEvent(event.type));
  }

  /// Moves the global cursor past [event] of a paused conversation without
  /// applying it. The store refuses unless the pause is durable in the same
  /// step.
  Future<void> _skipPausedEvent(SyncEvent event, WakeRunContext? wake) async {
    await localStore.skipPausedConversationEvent(
      conversationId: event.conversationId!,
      eventId: event.id,
      expectedCursor: await localStore.loadSyncCursor(),
      checkCanCommit: wake?.checkCanCommit,
    );
  }

  /// The server id a sync event points at (an MLS message or an envelope),
  /// so a replay can tell that the event under an id changed. Not content.
  String? _failedRefOf(SyncEvent event) {
    final ref = event.type == 'mls.message.created'
        ? _mlsMessageIdFromPayload(event.payload)
        : _messageIdFromSyncEvent(event);
    return ref != null && ref.length <= 128 ? ref : null;
  }

  /// Pauses the conversation [failure] names, if that is safe. Returns
  /// false, and the caller stops the device as before, when:
  /// - the native handle no longer answers (every group would fail next),
  /// - the server cannot serve this event again from the conversation's own
  ///   stream (nothing may be passed over that cannot be fetched again),
  /// - the pause table is full.
  /// A connection problem while checking is rethrown: the event fails the
  /// same way on the next pass, which checks again.
  Future<bool> _pauseConversationAt(
    SyncEventFailure failure,
    Session current,
    ApiClient client,
    int ownerGeneration,
  ) async {
    final conversationId = failure.conversationId;
    final eventId = failure.eventId;
    if (conversationId == null || eventId == null) return false;
    final Object? mls = _mlsCrypto;
    if (mls is MlsDeviceHealthCryptoService &&
        !await mls.deviceHandleUsable()) {
      return false;
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return false;
    final SyncEvent? served;
    try {
      final page = await client.conversationSyncPage(
        current.token,
        conversationId,
        after: eventId - 1,
        limit: 1,
      );
      served = page.events.firstOrNull;
    } catch (err) {
      if (_isTransientSyncError(err) ||
          (err is ApiException && err.statusCode == 401)) {
        rethrow;
      }
      return false;
    }
    if (served == null ||
        served.id != eventId ||
        served.conversationId != conversationId ||
        (failure.eventType != null && served.type != failure.eventType) ||
        served.type.length > maxPausedEventTypeLength) {
      return false;
    }
    final ConversationPause pause;
    try {
      // Commits this device was not sent while its account was out of the
      // conversation lie below the cursor; the server serves them once the
      // account is back. The replay starts after the last MLS event applied
      // here, so they are applied first. Each is still checked by the group
      // itself. A message above it proves nothing: one that could not be
      // read for want of such a commit is marked as processed too.
      final applied = failure.kind == SyncFailureKind.mlsState &&
              served.type == 'mls.message.created'
          ? await localStore.lastAppliedMlsEvent(conversationId)
          : 0;
      pause = await localStore.pauseConversation(
        resumeAfter: applied > 0 ? applied : null,
        conversationId: conversationId,
        failedEventId: eventId,
        kind: failure.kind,
        failedEventType: served.type,
        failedRef: _failedRefOf(served),
      );
    } on ConversationPauseLimitReached {
      return false;
    }
    if (_syncOwnerActive(current, ownerGeneration)) {
      conversationPauses = <String, ConversationPause>{
        ...conversationPauses,
        conversationId: pause,
      };
      // Body-free: no conversation id, event or server text.
      developer.log(
        'sync_conversation_paused ${failure.kind.name}',
        name: 'veritra.sync',
      );
      notifyListeners();
    }
    return true;
  }

  /// Turns a global stop recorded for one conversation's event (before
  /// pauses existed) into that conversation's pause. False when it is not
  /// one, or when the pause is not safe (see [_pauseConversationAt]).
  Future<bool> _pauseStoredRecovery(
    SyncRecovery stored,
    Session current,
    ApiClient client,
    int ownerGeneration,
  ) async {
    final eventId = stored.eventId;
    if (eventId == null || stored.conversationId == null) return false;
    // The cursor never passed a stopped event.
    if (eventId <= await localStore.loadSyncCursor()) return false;
    final failure = SyncEventFailure(
      stored.kind,
      eventId: eventId,
      eventType: stored.eventType,
      conversationId: stored.conversationId,
    );
    if (!failurePausesConversation(failure)) return false;
    return _pauseConversationAt(failure, current, client, ownerGeneration);
  }

  /// Loads the durable pauses into [conversationPauses].
  Future<void> _loadConversationPauses(
    Session current,
    int ownerGeneration,
  ) async {
    final stored = await localStore.loadConversationPauses();
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    final loaded = <String, ConversationPause>{
      for (final pause in stored) pause.conversationId: pause,
    };
    var changed = loaded.length != conversationPauses.length;
    for (final entry in loaded.entries) {
      final known = conversationPauses[entry.key];
      if (known == null || known.generation != entry.value.generation) {
        changed = true;
      }
    }
    conversationPauses = loaded;
    if (changed) notifyListeners();
  }

  /// Forgets the pause of a conversation the user left. The server sends
  /// none of its events after the leave.
  Future<void> _dropConversationPause(String conversationId) async {
    _pauseReplayRequests.remove(conversationId);
    try {
      await localStore.clearConversationPause(conversationId);
    } catch (_) {
      // Left in place: it only holds back events the server no longer sends.
    }
    if (conversationPauses.containsKey(conversationId)) {
      conversationPauses = <String, ConversationPause>{
        for (final entry in conversationPauses.entries)
          if (entry.key != conversationId) entry.key: entry.value,
      };
      notifyListeners();
    }
  }

  /// Asks the next foreground pass to replay a paused conversation from the
  /// event it stopped at. Applies the same events in the same order; if the
  /// cause remains the conversation stays paused with the failure recorded
  /// again. Nothing is skipped.
  Future<void> retryConversationPause(String conversationId) async {
    final pause = conversationPauses[conversationId];
    if (pause == null || !pause.retryable) return;
    _pauseReplayRequests.add(conversationId);
    await _catchUpSyncEvents();
  }

  /// Queues for replay in this pass every held C4 commit whose backoff has
  /// run out ([ConversationPause.heldRetryDue]) and every new pause that may
  /// only lack withheld commits ([ConversationPause.catchesUp]). Other pauses
  /// replay only on an explicit retry.
  void _queueDuePauses() {
    final now = DateTime.now().toUtc();
    for (final pause in conversationPauses.values) {
      if (pause.heldRetryDue(now) ||
          (pause.catchesUp &&
              conversations.any((c) => c.id == pause.conversationId))) {
        _pauseReplayRequests.add(pause.conversationId);
      }
    }
  }

  Future<void> _replayRequestedPauses(
    Session current,
    ApiClient client,
    int ownerGeneration,
  ) async {
    while (_pauseReplayRequests.isNotEmpty) {
      final conversationId = _pauseReplayRequests.first;
      _pauseReplayRequests.remove(conversationId);
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      try {
        await _replayPausedConversation(
          conversationId,
          current,
          client,
          ownerGeneration,
        );
      } catch (err) {
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        if (!_replayFailureIsLocal(err)) rethrow;
        // One conversation's route must not keep the others from syncing.
        developer.log('sync_conversation_replay_failed', name: 'veritra.sync');
        if (!_connectionMayReturn(err)) {
          await _recordReplayAttempt(conversationId);
        }
      }
    }
  }

  /// Whether a failed replay concerns its conversation alone: the server's
  /// answers about it, or the way to them. A refused token and this device's
  /// own store or crypto state concern the whole pass.
  static bool _replayFailureIsLocal(Object err) => switch (err) {
        ApiException(:final statusCode) => statusCode != 401,
        SyncEventFailure(:final kind) => kind == SyncFailureKind.transient,
        _ConversationStreamInvalid() ||
        ApiResponseException() ||
        ApiResponseTooLargeException() ||
        SocketException() ||
        TimeoutException() ||
        HttpException() ||
        HandshakeException() =>
          true,
        _ => false,
      };

  /// Whether [err] says that the server was not reached or not ready. Such
  /// an attempt is not counted, so the next pass may try again by itself.
  static bool _connectionMayReturn(Object err) => switch (err) {
        ApiException(:final statusCode) =>
          const {408, 429, 502, 503, 504}.contains(statusCode),
        SyncEventFailure() ||
        SocketException() ||
        TimeoutException() ||
        HttpException() ||
        HandshakeException() =>
          true,
        _ => false,
      };

  /// Counts a replay that failed before it reached an event: sync no longer
  /// starts it by itself, and the person may.
  Future<void> _recordReplayAttempt(String conversationId) async {
    final pause = await localStore.loadConversationPause(conversationId);
    if (pause == null || !pause.retryable) return;
    await _recordPauseAgain(pause);
  }

  /// Records [pause] once more, with a higher generation.
  Future<ConversationPause> _recordPauseAgain(
    ConversationPause pause, {
    SyncFailureKind? kind,
  }) async {
    final next = await localStore.pauseConversation(
      conversationId: pause.conversationId,
      failedEventId: max(pause.failedEventId, pause.resumeAfter + 1),
      kind: kind ?? pause.kind,
      failedEventType: pause.failedEventType,
      failedRef: pause.failedRef,
    );
    conversationPauses = <String, ConversationPause>{
      ...conversationPauses,
      pause.conversationId: next,
    };
    notifyListeners();
    return next;
  }

  /// Marks a conversation whose stream the server no longer keeps: it stays
  /// paused and only leaving it is offered.
  Future<void> _pauseExpired(String conversationId) async {
    final latest = await localStore.loadConversationPause(conversationId);
    if (latest == null) return;
    await _recordPauseAgain(latest, kind: SyncFailureKind.cursorExpired);
  }

  /// How many pruned events one replay goes on from before it tries the
  /// failed event alone. An honest server names one, or a few while a large
  /// prune is running, which deletes in batches.
  static const int _replayJumpLimit = 8;

  /// Applies a paused conversation's events in order, from the one above
  /// what was already replayed up to the global cursor, then lifts the
  /// pause. Events above the global cursor are left to the global stream,
  /// which reaches them next. Runs inside the sync owner's pass, before it
  /// reads the global stream, under the same lease and crypto queue. Only
  /// an explicit retry runs it: a failing event is never retried on every
  /// pass.
  Future<void> _replayPausedConversation(
    String conversationId,
    Session current,
    ApiClient client,
    int ownerGeneration,
  ) async {
    final pause = await localStore.loadConversationPause(conversationId);
    if (pause == null || !pause.retryable) return;
    final through = await localStore.loadSyncCursor();
    var after = pause.resumeAfter;
    var jumps = 0;
    final received = <ReceivedMessageEnvelope>[];
    const pageSize = 200;
    try {
      while (true) {
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        final ConversationSyncPage syncPage;
        try {
          syncPage = await client.conversationSyncPage(
            current.token,
            conversationId,
            after: after,
            limit: pageSize,
          );
        } on ApiException catch (err) {
          if (err.statusCode == 403) {
            // No longer a member: the leave or removal settles the rest, and
            // the pause stays until the group is dropped.
            return;
          }
          if (err.statusCode == 409 &&
              err.serverCode == 'conversation_recovery_required') {
            // Something below the event that failed is no longer kept. The
            // event itself may be, and it is what the pause is about. The
            // server names the last pruned event; for one that does not,
            // the last event processed here is tried before the failed one.
            // Each such answer may name a later event, so a server could keep
            // this going one event at a time: after a few, only the failed
            // event is left to try. Where to go on from is not stored, and
            // this counts as no failure: a first catch-up cut off here is
            // started again by sync, and is told again.
            final last = pause.failedEventId - 1;
            if (after < last) {
              final next = ++jumps > _replayJumpLimit
                  ? last
                  : err.intField('pruned_through') ??
                      await localStore.lastAppliedCryptoEvent(conversationId);
              after = next > after && next < last ? next : last;
              continue;
            }
            await _pauseExpired(conversationId);
            return;
          }
          rethrow;
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        final events = syncPage.events;
        final pageStart = after;
        var last = after;
        for (final event in events) {
          if (event.id <= last || event.conversationId != conversationId) {
            throw const _ConversationStreamInvalid('not in order');
          }
          last = event.id;
        }
        final due = events.where((event) => event.id <= through).toList();
        final repair = _SyncPageRepair(
          client: client,
          token: current.token,
          events: due,
          processed: localStore.hasProcessedMlsMessage,
        );
        for (final event in due) {
          if (!_syncOwnerActive(current, ownerGeneration)) return;
          if (event.id == pause.failedEventId &&
              _replayEventChanged(pause, event)) {
            // The server now serves another event under the id that
            // failed. The original failure stays recorded; replacing it
            // needs a reviewed repair path, not a silent retry.
            developer.log(
              'sync_conversation_replay_event_changed',
              name: 'veritra.sync',
            );
            return;
          }
          final isCrypto = _isCryptoSyncEvent(event.type);
          final unknownCrypto = !isCrypto &&
              !_knownProjectionEvent(event.type) &&
              _failsClosedEvent(event.type);
          if ((!isCrypto && !unknownCrypto) ||
              await localStore.hasAppliedSyncEvent(event.id)) {
            // A projection event, or one from before the failure that this
            // device processed: the global stream already handled it.
            after = event.id;
            continue;
          }
          try {
            if (unknownCrypto) {
              throw SyncEventFailure(
                SyncFailureKind.unsupportedEvent,
                eventId: event.id,
                eventType: event.type,
                conversationId: conversationId,
              );
            }
            final envelope = await _processCryptoSyncEvent(
              event,
              repair,
              wake: null,
              client: client,
            );
            if (envelope != null) {
              received.add(envelope);
              if (received.length >= _receivedBatchLimit) {
                await _publishReceived(received, current, ownerGeneration);
              }
            }
          } catch (err) {
            if (err is! SyncEventFailure ||
                !failurePausesConversation(err) ||
                !await _pauseConversationAt(
                  err,
                  current,
                  client,
                  ownerGeneration,
                )) {
              rethrow;
            }
            // Paused again, at this event. Whatever applied before it
            // stays applied and moved the resume point with it.
            return;
          }
          after = event.id;
        }
        // A short page is not the end: the client halves the page size when a
        // reply is over the response limit, and a server may send short
        // pages. The stream ends at an empty page, or at an event the global
        // stream has not reached yet.
        if (due.length < events.length) break;
        if (syncPage.truncated) {
          // The server's scan budget ended this page early, so an empty or
          // short page is not the end. Everything it scanned is applied or
          // hidden from this device for good (D92), so the next page starts
          // at the scan position. It must move forward, or the stream would
          // be asked for the same page again.
          final scanned = syncPage.scannedThrough;
          if (scanned == null || scanned <= pageStart) {
            throw const _ConversationStreamInvalid('scan did not advance');
          }
          after = max(after, scanned);
          if (after >= through) break;
          continue;
        }
        if (events.isEmpty) break;
      }
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      final cleared = await localStore.clearConversationPause(
        conversationId,
        generation: pause.generation,
      );
      if (cleared && _syncOwnerActive(current, ownerGeneration)) {
        conversationPauses = <String, ConversationPause>{
          for (final entry in conversationPauses.entries)
            if (entry.key != conversationId) entry.key: entry.value,
        };
        // Membership may have moved on while the conversation was paused.
        _mlsReconcileRequested = true;
        notifyListeners();
      }
    } finally {
      try {
        await _publishReceived(received, current, ownerGeneration);
      } catch (_) {
        // Shown by the next pass, like any committed envelope.
      }
      await _clearSealedResidue();
    }
  }

  /// Set when a sync pass opened a sealed message; [_clearSealedResidue]
  /// then checkpoints the database log once for the page.
  bool _sealedResiduePending = false;

  /// Whether this AppState has read [sealedResidueSetting] yet.
  bool _sealedResidueLoaded = false;

  /// Review L1: the durable copy of [_sealedResiduePending], `1` from just
  /// before a sealed open until a checkpoint succeeded. One left at `1` by
  /// a killed app is cleared on the next start's first sync pass.
  static const String sealedResidueSetting = 'l2.sealed_residue_pending';

  /// Records, durably and before the open, that a sealed message is about
  /// to be opened. Written once until the next successful checkpoint.
  Future<void> _markSealedResidue() async {
    if (_sealedResiduePending) return;
    await localStore.saveSetting(sealedResidueSetting, '1');
    _sealedResiduePending = true;
  }

  /// L2-3 (`docs/crypto.md`, "Franking a sealed message", residue): the
  /// MLS state from before a sealed message could decrypt it again, and an
  /// old copy of it can sit in write-ahead log frames after the new state
  /// is committed. Once per sync page that opened a sealed message the log
  /// is checkpointed and truncated, and once more when a sync pass ends
  /// for any reason (a page that threw or returned early included). A flag
  /// a killed app left is honoured on the next start. A checkpoint that
  /// could not truncate (a reader held the log) stays due. Best effort,
  /// never fails the pass.
  Future<void> _clearSealedResidue() async {
    try {
      if (!_sealedResidueLoaded) {
        _sealedResidueLoaded = true;
        if (await localStore.loadSetting(sealedResidueSetting) == '1') {
          _sealedResiduePending = true;
        }
      }
      if (!_sealedResiduePending) return;
      _sealedResiduePending = false;
      if (await localStore.checkpointSealedResidue()) {
        await localStore.saveSetting(sealedResidueSetting, '0');
      } else {
        _sealedResiduePending = true;
      }
    } catch (_) {
      // Still due: the setting says so until a checkpoint succeeds.
    }
  }

  /// Whether the server's event at the id that failed is not the one that
  /// failed (another type, or another message it points at).
  bool _replayEventChanged(ConversationPause pause, SyncEvent event) {
    final type = pause.failedEventType;
    if (type != null && event.type != type) return true;
    final ref = _failedRefOf(event);
    return pause.failedRef != null && ref != null && ref != pause.failedRef;
  }

  /// Clears the recovery record and applies the stopped event once more. If
  /// the cause remains, the same record comes back; nothing is skipped.
  Future<void> retrySyncRecovery() async {
    final recovery = syncRecovery ?? await localStore.loadSyncRecovery();
    if (recovery == null ||
        !recovery.choices.contains(SyncRecoveryChoice.retry)) {
      return;
    }
    await localStore.saveSyncRecovery(null);
    syncRecovery = null;
    deviceRecoveryRequired = false;
    syncError = null;
    _setConnectionStatus(ConnectionStatus.connecting);
    notifyListeners();
    await _catchUpSyncEvents();
  }

  /// The record-limit recovery (D70 S4): leaves the conversation whose
  /// group outgrew its cap, then applies events again. The server sends
  /// none of its events after the leave, so the stopped one is not skipped
  /// on this device's word. The UI must get explicit confirmation first.
  /// Returns whether the conversation was left.
  Future<bool> leaveConversationAfterSyncRecovery({
    required bool confirmed,
  }) async {
    if (!confirmed) {
      throw ArgumentError.value(
        confirmed,
        'confirmed',
        'leaving a conversation needs confirmation',
      );
    }
    final recovery = syncRecovery;
    final conversationId = recovery?.conversationId;
    if (recovery == null ||
        conversationId == null ||
        !recovery.choices.contains(SyncRecoveryChoice.leaveConversation)) {
      return false;
    }
    if (!await leaveConversation(conversationId)) return false;
    // Cleared only if still the same stop: the dialog may have stayed open
    // meanwhile.
    final stored = await localStore.loadSyncRecovery();
    if (stored != null &&
        (stored.kind != recovery.kind || stored.eventId != recovery.eventId)) {
      return true;
    }
    await localStore.saveSyncRecovery(null);
    syncRecovery = null;
    deviceRecoveryRequired = false;
    syncError = null;
    _setConnectionStatus(ConnectionStatus.connecting);
    notifyListeners();
    await _catchUpSyncEvents();
    return true;
  }

  /// The destructive recovery: signs out and removes this device's identity,
  /// encryption state and local history, so it can be linked again from
  /// another device. The UI must get explicit confirmation first.
  Future<void> relinkAfterSyncRecovery({required bool confirmed}) async {
    if (!confirmed) {
      throw ArgumentError.value(
        confirmed,
        'confirmed',
        'relinking deletes local history and needs confirmation',
      );
    }
    final requested = session;
    await _run(() async {
      // The confirmation dialog may have stayed open while recovery ended,
      // changed kind or the session changed (C-f4bf51f0c756): relinking
      // deletes local data, so it runs only while the same session is
      // still stopped at a failure that offers it.
      final recovery = syncRecovery;
      if (requested == null ||
          !identical(session, requested) ||
          recovery == null ||
          !recovery.choices.contains(SyncRecoveryChoice.relink)) {
        return;
      }
      final current = session;
      final client = api;
      await _stopPush(current, client);
      final detached = await _clearLocalSession(keepApiOpen: true);
      await _revokeAndClose(current, detached);
    });
  }

  /// SQLite codes that pass by themselves: BUSY, LOCKED, NOMEM, IOERR, FULL.
  static const _transientSqliteCodes = <int>{5, 6, 7, 10, 13};

  /// Errno values (and Windows codes) that pass: no space, I/O error, busy,
  /// out of memory or handles, quota.
  static const _transientFileErrors = <int>{5, 11, 12, 16, 24, 28, 122, 112};

  static bool _isTransientStorageError(Object err) {
    final code = localStorageErrorCode(err);
    if (code != null) return _transientSqliteCodes.contains(code);
    if (err is FileSystemException) {
      return _transientFileErrors.contains(err.osError?.errorCode);
    }
    return false;
  }

  /// SQLite CORRUPT (11) or NOTADB (26): the database file is damaged.
  static bool _isDamagedStorage(Object err) {
    final code = localStorageErrorCode(err);
    return code == 11 || code == 26;
  }

  /// Sync found the local database damaged while the app ran. The session
  /// is put down in memory; the only store call is a best-effort release of
  /// the sync lease, whose failure is ignored. The app then shows the
  /// recovery screen a failed restore shows. Retry restores the session
  /// from the same open database handle (the store keeps it cached), so it
  /// helps only if the damage does not touch what a restore reads; the
  /// confirmed reset moves the database aside (C-d0ba626ecdd7). This runs
  /// inside the sync owner's own pass, so the owner is disposed, never
  /// drained.
  void _enterDamagedStorageRecovery() {
    _sessionGeneration++;
    _stopProfiles();
    _removalHolds.clear();
    _removalHoldsLoaded = null;
    _removalHoldsSettled();
    _syncStartFailed = null;
    final owner = _syncOwner;
    _syncOwner = null;
    owner?.dispose();
    final lease = _syncLease;
    _syncLease = null;
    if (lease != null) {
      unawaited(localStore.releaseSyncLease(lease).catchError((Object _) {}));
    }
    final mls = _mlsCrypto;
    if (mls != null) unawaited(mls.dispose().catchError((Object _) {}));
    final subscription = _syncSubscription;
    _syncSubscription = null;
    if (subscription != null) {
      unawaited(subscription.cancel().catchError((Object _) {}));
    }
    final previousSync = sync;
    sync = null;
    if (previousSync != null) {
      unawaited(previousSync.dispose().catchError((Object _) {}));
    }
    _wakeRun?.cancel();
    api?.close();
    api = null;
    session = null;
    _resetSessionMemory();
    localStoreFailure = null;
    _localDataDamaged = true;
    lifecycle = SessionLifecycle.recoveryRequired;
    recoveryMessage = l10n.recoveryStorageDamaged;
    notifyListeners();
  }

  /// A local storage failure that will not pass by itself: another SQLite
  /// code (constraint, corrupt, not a database...) or a file error that is
  /// not a transient one.
  static bool _isDurableStorageError(Object err) =>
      (localStorageErrorCode(err) != null || err is FileSystemException) &&
      !_isTransientStorageError(err);

  static bool _isTransientSyncError(Object err) {
    if (err is LocalNoticeCapacityException) return true;
    if (err is CryptoOperationCancelled || err is WakeWorkCancelled)
      return true;
    if (err is ApiException) {
      return err.statusCode == 408 ||
          err.statusCode == 429 ||
          err.statusCode >= 500;
    }
    // A failed local commit that can pass (busy, full, I/O) rolled back with
    // the ratchet, so a retry is safe (P1). Other storage errors are durable.
    if (_isTransientStorageError(err)) return true;
    return err is SocketException ||
        err is TimeoutException ||
        err is HttpException ||
        err is HandshakeException;
  }

  /// The server's `device.member_linked` notice (D96): IDs only, sent to the
  /// account that holds a group's coordinator device.
  static bool _isMemberLinkedNotice(String type) =>
      type == 'device.member_linked';

  bool _isCryptoSyncEvent(String type) =>
      type == 'mls.message.created' ||
      type.startsWith('message.envelope.') ||
      type == sealedMessageEventType ||
      type == 'call.signaling' ||
      type == 'call.state';

  /// Unknown events in these namespaces may carry or gate ciphertext, so sync
  /// stops at them (I33, P5). Any other unknown type is skipped.
  static bool _failsClosedEvent(String type) =>
      type.startsWith('mls.') ||
      type.startsWith('message.') ||
      type.startsWith('call.');

  bool _knownProjectionEvent(String type) =>
      type.startsWith('device.') ||
      type.startsWith('conversation.') ||
      type.startsWith('membership.') ||
      type == 'retention.updated' ||
      type.startsWith('reaction.') ||
      type == 'read_receipt.updated' ||
      type == 'mls.revocation.pending' ||
      type == 'mls.revocation.completed' ||
      type == 'device_list.updated' ||
      type == 'info.updated';

  /// Refreshes what a run of projection events asks for, once per kind: a
  /// burst of device or membership events costs one device-list and one
  /// conversation-list request, not one per event. Devices are read before
  /// conversations, as for a single event, and the open chat is reloaded
  /// only when an event in the run names it.
  Future<void> _refreshProjectionForSyncEvents(List<SyncEvent> events) async {
    var devices = false;
    var recoveryStatus = false;
    var conversationList = false;
    final revokedAccounts = <String>{};
    var selectedMessages = false;
    final receipts = <String>{};
    final moves = <_ChannelMove>[];
    for (final event in events) {
      final type = event.type;
      _profileSyncEvent(event);
      if (type == channelMovedEventType) {
        // C3 conversion: ids only. Handled after the conversation list is
        // read again, so the new home is known.
        if (_channelMoveOf(event.payload) case final move?) moves.add(move);
      }
      if (_isMemberLinkedNotice(type)) {
        // A co-member linked a device and this device may coordinate the
        // group change: run the membership pass now instead of waiting for
        // the fallback. IDs only; nothing local changed, so no refresh.
        _mlsReconcileRequested = true;
        continue;
      }
      if (type == 'info.updated') {
        // C3: an info record changed; fetch and judge it. IDs only.
        unawaited(refreshCommunityInfo());
        continue;
      }
      if (type.startsWith('device.') ||
          type.startsWith('membership.') ||
          type.startsWith('conversation.')) {
        _mlsReconcileRequested = true;
      }
      if (type.startsWith('device.')) {
        devices = true;
        conversationList = true;
      } else if (type.startsWith('conversation.') ||
          type.startsWith('membership.') ||
          type == 'retention.updated') {
        if (event.conversationId != null) {
          membersByConversation = Map.of(membersByConversation)
            ..remove(event.conversationId);
        } else if (type.startsWith('membership.')) {
          membersByConversation = {};
        }
        if (type == 'conversation.posting_policy.updated' &&
            event.payload is Map) {
          try {
            final updated = Conversation.fromJson(
              Map<String, Object?>.from(event.payload as Map),
            );
            conversations = <Conversation>[
              for (final c in conversations)
                if (c.id == updated.id)
                  c.copyWith(postingRestricted: updated.postingRestricted)
                else
                  c,
            ];
          } catch (_) {}
        }
        conversationList = true;
      } else if (type.startsWith('reaction.') ||
          type == 'read_receipt.updated') {
        if (event.conversationId == selectedConversationId) {
          selectedMessages = true;
          if (type == 'read_receipt.updated' && event.conversationId != null) {
            receipts.add(event.conversationId!);
          }
        }
      } else if (type == 'device_list.updated') {
        _noteDeviceListUpdated();
      } else if (type.startsWith('account.')) {
        if (_noteAccountSyncEvent(event)) recoveryStatus = true;
      } else if (type == 'mls.revocation.pending') {
        if (_revokedAccountOf(event) case final account?) {
          revokedAccounts.add(account);
        }
      } else if (type != 'mls.revocation.completed' &&
          _failsClosedEvent(type)) {
        throw SyncEventFailure(
          SyncFailureKind.unsupportedEvent,
          eventId: event.id,
          eventType: type,
        );
      }
    }
    if (devices) await _refreshDevices();
    await _refreshRevokedLists(revokedAccounts);
    if (recoveryStatus) await refreshRecoveryKeyStatus();
    if (conversationList) {
      await _refreshConversations(notify: false, persist: false);
      // Projection refreshes are batched: reload invalidated rosters once
      // after the batch, so profile rotation need not wait for the daily check.
      await _profileLoadRosters();
    }
    await _followChannelMoves(moves);
    if (moves.isNotEmpty) unawaited(refreshCommunities());
    if (selectedMessages) {
      await refreshSelectedMessages(notify: false, persist: false);
    }
    for (final conversationId in receipts) {
      unawaited(refreshReceipts(conversationId));
    }
  }

  static _ChannelMove? _channelMoveOf(Object? payload) {
    if (payload is! Map) return null;
    final channel = payload['channel_id'];
    final from = payload['from_conversation_id'];
    final to = payload['to_conversation_id'];
    final access = payload['access_mode'];
    final movedBy = payload['moved_by'];
    if (channel is! String ||
        from is! String ||
        to is! String ||
        access is! String ||
        from == to ||
        channel.isEmpty ||
        !const <String>{'private', 'open', 'announcement'}.contains(access)) {
      return null;
    }
    return (
      channel: channel,
      from: from,
      to: to,
      access: access,
      movedBy: movedBy is String ? movedBy : null,
    );
  }

  /// Review M-A: the channel [move] names, as this device knows it, when
  /// the move fits what this device knows; null when it does not, and the
  /// event is ignored. The server is not trusted to say which rows move
  /// where: a move is followed only for a known routed channel of a
  /// community with a shared conversation, between that shared
  /// conversation and the channel's own private one, in the direction its
  /// kind allows. The channel's local conversation is [move]'s `from`, or
  /// already its `to` (the channel list can be read again before a
  /// catch-up reaches the event: both run at once when sync starts).
  Channel? _channelMoveFits(_ChannelMove move) {
    final channel = channelsByCommunity.values
        .expand((list) => list)
        .where((c) => c.id == move.channel)
        .firstOrNull;
    if (channel == null) return null;
    final shared = communities
        .where((c) => c.id == channel.communityId)
        .firstOrNull
        ?.sharedConversationId;
    if (shared == null) return null;
    final current = channel.conversationId;
    final before = current == move.from;
    if (!before && current != move.to) return null;
    final private = move.private ? move.to : move.from;
    if ((move.private ? move.from : move.to) != shared) return null;
    return _mayBePrivateHomeOf(channel, private) ? channel : null;
  }

  /// Whether [conversationId] may be [channel]'s own private conversation:
  /// no community's shared conversation, no other channel's, and, when
  /// this device lists it, a channel conversation of the same community
  /// that names no other channel. One it does not list is a new home this
  /// device is not yet a member of.
  bool _mayBePrivateHomeOf(Channel channel, String conversationId) {
    if (communities.any((c) => c.sharedConversationId == conversationId)) {
      return false;
    }
    for (final c in channelsByCommunity.values.expand((list) => list)) {
      if (c.id != channel.id && c.conversationId == conversationId) {
        return false;
      }
    }
    final known =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    return known == null ||
        (known.kind == 'community_channel' &&
            known.communityId == channel.communityId &&
            (known.channelId == null || known.channelId == channel.id));
  }

  /// C3 conversion: [move] happened on the server. This device's rows of
  /// the channel follow it (earlier posts carry over, owner answer
  /// 2026-11-12), also before this device is a member of the new home: a
  /// member of the open channel added to the private one later finds them
  /// there, and C7 then counts it as holding them (it holds the old
  /// group). C7 notes the move, so a `move` record's wrap can open the old
  /// posts for a member who never held them.
  Future<bool> _followChannelMove(_ChannelMove move) async {
    final channel = _channelMoveFits(move);
    if (channel == null) return false;
    final before = channel.conversationId == move.from;
    if (before) {
      // The channel's new home, until the channel list is read again: a
      // second move of the same channel in this run starts from it.
      final next = Channel(
        id: channel.id,
        communityId: channel.communityId,
        name: channel.name,
        kind: move.private ? 'private' : move.access,
        conversationId: move.to,
        layoutGeneration: channel.layoutGeneration,
      );
      channelsByCommunity = <String, List<Channel>>{
        ...channelsByCommunity,
        channel.communityId: <Channel>[
          for (final c
              in channelsByCommunity[channel.communityId] ?? const <Channel>[])
            c.id == channel.id ? next : c,
        ],
      };
    }
    // Rows move out of the channel's home as this device knows it, or out
    // of a conversation it lists; not out of one it does not (a channel
    // list read again names only where the channel is now).
    if (before || conversations.any((c) => c.id == move.from)) {
      await localStore.moveChannelRows(
        fromConversationId: move.from,
        fromChannelId: move.private ? move.channel : null,
        toConversationId: move.to,
        toChannelId: move.private ? null : move.channel,
      );
    }
    _history.remove(move.from);
    _history.remove(move.to);
    await _c7?.c7NoteMove(
      channelId: move.channel,
      fromConversationId: move.from,
      toConversationId: move.to,
      own: false,
    );
    return true;
  }

  /// The ticked readers the last open-to-private conversion could not add
  /// (the server refused them); empty when every add went through.
  List<String> channelConversionNotAdded = const <String>[];

  /// Whether a reconcile of [conversationId] is asked for at once.
  @visibleForTesting
  bool mlsReconcileNowForTesting(String conversationId) =>
      _mlsReconcileNow.contains(conversationId);

  /// The handling of one `conversation.channel_moved` event's [payload].
  @visibleForTesting
  Future<void> channelMovedForTesting(Object? payload) =>
      channelMovesForTesting(<Object?>[payload]);

  /// The handling of a run of `conversation.channel_moved` events.
  @visibleForTesting
  Future<void> channelMovesForTesting(List<Object?> payloads) =>
      _followChannelMoves(<_ChannelMove>[
        for (final payload in payloads)
          if (_channelMoveOf(payload) case final move?) move,
      ]);

  /// Follows [moves] in order. A move this account made from this device
  /// whose answer never came (review L-6) is finished after the run, as
  /// the conversion would have: the request again (the server answers
  /// a replay with the same move) and everything after it.
  Future<void> _followChannelMoves(List<_ChannelMove> moves) async {
    final last = <String, _ChannelMove>{};
    for (final move in moves) {
      if (await _followChannelMove(move)) last[move.channel] = move;
    }
    for (final MapEntry(key: channel, value: move) in last.entries) {
      unawaited(_finishOwnConversion(channel, move));
    }
  }

  /// The conversions this device asked for whose answer it has not seen,
  /// by channel: what [convertChannel] needs to ask again. Persisted
  /// before the request, so a restart still finishes one; a device of
  /// the same account that did not ask holds none, and never sets up the
  /// new group a second time or owes its record.
  static const String _pendingConversionsSetting = 'c3.pending_conversions';

  /// The channels a [convertChannel] is running for, and those of them an
  /// own move event named meanwhile (finished after a lost answer).
  final Set<String> _converting = <String>{};
  final Set<String> _convertedMeanwhile = <String>{};

  Future<Map<String, Object?>> _pendingConversions() async {
    try {
      final raw = await localStore.loadSetting(_pendingConversionsSetting);
      if (raw == null) return <String, Object?>{};
      final decoded = jsonDecode(raw);
      if (decoded is Map) return Map<String, Object?>.from(decoded);
    } catch (_) {}
    return <String, Object?>{};
  }

  Future<void> _savePendingConversion(String channelId, Object? entry) async {
    final all = await _pendingConversions();
    if (entry == null) {
      if (all.remove(channelId) == null) return;
    } else {
      all[channelId] = entry;
    }
    await localStore.saveSetting(_pendingConversionsSetting, jsonEncode(all));
  }

  /// The conversion of [channelId] pending here, when [move] is it.
  Future<
      ({
        Channel channel,
        bool toPrivate,
        List<String> members,
        String requestId
      })?> _pendingConversionOf(String channelId, _ChannelMove move) async {
    final entry = (await _pendingConversions())[channelId];
    if (entry is! Map) return null;
    final community = entry['community_id'];
    final from = entry['from'];
    final kind = entry['kind'];
    final layout = entry['layout_generation'];
    final toPrivate = entry['to_private'];
    final members = entry['members'];
    final requestId = entry['request_id'];
    if (community is! String ||
        from is! String ||
        kind is! String ||
        layout is! int ||
        toPrivate is! bool ||
        members is! List ||
        requestId is! String ||
        // A move that fits starts in the shared conversation exactly when
        // it makes the channel private: the same start is the same move.
        from != move.from) {
      return null;
    }
    return (
      channel: Channel(
        id: channelId,
        communityId: community,
        name: '',
        kind: kind,
        conversationId: from,
        layoutGeneration: layout,
      ),
      toPrivate: toPrivate,
      members: <String>[
        for (final member in members)
          if (member is String) member,
      ],
      requestId: requestId,
    );
  }

  /// The request id of the conversion of [channelId] from [from] in the
  /// direction [toPrivate] pending here, or null. Asking again for the same
  /// conversion (a re-tap after a lost answer) reuses it, so the server
  /// answers the move it already made instead of refusing a second one.
  Future<String?> _pendingConversionRequestId(
    String channelId,
    String from,
    bool toPrivate,
  ) async {
    final entry = (await _pendingConversions())[channelId];
    if (entry is! Map) return null;
    final requestId = entry['request_id'];
    if (entry['from'] != from ||
        entry['to_private'] != toPrivate ||
        requestId is! String) {
      return null;
    }
    return requestId;
  }

  /// After [move], the last of [channelId] followed in a run: finishes
  /// the conversion pending here when [move] is it and this account made
  /// it, and otherwise forgets one pending (the channel moved on: asked
  /// again, the server would move it once more, or answer another
  /// device's move of this account as this one's).
  Future<void> _finishOwnConversion(String channelId, _ChannelMove move) async {
    final account = session?.accountId;
    final own = account != null && move.movedBy == account;
    if (_converting.contains(channelId)) {
      if (own) _convertedMeanwhile.add(channelId);
      return;
    }
    final pending = await _pendingConversionOf(channelId, move);
    if (_converting.contains(channelId)) return;
    if (pending == null || !own) {
      await _savePendingConversion(channelId, null);
      return;
    }
    await convertChannel(
      pending.channel,
      toPrivate: pending.toPrivate,
      members: pending.members,
      requestId: pending.requestId,
    );
  }

  /// The readers of an open [channel] other than this account: the
  /// server's roster of the shared conversation it posts to. The
  /// conversion screen lists them, all ticked (owner answer 2026-11-12,
  /// "Admin picks during switch").
  Future<List<ConversationMember>> channelReaders(Channel channel) async {
    final current = session;
    final client = api;
    final conversationId = channel.conversationId;
    if (current == null || client == null || conversationId == null) {
      return const <ConversationMember>[];
    }
    final members = await client.conversationMembers(
      current.token,
      conversationId,
    );
    return <ConversationMember>[
      for (final member in members)
        if (member.accountId != current.accountId) member,
    ];
  }

  /// Whether [channel] can be converted here: a routed channel of a
  /// community with the shared layout, and an owner or admin (the server
  /// checks every move).
  ///
  /// A private channel only by a member of it (review L-6): its earlier
  /// posts open for the shared group through the `move` record, which
  /// only a device in the private group can send.
  bool mayConvertChannel(Channel channel) {
    if (!channel.isRouted) return false;
    if (channel.kind == 'private' && !_inConversation(channel.conversationId)) {
      return false;
    }
    final community =
        communities.where((c) => c.id == channel.communityId).firstOrNull;
    return community?.sharedConversationId != null &&
        canCreateChannel(channel.communityId);
  }

  bool _inConversation(String? conversationId) =>
      conversationId != null &&
      conversations.any((c) => c.id == conversationId);

  /// C3 conversion: turns [channel] private ([toPrivate]) or a private one
  /// open. Owners and admins only; the server re-routes it. Earlier posts
  /// carry over (rows here; the `move` record's wrap for members who never
  /// held them), and the name and topic are published again in the new
  /// home: a private channel under a key of its own, an open one under the
  /// community's. A private-to-open conversion is confirmed in the UI
  /// first (`confirmChannelConversion`).
  ///
  /// Open to private: [members] are the readers the admin left ticked
  /// (owner answer 2026-11-12, "Admin picks during switch"). Each is added
  /// to the new private channel through the add-member route as part of
  /// the conversion, once the channel has moved here, and their devices
  /// join in the one commit reconcile stages for all of them; the `move`
  /// record, with the earlier posts, goes out in that commit's epoch, so
  /// they all receive it. No one else is added. An add the server refuses
  /// leaves the channel converted: the other ticked readers are still
  /// added, and the refused ones are listed in [channelConversionNotAdded]
  /// (the conversion screen names them) with the error.
  ///
  /// [requestId] names this conversion to the server, which answers a
  /// repeat as the same move only under the same id, so another device of
  /// this account never adopts it (review L-6 residual). It is kept with
  /// the pending conversion; when null, a pending conversion of the same
  /// channel and direction lends its id, else a new one is made.
  Future<bool> convertChannel(
    Channel channel, {
    required bool toPrivate,
    List<String> members = const <String>[],
    String? requestId,
  }) async {
    final name = channelDisplayName(channel);
    final topic = channelTopic(channel) ?? '';
    final from = channel.conversationId;
    final adds = <String>{
      if (toPrivate)
        for (final member in members)
          if (member != session?.accountId) member,
    };
    Channel? moved;
    Object? addFailure;
    final notAdded = <String>[];
    channelConversionNotAdded = const <String>[];
    if (!_converting.add(channel.id)) return false;
    // Review L-6: kept for an answer that may still come as an event; any
    // other end of this conversion forgets it.
    var keepPending = false;
    String? sentRequest;
    await _run(() async {
      final current = session;
      final client = api;
      if (current == null || client == null) return;
      if (from == null || (channel.kind == 'private') == toPrivate) {
        throw StateError('this channel cannot be converted that way');
      }
      if (!toPrivate && !_inConversation(from)) {
        throw StateError('only a member of a private channel opens it');
      }
      // Checked before the move, so a conversion never strands the
      // channel with nobody added.
      if (adds.isNotEmpty && !membershipChangesAvailable) {
        throw StateError('adding members is not available in this build');
      }
      final request = requestId ??
          await _pendingConversionRequestId(channel.id, from, toPrivate) ??
          _randomHexId();
      sentRequest = request;
      await _savePendingConversion(channel.id, <String, Object?>{
        'community_id': channel.communityId,
        'from': from,
        'kind': channel.kind,
        'layout_generation': channel.layoutGeneration,
        'to_private': toPrivate,
        'members': adds.toList(),
        'request_id': request,
      });
      final ({Map<String, Object?> move, Conversation conversation}) result;
      try {
        result = await client.moveChannel(
          current.token,
          channel.id,
          toPrivate ? 'private' : 'open',
          requestId: request,
        );
      } on ApiException catch (err) {
        // A refusal is final; a server error may have moved it.
        keepPending = err.statusCode >= 500;
        rethrow;
      } catch (_) {
        // No answer: it may have moved.
        keepPending = true;
        rethrow;
      }
      final conversation = result.conversation;
      // Review M-A: the answer is this move, into the home its direction
      // allows, before anything here follows it.
      final access = _moveAnswerFits(
        channel,
        result.move,
        conversation,
        toPrivate,
      );
      if (access == null) {
        throw StateError('the server answered with a different move');
      }
      if (!conversation.isCommunityShared) {
        // C3: going private, only the ticked readers join, by commit.
        if (access == 'private') await _pinPrivateChannelGroup(conversation.id);
        await _setUpConversationGroup(conversation.id, kind: conversation.kind);
      }
      final layout = result.move['layout_generation'];
      final next = Channel(
        id: channel.id,
        communityId: channel.communityId,
        name: channel.name,
        kind: access,
        conversationId: conversation.id,
        layoutGeneration: layout is int ? layout : channel.layoutGeneration,
      );
      moved = next;
      channelsByCommunity = <String, List<Channel>>{
        ...channelsByCommunity,
        channel.communityId: <Channel>[
          for (final c
              in channelsByCommunity[channel.communityId] ?? const <Channel>[])
            c.id == channel.id ? next : c,
        ],
      };
      if (!conversations.any((c) => c.id == conversation.id)) {
        conversations = <Conversation>[conversation, ...conversations];
      }
      await localStore.moveChannelRows(
        fromConversationId: from,
        fromChannelId: toPrivate ? channel.id : null,
        toConversationId: conversation.id,
        toChannelId: toPrivate ? null : channel.id,
      );
      _history.remove(from);
      _history.remove(conversation.id);
      await _c7?.c7NoteMove(
        channelId: channel.id,
        fromConversationId: from,
        toConversationId: conversation.id,
        own: true,
      );
      for (final account in adds) {
        // C3: the admin's pick, so this device commits the add.
        await _pickPrivateChannelMember(conversation.id, account);
        try {
          await client.addConversationMember(
            current.token,
            conversation.id,
            account,
          );
        } on ApiException catch (err) {
          await _unpickPrivateChannelMember(conversation.id, account);
          // A lost session is _run's to handle.
          if (err.statusCode == 401) rethrow;
          addFailure ??= err;
          notAdded.add(account);
        } catch (err) {
          await _unpickPrivateChannelMember(conversation.id, account);
          addFailure ??= err;
          notAdded.add(account);
        }
      }
      if (adds.isNotEmpty) {
        // Their devices join through reconcile (card I51): one staged
        // commit adds everyone the server now lists.
        _mlsReconcileRequested = true;
        _mlsReconcileNow.add(conversation.id);
        _mlsChangeRetries.remove(conversation.id);
      }
    });
    _converting.remove(channel.id);
    final meanwhile = _convertedMeanwhile.remove(channel.id);
    final next = moved;
    if (!keepPending || next != null) {
      await _savePendingConversion(channel.id, null);
    } else if (meanwhile) {
      // Its own move event came while the answer was awaited.
      unawaited(
        convertChannel(
          channel,
          toPrivate: toPrivate,
          members: members,
          requestId: sentRequest,
        ),
      );
    }
    if (error != null || next == null) return false;
    final failure = addFailure;
    if (failure != null) {
      channelConversionNotAdded = List<String>.unmodifiable(notAdded);
      error = describeError(failure, l10n);
      notifyListeners();
    }
    unawaited(() async {
      if (name != null) {
        await publishChannelInfo(
          next,
          name: name,
          topic: topic,
          mint: toPrivate,
          rehome: true,
        );
      }
      await publishCommunityInfo(next.communityId);
      await refreshCommunities();
      // The move record, when owed now, goes out with the next sync pass's
      // C7 work (never a second work pass beside it).
      await _catchUpSyncEvents();
    }());
    return true;
  }

  /// Review M-A: the converted channel's kind when the server's answer to
  /// moving [channel] ([toPrivate] or open) is that move: the same channel,
  /// from its current home, into [conversation], which is the community's
  /// shared conversation for an open channel and a channel conversation of
  /// the same community for a private one. Null when it is not. An open
  /// channel keeps the posting mode the server restored (review L-8): its
  /// `to_access` is `open` or `announcement`.
  String? _moveAnswerFits(
    Channel channel,
    Map<String, Object?> move,
    Conversation conversation,
    bool toPrivate,
  ) {
    final shared = communities
        .where((c) => c.id == channel.communityId)
        .firstOrNull
        ?.sharedConversationId;
    final from = channel.conversationId;
    if (shared == null ||
        from == null ||
        move['channel_id'] != channel.id ||
        move['from_conversation_id'] != from ||
        move['to_conversation_id'] != conversation.id) {
      return null;
    }
    final access = move['to_access'];
    if (toPrivate) {
      final fits = from == shared &&
          conversation.kind == 'community_channel' &&
          conversation.communityId == channel.communityId &&
          (conversation.channelId == null ||
              conversation.channelId == channel.id) &&
          _mayBePrivateHomeOf(channel, conversation.id) &&
          (access == null || access == 'private');
      return fits ? 'private' : null;
    }
    if (from == shared ||
        conversation.id != shared ||
        !conversation.isCommunityShared) {
      return null;
    }
    return switch (access) {
      null || 'open' => 'open',
      'announcement' => 'announcement',
      _ => null,
    };
  }

  String? _messageIdFromSyncEvent(SyncEvent event) {
    final payload = event.payload;
    if (payload is! Map) {
      return null;
    }
    final value = payload['message_id'];
    return value is String && value.isNotEmpty ? value : null;
  }

  Future<ReceivedMessageEnvelope?> _processCryptoSyncEvent(
    SyncEvent event,
    _SyncPageRepair repair, {
    WakeRunContext? wake,
    required ApiClient client,
  }) async {
    final current = session;
    final infoGeneration = _sessionGeneration;
    final mls = _mlsCrypto;
    if (current == null || mls == null) return null;
    // A background pass uses only the bounded inbound operations, fenced by
    // its permit inside the same storage transaction.
    final bounded = wake == null
        ? null
        : mls is BoundedMlsConversationCryptoService
            ? mls
            : throw const WakeWorkCancelled();
    SyncEventFailure failure(SyncFailureKind kind, [Object? cause]) =>
        SyncEventFailure(
          kind,
          eventId: event.id,
          eventType: event.type,
          conversationId: event.conversationId,
          damagedStorage: cause != null && _isDamagedStorage(cause),
        );
    // A record over its cap (D70) names the record's conversation, which
    // may not be the event's (a Welcome, the device record).
    SyncEventFailure recordLimit(CryptoRecordLimitExceeded err) =>
        SyncEventFailure(
          SyncFailureKind.recordLimit,
          eventId: event.id,
          eventType: event.type,
          conversationId: err.conversationId,
        );
    switch (event.type) {
      case 'mls.message.created':
        // Control messages are never skipped: missing, malformed or
        // rejected ones stop sync at this event (I33).
        final id = _mlsMessageIdFromPayload(event.payload);
        if (id == null) throw failure(SyncFailureKind.mlsControlMalformed);
        final message = await repair.mlsMessage(event, id);
        if (message.id != id ||
            message.syncEventId != event.id ||
            (event.conversationId != null &&
                message.conversationId != event.conversationId)) {
          throw failure(SyncFailureKind.mlsControlMalformed);
        }
        // This device's own commit, accepted but not yet completed by the
        // outbox (answer lost, or the app stopped): sync merges it, so
        // note its update path here as the outbox would have.
        final ownBundle = message.kind == 'commit' &&
                message.senderDeviceId == current.deviceId
            ? await _queuedCommitBundle(message.idempotencyKey)
            : null;
        final ownPathCommit = ownBundle != null &&
            (ownBundle.isUpdateOnly || ownBundle.removed.isNotEmpty);
        if (message.kind == 'welcome' &&
            message.recipientDeviceId == current.deviceId) {
          if (await _skipWelcomeBeforeLeave(
            current,
            event,
            message,
            wake: wake,
            failure: failure,
          )) {
            return null;
          }
          await _dropLeftBeforeWelcome(
            current,
            message.conversationId,
            wake: wake,
            failure: failure,
          );
          // Write-ahead (TASK-028): a Welcome uses up one of this device's
          // published key packages, so its replacement is owed durably
          // before the Welcome commits. Counted once per Welcome; one that
          // then fails stays counted (over-supply, capped).
          await _oweKeyPackages(current, 1, welcome: message.id);
        }
        try {
          if (bounded != null) {
            await bounded.processMlsMessageBounded(
              message,
              checkCanCommit: wake!.checkCanCommit,
            );
          } else {
            await mls.processMlsMessage(message);
          }
        } catch (err) {
          if (_isTransientSyncError(err)) rethrow;
          if (_isDurableStorageError(err)) {
            throw failure(SyncFailureKind.localStorage, err);
          }
          if (err is CryptoRecordLimitExceeded) throw recordLimit(err);
          // C4: a commit waiting for evidence pauses only its
          // conversation, and sync applies it again by itself.
          if (err is GovernanceHeldException) {
            throw failure(SyncFailureKind.governanceHeld);
          }
          throw failure(
            err is FormatException
                ? SyncFailureKind.mlsControlMalformed
                : SyncFailureKind.mlsState,
          );
        }
        if (message.kind == 'commit' &&
            message.senderDeviceId != current.deviceId) {
          // A remote moderator's removal owes an immediate C3 rotation.
          // The native transition recorded it durably; foreground work
          // places it once topology is available. Wakes only invalidate
          // the throttle so the next foreground pass handles it.
          _lastInfoRefresh = null;
          if (wake == null) unawaited(refreshCommunityInfo());
        }
        if (ownPathCommit) {
          await _noteSelfUpdate(
            current,
            (policy) =>
                policy.recordPathCommit(message.conversationId, DateTime.now()),
          );
        }
        if (wake == null && ownBundle != null && ownBundle.added.isNotEmpty) {
          unawaited(
            _trackBackground(
              () => _deliverInfoAfterAdd(
                current,
                infoGeneration,
                message.conversationId,
              ),
            ),
          );
        }
        if (message.kind == 'commit') {
          await _refreshWaitingForReadd(message.conversationId);
        }
        if (message.kind == 'welcome' &&
            message.recipientDeviceId == current.deviceId) {
          await _refreshWaitingForReadd(message.conversationId);
          // The server lists changes only to members: one still open (another
          // departed leaf) was not in the lists read while this device was
          // out, so nothing else would look for it.
          _mlsReconcileRequested = true;
          // The leaf key came from a key package published earlier: update
          // it soon. Only noted here; staging waits for a foreground pass.
          await _noteSelfUpdate(
            current,
            (policy) =>
                policy.recordJoined(message.conversationId, DateTime.now()),
          );
          // K0 step 8: the conversation is no longer read-only.
          _grouplessChecked.add(message.conversationId);
          if (_grouplessConversations.remove(message.conversationId) &&
              !_disposed) {
            notifyListeners();
          }
          if (wake != null) {
            // Publishing is an outbound write; the foreground does it.
            _replenishAfterWake = true;
          } else {
            await _replenishKeyPackage();
          }
        }
        return null;
      case 'message.envelope.created':
      case 'message.envelope.edited':
      case 'message.envelope.deleted':
        final id = _messageIdFromSyncEvent(event);
        if (id == null) throw failure(SyncFailureKind.applicationMissing);
        final ReceivedMessageEnvelope? inline;
        try {
          inline = _envelopeFromSyncEvent(event);
        } catch (_) {
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        if (inline == null && event.type != 'message.envelope.created') {
          throw failure(SyncFailureKind.applicationMissing);
        }
        // L2-3: a sealed envelope comes only as `message.sealed.created`.
        if (inline?.sealed ?? false) {
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        final ReceivedMessageEnvelope resolved;
        if (inline != null) {
          resolved = inline;
        } else {
          final fetched = await repair.envelope(event, id);
          if (fetched == null) {
            // The server proved the envelope expired (410).
            await _commitExpiredTombstone(event, id, wake);
            return null;
          }
          resolved = fetched;
        }
        if (resolved.sealed ||
            resolved.id != id ||
            (event.conversationId != null &&
                resolved.conversationId != event.conversationId)) {
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        // A post in a community's shared group is decoded by the group's
        // kind, which only the conversation list knows. A device that has
        // just taken the Welcome may not have listed it yet; decoding first
        // would turn the post into a permanent invalid row.
        if (_metadataChannel(resolved.cryptoMetadata) != null &&
            !conversations.any((c) => c.id == resolved.conversationId)) {
          await _refreshConversations(notify: false, persist: false);
        }
        await _ensureConversationAuthority(
          resolved.conversationId,
          client: client,
        );
        // A message this device can never decrypt does not throw: the
        // crypto service commits past it with a placeholder row (D54), and
        // the envelope is shown as that placeholder. What still throws here
        // is a malformed event or a local failure, and that stops sync.
        try {
          if (bounded != null) {
            await bounded.processApplicationMessageBounded(
              resolved,
              event.id,
              checkCanCommit: wake!.checkCanCommit,
            );
          } else {
            await mls.processApplicationMessage(resolved, event.id);
          }
        } catch (err) {
          if (_isTransientSyncError(err)) rethrow;
          if (_isDurableStorageError(err)) {
            throw failure(SyncFailureKind.localStorage, err);
          }
          if (_provenExpired(resolved.expiresAt)) {
            await _commitExpiredTombstone(event, id, wake);
            return null;
          }
          if (err is CryptoRecordLimitExceeded) throw recordLimit(err);
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        return resolved;
      case sealedMessageEventType:
        // L2-3: a sealed post. The server names no sender; the crypto
        // service takes it from MLS. The envelope always comes inline.
        final id = _messageIdFromSyncEvent(event);
        if (id == null) throw failure(SyncFailureKind.applicationMissing);
        final ReceivedMessageEnvelope? inline;
        try {
          inline = _envelopeFromSyncEvent(event);
        } catch (_) {
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        if (inline == null) throw failure(SyncFailureKind.applicationMissing);
        final payload = event.payload;
        if (!inline.sealed ||
            payload is! Map ||
            payload['sealed'] != true ||
            inline.id != id ||
            (event.conversationId != null &&
                inline.conversationId != event.conversationId)) {
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        final sealedCrypto = mls is SealedSendingCryptoService
            ? mls as SealedSendingCryptoService
            : throw failure(SyncFailureKind.applicationUndecryptable);
        await _ensureConversationAuthority(
          inline.conversationId,
          client: client,
        );
        final ReceivedMessageEnvelope opened;
        try {
          // Review L1: durable before the open commits, so a kill before
          // the checkpoint leaves it to the next start.
          await _markSealedResidue();
          opened = await sealedCrypto.processSealedApplicationMessage(
            inline,
            event.id,
            checkCanCommit: wake?.checkCanCommit,
          );
        } catch (err) {
          if (_isTransientSyncError(err)) rethrow;
          if (_isDurableStorageError(err)) {
            throw failure(SyncFailureKind.localStorage, err);
          }
          if (_provenExpired(inline.expiresAt)) {
            await _commitExpiredTombstone(event, id, wake);
            return null;
          }
          if (err is CryptoRecordLimitExceeded) throw recordLimit(err);
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        // L2-3: the pass ends by clearing the log of the state that could
        // open this ciphertext again ([_markSealedResidue] above).
        // This device's own post came back: it landed, whatever the
        // outbox last heard (a lost answer), so it leaves the outbox.
        if (opened.senderDeviceId == current.deviceId && wake == null) {
          final queued = (await localStore.pendingEnvelopes()).where(
            (item) =>
                item.sealed &&
                item.idempotencyKey == opened.idempotencyKey &&
                item.conversationId == opened.conversationId,
          );
          if (queued.isNotEmpty) await _removeFromOutbox(queued.first);
        }
        return opened;
      case 'call.signaling':
      case 'call.state':
        final payload = event.payload;
        if (payload is! Map) {
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        final CallSession call;
        try {
          call = CallSession.fromJson(Map<String, Object?>.from(payload));
        } catch (_) {
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        if (event.conversationId != null &&
            call.conversationId != event.conversationId) {
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        final Map<String, Object?>? signal;
        try {
          signal = bounded != null
              ? await bounded.processCallSignalBounded(
                  call,
                  event.id,
                  checkCanCommit: wake!.checkCanCommit,
                )
              : await mls.processCallSignal(call, event.id);
        } catch (err) {
          if (_isTransientSyncError(err)) rethrow;
          if (_isDurableStorageError(err)) {
            throw failure(SyncFailureKind.localStorage, err);
          }
          if (_provenExpired(call.expiresAt)) {
            await _commitExpiredTombstone(event, call.id, wake);
            return null;
          }
          if (err is CryptoRecordLimitExceeded) throw recordLimit(err);
          throw failure(SyncFailureKind.applicationUndecryptable);
        }
        if (signal != null) {
          _callSignals.add(IncomingCallSignal(call, signal));
        } else if (isTerminalCallState(call.state)) {
          // A hang-up, decline or miss carries no new signal (the server
          // keeps the earlier metadata, which was already read), but the
          // call service must still hear that the call is over.
          _callSignals.add(IncomingCallSignal(call, const <String, Object?>{}));
        }
        return null;
    }
    throw failure(SyncFailureKind.unsupportedEvent);
  }

  static String? _mlsMessageIdFromPayload(Object? payload) {
    if (payload is! Map) return null;
    final value = payload['mls_message_id'];
    return value is String && value.isNotEmpty ? value : null;
  }

  static bool _provenExpired(DateTime? expiresAt) =>
      expiresAt != null && !expiresAt.isAfter(DateTime.now().toUtc());

  /// Tombstone policy (I33): an application message or call signal that
  /// failed to apply may be passed over only when its own expiry proves it
  /// would be gone anyway. The tombstone moves the cursor past the event and
  /// stores nothing else: no text, no envelope. Control messages never get
  /// one. (One the crypto service can never decrypt does not fail: it is
  /// committed past with a placeholder, D54.)
  Future<void> _commitExpiredTombstone(
    SyncEvent event,
    String targetId,
    WakeRunContext? wake,
  ) async {
    final cursor = await localStore.loadSyncCursor();
    final tombstone = SyncEventCommit(
      eventKey: 'expired:${event.id}:$targetId',
      conversationId: event.conversationId ?? '',
      expectedCursor: cursor,
      cursor: event.id,
      checkCanCommit: wake?.checkCanCommit,
    );
    // C7: a message passed over as expired turns the group's full channels
    // unsure, in the same transaction (decision 5).
    final crypto = cryptoService;
    if (crypto is C7HistoryService) {
      await (crypto as C7HistoryService).c7CommitExpiredSkip(tombstone);
      return;
    }
    await localStore.commitSyncEvent(tombstone);
  }

  ReceivedMessageEnvelope? _envelopeFromSyncEvent(SyncEvent event) {
    final payload = event.payload;
    if (payload is! Map) return null;
    final raw = payload['envelope'];
    if (raw is! Map) return null;
    return ReceivedMessageEnvelope.fromJson(Map<String, Object?>.from(raw));
  }

  /// Most received envelopes [_runOwnedCatchUp] holds back before showing
  /// them; the rest of a sync page is shown when the page ends.
  static const _receivedBatchLimit = 50;

  /// Received envelopes already committed whose history could not be read
  /// to show them, and the sync owner generation that committed them. The
  /// cursor is past them, so a later catch-up of that owner shows them, even
  /// with no new events; no other owner ever does.
  final _unpublishedReceived = <ReceivedMessageEnvelope>[];
  int? _unpublishedGeneration;

  /// Shows [received] (already committed) with the decrypted history of
  /// their conversations in one notification, then empties the list.
  /// Envelopes an earlier try of the same owner could not show go first.
  /// The history is read first, so no frame draws a decrypted message as
  /// ciphertext; if that read fails, the envelopes move to
  /// [_unpublishedReceived] for the owner's next try and the error is
  /// rethrown. Nothing is applied once another session owns sync, and work
  /// kept for an owner that no longer runs is dropped.
  Future<void> _publishReceived(
    List<ReceivedMessageEnvelope> received,
    Session owner,
    int ownerGeneration,
  ) async {
    if (_unpublishedGeneration != _sessionGeneration) {
      _unpublishedReceived.clear();
      _unpublishedGeneration = null;
    }
    if (_unpublishedGeneration == ownerGeneration) {
      received.insertAll(0, _unpublishedReceived);
      _unpublishedReceived.clear();
      _unpublishedGeneration = null;
    }
    if (received.isEmpty) return;
    final histories = <String, ConversationHistory>{};
    try {
      for (final id in received.map((item) => item.conversationId).toSet()) {
        histories[id] = await _loadHistory(id);
      }
    } catch (_) {
      if (_syncOwnerActive(owner, ownerGeneration)) {
        _unpublishedReceived.addAll(received);
        _unpublishedGeneration = ownerGeneration;
      }
      received.clear();
      rethrow;
    }
    if (_syncOwnerActive(owner, ownerGeneration)) {
      _mergeReceivedEnvelopes(received);
      _history.addAll(histories);
      notifyListeners();
      unawaited(_scheduleExpiryPurge());
      // A key may have come with these messages (W11).
      unawaited(profiles?.onKeysMayHaveArrived().catchError((Object _) {}));
      onMessagesPublished?.call(List<ReceivedMessageEnvelope>.of(received));
    }
    received.clear();
  }

  /// Merges [envelopes], in order, into the newest-first lists: a later
  /// envelope replaces any earlier one with its ID.
  void _mergeReceivedEnvelopes(List<ReceivedMessageEnvelope> envelopes) {
    final incoming = <String, Map<String, ReceivedMessageEnvelope>>{};
    final now = DateTime.now().toUtc();
    for (final envelope in envelopes) {
      // Already expired on arrival: never shown (W2).
      if (_envelopeExpired(envelope, now)) continue;
      (incoming[envelope.conversationId] ??=
          <String, ReceivedMessageEnvelope>{})[envelope.id] = envelope;
    }
    final merged = <String, List<ReceivedMessageEnvelope>>{};
    for (final entry in incoming.entries) {
      final existing = messagesByConversation[entry.key] ??
          const <ReceivedMessageEnvelope>[];
      merged[entry.key] = <ReceivedMessageEnvelope>[
        ...entry.value.values,
        ...existing.where((item) => !entry.value.containsKey(item.id)),
      ]..sort((left, right) {
          final byCreatedAt = right.createdAt.compareTo(left.createdAt);
          return byCreatedAt != 0 ? byCreatedAt : right.id.compareTo(left.id);
        });
    }
    messagesByConversation = <String, List<ReceivedMessageEnvelope>>{
      ...messagesByConversation,
      ...merged,
    };
  }

  /// Ends the local session. With [keepApiOpen] the API client is detached
  /// but not closed and is returned, so sign-out can still revoke the token
  /// on the server; the caller closes it. Otherwise it is closed here and
  /// null is returned.
  Future<ApiClient?> _clearLocalSession({
    bool preserveDeviceIdentity = false,
    bool preserveOutbox = false,
    bool drainSyncOwner = true,
    // Set only when the server rejected the session (401): the same person
    // signs in again to their drafts. Sign-out and relinking wipe them.
    bool keepDrafts = false,
    bool keepApiOpen = false,
  }) async {
    _sessionEnds++;
    _sessionsEnding++;
    try {
      return await _clearLocalSessionSteps(
        preserveDeviceIdentity: preserveDeviceIdentity,
        preserveOutbox: preserveOutbox,
        drainSyncOwner: drainSyncOwner,
        keepDrafts: keepDrafts,
        keepApiOpen: keepApiOpen,
      );
    } finally {
      _sessionsEnding--;
    }
  }

  Future<ApiClient?> _clearLocalSessionSteps({
    required bool preserveDeviceIdentity,
    required bool preserveOutbox,
    required bool drainSyncOwner,
    required bool keepDrafts,
    required bool keepApiOpen,
  }) async {
    _sessionGeneration++;
    // K1: before any await, so a run under way can never write its state
    // (with rk_pub) back into a store this is about to wipe.
    _k1State = null;
    _stopK1Backups();
    _stopProfiles();
    _syncStartFailed = null;
    _keyPackagesOwed = true;
    _keyPackageRetryFailures = 0;
    _keyPackageRetryAt = null;
    // Native permits go first, then capture, then the private notice state
    // (cleared with the rest of the local session below).
    _wakeRun?.cancel();
    final revoke = beforeLocalSessionClear;
    if (revoke != null) {
      try {
        await revoke();
      } catch (_) {
        // The bumped generation already fences any late background commit.
      }
    }
    if (cryptoService case final NoticeCaptureConsumer capture) {
      capture.noticeCaptureEnabled = false;
    }
    await _flushDraftsBeforeSessionEnd();
    final previousOwner = _syncOwner;
    _syncOwner = null;
    previousOwner?.dispose();
    if (drainSyncOwner) {
      await previousOwner?.cancelAndDrain();
    }
    final previousLease = _syncLease;
    _syncLease = null;
    if (previousLease != null) {
      await localStore.releaseSyncLease(previousLease);
    }
    await _mlsCrypto?.dispose();
    final current = session;
    await _stopPush(current, api);
    final previousSubscription = _syncSubscription;
    _syncSubscription = null;
    await previousSubscription?.cancel();
    final previousSync = sync;
    sync = null;
    await previousSync?.dispose();
    if (preserveDeviceIdentity &&
        current != null &&
        current.deviceId != null &&
        current.deviceId!.isNotEmpty) {
      await localStore.saveSession(
        Session(
          baseUrl: current.baseUrl,
          token: '',
          accountId: current.accountId,
          deviceId: current.deviceId,
          username: current.username,
          deviceSecret: current.deviceSecret,
          role: current.role,
        ),
      );
      await localStore.clearCachedState(
        preserveOutbox: preserveOutbox,
        keepDrafts: keepDrafts,
      );
      // Invite codes are bearer credentials: they leave with the session.
      await _updateInviteCodes((codes) => codes.clear());
    } else {
      await localStore.clear();
      // The MLS outbox went with the store; an item kept for a later
      // session (the branch above) keeps its "accepted, unfinished" mark,
      // or a re-send could meet a refusal that drops an accepted commit.
      _mlsAcceptedUnfinished.clear();
    }
    session = null;
    final detachedApi = api;
    api = null;
    if (!keepApiOpen) detachedApi?.close();
    _resetSessionMemory();
    lifecycle = SessionLifecycle.ready;
    recoveryMessage = null;
    return keepApiOpen ? detachedApi : null;
  }

  /// Drops everything one session kept in memory: lists, flags, caches,
  /// request decisions, retry state and timers. It leaves [session], [api],
  /// [lifecycle] and [recoveryMessage] to the caller. Its one store call
  /// finishes the open "Delete for me" Undo windows (U16), best effort.
  /// Shared by sign-out and the damaged-storage stop, so nothing of one
  /// account carries over to the next (C-d0ba626ecdd7). The MLS
  /// "accepted, unfinished" marks are not dropped here: they follow the
  /// stored MLS outbox, not the session.
  void _resetSessionMemory() {
    phoneNoticesAllowed = false;
    // K1: a run under way keeps its own copies; nothing of this identity's
    // backup state survives in memory or is written back after a wipe.
    _k1State = null;
    _stopK1Backups();
    _conversationsFromServer = false;
    _keyPackagesOwed = true;
    _keyPackageRetryFailures = 0;
    _keyPackageRetryAt = null;
    if (cryptoService case final NoticeCaptureConsumer capture) {
      capture.noticeCaptureEnabled = false;
    }
    _cancelDraftTimers();
    // U16: an open Undo window closes with the session it belongs to.
    _finishUndoableHides();
    _activeChatViews = 0;
    _updateScreenGuard();
    conversations = <Conversation>[];
    conversationsLoaded = false;
    communitiesLoaded = false;
    inviteAnchorHiddenCommunities = <String>{};
    invitesLoaded = false;
    invitesLoadFailed = false;
    devicesLoaded = false;
    devices = <Device>[];
    recoveryKeyStatus = null;
    recoveryFollowUp = null;
    _recoveryFollowUpWithRestore = null;
    passkeyList = const <PasskeyRecord>[];
    passkeysLoaded = false;
    passkeyNotice = null;
    joinRequestNotice = false;
    communityInvitesSharedOnly = false;
    _ownPasskeyChanges.clear();
    _passwordLeakDay = null;
    _recoveredDevice = false;
    _recoveredMarkGeneration = -1;
    _recoveredMarkLoad = null;
    _grouplessConversations.clear();
    _grouplessChecked.clear();
    _lastKnownNoPeer.clear();
    _waitingForReadd.clear();
    _readdChecked.clear();
    _heldForReadd.clear();
    messagesByConversation = <String, List<ReceivedMessageEnvelope>>{};
    _history.clear();
    _previewMemo.clear();
    _previewLoading.clear();
    composerDrafts.clear();
    receipts.clear();
    typing.clear();
    pendingOutbox = <MessageEnvelope>[];
    _outboxStates.clear();
    _outboxRecords.clear();
    _outboxRetryTimer?.cancel();
    _outboxRetryTimer = null;
    _mlsOutboxRetryTimer?.cancel();
    _mlsOutboxRetryTimer = null;
    _resetMlsRetries();
    _outboxLocalFailures = 0;
    _mlsOutboxLocalFailures = 0;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _cancelCatchUpRetry();
    _c7Timer?.cancel();
    _c7Timer = null;
    _c7Lines = <String, Map<String, bool>>{};
    _c7Earlier = <String, Map<String, String>>{};
    _c7ImportBackoff.clear();
    _failedMlsConversations.clear();
    _mlsPendingSeen.clear();
    _revocationSeen.clear();
    _revokedListsDue.clear();
    _mlsAddsLeft.clear();
    _l1Joins.clear();
    _l1Holds.clear();
    _mlsReconcileNow.clear();
    _mlsRemovalsFirst.clear();
    _mlsReconcileRequested = true;
    _manualRetryKey = null;
    _refreshAfterWake = false;
    _replenishAfterWake = false;
    _keyPackagePruneAt = null;
    _unpublishedReceived.clear();
    _unpublishedGeneration = null;
    _loadingMessageConversations.clear();
    _messageLoadErrors.clear();
    selectedConversationId = null;
    conversationPrefs = {};
    _pins.clear();
    starredMessages = {};
    _copiedHistory = {};
    _resetDeviceLinkState();
    communities = <Community>[];
    channelsByCommunity = <String, List<Channel>>{};
    invites = <Invite>[];
    membersByConversation = <String, List<ConversationMember>>{};
    blockedAccounts = <BlockedAccount>[];
    blocksLoaded = false;
    _blockedIds = null;
    _blocksRetryAt = null;
    _mutes.clear();
    _muteTimer?.cancel();
    _muteTimer = null;
    _acceptedPeers = null;
    _acceptedGroups.clear();
    _declined.clear();
    _shownAs.clear();
    _renamedChats.clear();
    _historyCursors.clear();
    _loadingOlder.clear();
    _busyOps.clear();
    _opErrors.clear();
    connectionStatus = ConnectionStatus.connecting;
    lastSyncedAt = null;
    syncError = null;
    _pendingWakeGeneration = 0;
    deviceRecoveryRequired = false;
    syncRecovery = null;
    conversationPauses = const <String, ConversationPause>{};
    _pauseReplayRequests.clear();
  }

  Future<void> _persistSnapshot() async {
    if (session == null) {
      return;
    }
    await localStore.saveProjection(conversations, messagesByConversation);
    unawaited(_scheduleExpiryPurge());
  }

  static bool _envelopeExpired(ReceivedMessageEnvelope envelope, DateTime now) {
    final at = envelope.expiresAt;
    return at != null && !at.isAfter(now);
  }

  /// Conversations whose history reload after a purge failed, and the
  /// session they belong to. Retried by the next purge, which is armed even
  /// when nothing else is due to expire.
  final Set<String> _historyReloadPending = <String>{};
  Session? _historyReloadSession;

  /// Deletes what has expired from the encrypted database, then from the
  /// lists the screens read, and arms the timer for the next expiry (W2).
  Future<void> purgeExpiredMessages() async {
    final current = session;
    if (current == null || _purgingExpired) return;
    _purgingExpired = true;
    final generation = _sessionGeneration;
    final reloadSession = _historyReloadSession;
    if (reloadSession == null || !_sameSession(reloadSession)) {
      _historyReloadPending.clear();
    }
    try {
      Set<String> touched;
      try {
        touched = await localStore.purgeExpiredMessages();
        // A reload that keeps failing keeps its growing pause.
        if (_historyReloadPending.isEmpty) _expiryBackoff = Duration.zero;
      } catch (_) {
        // The delete is retried with a growing pause, on resume and on
        // restart. The lists below are still pruned, so expired text leaves
        // an open chat even while the database delete keeps failing.
        touched = <String>{};
        _expiryBackoff = _nextExpiryBackoff(_expiryBackoff);
      }
      if (generation != _sessionGeneration || session == null) return;
      final now = DateTime.now().toUtc();
      var changed = touched.isNotEmpty;
      final next = <String, List<ReceivedMessageEnvelope>>{};
      for (final entry in messagesByConversation.entries) {
        final live = entry.value
            .where((envelope) => !_envelopeExpired(envelope, now))
            .toList(growable: false);
        if (live.length != entry.value.length) {
          changed = true;
          touched.add(entry.key);
        }
        next[entry.key] = live;
      }
      if (changed) messagesByConversation = next;
      // A row quoted on the chat list may be one that was just purged.
      touched.forEach(_previewMemo.remove);
      final reload = <String>{...touched, ..._historyReloadPending};
      if (_mlsCrypto != null && reload.isNotEmpty) {
        var failed = false;
        for (final id in reload) {
          if (!_history.containsKey(id) && id != selectedConversationId) {
            _historyReloadPending.remove(id);
            continue;
          }
          try {
            final history = await _loadHistory(id);
            if (generation != _sessionGeneration) return;
            _history[id] = history;
            _historyReloadPending.remove(id);
          } catch (_) {
            // The cached history still holds the deleted rows. Drop the
            // expired ones now, so no view (timeline, replies, pins,
            // starred) shows them; reactions come back with the reload,
            // which is tried again.
            if (generation != _sessionGeneration) return;
            final cached = _history[id];
            final nowMs = DateTime.now().millisecondsSinceEpoch;
            bool live(LocalMessage m) =>
                m.expiresAt == null || m.expiresAt! > nowMs;
            if (cached != null && !cached.messages.every(live)) {
              _history[id] = ConversationHistory(
                conversationId: id,
                messages: cached.messages.where(live).toList(),
                reactions: const [],
                copiedKeys: cached.copiedKeys,
                sealedKeys: cached.sealedKeys,
              );
            }
            _historyReloadPending.add(id);
            _historyReloadSession = current;
            failed = true;
          }
          changed = true;
        }
        if (failed) _expiryBackoff = _nextExpiryBackoff(_expiryBackoff);
      }
      if (changed) {
        if (generation != _sessionGeneration) return;
        notifyListeners();
      }
    } catch (_) {
      // Never blocks the app; the next purge tries again.
      _expiryBackoff = _nextExpiryBackoff(_expiryBackoff);
    } finally {
      _purgingExpired = false;
    }
    await _scheduleExpiryPurge();
  }

  Future<void> _scheduleExpiryPurge() async {
    if (session == null || _disposed) return;
    final generation = _sessionGeneration;
    final DateTime? next;
    try {
      next = await localStore.nextMessageExpiry();
    } catch (_) {
      return;
    }
    if (generation != _sessionGeneration || _disposed) return;
    _expiryTimer?.cancel();
    _expiryTimer = null;
    final reloadSession = _historyReloadSession;
    final reloadPending = _historyReloadPending.isNotEmpty &&
        reloadSession != null &&
        _sameSession(reloadSession);
    if (next == null && !reloadPending) return;
    // A failed history reload is retried after the pause even when nothing
    // else is due to expire.
    var delay =
        next?.difference(DateTime.now().toUtc()) ?? const Duration(days: 1);
    if (reloadPending && delay > _expiryBackoff) delay = _expiryBackoff;
    if (delay < const Duration(milliseconds: 500)) {
      delay = const Duration(milliseconds: 500);
    }
    if (delay < _expiryBackoff) delay = _expiryBackoff;
    // Timers beyond a day are re-armed by resume and by the next write.
    if (delay > const Duration(days: 1)) delay = const Duration(days: 1);
    _expiryTimer = Timer(delay, () {
      _expiryTimer = null;
      unawaited(purgeExpiredMessages());
    });
  }

  /// Outbox workers, their retry schedulers and the sync drain that
  /// [dispose] starts without awaiting. Tracking only records the futures
  /// AppState already creates; it changes no scheduling.
  final Set<Future<void>> _backgroundWork = <Future<void>>{};

  Future<void> _trackBackground(Future<void> Function() work) {
    final future = work();
    late final Future<void> settled;
    settled = future
        .then<void>((_) {}, onError: (Object _) {})
        .whenComplete(() => _backgroundWork.remove(settled));
    _backgroundWork.add(settled);
    return future;
  }

  /// Completes once every tracked background operation (outbox and MLS
  /// outbox passes, their retry scheduling, and the sync drain [dispose]
  /// starts) has settled, including ones started while waiting. Tests
  /// await it before closing the store under a disposed AppState.
  @visibleForTesting
  Future<void> get backgroundWorkIdle async {
    while (_backgroundWork.isNotEmpty) {
      await Future.wait(_backgroundWork.toList());
    }
  }

  Future<void> _flushOutbox() => _trackBackground(_flushOutboxRun);

  Future<void> _flushOutboxRun() async {
    if (_flushingOutbox) {
      _flushOutboxRequested = true;
      return;
    }
    _flushingOutbox = true;
    final done = _outboxPassDone = Completer<void>();
    try {
      do {
        _flushOutboxRequested = false;
        final manualRetry = _manualRetryKey;
        final owner = session;
        try {
          await _flushOutboxOnce();
          _outboxLocalFailures = 0;
        } catch (err) {
          // A local storage failure leaves every envelope queued. Callers
          // leave this future unawaited, so nothing may escape; the retry
          // timer tries again with backoff (TASK-042). Only a pass that
          // carried a retry the person tapped reports it, under
          // [Ops.send]; a background pass is no user action.
          _outboxLocalFailures++;
          if (manualRetry != null &&
              owner != null &&
              _manualRetryKey == manualRetry &&
              _sameSession(owner)) {
            _opErrors[Ops.send] = describeError(err, l10n);
            notifyListeners();
          }
        }
      } while (_flushOutboxRequested && !_disposed);
    } finally {
      _flushingOutbox = false;
      _outboxPassDone = null;
      done.complete();
      _manualRetryKey = null;
      unawaited(_scheduleOutboxRetry());
    }
  }

  Future<void> _flushOutboxOnce() async {
    final current = session;
    final client = api;
    if (current == null || client == null) return;
    final ownerGeneration = _sessionGeneration;
    final records = await localStore.pendingEnvelopeRecords();
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    _setOutboxRecords(records);
    // An application message was encrypted in the epoch after any MLS
    // control message queued before it, so it waits until those are
    // delivered (I34); the MLS worker starts this flush when it finishes.
    final heldBack = _mlsCrypto == null
        ? const <String>{}
        : (await localStore.pendingMlsMessages())
            .map((message) => message.conversationId)
            .toSet();
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    final now = DateTime.now().toUtc();
    for (final record in records) {
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      final envelope = record.envelope;
      if (record.terminal) {
        _outboxStates[envelope.idempotencyKey] = OutboxDeliveryState.terminal;
        continue;
      }
      if (heldBack.contains(envelope.conversationId)) {
        _outboxStates[envelope.idempotencyKey] = OutboxDeliveryState.retrying;
        continue;
      }
      final manualRetry = _manualRetryKey == envelope.idempotencyKey;
      if (!manualRetry && (record.nextAttemptAt?.isAfter(now) ?? false)) {
        _outboxStates[envelope.idempotencyKey] = OutboxDeliveryState.retrying;
        continue;
      }
      _outboxStates[envelope.idempotencyKey] = OutboxDeliveryState.sending;
      notifyListeners();
      try {
        if (envelope.sealed) {
          await _postSealed(current, client, envelope, ownerGeneration);
        } else {
          await client.sendEnvelope(current.token, envelope);
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        await _removeFromOutbox(envelope);
        _selfUpdatePolicyFor(current)?.recordSent(envelope.conversationId);
      } catch (err) {
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        if (err is ApiException &&
            err.statusCode == 409 &&
            (err.serverCode == 'history_sync_delivered' ||
                err.serverCode == 'history_sync_request_too_soon')) {
          // C7 (owner answer Q3): another member's history_sync reached
          // the newcomers first. Its duty settled when it was queued, so
          // the envelope is simply dropped, never left as a failed send.
          // A newcomer's request the server spaces out (it keeps asking,
          // with backoff) is dropped too: the next one is already armed.
          await _removeFromOutbox(envelope);
          continue;
        }
        await _recordOutboxFailure(envelope, err, record.attemptCount);
        if (err is ApiException && err.statusCode == 401) {
          await _clearLocalSession(
            preserveDeviceIdentity: true,
            keepDrafts: true,
            preserveOutbox: true,
            drainSyncOwner: false,
          );
          break;
        }
      }
    }
    notifyListeners();
  }

  /// L2-3: posts a message chosen to go sealed, on the sealed client. It is
  /// never sent identified here, whatever the answer. A refused token is
  /// replaced and the same message (same idempotency key and bytes) posted
  /// again; the server answers a post it already stored with 200 whatever
  /// token comes with it. With no token to replace it, or while the sealed
  /// routes are off, the message waits (retrying). A 409
  /// `sealed_not_eligible` leaves it terminal in the outbox, marked
  /// "couldn't send hidden": only the person's "Send normally"
  /// ([sendSealedNormally]) encrypts it again identified (owner decision
  /// 2026-11-12). Any other refusal fails the message.
  Future<void> _postSealed(
    Session current,
    ApiClient client,
    MessageEnvelope envelope,
    int ownerGeneration,
  ) =>
      postSealedMessage(
        poster: _sealedPostClient(current.baseUrl),
        envelope: envelope,
        tokens: sealedSender,
        rewrite: localStore.rewriteQueuedEnvelope,
        owned: () => _syncOwnerActive(current, ownerGeneration),
      );

  /// Builds the sealed post client (tests use a loopback server).
  @visibleForTesting
  SealedPostClient Function(String origin) sealedPostClientFactory =
      (origin) => SealedPostClient(baseUrl: origin);

  Future<void> _recordOutboxFailure(
    MessageEnvelope envelope,
    Object error,
    int previousAttempts,
  ) async {
    final apiError = error is ApiException ? error : null;
    final auth = apiError?.statusCode == 401;
    final terminal = apiError != null &&
        <int>{400, 403, 404, 409, 413, 422, 507}.contains(apiError.statusCode);
    final retryable = (apiError != null &&
            <int>{
              408,
              429,
              500,
              502,
              503,
              504,
            }.contains(apiError.statusCode)) ||
        error is SocketException ||
        error is TimeoutException ||
        error is HttpException;
    final failureClass = auth
        ? 'auth'
        : terminal
            ? 'terminal:${apiError.statusCode}:${apiError.serverCode ?? 'rejected'}'
            : retryable
                ? 'retryable:${apiError?.statusCode ?? 'network'}'
                : 'failed';
    final exponent = min(previousAttempts, 8);
    final nextAttempt = retryable
        ? DateTime.now().toUtc().add(Duration(seconds: 1 << exponent))
        : null;
    await localStore.recordOutboxFailure(
      envelope.idempotencyKey,
      failureClass: failureClass,
      terminal: terminal,
      nextAttemptAt: nextAttempt,
    );
    _outboxStates[envelope.idempotencyKey] = terminal
        ? OutboxDeliveryState.terminal
        : auth
            ? OutboxDeliveryState.failed
            : retryable
                ? OutboxDeliveryState.retrying
                : OutboxDeliveryState.failed;
    final updated = (await localStore.pendingEnvelopeRecords())
        .where(
          (item) => item.envelope.idempotencyKey == envelope.idempotencyKey,
        )
        .firstOrNull;
    if (updated != null) {
      _outboxRecords[envelope.idempotencyKey] = updated;
    }
  }

  /// Consecutive application outbox passes or reads that failed locally.
  int _outboxLocalFailures = 0;

  Future<void> _scheduleOutboxRetry() =>
      _trackBackground(_scheduleOutboxRetryRun);

  Future<void> _scheduleOutboxRetryRun() async {
    _outboxRetryTimer?.cancel();
    _outboxRetryTimer = null;
    // The timer belongs to the session that read the outbox: one that ended
    // or was replaced during the read arms nothing for its successor.
    final owner = session;
    final generation = _sessionGeneration;
    if (_disposed || owner == null || api == null) return;
    final List<PendingEnvelopeRecord> records;
    final Set<String> heldBack;
    try {
      records = await localStore.pendingEnvelopeRecords();
      // Held-back conversations wait for the MLS worker, which flushes when
      // it finishes; scheduling them here would spin.
      heldBack = _mlsCrypto == null
          ? const <String>{}
          : (await localStore.pendingMlsMessages())
              .map((message) => message.conversationId)
              .toSet();
    } catch (_) {
      // Unreadable outbox: try again later rather than wait for a wake.
      if (_disposed || !_syncOwnerActive(owner, generation)) return;
      _outboxLocalFailures++;
      _armOutboxRetry(_localRetryDelay(_outboxLocalFailures));
      return;
    }
    final now = DateTime.now().toUtc();
    DateTime? earliest;
    for (final record in records) {
      final due = record.nextAttemptAt;
      if (record.terminal ||
          due == null ||
          heldBack.contains(record.envelope.conversationId)) {
        continue;
      }
      // A retry that fell due since the flush looked is scheduled at
      // once; skipping it would strand it until the next wake.
      if (earliest == null || due.isBefore(earliest)) earliest = due;
    }
    var delay = earliest?.difference(now);
    // After a local failure a queued envelope may have no due time (it was
    // never tried) or a stale one, so wait at least the local backoff.
    if (_outboxLocalFailures > 0) {
      final fallback = _localRetryDelay(_outboxLocalFailures);
      if (delay == null || delay < fallback) delay = fallback;
    }
    if (delay == null || _disposed || !_syncOwnerActive(owner, generation)) {
      return;
    }
    _armOutboxRetry(delay);
  }

  void _armOutboxRetry(Duration delay) {
    // Two schedulers may overlap their reads; only the last timer stays.
    _outboxRetryTimer?.cancel();
    _outboxRetryTimer = Timer(
      delay < _minimumRetryDelay ? _minimumRetryDelay : delay,
      () {
        _outboxRetryTimer = null;
        unawaited(_flushOutbox());
      },
    );
  }

  /// Delivers MLS control messages (I34). One worker runs at a time; a call
  /// while it runs asks for one more pass. It never throws, so callers may
  /// leave its future unawaited.
  Future<void> _flushMlsOutbox() => _trackBackground(_flushMlsOutboxRun);

  Future<void> _flushMlsOutboxRun() async {
    if (_flushingMlsOutbox) {
      _flushMlsOutboxRequested = true;
      return;
    }
    _flushingMlsOutbox = true;
    final done = _mlsOutboxPassDone = Completer<void>();
    try {
      do {
        _flushMlsOutboxRequested = false;
        try {
          await _flushMlsOutboxOnce();
          _mlsOutboxLocalFailures = 0;
        } catch (_) {
          // A local storage failure leaves every item queued; the retry
          // timer tries again with backoff, even for an item that names no
          // due time.
          _mlsOutboxLocalFailures++;
        }
      } while (_flushMlsOutboxRequested && !_disposed);
    } finally {
      _flushingMlsOutbox = false;
      _mlsOutboxPassDone = null;
      done.complete();
      unawaited(_scheduleMlsOutboxRetry());
      // Application messages held behind a control message may go now.
      unawaited(_flushOutbox());
    }
  }

  /// One pass over the MLS outbox. Messages of one conversation go strictly
  /// in order, and a message that is waiting or failed holds back every
  /// later one of its conversation, because an overtaking commit or Welcome
  /// would fork the group. Other conversations carry on.
  Future<void> _flushMlsOutboxOnce() async {
    final current = session;
    final client = api;
    if (current == null || client == null || _mlsCrypto == null) return;
    final ownerGeneration = _sessionGeneration;
    final messages = await localStore.pendingMlsMessages();
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    // Items settled some other way no longer need finishing.
    _mlsAcceptedUnfinished.removeWhere(
      (key) => !messages.any((message) => message.idempotencyKey == key),
    );
    final byConversation = <String, List<PendingMlsMessage>>{};
    for (final message in messages) {
      byConversation
          .putIfAbsent(message.conversationId, () => <PendingMlsMessage>[])
          .add(message);
    }
    final failed = <String, PausedMlsUpdate>{};
    final now = DateTime.now().toUtc();
    for (final entry in byConversation.entries) {
      // A conversation paused by its own sync failure keeps its queued
      // commits and Welcomes untouched, unsent and unfinished (C1 P1): its
      // group must not move until a replay has applied the missed events.
      if (conversationSyncPaused(entry.key)) continue;
      for (final message in entry.value) {
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        if (message.terminal) {
          failed[entry.key] = await _pausedMlsUpdate(message);
          if (!_syncOwnerActive(current, ownerGeneration)) return;
          break;
        }
        if (message.nextAttemptAt?.isAfter(now) ?? false) break;
        final isBundle = message.kind == MlsCommitBundle.kind;
        try {
          if (_mlsAcceptedUnfinished.contains(message.idempotencyKey)) {
            // The server already accepted it; only finishing it here
            // failed. Sending it again could meet a refusal (this device
            // removed meanwhile, say) that would drop an accepted commit.
          } else if (isBundle) {
            await client.sendMlsCommitBundle(
              current.token,
              message.conversationId,
              idempotencyKey: message.idempotencyKey,
              bundle: MlsCommitBundle.decode(message.payload),
            );
          } else {
            await client.sendMlsMessage(
              current.token,
              message.conversationId,
              kind: message.kind,
              payload: message.payload,
              idempotencyKey: message.idempotencyKey,
              recipientDeviceId: message.recipientDeviceId,
              revocationDeviceId: message.revocationDeviceId,
            );
          }
        } catch (err) {
          if (!_syncOwnerActive(current, ownerGeneration)) return;
          if (err is ApiException && err.statusCode == 401) {
            await _clearLocalSession(
              preserveDeviceIdentity: true,
              keepDrafts: true,
              preserveOutbox: true,
              drainSyncOwner: false,
            );
            return;
          }
          final backoff = isBundle && err is ApiException
              ? _selfUpdateRefusal(message, err)
              : null;
          if (backoff != null) {
            // A self-update is optional: a refusal the server gives after
            // its duplicate check drops it, so it does not pause the
            // conversation, and the policy waits before trying again.
            await _mlsCrypto?.abandonCommitBundle(message);
            if (!_syncOwnerActive(current, ownerGeneration)) return;
            _selfUpdatePolicyFor(
              current,
            )?.recordBackoff(message.conversationId, DateTime.now(), backoff);
            await _saveSelfUpdates();
            if (err is ApiException && err.statusCode == 409) {
              _mlsReconcileRequested = true;
              unawaited(_catchUpSyncEvents());
            }
            break;
          }
          if (isBundle &&
              err is ApiException &&
              _refusedBundle(err) &&
              !_isUpdateOnlyBundle(message)) {
            // Another commit won this epoch, or the change is no longer
            // valid. The staged commit was never merged, so dropping it
            // leaves this device in step with the group (card I51). Catch
            // up, then reconcile again: at once on a new epoch, otherwise
            // after the change's backoff.
            // One exception: a DM two devices set up at once. The server
            // has the other one's group, so this device's half, which
            // nobody else is in, goes too and its Welcome can be joined.
            final otherFirst = (err.serverCode == 'mls_not_in_group' ||
                    err.serverCode == 'mls_epoch_conflict') &&
                (await _newConversations?.abandonNewConversation(
                      message,
                      added: err.serverCode == 'mls_epoch_conflict',
                    ) ??
                    false);
            if (otherFirst) {
              unawaited(refreshApprovalHoldSummary(message.conversationId));
            } else {
              await _mlsCrypto?.abandonCommitBundle(message);
            }
            // The retry maps belong to this session; once it ended they
            // were cleared and must stay so.
            if (!_syncOwnerActive(current, ownerGeneration)) return;
            if (err.serverCode == 'mls_group_full' &&
                MlsCommitBundle.decode(message.payload).removed.isNotEmpty) {
              _mlsRemovalsFirst.add(message.conversationId);
            }
            _mlsBundleRefused(message);
            _mlsReconcileRequested = true;
            unawaited(_catchUpSyncEvents());
            break;
          }
          final terminal = await _recordMlsOutboxFailure(message, err);
          if (terminal) {
            failed[entry.key] = await _pausedMlsUpdate(message);
            if (!_syncOwnerActive(current, ownerGeneration)) return;
          }
          break;
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        try {
          if (isBundle) {
            await _mlsCrypto?.completeCommitBundle(message);
          } else {
            await localStore.removePendingMlsMessage(message.idempotencyKey);
          }
        } catch (err) {
          // Accepted but not finished here: it is never dropped, and it
          // holds back the rest of its conversation until a timed retry
          // finishes it.
          if (!_syncOwnerActive(current, ownerGeneration)) return;
          _mlsAcceptedUnfinished.add(message.idempotencyKey);
          await _recordMlsFinishFailure(message, err);
          break;
        }
        _mlsAcceptedUnfinished.remove(message.idempotencyKey);
        if (isBundle) {
          final bundle = MlsCommitBundle.decode(message.payload);
          if (bundle.added.isNotEmpty &&
              _syncOwnerActive(current, ownerGeneration)) {
            unawaited(
              _trackBackground(
                () => _deliverInfoAfterAdd(
                  current,
                  ownerGeneration,
                  message.conversationId,
                ),
              ),
            );
          }
          // Sends held for this removal (D68) go once reconcile confirms it,
          // and additions that waited for its leaves are staged next (D146).
          if (bundle.removed.isNotEmpty &&
              (_mlsRemovalsFirst.remove(message.conversationId) ||
                  _removalHolds.containsKey(message.conversationId))) {
            _mlsReconcileRequested = true;
            unawaited(_catchUpSyncEvents());
          }
          // A self-update, and any commit that removes someone, carries an
          // update path: this device's leaf key is fresh again.
          if (bundle.isUpdateOnly || bundle.removed.isNotEmpty) {
            _selfUpdatePolicyFor(
              current,
            )?.recordPathCommit(message.conversationId, DateTime.now());
            await _saveSelfUpdates();
          }
        }
      }
    }
    if (!mapEquals(failed, _failedMlsConversations)) {
      _failedMlsConversations
        ..clear()
        ..addAll(failed);
      // A held send to a paused conversation reports the pause.
      _removalHoldsSettled();
      notifyListeners();
    }
  }

  /// A commit bundle the server will never accept as sent: it is dropped
  /// and the change is worked out again from the current group.
  static bool _refusedBundle(ApiException err) =>
      err.statusCode == 409 ||
      err.statusCode == 403 ||
      err.statusCode == 400 ||
      err.statusCode == 422;

  /// Brings every group this device is in up to date with the server's
  /// membership (card I51): member devices not in the group are added and
  /// devices of accounts that left are removed, in one staged commit per
  /// group. Only the coordinator device acts at once; the others step in if
  /// a change is still pending a few minutes later.
  Future<void> _reconcileMlsMembership() async {
    final current = session;
    final client = api;
    final mls = _mlsCrypto;
    if (current == null || client == null || mls == null) return;
    // Results are recorded only for the session that ran the pass: the
    // retry maps of one that ended were cleared and stay so.
    final ownerGeneration = _sessionGeneration;
    try {
      await _reconcileMlsMembershipOnce(current, client, mls);
      if (_syncOwnerActive(current, ownerGeneration)) {
        _mlsStepSettled('reconcile', failed: false);
      }
    } catch (err) {
      // The pending-changes list could not be read: try again later, not
      // only on the next catch-up something else starts.
      if ((err is! ApiException || err.statusCode != 401) &&
          _syncOwnerActive(current, ownerGeneration)) {
        _mlsStepSettled('reconcile', failed: true);
      }
      rethrow;
    } finally {
      // Every pass, failed or not, re-arms the wake for the earliest change
      // still backing off.
      if (_syncOwnerActive(current, ownerGeneration)) _armMlsRetryWake();
    }
  }

  /// [changes] without the removal of this device's own leaf: no device can
  /// commit that, and one in the list would fail the removals next to it.
  static List<MlsPendingChange> _withoutOwnLeaf(
    List<MlsPendingChange> changes,
    String? deviceId,
  ) {
    bool own(MlsDeviceRef ref) => ref.deviceId == deviceId;
    if (!changes.any((change) => change.remove.any(own))) return changes;
    return MlsPendingChanges(
      [
        for (final change in changes)
          if (!change.remove.any(own))
            change
          else if (change.add.isNotEmpty || change.remove.length > 1)
            change.removing(change.remove.where((ref) => !own(ref)).toList()),
      ],
      // As [_updateRemovalHolds] reads a list without the flag.
      cut: changes is MlsPendingChanges && changes.cut != null
          ? changes.cut
          : changes.every((change) => change.truncated),
    );
  }

  Future<void> _reconcileMlsMembershipOnce(
    Session current,
    ApiClient client,
    MlsConversationCryptoService mls,
  ) async {
    final ownerGeneration = _sessionGeneration;
    // Holds set after this point are newer than the list (D68).
    final holdSeq = _removalHoldSeq;
    final changes = _withoutOwnLeaf(
      await client.mlsPendingChanges(current.token),
      current.deviceId,
    );
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    // Only conversations whose discovery finishes in this pass count as
    // covered (review fix): a change listed at a stale epoch, still backing
    // off or waiting for its coordinator is skipped here, and the audit
    // must not skip it as well.
    final covered = <String>{};
    _l1Joins.reported = covered;
    await _loadMissingJoins(current);
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    final now = DateTime.now().toUtc();
    final stillPending = <String>{};
    var staged = false;
    var failed = false;
    for (final change in changes) {
      final key = _pendingChangeKey(change);
      stillPending.add(key);
      final firstSeen = _mlsPendingSeen.putIfAbsent(key, () {
        final left = _mlsAddsLeft.remove(change.conversationId);
        return left != null &&
                change.remove.isEmpty &&
                change.add.every((ref) => left.devices.contains(ref.deviceId))
            ? left.since
            : now;
      });
      // A change whose bundle was refused is neither claimed nor staged
      // again until its backoff passes.
      if (_mlsChangeWaiting(change.conversationId, change.epoch, now)) {
        continue;
      }
      // C4: a commit of this device's own while it leaves would void the
      // leave proof it just sent (receivers drop it on the leaver's next
      // commit). Another member commits it, or the next pass does.
      if (_leavingRecordGroups.contains(change.conversationId)) continue;
      // The device that made the change commits it too, without waiting.
      final coordinator = change.coordinatorDeviceId == null ||
          change.coordinatorDeviceId == current.deviceId ||
          _mlsReconcileNow.contains(change.conversationId);
      // Only additions claim key packages, so only they wait longer.
      final waited = now.difference(firstSeen);
      final addsWait = !coordinator && waited < _reconcileWait;
      if (addsWait && (change.remove.isEmpty || waited < reconcileFallback)) {
        continue;
      }
      // Each conversation is reconciled on its own: one refusal (a device
      // the server lists that is already a member, say) must not stop the
      // others. A failed one stays pending and is tried on the next pass.
      try {
        if (await _hasPendingMlsWork(change.conversationId)) continue;
        final local = await mls.groupEpoch(change.conversationId);
        // Behind or ahead of the server means sync is not finished yet.
        if (local == null || local.pending || local.epoch != change.epoch) {
          continue;
        }
        // D146: the group is full and something can be removed. No device is
        // looked up and no key package is claimed until the removals landed.
        if (change.remove.isEmpty) {
          _mlsRemovalsFirst.remove(change.conversationId);
        }
        final removalsOnly =
            addsWait || _mlsRemovalsFirst.contains(change.conversationId);
        // L1 (D94): only devices on their account's approved list are
        // claimed and added; the rest wait, and no key package is spent.
        final discovery = mls is ApprovedDeviceDiscoveryCryptoService
            ? mls as ApprovedDeviceDiscoveryCryptoService
            : null;
        List<MlsDeviceRef>? discovered;
        var discoveryComplete = false;
        if (removalsOnly) {
          discovered = const [];
        } else if (discovery != null) {
          try {
            discovered = await _discoverApprovedAdds(
              current,
              client,
              discovery,
              change.conversationId,
              removing: {for (final ref in change.remove) ref.accountId},
            );
            discoveryComplete = true;
            covered.add(change.conversationId);
          } catch (err) {
            if (err is ApiException && err.statusCode == 401) rethrow;
            if (change.remove.isEmpty) rethrow;
            // Discovery failure authorizes no additions, but must not prevent
            // removing a leaf. Never fall back to server-enumerated adds.
            discovered = const [];
          }
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        if (discoveryComplete && discovered!.isEmpty) {
          // Every approved device is a leaf already: no gap to report.
          await _noteMissingJoins(change.conversationId, const <String>{}, now);
        }
        if (discovered != null && discoveryComplete) {
          // Only the tree resolves a gap, never a claimed package. Noted
          // before the hold below may throw, so a held add still shows.
          await _noteMissingJoins(
            change.conversationId,
            AppStateL1Joins._gapAccounts(discovered),
            now,
          );
        }
        final approvedAdds = await _approvedForAdd(discovered ?? change.add);
        if (approvedAdds.isEmpty &&
            change.add.isNotEmpty &&
            change.remove.isEmpty) {
          throw DeviceListNotApprovedException([
            for (final item in change.add) item.deviceId,
          ]);
        }
        final adds = approvedAdds.isEmpty
            ? const <DeviceKeyPackage>[]
            : discovered != null
                ? await _claimListedDevices(
                    current,
                    client,
                    change.conversationId,
                    discovered,
                    stillOwner: () =>
                        _syncOwnerActive(current, ownerGeneration),
                  )
                : await client.claimDeviceKeyPackages(
                    current.token,
                    change.conversationId,
                    approvedAdds,
                  );
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        if (adds.isEmpty && change.remove.isEmpty) continue;
        await mls.stageMembershipChange(
          change.conversationId,
          adds: adds,
          removes: change.remove,
        );
        _mlsReconcileNow.remove(change.conversationId);
        if (addsWait && change.add.isNotEmpty) {
          _mlsAddsLeft[change.conversationId] = (
            since: firstSeen,
            devices: {for (final ref in change.add) ref.deviceId},
          );
        }
        staged = true;
      } catch (err) {
        // A revoked session ends the whole pass; anything else is local to
        // this conversation.
        if (err is ApiException && err.statusCode == 401) rethrow;
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        failed = true;
        // Removals this device cannot make alone (C4: unproven) must not
        // hold back additions that may fit by now: the next try has both.
        _mlsRemovalsFirst.remove(change.conversationId);
        // Not claimed again on every catch-up: it waits out a backoff.
        _mlsChangeFailed(change.conversationId, change.epoch);
        // Body-free: no conversation, device or server text.
        developer.log(
          'mls_reconcile_conversation_failed '
          '${err is ApiException ? err.statusCode : err.runtimeType}',
          name: 'veritra.sync',
        );
      }
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    _mlsPendingSeen.removeWhere((key, _) => !stillPending.contains(key));
    for (final waiting in [_mlsReconcileNow, _mlsRemovalsFirst]) {
      waiting.removeWhere(
        (conversationId) =>
            !changes.any((change) => change.conversationId == conversationId),
      );
    }
    _mlsAddsLeft.removeWhere(
      (conversationId, _) =>
          !changes.any((change) => change.conversationId == conversationId),
    );
    // A change the server no longer lists, or lists at another epoch, starts
    // afresh.
    _mlsChangeRetries.removeWhere(
      (conversationId, retry) => !changes.any(
        (change) =>
            change.conversationId == conversationId &&
            change.epoch == retry.epoch,
      ),
    );
    if (failed) _mlsReconcileRequested = true;
    try {
      await _updateRemovalHolds(changes, holdSeq, current, client, mls);
    } catch (err) {
      // The holds stay as they were and are looked at on the next pass; a
      // commit staged above still goes out.
      if (err is ApiException && err.statusCode == 401) rethrow;
      _mlsReconcileRequested = true;
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    if (staged) await _flushMlsOutbox();
  }

  /// The device ids of [adds] that the approved-device lists approve now.
  /// Without an L1 engine every id passes here: such an engine does no MLS
  /// (the native one gates each add again with the pinned key).
  Future<List<String>> _approvedForAdd(List<MlsDeviceRef> adds) async {
    final pins = _deviceListPins;
    if (pins == null) return [for (final item in adds) item.deviceId];
    final out = <String>[];
    for (final item in adds) {
      try {
        if (await pins.approvedKey(item.accountId, item.deviceId) != null) {
          out.add(item.deviceId);
        }
      } on Object {
        // Unavailable: not added now.
      }
    }
    return out;
  }

  Future<List<MlsDeviceRef>> _discoverApprovedAdds(
    Session current,
    ApiClient client,
    ApprovedDeviceDiscoveryCryptoService discovery,
    String conversationId, {
    bool creating = false,
    Set<String>? only,
    Set<String> removing = const <String>{},
  }) async {
    final members = await client.conversationMembers(
      current.token,
      conversationId,
    );
    // Nobody but its two people is ever added to a direct chat, whoever the
    // server lists in it.
    final people = only ?? await _directChats?.directChatPeople(conversationId);
    final memberIds = {
      for (final member in members)
        if (people == null || people.contains(member.accountId))
          member.accountId,
    };
    // Accounts that already hold a leaf are examined as well (the native
    // call adds them), except one this change removes from the
    // conversation: a departing account never gains a device. A device
    // revoke keeps its account in the list, so its siblings still join.
    final listed = await discovery.missingApprovedDevices(
      creating ? null : conversationId,
      memberIds,
      excluding: removing.difference(memberIds),
    );
    // C3: in a private channel's group, a server-proposed account nobody
    // here picked is left out before a key package is claimed for it.
    final missing = await _privateChannelRefs(conversationId, [
      for (final ref in listed)
        if (people == null || people.contains(ref.accountId)) ref,
    ]);
    // The server and native commit format cap each bundle at 256 changes.
    return missing.take(256).toList();
  }

  void _checkDiscoveredPackages(
    List<MlsDeviceRef> requested,
    List<DeviceKeyPackage> packages,
  ) {
    final expected = requested.toSet();
    final seen = <String>{};
    for (final package in packages) {
      if (!expected.contains((
            accountId: package.accountId,
            deviceId: package.deviceId,
          )) ||
          !seen.add(package.deviceId)) {
        throw const FormatException('unexpected claimed device');
      }
    }
  }

  /// How long a device that is not the change's coordinator waits before it
  /// commits the change itself: its removals after this time, its additions
  /// after [_reconcileWait]. The wake armed by [_armMlsRetryWake] makes a
  /// pass run when this ends, so the fallback does not depend on a sync event
  /// arriving by chance.
  @visibleForTesting
  Duration reconcileFallback = const Duration(minutes: 3);

  /// How much longer than [reconcileFallback] this device waits before it adds
  /// devices, as a part of it: random per run, up to two thirds (2 minutes).
  /// The members of a group see a change at the same moment. Without this all
  /// of them would claim a single-use key package at once, and only one commit
  /// can win.
  @visibleForTesting
  double reconcileSpread = Random().nextDouble() * 2 / 3;

  Duration get _reconcileWait => reconcileFallback * (1 + reconcileSpread);

  /// A little past the fallback, so a timer that fires early by a clock
  /// rounding still finds it over.
  static const _reconcileFallbackMargin = Duration(seconds: 1);

  // Membership changes that failed or whose commit bundle the server refused
  // back off (TASK-029). Plan defaults for bug-hunt Q-003 and Q-005: a
  // bounded, capped backoff and no terminal pause, since no source shows
  // which refusals are permanent. A change is neither claimed nor staged
  // again for [mlsRetryBase], doubling per attempt up to [mlsRetryCap], so a
  // permanent refusal costs at most one key-package claim and one bundle
  // per cap interval. A new epoch (another commit landed: a 409 epoch
  // conflict) or the change leaving the server's list starts it afresh.
  // Memory only; a restart or a session change resets it.

  /// The first wait after a failed MLS membership change or catch-up step.
  @visibleForTesting
  Duration mlsRetryBase = const Duration(seconds: 1);

  /// The longest wait between two attempts of one change or step.
  @visibleForTesting
  Duration mlsRetryCap = const Duration(minutes: 10);

  /// Per conversation: the epoch the change failed at, how often, and when
  /// it may go again. A null [due] has been handed to a pass already.
  final Map<String, ({int epoch, int attempts, DateTime? due})>
      _mlsChangeRetries =
      <String, ({int epoch, int attempts, DateTime? due})>{};

  /// Per catch-up step ('revocations', 'reconcile') that failed as a whole
  /// or in part: how often in a row, and when the wake retries it.
  final Map<String, ({int attempts, DateTime? due})> _mlsStepRetries =
      <String, ({int attempts, DateTime? due})>{};

  /// One timer for the earliest deadline above, so an idle session still
  /// reconciles when a backoff ends. Separate from the catch-up and outbox
  /// retry timers, which a successful catch-up or an empty outbox cancel.
  Timer? _mlsRetryWake;

  Duration _mlsRetryDelay(int attempts) {
    var delay = mlsRetryBase;
    for (var i = 1; i < attempts && delay < mlsRetryCap; i++) {
      delay *= 2;
    }
    return delay > mlsRetryCap ? mlsRetryCap : delay;
  }

  /// Backs off the change of [conversationId] at [epoch] after a failure.
  void _mlsChangeFailed(String conversationId, int epoch) {
    final previous = _mlsChangeRetries[conversationId];
    final attempts =
        previous != null && previous.epoch == epoch ? previous.attempts + 1 : 1;
    _mlsChangeRetries[conversationId] = (
      epoch: epoch,
      attempts: attempts,
      due: DateTime.now().toUtc().add(_mlsRetryDelay(attempts)),
    );
  }

  /// Whether the change of [conversationId] at [epoch] still waits out its
  /// backoff at [now]. A change that may go takes its deadline with it, so
  /// the wake does not fire for it again while the attempt runs.
  bool _mlsChangeWaiting(String conversationId, int epoch, DateTime now) {
    final retry = _mlsChangeRetries[conversationId];
    if (retry == null) return false;
    if (retry.epoch != epoch) {
      _mlsChangeRetries.remove(conversationId);
      return false;
    }
    final due = retry.due;
    if (due == null) return false;
    if (now.isBefore(due)) return true;
    _mlsChangeRetries[conversationId] = (
      epoch: retry.epoch,
      attempts: retry.attempts,
      due: null,
    );
    return false;
  }

  /// Records how a catch-up [step] went. A failed one is retried by the
  /// wake after a backoff that grows while it keeps failing; it runs on
  /// every catch-up meanwhile, as before.
  void _mlsStepSettled(String step, {required bool failed}) {
    if (failed) {
      final attempts = (_mlsStepRetries[step]?.attempts ?? 0) + 1;
      _mlsStepRetries[step] = (
        attempts: attempts,
        due: DateTime.now().toUtc().add(_mlsRetryDelay(attempts)),
      );
    } else if (_mlsStepRetries.remove(step) == null) {
      return;
    }
    _armMlsRetryWake();
  }

  /// The server refused the membership bundle [message] for good or for
  /// this epoch: its change backs off. A revocation commit has its own path.
  void _mlsBundleRefused(PendingMlsMessage message) {
    final MlsCommitBundle bundle;
    try {
      bundle = MlsCommitBundle.decode(message.payload);
    } catch (_) {
      return;
    }
    if (bundle.revocationDeviceId != null) return;
    _mlsChangeFailed(message.conversationId, bundle.epoch);
    _armMlsRetryWake();
  }

  /// Arms the wake for the earliest backoff deadline, replacing any earlier
  /// one. It belongs to the session that armed it: once that session ends
  /// or sync restarts, it does nothing.
  void _armMlsRetryWake() {
    _mlsRetryWake?.cancel();
    _mlsRetryWake = null;
    final owner = session;
    if (_disposed || owner == null) return;
    DateTime? earliest;
    for (final due in _mlsRetryDeadlines()) {
      if (earliest == null || due.isBefore(earliest)) earliest = due;
    }
    if (earliest == null) return;
    final generation = _sessionGeneration;
    final delay = earliest.difference(DateTime.now().toUtc());
    _mlsRetryWake = Timer(
      delay < _minimumRetryDelay ? _minimumRetryDelay : delay,
      () {
        _mlsRetryWake = null;
        if (_disposed) return;
        if (!_syncOwnerActive(owner, generation)) {
          // A rotated token or a sync restart keeps this device signed in:
          // its backoffs are still in place (a session end clears them and
          // cancels this timer), so the wake moves to the live owner instead
          // of being lost.
          final live = session;
          if (live != null &&
              live.baseUrl == owner.baseUrl &&
              live.accountId == owner.accountId &&
              live.deviceId == owner.deviceId) {
            _armMlsRetryWake();
          }
          return;
        }
        // Hand every expired deadline to the catch-up below, so a pass that
        // cannot reach the change (a failed fetch, say) does not re-fire the
        // wake at once.
        _consumeMlsRetryDeadlines(DateTime.now().toUtc());
        _mlsReconcileRequested = true;
        unawaited(_catchUpSyncEvents());
        _armMlsRetryWake();
      },
    );
  }

  Iterable<DateTime> _mlsRetryDeadlines() sync* {
    for (final retry in _mlsChangeRetries.values) {
      final due = retry.due;
      if (due != null) yield due;
    }
    for (final retry in _mlsStepRetries.values) {
      final due = retry.due;
      if (due != null) yield due;
    }
    // A change this device left to its coordinator becomes its own to commit
    // when the fallback ends. A deadline already past is not listed: the
    // pass that found it over has acted on it, and a change that still
    // cannot be staged (sync not finished, say) is retried by the backoffs
    // above, not by a wake that would fire again at once.
    final now = DateTime.now().toUtc();
    for (final firstSeen in _mlsPendingSeen.values) {
      for (final wait in [reconcileFallback, _reconcileWait]) {
        final due = firstSeen.add(wait + _reconcileFallbackMargin);
        if (due.isAfter(now)) yield due;
      }
    }
    if (_blocksRetryAt case final due? when !blocksLoaded && due.isAfter(now)) {
      yield due;
    }
    for (final firstSeen in _revocationSeen.values) {
      final due = firstSeen.add(_reconcileWait + _reconcileFallbackMargin);
      if (due.isAfter(now)) yield due;
    }
  }

  void _consumeMlsRetryDeadlines(DateTime now) {
    for (final entry in _mlsChangeRetries.entries.toList()) {
      final due = entry.value.due;
      if (due != null && !due.isAfter(now)) {
        _mlsChangeRetries[entry.key] = (
          epoch: entry.value.epoch,
          attempts: entry.value.attempts,
          due: null,
        );
      }
    }
    for (final entry in _mlsStepRetries.entries.toList()) {
      final due = entry.value.due;
      if (due != null && !due.isAfter(now)) {
        _mlsStepRetries[entry.key] = (
          attempts: entry.value.attempts,
          due: null,
        );
      }
    }
  }

  /// Drops every backoff and the wake: the session ended or the app closes.
  void _resetMlsRetries() {
    _mlsRetryWake?.cancel();
    _mlsRetryWake = null;
    _mlsChangeRetries.clear();
    _mlsStepRetries.clear();
    // Held sends belong to the session that ended: they wake and give up.
    // The stored holds stay for this device's next session.
    _removalHolds.clear();
    _removalHoldsLoaded = null;
    _removalHoldsSettled();
  }

  /// A floor on retry timers, so an item a pass cannot send yet never
  /// turns the retry timer into a busy loop.
  static const _minimumRetryDelay = Duration(milliseconds: 100);

  static String _pendingChangeKey(MlsPendingChange change) => <String>[
        change.conversationId,
        '${change.epoch}',
        ...change.add.map((item) => '+${item.deviceId}'),
        ...change.remove.map((item) => '-${item.deviceId}'),
      ].join('|');

  /// Records one delivery failure and says whether it is terminal. Server
  /// rejections are terminal, and so are local errors that cannot pass by
  /// themselves: an item that does not decode, a bad argument, a durable
  /// storage error (TASK-052). They pause the conversation, with the item
  /// kept, until the person retries or discards it (D134, bug-hunt
  /// Q-006). Connection problems, busy servers, a malformed
  /// response, transient storage errors and unknown errors retry with
  /// bounded exponential backoff.
  Future<bool> _recordMlsOutboxFailure(
    PendingMlsMessage message,
    Object error,
  ) async {
    final apiError = error is ApiException ? error : null;
    final bool terminal;
    final String failureClass;
    if (apiError != null) {
      terminal = !_isTransientSyncError(apiError);
      failureClass = terminal
          ? 'terminal:${apiError.statusCode}:${apiError.serverCode ?? 'rejected'}'
          : 'retryable:${apiError.statusCode}';
    } else if (_isDurableLocalError(error)) {
      terminal = true;
      failureClass = 'terminal:local:${error.runtimeType}';
    } else {
      terminal = false;
      failureClass = error is ApiResponseException
          ? 'retryable:response'
          : error is SocketException ||
                  error is TimeoutException ||
                  error is HttpException ||
                  error is HandshakeException
              ? 'retryable:network'
              : _isTransientSyncError(error)
                  ? 'retryable:local'
                  : 'retryable:unknown';
    }
    final exponent = min(message.attemptCount, 8);
    await localStore.recordMlsOutboxFailure(
      message.idempotencyKey,
      failureClass: failureClass,
      terminal: terminal,
      nextAttemptAt: terminal
          ? null
          : DateTime.now().toUtc().add(Duration(seconds: 1 << exponent)),
    );
    return terminal;
  }

  /// A local error a retry cannot fix. A malformed server response is a
  /// [FormatException] too, but the next answer may be fine.
  static bool _isDurableLocalError(Object error) =>
      (error is FormatException && error is! ApiResponseException) ||
      error is ArgumentError ||
      _isDurableStorageError(error);

  /// Items the server accepted whose local finishing (merging the commit,
  /// or removing the item) failed; the next pass only finishes them. Memory
  /// only: after a restart the item is sent again, and the server answers
  /// a repeated idempotency key with the original result.
  final Set<String> _mlsAcceptedUnfinished = <String>{};

  /// Consecutive MLS outbox passes or queue reads that failed locally.
  int _mlsOutboxLocalFailures = 0;

  /// Records that the server accepted [message] but finishing it here
  /// failed with [error]. Always a timed retry with the item's own backoff,
  /// never terminal: the group already moved on with it (TASK-030).
  Future<void> _recordMlsFinishFailure(
    PendingMlsMessage message,
    Object error,
  ) async {
    // Body-free: no conversation, device or server text.
    developer.log(
      'mls_outbox_finish_failed ${error.runtimeType}',
      name: 'veritra.sync',
    );
    final exponent = min(message.attemptCount, 8);
    await localStore.recordMlsOutboxFailure(
      message.idempotencyKey,
      failureClass: 'retryable:finish',
      terminal: false,
      nextAttemptAt: DateTime.now().toUtc().add(
            Duration(seconds: 1 << exponent),
          ),
    );
  }

  /// The wait after [failures] consecutive local storage failures of an
  /// outbox worker: 1 s, doubling to 256 s, like an item's own retries.
  static Duration _localRetryDelay(int failures) =>
      Duration(seconds: 1 << min(max(failures - 1, 0), 8));

  Future<void> _scheduleMlsOutboxRetry() =>
      _trackBackground(_scheduleMlsOutboxRetryRun);

  Future<void> _scheduleMlsOutboxRetryRun() async {
    _mlsOutboxRetryTimer?.cancel();
    _mlsOutboxRetryTimer = null;
    // Armed only for the session that read the queue (see
    // [_scheduleOutboxRetry]).
    final owner = session;
    final generation = _sessionGeneration;
    if (_disposed || owner == null || api == null || _mlsCrypto == null) {
      return;
    }
    final List<PendingMlsMessage> messages;
    try {
      messages = await localStore.pendingMlsMessages();
    } catch (_) {
      // Unreadable queue: try again later rather than wait for a wake.
      if (_disposed || !_syncOwnerActive(owner, generation)) return;
      _mlsOutboxLocalFailures++;
      _armMlsOutboxRetry(_localRetryDelay(_mlsOutboxLocalFailures));
      return;
    }
    // Only the head of each conversation can be sent next; a conversation
    // with a terminal message stays paused. A head that fell due since the
    // worker looked is scheduled at once, or it would wait for the next
    // wake.
    final heads = <String, PendingMlsMessage>{};
    for (final message in messages) {
      heads.putIfAbsent(message.conversationId, () => message);
    }
    final now = DateTime.now().toUtc();
    DateTime? earliest;
    for (final head in heads.values) {
      final due = head.nextAttemptAt;
      if (head.terminal || due == null) continue;
      if (earliest == null || due.isBefore(earliest)) earliest = due;
    }
    var delay = earliest?.difference(now);
    // After a local failure the stored due times may be stale or missing
    // (the failure could not be recorded), so wait at least the local
    // backoff: a due head would otherwise be retried at the floor forever.
    if (_mlsOutboxLocalFailures > 0) {
      final fallback = _localRetryDelay(_mlsOutboxLocalFailures);
      if (delay == null || delay < fallback) delay = fallback;
    }
    if (delay == null || _disposed || !_syncOwnerActive(owner, generation)) {
      return;
    }
    _armMlsOutboxRetry(delay);
  }

  void _armMlsOutboxRetry(Duration delay) {
    // Two schedulers may overlap their reads; only the last timer stays.
    _mlsOutboxRetryTimer?.cancel();
    _mlsOutboxRetryTimer = Timer(
      delay < _minimumRetryDelay ? _minimumRetryDelay : delay,
      () {
        _mlsOutboxRetryTimer = null;
        unawaited(_flushMlsOutbox());
      },
    );
  }

  /// Conversations whose MLS control message failed for good (I34): the
  /// server refused it, or this device could not send it. They stay paused,
  /// with the message kept so nothing overtakes it, until the person picks
  /// [retryMlsUpdate] or [discardMlsUpdate] (D134), or leaves the chat.
  bool mlsConversationFailed(String conversationId) =>
      _failedMlsConversations.containsKey(conversationId);

  /// D134: the control message that pauses [conversationId], as the last
  /// outbox pass found it; null when the conversation is not paused by one.
  /// The chat offers Discard only when it is discardable, and hands its key
  /// to [discardMlsUpdate].
  PausedMlsUpdate? pausedMlsUpdate(String conversationId) =>
      _failedMlsConversations[conversationId];

  /// Marks [conversationIds] as paused by a failed control message, for
  /// widget tests.
  @visibleForTesting
  void debugMlsConversationFailed(Set<String> conversationIds,
      {bool discardable = true}) {
    _failedMlsConversations
      ..clear()
      ..addAll(<String, PausedMlsUpdate>{
        for (final id in conversationIds)
          id: (idempotencyKey: 'paused_$id', discardable: discardable),
      });
    notifyListeners();
  }

  /// D134 (bug-hunt c6ed/Q-006): sends the control message that pauses
  /// [conversationId] again, under its own idempotency key, so a server that
  /// already took it answers with the original result. The terminal mark is
  /// cleared inside the session queue, so a [discardMlsUpdate] queued behind
  /// this finds the message in flight and leaves it alone. Completes after
  /// the outbox pass that carries it; failing again pauses again. Runs as
  /// [Ops.mlsUpdate], apart from the composer's [Ops.send].
  Future<void> retryMlsUpdate(String conversationId) async {
    final owner = session;
    if (owner == null || _mlsCrypto == null) return;
    final ownerGeneration = _sessionGeneration;
    var settle = false;
    await _runScoped(Ops.mlsUpdate, () async {
      final head = await _pausedMlsHead(conversationId, owner, ownerGeneration);
      if (head == null) return;
      await localStore.retryPendingMlsMessage(head.idempotencyKey);
      settle = true;
    });
    if (settle && _syncOwnerActive(owner, ownerGeneration)) {
      await _settleMlsOutbox();
    }
  }

  /// D134: drops the commit bundle [idempotencyKey] that pauses
  /// [conversationId], the way a server refusal does (card I51). It acts
  /// only while that bundle is still the conversation's terminal head, so
  /// a double tap, or a tap on a notice drawn before an earlier discard,
  /// never drops a later update the person has not seen.
  ///
  /// Safe for ordering: a terminal item was never accepted (the server
  /// refused it, or it failed here before or at the request), its commit
  /// was staged and never merged, and no later commit can be staged on top
  /// of it, so this device stays at the group's epoch and every message
  /// queued behind it stays valid. What it carried fares as after a
  /// refusal: a membership change the server still lists is made again by
  /// reconcile after its backoff, with sends held while it removes someone
  /// (D68); a revocation is made again by its coordinator while the server
  /// lists it pending; a self-update waits out its backoff; a role change
  /// is not made, and the result says so, for the person to make it again.
  ///
  /// A group's first bundle (epoch 0) is refused: the server would never
  /// learn of the group, reconcile could never add anyone to it, and a DM
  /// would have no way back. Retry, or leaving the chat (D70), stays.
  ///
  /// Only a message still terminal inside the session queue is dropped,
  /// never one a retry is sending. Completes after the outbox pass that
  /// follows, which releases held messages. Runs as [Ops.mlsUpdate]; a
  /// refusal is that op's error.
  Future<MlsUpdateDiscard> discardMlsUpdate(
      String conversationId, String idempotencyKey) async {
    final owner = session;
    final mls = _mlsCrypto;
    if (owner == null || mls == null) return MlsUpdateDiscard.notDone;
    final ownerGeneration = _sessionGeneration;
    var outcome = MlsUpdateDiscard.notDone;
    await _runScoped(Ops.mlsUpdate, () async {
      final head = await _pausedMlsHead(conversationId, owner, ownerGeneration);
      if (head == null || head.idempotencyKey != idempotencyKey) return;
      // Only commit bundles are queued; their commit merges on acceptance.
      // Any other kind cannot be shown to be unmerged here, so it stays,
      // and leaving the chat (D70) is the way out. A group's first bundle
      // stays too (above).
      if (!await _mlsUpdateDiscardable(head)) {
        throw UserFacingException(l10n.chatPausedDiscardRefused);
      }
      if (!_syncOwnerActive(owner, ownerGeneration)) return;
      final bundle = _decodedBundleOrNull(head);
      if (bundle == null) {
        // D68, failing closed: a bundle that no longer decodes may have
        // removed someone. Hold sends until reconcile has looked again; a
        // hold the server does not list is released after the next
        // complete fetch.
        await _loadRemovalHolds();
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        ({int epoch, bool pending})? local;
        try {
          local = await mls.groupEpoch(conversationId);
        } catch (_) {
          local = null;
        }
        if (!_syncOwnerActive(owner, ownerGeneration)) return;
        _removalHolds.putIfAbsent(
            conversationId, () => _RemovalHold(epoch: local?.epoch ?? 0))
          ..seq = ++_removalHoldSeq
          // A read before this discard proves nothing about it.
          ..unlistedAt = null;
        await _saveRemovalHolds();
        _removalHoldsUpdated();
      } else if (bundle.removed.isNotEmpty &&
          bundle.revocationDeviceId == null) {
        // D68: the removal stays open once its commit is dropped. Record
        // the hold from the queued bundle first, so no send slips out
        // before reconcile makes the removal again.
        await _heldForRemoval(conversationId);
      }
      await mls.abandonCommitBundle(head);
      if (!_syncOwnerActive(owner, ownerGeneration)) return;
      // The same follow-up as a refusal: a self-update waits out its
      // backoff; a membership change backs off and is reconciled again.
      if (bundle != null && bundle.isUpdateOnly) {
        _selfUpdatePolicyFor(owner)?.recordBackoff(
            conversationId, DateTime.now(), MlsSelfUpdatePolicy.refusedBackoff);
        await _saveSelfUpdates();
      } else {
        _mlsBundleRefused(head);
        _mlsReconcileRequested = true;
        unawaited(_catchUpSyncEvents());
      }
      outcome = bundle != null && bundle.roleChange
          ? MlsUpdateDiscard.roleChangeNotMade
          : MlsUpdateDiscard.discarded;
    });
    if (outcome != MlsUpdateDiscard.notDone &&
        _syncOwnerActive(owner, ownerGeneration)) {
      await _settleMlsOutbox();
    }
    return outcome;
  }

  /// D134: [head], terminal, as the chat shows it: its key, and whether
  /// [discardMlsUpdate] may drop it. Never throws, so one unreadable group
  /// does not stop an outbox pass.
  Future<PausedMlsUpdate> _pausedMlsUpdate(PendingMlsMessage head) async {
    bool discardable;
    try {
      discardable = await _mlsUpdateDiscardable(head);
    } catch (_) {
      discardable = false;
    }
    return (idempotencyKey: head.idempotencyKey, discardable: discardable);
  }

  /// D134: whether the terminal [head] may be discarded: a commit bundle
  /// not yet accepted, past the group's first (epoch 0) bundle. A bundle
  /// that no longer decodes was staged at the group's current epoch (its
  /// commit was never merged), so that epoch stands in for its own; with
  /// no group here, or one that cannot be read, it stays. The outbox pass
  /// and [discardMlsUpdate] both decide by this.
  Future<bool> _mlsUpdateDiscardable(PendingMlsMessage head) async {
    if (head.kind != MlsCommitBundle.kind ||
        _mlsAcceptedUnfinished.contains(head.idempotencyKey)) {
      return false;
    }
    final bundle = _decodedBundleOrNull(head);
    if (bundle != null) return bundle.epoch > 0;
    final mls = _mlsCrypto;
    if (mls == null) return false;
    final ({int epoch, bool pending})? local;
    try {
      local = await mls.groupEpoch(head.conversationId);
    } catch (_) {
      return false;
    }
    return local != null && local.epoch > 0;
  }

  /// The commit bundle [message] carries; null when it does not decode.
  static MlsCommitBundle? _decodedBundleOrNull(PendingMlsMessage message) {
    try {
      return MlsCommitBundle.decode(message.payload);
    } catch (_) {
      return null;
    }
  }

  /// The first queued control message of [conversationId] if it is the
  /// terminal one that pauses it; null otherwise, or once [owner]'s session
  /// ended. Read from the store inside the session queue.
  Future<PendingMlsMessage?> _pausedMlsHead(
      String conversationId, Session owner, int ownerGeneration) async {
    if (!_syncOwnerActive(owner, ownerGeneration)) return null;
    final head = (await localStore.pendingMlsMessages())
        .where((message) => message.conversationId == conversationId)
        .firstOrNull;
    if (head == null ||
        !head.terminal ||
        _mlsAcceptedUnfinished.contains(head.idempotencyKey) ||
        !_syncOwnerActive(owner, ownerGeneration)) {
      return null;
    }
    return head;
  }

  /// Creates the MLS group for a new conversation and sends each member's
  /// Welcome, so the composer works as soon as the conversation opens.
  /// [made] runs once the group is stored here, before anything is sent.
  /// With [only], no account but those is added, whoever the server lists.
  Future<void> _setUpConversationGroup(
    String conversationId, {
    String? kind,
    Set<String>? only,
    Future<void> Function()? made,
  }) async {
    if (kind != null) _creatingKinds[conversationId] = kind;
    try {
      await _setUpConversationGroupOnce(conversationId, made, only);
    } finally {
      _creatingKinds.remove(conversationId);
    }
  }

  Future<void> _setUpConversationGroupOnce(
    String conversationId,
    Future<void> Function()? made,
    Set<String>? only,
  ) async {
    final current = session;
    final client = api;
    final mls = _mlsCrypto;
    if (current == null || client == null || mls == null) return;
    final ownerGeneration = _sessionGeneration;
    final List<DeviceKeyPackage> packages;
    if (mls is ApprovedDeviceDiscoveryCryptoService) {
      final requested = await _discoverApprovedAdds(
        current,
        client,
        mls as ApprovedDeviceDiscoveryCryptoService,
        conversationId,
        creating: true,
        only: only,
      );
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      packages = await _claimListedDevices(
        current,
        client,
        conversationId,
        requested,
        stillOwner: () => _syncOwnerActive(current, ownerGeneration),
      );
    } else {
      throw StateError('group creation needs approved-device discovery');
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    await mls.initializeConversation(conversationId, packages);
    await made?.call();
    // The creator's leaf key was made with the group.
    await _noteSelfUpdate(
      current,
      (policy) => policy.recordPathCommit(conversationId, DateTime.now()),
    );
    await _saveSelfUpdates();
    await _flushMlsOutbox();
  }

  /// Every Welcome consumes one of this device's published key packages,
  /// and the Welcome path has already owed its replacement durably.
  /// Publishing what is owed keeps the supply steady, so the device can keep
  /// being added to new conversations. Sync never fails over it: what a
  /// failure leaves owed goes with the next Welcome or catch-up.
  Future<void> _replenishKeyPackage() async {
    try {
      await _publishOwedKeyPackages();
    } catch (_) {
      // Still owed; retried later.
    }
  }

  /// A new device's first key packages. Owed by [_oweInitialKeyPackages]
  /// before its session was saved, so a failure here (reported by the
  /// sign-in) or a crash is retried by restore, sign-in or catch-up.
  Future<void> _publishInitialMlsKeyPackages() => _publishOwedKeyPackages();

  // Key-package supply (TASK-028). The device keeps a durable count of the
  // packages it owes: the first batch of a new device, one per Welcome, and
  // another first batch when the server says that few are left (a claimed or
  // expired package brings no Welcome).
  // The count lives in one local setting, scoped to the origin, account and
  // device that owe it; a record of another identity counts as nothing and
  // is replaced. It only goes down after the server accepted a publish (or
  // answered that it holds its most). Residual: a crash after the server
  // accepted a publish but before the count went down publishes that batch
  // again (at most [_keyPackageBatchCap] spare packages). Each batch is
  // generated, and its private keys stored, before it is sent: a batch that
  // is never accepted stays in local MLS state unused, at most one batch
  // per attempt, as no discard call exists.
  static const _keyPackageNeedSetting = 'mls.key_package_need';

  /// Most packages one publish carries, and most the record owes: the
  /// native batch limit and the server's per-request limit.
  static const _keyPackageBatchCap = 10;

  /// A new device's first batch, and what a low-supply hint adds: one full
  /// request. The server calls a supply low at half of what this leaves.
  static const _initialKeyPackages = 10;

  /// Most refills a low-supply hint gets in [_keyPackageRefillWindow], so
  /// the answers of a server never decide how many private keys this device
  /// stores. 50 packages a day cover the default daily claim total of 40;
  /// they live 14 days, which stays below the 1,000 the core holds.
  static const _keyPackageRefillCap = 5;
  static const _keyPackageRefillWindow = Duration(days: 1);

  /// False only once this process has seen nothing owed for this session;
  /// spares a store read on every catch-up.
  bool _keyPackagesOwed = true;
  int _keyPackageRetryFailures = 0;
  DateTime? _keyPackageRetryAt;
  Future<void> _keyPackageNeedLock = Future<void>.value();
  Future<void>? _keyPackagePublish;
  Session? _keyPackagePublishOwner;

  String _keyPackageScope(Session owner) {
    String origin;
    try {
      origin = canonicalizeServerOrigin(owner.baseUrl);
    } on FormatException {
      origin = owner.baseUrl;
    }
    return '$origin\u0000${owner.accountId}\u0000${owner.deviceId}';
  }

  /// The stored record when it belongs to [owner]'s identity, else null.
  Future<_KeyPackageNeed?> _readKeyPackageNeed(Session owner) async {
    final raw = await localStore.loadSetting(_keyPackageNeedSetting);
    if (raw == null || raw.isEmpty) return null;
    try {
      final record = jsonDecode(raw);
      if (record is! Map || record['scope'] != _keyPackageScope(owner)) {
        return null;
      }
      final need = record['need'];
      final welcome = record['welcome'];
      final refills = record['refills'];
      final refillsFrom = record['refills_from'];
      return (
        need: need is int ? need.clamp(0, _keyPackageBatchCap) : 0,
        welcome: welcome is String ? welcome : null,
        refills: refills is int ? refills : 0,
        refillsFrom: refillsFrom is int ? refillsFrom : 0,
      );
    } on FormatException {
      return null;
    }
  }

  /// One read-modify-write of [owner]'s record ([change] returns null to
  /// leave it); they never interleave, so an increment and a decrement
  /// cannot lose each other. Returns what [owner] owes afterwards.
  Future<int> _changeKeyPackageNeed(
    Session owner,
    _KeyPackageNeed? Function(_KeyPackageNeed? current) change,
  ) {
    final done = _keyPackageNeedLock.then((_) async {
      final current = await _readKeyPackageNeed(owner);
      final next = change(current);
      final need = (next ?? current)?.need.clamp(0, _keyPackageBatchCap) ?? 0;
      if (next != null) {
        await localStore.saveSetting(
          _keyPackageNeedSetting,
          jsonEncode(<String, Object?>{
            'scope': _keyPackageScope(owner),
            'need': need,
            if (next.welcome != null) 'welcome': next.welcome,
            if (next.refills > 0) 'refills': next.refills,
            if (next.refills > 0) 'refills_from': next.refillsFrom,
          }),
        );
      }
      if (_sameSession(owner)) _keyPackagesOwed = need > 0;
      return need;
    });
    _keyPackageNeedLock = done.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return done;
  }

  /// Owes [count] more packages for [owner]. With [welcome], counts that
  /// Welcome once: a replay or a retried event adds nothing.
  Future<int> _oweKeyPackages(Session owner, int count, {String? welcome}) {
    _keyPackagesOwed = true;
    return _changeKeyPackageNeed(owner, (current) {
      if (welcome != null && current?.welcome == welcome) return null;
      return (
        need: (current?.need ?? 0) + count,
        welcome: welcome ?? current?.welcome,
        refills: current?.refills ?? 0,
        refillsFrom: current?.refillsFrom ?? 0,
      );
    });
  }

  /// The server holds few unclaimed packages of this device. Owes a first
  /// batch, and publishes it now if it was not owed yet; one that was goes
  /// with [_retryOwedKeyPackages] and its backoff. After
  /// [_keyPackageRefillCap] of them the hint is ignored until the window
  /// ends; the count is stored, so a restart does not begin a new one.
  Future<void> _refillLowKeyPackages(Session owner) async {
    var owes = false;
    try {
      await _changeKeyPackageNeed(owner, (current) {
        if ((current?.need ?? 0) >= _initialKeyPackages) return null;
        final now = DateTime.now().millisecondsSinceEpoch;
        final from = current?.refillsFrom ?? 0;
        final sameWindow =
            from <= now && now - from < _keyPackageRefillWindow.inMilliseconds;
        final refills = sameWindow ? current?.refills ?? 0 : 0;
        if (refills >= _keyPackageRefillCap) return null;
        owes = true;
        return (
          need: _initialKeyPackages,
          welcome: current?.welcome,
          refills: refills + 1,
          refillsFrom: sameWindow ? from : now,
        );
      });
    } catch (_) {
      return; // Said again at the next catch-up.
    }
    if (owes) unawaited(_replenishKeyPackage());
  }

  /// Records [published] packages the server accepted for [owner].
  Future<int> _settleKeyPackages(Session owner, int published) =>
      _changeKeyPackageNeed(
        owner,
        (current) => current == null
            ? null
            : (
                need: current.need - published,
                welcome: current.welcome,
                refills: current.refills,
                refillsFrom: current.refillsFrom,
              ),
      );

  /// Written before a new device's session is saved, so even a crash right
  /// after the save leaves its first batch owed.
  Future<void> _oweInitialKeyPackages(Session created) async {
    if (_mlsCrypto == null) return;
    await _oweKeyPackages(created, _initialKeyPackages);
  }

  /// Publishes what this device owes, best effort: a failure stays owed.
  /// Only a rejected session (401) is rethrown.
  Future<void> _ensureKeyPackageSupply() async {
    try {
      await _publishOwedKeyPackages();
    } catch (err) {
      if (err is ApiException && err.statusCode == 401) rethrow;
    }
  }

  /// After a catch-up pass that ended online: publishes anything still
  /// owed, at once the first time and then with backoff (1 minute doubling
  /// to an hour), as every attempt stores a batch of private keys first.
  void _retryOwedKeyPackages() {
    final current = session;
    if (!_keyPackagesOwed ||
        current == null ||
        _mlsCrypto == null ||
        connectionStatus != ConnectionStatus.online) {
      return;
    }
    final now = DateTime.now();
    final at = _keyPackageRetryAt;
    if (at != null && now.isBefore(at)) return;
    _keyPackageRetryAt = now.add(
      Duration(minutes: min(60, 1 << min(_keyPackageRetryFailures, 6))),
    );
    unawaited(
      _publishOwedKeyPackages().then(
        (_) {
          if (_sameSession(current)) {
            _keyPackageRetryFailures = 0;
            _keyPackageRetryAt = null;
          }
        },
        onError: (Object _) {
          if (_sameSession(current)) _keyPackageRetryFailures++;
        },
      ),
    );
  }

  /// Publishes one capped batch of what the current session owes and
  /// settles it once the server accepted it. One publish per session runs
  /// at a time; a second caller joins it.
  Future<void> _publishOwedKeyPackages() {
    final current = session;
    if (current == null) return Future<void>.value();
    final running = _keyPackagePublish;
    if (running != null && identical(_keyPackagePublishOwner, current)) {
      return running;
    }
    final publish = _publishOwedKeyPackagesOnce(current);
    _keyPackagePublish = publish;
    _keyPackagePublishOwner = current;
    unawaited(
      publish.then<void>((_) {}, onError: (Object _) {}).then((_) {
        if (identical(_keyPackagePublish, publish)) {
          _keyPackagePublish = null;
          _keyPackagePublishOwner = null;
        }
      }),
    );
    return publish;
  }

  Future<void> _publishOwedKeyPackagesOnce(Session current) async {
    final client = api;
    final mls = _mlsCrypto;
    if (client == null || mls == null || !_sameSession(current)) return;
    final owed = await _changeKeyPackageNeed(current, (_) => null);
    if (owed <= 0 || !_sameSession(current)) return;
    final packages = await mls.createReplenishmentKeyPackages(
      count: min(owed, _keyPackageBatchCap),
    );
    // Generated for this session; never published for another.
    if (!_sameSession(current)) return;
    try {
      await client.publishDeviceKeyPackages(current.token, packages);
    } on ApiException catch (err) {
      if (err.statusCode != 409 ||
          err.serverCode != 'key_package_quota_exceeded') {
        rethrow;
      }
      // The server already holds its most unclaimed packages for this
      // device (50): nothing is owed.
      await _settleKeyPackages(current, owed);
      return;
    }
    await _settleKeyPackages(current, packages.length);
  }

  Future<void> _processMlsRevocations() async {
    final current = session;
    final client = api;
    final mls = _mlsCrypto;
    if (current == null || client == null || mls == null) return;
    // Recorded only for the session that ran the pass (see
    // [_reconcileMlsMembership]).
    final ownerGeneration = _sessionGeneration;
    final List<MlsRevocation> revocations;
    try {
      revocations = await client.mlsRevocations(current.token);
    } catch (err) {
      // A revoked session ends the whole pass; otherwise reconcile still
      // runs, and the list is read again after a backoff (TASK-035).
      if (err is ApiException && err.statusCode == 401) rethrow;
      // Body-free: no server text.
      developer.log(
        'mls_revocations_unavailable '
        '${err is ApiException ? err.statusCode : err.runtimeType}',
        name: 'veritra.sync',
      );
      if (_syncOwnerActive(current, ownerGeneration)) {
        _mlsStepSettled('revocations', failed: true);
      }
      return;
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    if (revocations is MlsRevocations && revocations.keyPackagesLow) {
      await _refillLowKeyPackages(current);
      if (!_syncOwnerActive(current, ownerGeneration)) return;
    }
    var failed = false;
    _revocationPendingGroups
      ..clear()
      ..addAll(
        revocations
            .where((revocation) => revocation.state == 'pending')
            .map((revocation) => revocation.conversationId),
      );
    final now = DateTime.now().toUtc();
    final waiting = <String>{
      for (final item in revocations)
        if (item.state == 'pending' &&
            item.coordinatorDeviceId != current.deviceId)
          '${item.conversationId}\u0000${item.revokedDeviceId}',
    };
    _revocationSeen.removeWhere((key, _) => !waiting.contains(key));
    for (final key in waiting) {
      _revocationSeen.putIfAbsent(key, () => now);
    }
    _armMlsRetryWake();
    for (final revocation in revocations) {
      if (!_syncOwnerActive(current, ownerGeneration)) return;
      // Each revocation is handled on its own: one that cannot be committed
      // here (no local group, or no leaf for the device) must not fail the
      // pass, or reconcile and the wake ACK never run. It is listed again,
      // and tried again on the next pass, which the wake starts after a
      // backoff when nothing else does.
      try {
        if (revocation.state == 'pending' &&
            revocation.coordinatorDeviceId == current.deviceId) {
          // Earlier MLS work for this group drains first (I34). In
          // particular, a revocation commit queued before a restart is
          // still "pending" on the server until it is delivered; making
          // another one would fork the group.
          var target = revocation;
          if (await _hasPendingMlsWork(revocation.conversationId)) {
            await _flushMlsOutbox();
            if (await _hasPendingMlsWork(revocation.conversationId)) continue;
            // The drain may have delivered this revocation's own commit, and
            // the list above predates it: read the revocation again and
            // commit only if the server still waits for this device.
            final fresh = (await client.mlsRevocations(current.token))
                .where(
                  (item) =>
                      item.conversationId == revocation.conversationId &&
                      item.revokedDeviceId == revocation.revokedDeviceId,
                )
                .firstOrNull;
            if (fresh == null ||
                fresh.state != 'pending' ||
                fresh.coordinatorDeviceId != current.deviceId ||
                await _hasPendingMlsWork(revocation.conversationId)) {
              continue;
            }
            target = fresh;
          }
          await mls.createRevocationCommit(target);
          await _flushMlsOutbox();
          continue;
        }
        final messageId = revocation.commitMessageId;
        if (revocation.state == 'commit_submitted' &&
            messageId != null &&
            await localStore.hasAppliedMlsControlMessage(messageId)) {
          await client.confirmMlsRevocation(
            current.token,
            revocation.conversationId,
            revocation.revokedDeviceId,
          );
        }
      } catch (err) {
        // A revoked session ends the whole pass.
        if (err is ApiException && err.statusCode == 401) rethrow;
        failed = true;
        // Body-free: no conversation, device or server text.
        developer.log(
          'mls_revocation_failed '
          '${err is ApiException ? err.statusCode : err.runtimeType}',
          name: 'veritra.sync',
        );
      }
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    _mlsStepSettled('revocations', failed: failed);
  }

  /// How long the self-update policy waits after the server refused the
  /// update-only bundle [message] with [err], or null when [message] is not
  /// one or [err] is to be retried unchanged.
  ///
  /// Only refusals the server gives after its duplicate check drop the
  /// bundle: a retry of a bundle the server already accepted (its answer
  /// lost) gets 200, never one of these. Anything else, such as the write
  /// budget's 429 that is checked before the duplicate check, may hide an
  /// accepted bundle; dropping it would leave this device an epoch behind
  /// its own commit, so the same bundle is retried as sent.
  static Duration? _selfUpdateRefusal(
    PendingMlsMessage message,
    ApiException err,
  ) {
    final Duration backoff;
    switch ((err.statusCode, err.serverCode)) {
      // The server's budget; an operator may set it above the default.
      case (429, 'mls_self_update_limit'):
        final retryAfter = err.retryAfter;
        backoff =
            retryAfter != null && retryAfter > MlsSelfUpdatePolicy.minInterval
                ? retryAfter
                : MlsSelfUpdatePolicy.minInterval;
      // Another commit won the epoch, or a removal must land first.
      case (409, 'mls_epoch_conflict' || 'mls_change_pending'):
        backoff = MlsSelfUpdatePolicy.conflictBackoff;
      // Will not pass soon; an older server answers 400 invalid_input.
      case (400 || 403 || 422, _):
        backoff = MlsSelfUpdatePolicy.refusedBackoff;
      default:
        return null;
    }
    return _isUpdateOnlyBundle(message) ? backoff : null;
  }

  /// This device's queued bundle, before sync resolves it after a lost
  /// server response. Used for self-update tracking and C3 add-key delivery.
  Future<MlsCommitBundle?> _queuedCommitBundle(String idempotencyKey) async {
    try {
      final queued = (await localStore.pendingMlsMessages())
          .where(
            (item) =>
                item.kind == MlsCommitBundle.kind &&
                item.idempotencyKey == idempotencyKey,
          )
          .firstOrNull;
      return queued == null ? null : MlsCommitBundle.decode(queued.payload);
    } catch (_) {
      return null;
    }
  }

  static bool _isUpdateOnlyBundle(PendingMlsMessage message) {
    try {
      return MlsCommitBundle.decode(message.payload).isUpdateOnly;
    } on FormatException {
      return false;
    }
  }

  /// The policy for [current]'s device, loading its saved state on first
  /// use; null without an MLS service that can stage self-updates.
  Future<MlsSelfUpdatePolicy?> _selfUpdates(Session current) async {
    final known = _selfUpdatePolicyFor(current);
    if (known != null) return known;
    final accountId = current.accountId;
    final deviceId = current.deviceId;
    if (cryptoService is! MlsSelfUpdateCryptoService ||
        accountId == null ||
        deviceId == null) {
      return null;
    }
    final raw = await localStore.loadSetting(
      '${MlsSelfUpdatePolicy.settingName}:$deviceId',
    );
    // Another load may have finished meanwhile; keep the first.
    return _selfUpdatePolicyFor(current) ??
        (_selfUpdatePolicy = MlsSelfUpdatePolicy.decode(
          raw,
          accountId: accountId,
          deviceId: deviceId,
        ));
  }

  /// Records [change] in the policy of [current]'s device. Never throws: a
  /// lost note costs at most an early or late self-update, while a failure
  /// here would fail the sync step or group setup that already committed.
  Future<void> _noteSelfUpdate(
    Session current,
    void Function(MlsSelfUpdatePolicy policy) change,
  ) async {
    try {
      final policy = await _selfUpdates(current);
      if (policy != null) change(policy);
    } catch (_) {}
  }

  /// The loaded policy when it belongs to [current]'s device, else null.
  MlsSelfUpdatePolicy? _selfUpdatePolicyFor(Session current) {
    final policy = _selfUpdatePolicy;
    return policy != null &&
            policy.accountId == current.accountId &&
            policy.deviceId == current.deviceId
        ? policy
        : null;
  }

  /// Saves the policy state when it changed. A failure keeps it dirty for
  /// the next save; losing it costs at most an early or late update.
  Future<void> _saveSelfUpdates() async {
    final policy = _selfUpdatePolicy;
    if (policy == null || !policy.dirty) return;
    policy.dirty = false;
    try {
      await localStore.saveSetting(
        '${MlsSelfUpdatePolicy.settingName}:${policy.deviceId}',
        policy.encode(),
      );
    } catch (_) {
      policy.dirty = true;
    }
  }

  /// Periodic self-update (docs/crypto.md): stages at most one update-only
  /// commit per foreground pass, for the conversation the policy finds most
  /// due, through the same staged-commit path as membership changes (D28).
  /// Never in a background wake, and never for a group that has a pending
  /// revocation or removal, MLS work queued, or a commit staged.
  Future<void> _maybeSelfUpdate(Session current, int ownerGeneration) async {
    final service = cryptoService;
    final crypto = service is MlsSelfUpdateCryptoService
        ? service as MlsSelfUpdateCryptoService
        : null;
    final mls = _mlsCrypto;
    final client = api;
    if (crypto == null ||
        mls == null ||
        client == null ||
        conversations.isEmpty) {
      return;
    }
    final policy = await _selfUpdates(current);
    if (policy == null || !_syncOwnerActive(current, ownerGeneration)) return;
    final now = DateTime.now().toUtc();
    try {
      // Every device a commit adds joins at once; the group's size spreads
      // their join updates, so learn it first.
      for (final conversationId in policy.joinsPending.toList()) {
        // A stale record for a chat no longer listed costs no request.
        if (membersByConversation.containsKey(conversationId) ||
            !conversations.any((c) => c.id == conversationId)) {
          continue;
        }
        try {
          await _ensureConversationAuthority(conversationId);
        } catch (err) {
          if (err is ApiException && err.statusCode == 401) rethrow;
        }
        if (!_syncOwnerActive(current, ownerGeneration)) return;
      }
      final due = policy.due(<SelfUpdateCandidate>[
        for (final conversation in conversations)
          (
            id: conversation.id,
            lastActivity: conversation.lastMessageAt,
            // 0 means not known; a DM always has two members.
            members: conversation.isDm ? 2 : membersFor(conversation.id).length,
          ),
      ], now);
      final previous = _lastSelfUpdateStagedAt;
      if (due.isEmpty ||
          (previous != null && now.difference(previous) < _selfUpdateSpacing)) {
        return;
      }
      List<MlsPendingChange>? changes;
      for (final conversationId in due) {
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        // A commit tells every member this device is online, so a request
        // (or a declined one) and a DM with a blocked peer get none, as
        // they get no read receipt. Their records stay for later.
        if (!_selfUpdateAllowed(conversationId)) continue;
        // C4: an update now would void the leave statement just sent.
        if (_leavingRecordGroups.contains(conversationId)) continue;
        if (_revocationPendingGroups.contains(conversationId) ||
            _failedMlsConversations.containsKey(conversationId) ||
            await _hasPendingMlsWork(conversationId)) {
          continue;
        }
        final local = await mls.groupEpoch(conversationId);
        if (local == null) {
          // No group on this device (yet): look again much later.
          policy.recordBackoff(
            conversationId,
            now,
            MlsSelfUpdatePolicy.refusedBackoff,
          );
          continue;
        }
        if (local.pending) continue;
        changes ??= await client.mlsPendingChanges(current.token);
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        final change = changes
            .where((item) => item.conversationId == conversationId)
            .firstOrNull;
        // A removal goes first; a different epoch means sync is not done.
        if (change != null &&
            (change.remove.isNotEmpty || change.epoch != local.epoch)) {
          continue;
        }
        try {
          await crypto.stageSelfUpdate(conversationId);
        } catch (err) {
          policy.recordBackoff(
            conversationId,
            now,
            MlsSelfUpdatePolicy.failureBackoff,
          );
          // Body-free: no conversation, device or server text.
          developer.log(
            'mls_self_update_stage_failed ${err.runtimeType}',
            name: 'veritra.sync',
          );
          continue;
        }
        _lastSelfUpdateStagedAt = now;
        await _flushMlsOutbox();
        break;
      }
    } finally {
      await _saveSelfUpdates();
    }
  }

  /// Whether a self-update may go to [conversationId]: an accepted chat,
  /// and for a DM a peer known not to be blocked (blocks loaded first).
  bool _selfUpdateAllowed(String conversationId) {
    if (!conversationOpen(conversationId)) return false;
    final conversation =
        conversations.where((c) => c.id == conversationId).firstOrNull;
    if (conversation == null || !conversation.isDm) return conversation != null;
    final peer = conversation.peerAccountId;
    return blocksKnown && peer != null && !isBlocked(peer);
  }

  /// Sends what the MLS outbox holds and waits for it, including a pass
  /// that was already running (a second flush only asks it to go again).
  Future<void> _settleMlsOutbox() async {
    await _flushMlsOutbox();
    final running = _mlsOutboxPassDone;
    if (running != null) await running.future;
  }

  /// The same for the message outbox: what is queued now has been tried once
  /// when this completes.
  Future<void> _settleOutbox() async {
    await _flushOutbox();
    final running = _outboxPassDone;
    if (running != null) await running.future;
  }

  /// Whether MLS work for [conversationId] must wait: control messages
  /// queued ahead of it, or a pause of the conversation itself (C1 P1),
  /// which keeps reconcile, revocation commits and self-updates away from
  /// its group.
  Future<bool> _hasPendingMlsWork(String conversationId) async =>
      conversationSyncPaused(conversationId) ||
      (await localStore.pendingMlsMessages()).any(
        (message) => message.conversationId == conversationId,
      );

  Future<void> _removeFromOutbox(MessageEnvelope envelope) async {
    await _removeFromOutboxByKey(envelope.idempotencyKey);
  }

  Future<void> _removeFromOutboxByKey(String idempotencyKey) async {
    await localStore.removePendingEnvelope(idempotencyKey);
    pendingOutbox = pendingOutbox
        .where((item) => item.idempotencyKey != idempotencyKey)
        .toList(growable: false);
    _outboxRecords.remove(idempotencyKey);
    _outboxStates.remove(idempotencyKey);
    notifyListeners();
    unawaited(_scheduleOutboxRetry());
  }

  void _replaceApi(String baseUrl) {
    // The UI validates too, but this is the one place every connection path
    // (setup, registration, sign-in, device link, restore) goes through.
    if (!config.transport.allows(baseUrl)) {
      throw UserFacingException(l10n.errorServerNotAllowed(baseUrl));
    }
    api?.close();
    api = apiClientFactory(baseUrl);
    _followSealedOrigin(api!);
  }

  /// L2-3: points the sealed sender at [client]'s origin. Sync reads ask for
  /// sealed events only when this app can open them; until the server says
  /// `sealed_sender`, every send goes identified.
  void _followSealedOrigin(ApiClient client) {
    final crypto = switch (cryptoService) {
      final SealedSendingCryptoService sealing => sealing,
      _ => null,
    };
    client.readsSealedEvents = crypto != null;
    if (crypto == null) return;
    _sealedPost?.close();
    _sealedPost = null;
    final sealed = SealedSender(
      origin: client.baseUrl,
      localStore: localStore,
      crypto: crypto,
      loadFrankContext: () => _sealedFrankContext(client.baseUrl),
    );
    sealedSender = sealed;
    crypto.sealedTokenSource = sealed;
    // Settings warns about owner key differences recorded on earlier runs
    // before this run's first token pass.
    unawaited(
      loadOwnerKeyReview().catchError(
        (Object _) => const <OwnerKeyReviewItem>[],
      ),
    );
  }

  /// L2-3: the sealed sender key pinned for this server, for Settings.
  Future<SealedKeyPin?> sealedKeyPin() async {
    final sealed = sealedSender;
    if (sealed == null) return null;
    return localStore.loadSealedKeyPin(sealed.origin);
  }

  /// The franking context the sealed token pass loads (tests only).
  @visibleForTesting
  Future<SealedFrankContext?> debugSealedFrankContext() =>
      _sealedFrankContext(session?.baseUrl ?? '');

  /// Signs and posts the K0-R recovery version from the held seed, as the
  /// end of an account recovery does (tests only).
  @visibleForTesting
  Future<void> debugPostRecoveryDeviceList() async {
    final current = session;
    if (current != null) await _postRecoveryDeviceList(current);
  }

  /// L2-3: how many proof recipients (owner report keys pinned for proofs,
  /// `OwnerProofPins`) this app has for this server, for Settings: a
  /// message sent sealed can be proven only to those owners (none: to no
  /// one). Reads local pins only.
  Future<int> sealedProvableOwnerCount() async {
    final sealed = sealedSender;
    if (sealed == null) return 0;
    return (await _pinnedOwnerKeys(sealed.origin)).length;
  }

  /// L2-3: rereads [ownerKeyReview] from this device (no request).
  Future<List<OwnerKeyReviewItem>> loadOwnerKeyReview() async {
    final sealed = sealedSender;
    if (sealed == null) return const <OwnerKeyReviewItem>[];
    await _setOwnerKeyReview(OwnerKeyWatch(localStore, sealed.origin));
    return ownerKeyReview;
  }

  /// L2-3: accepts one owner key difference (Settings), for proofs only:
  /// makes the listed key a proof recipient, or drops an owner the server
  /// no longer lists from them. The D95 report pins are untouched, so a
  /// report still asks for a code comparison. False when the listing moved
  /// since the screen read it. The next token pass tags with the new
  /// proof recipients.
  Future<bool> acceptOwnerKey(OwnerKeyReviewItem item) =>
      _decideOwnerKey(item, accept: true);

  /// L2-3: rejects one owner key difference: the proof recipients stay, and
  /// so do the tags.
  Future<bool> rejectOwnerKey(OwnerKeyReviewItem item) =>
      _decideOwnerKey(item, accept: false);

  Future<bool> _decideOwnerKey(
    OwnerKeyReviewItem item, {
    required bool accept,
  }) async {
    final sealed = sealedSender;
    if (sealed == null) return false;
    final watch = OwnerKeyWatch(localStore, sealed.origin);
    final done = accept ? await watch.accept(item) : await watch.reject(item);
    if (done && accept) sealed.contextChanged();
    await _setOwnerKeyReview(watch);
    notifyListeners();
    return done;
  }

  Future<void> _setOwnerKeyReview(OwnerKeyWatch watch) async {
    final items = await watch.review();
    final before = ownerKeyReview;
    ownerKeyReview = List<OwnerKeyReviewItem>.unmodifiable(items);
    if (!_sameOwnerKeyReview(before, items)) notifyListeners();
  }

  static bool _sameOwnerKeyReview(
    List<OwnerKeyReviewItem> a,
    List<OwnerKeyReviewItem> b,
  ) {
    if (a.length != b.length) return false;
    for (var index = 0; index < a.length; index++) {
      final x = a[index], y = b[index];
      if (x.inboxId != y.inboxId ||
          x.change != y.change ||
          !listEquals(x.listed?.publicKey, y.listed?.publicKey) ||
          !listEquals(x.pin?.publicKey, y.pin?.publicKey)) {
        return false;
      }
    }
    return true;
  }

  /// Accepts the changed sealed sender key (Settings), then fetches tokens
  /// under it on the next foreground pass.
  Future<void> acceptSealedKey() async {
    final sealed = sealedSender;
    if (sealed == null) return;
    await sealed.acceptChangedKey();
    notifyListeners();
  }

  SealedPostClient _sealedPostClient(String origin) {
    final open = _sealedPost;
    if (open != null && open.baseUrl == canonicalizeServerOrigin(origin)) {
      return open;
    }
    open?.close();
    return _sealedPost = sealedPostClientFactory(origin);
  }

  /// Operation-scoped variant of [_run]. Tracks busy/error under [op] and
  /// leaves the global [busy]/[error] fields untouched, so an unrelated
  /// failure cannot disable this control (or vice versa). Returns true when
  /// the body completed without error.
  Future<bool> _runScoped(String op, Future<void> Function() body) async {
    var succeeded = false;
    await _enqueueSessionTransition(() async {
      _busyOps.add(op);
      _opErrors.remove(op);
      notifyListeners();
      try {
        await body();
        succeeded = true;
      } catch (err) {
        if (err is ApiException && err.statusCode == 401) {
          await _clearLocalSession(
            preserveDeviceIdentity: true,
            keepDrafts: true,
            preserveOutbox: true,
          );
        }
        _opErrors[op] = describeError(err, l10n);
      } finally {
        _busyOps.remove(op);
        notifyListeners();
      }
    });
    return succeeded;
  }

  /// Bodies of [_run] executing right now (0 or 1: they are queued).
  int _runsActive = 0;

  Future<void> _run(Future<void> Function() body) async {
    await _enqueueSessionTransition(() async {
      _runsActive++;
      busy = true;
      error = null;
      notifyListeners();
      try {
        await body();
      } catch (err) {
        // `invalid_credentials` rejects the password typed into a signed-in
        // prompt (reauthentication), not the session token: the user keeps
        // the session and can try again.
        if (err is ApiException &&
            err.statusCode == 401 &&
            err.serverCode != 'invalid_credentials') {
          await _clearLocalSession(
            preserveDeviceIdentity: true,
            keepDrafts: true,
            preserveOutbox: true,
          );
        }
        error = describeError(err, l10n);
      } finally {
        _runsActive--;
        busy = false;
        notifyListeners();
      }
    });
  }

  Future<void> _enqueueSessionTransition(Future<void> Function() action) {
    final next = _sessionTransitionTail.then((_) => action());
    _sessionTransitionTail = next.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
    return next;
  }

  // ---- B7 account switcher (docs/designs/B7-passkeys.md, S5) ----

  /// Steps 2 and 5 of a switch: writes pending drafts and takes this
  /// device's push registration down (the server subscription and the native
  /// registration, each tried up to three times). Returns false when push
  /// could not be taken down, so the caller can ask before leaving.
  Future<bool> prepareToLeave() async {
    var pushGone = true;
    await _enqueueSessionTransition(() async {
      await _flushDraftsBeforeSessionEnd();
      _pushLeaving = true;
      _pushGeneration++;
      // Pending registrations may already have committed server-side.
      var drained = true;
      try {
        await Future.wait(
          _pushStarts.toList(),
        ).timeout(const Duration(seconds: 5));
        drained = (await Future.wait(
          _pushRegistrations.toList(),
        ).timeout(const Duration(seconds: 5)))
            .every((gone) => gone);
      } catch (_) {
        drained = false;
      }
      pushGone = await _stopPushStrict(session, api, attempts: 3) &&
          drained &&
          !_pushTeardownFailed;
    });
    return pushGone;
  }

  /// The user kept this account open after push could not be taken down:
  /// register again, as a resume would.
  void resumeAfterCancelledSwitch() {
    _pushLeaving = false;
    _pushTeardownFailed = false;
    // Let old registrations remove their late subscriptions before a new
    // registration can reuse the same server-side subscription identity.
    unawaited(
      Future.wait<void>([
        ..._pushStarts,
        for (final pending in _pushRegistrations) pending.then<void>((_) {}),
      ]).then((_) {
        if (session != null && !_disposed && !_pushLeaving) {
          unawaited(_startPush());
        }
      }),
    );
  }

  /// Steps 4 and 6: stops sync, sockets and timers, advances the session
  /// generation (the I30 fences then drop any late result), closes the
  /// crypto handles, and waits for the work that cannot be cancelled.
  /// The AppState is unusable afterwards.
  Future<void> closeForSwitch() async {
    dispose();
    await _switchResourceClose;
    // A request that never answers must not hold the switch: the client was
    // closed above, and the generation fence drops anything that arrives.
    await backgroundWorkIdle.timeout(
      const Duration(seconds: 5),
      onTimeout: () {},
    );
  }

  Future<void>? _switchResourceClose;

  @override
  void dispose() {
    _disposed = true;
    _cancelOwnerCancelTimers();
    _finishUndoableHides();
    _infoRotationTimer?.cancel();
    _infoRotationTimer = null;
    unawaited(screenGuard.setSecure(false));
    _recoveryPollTimer?.cancel();
    _recoveryPollTimer = null;
    _stopK1Backups();
    _orphanSweeper?.stop();
    _orphanSweeper = null;
    _stopProfiles();
    _resetDeviceLinkState();
    _receiptsRefreshTimer?.cancel();
    typing.dispose();
    receipts.dispose();
    _sessionGeneration++;
    _syncOwner?.dispose();
    final drain = _syncOwner?.cancelAndDrain();
    if (drain != null) unawaited(_trackBackground(() => drain));
    _syncOwner = null;
    _outboxRetryTimer?.cancel();
    _outboxRetryTimer = null;
    _mlsOutboxRetryTimer?.cancel();
    _mlsOutboxRetryTimer = null;
    _resetMlsRetries();
    _expiryTimer?.cancel();
    _expiryTimer = null;
    _muteTimer?.cancel();
    _muteTimer = null;
    _cancelDraftTimers();
    _cancelCatchUpRetry();
    _c7Timer?.cancel();
    _c7Timer = null;
    unawaited(_syncSubscription?.cancel());
    unawaited(sync?.dispose());
    unawaited(_pushSubscription?.cancel());
    pushService.dispose();
    _switchResourceClose = _mlsCrypto?.dispose();
    unawaited(_switchResourceClose);
    unawaited(_callSignals.close());
    api?.close();
    _sealedPost?.close();
    super.dispose();
  }
}

bool _constantTimeBytesEqual(List<int> left, List<int> right) {
  if (left.length != right.length) return false;
  var difference = 0;
  for (var index = 0; index < left.length; index++) {
    difference |= left[index] ^ right[index];
  }
  return difference == 0;
}

/// Fetches what one page of sync events needs in as few requests as
/// possible (I33): every MLS control message of the page comes from one
/// bounded list request, and each legacy envelope is fetched at most once.
class _SyncPageRepair {
  _SyncPageRepair({
    required this.client,
    required this.token,
    required this.events,
    required this.processed,
  });

  static const int _batchLimit = 200;
  static const int _maxBatchRequests = 3;

  final ApiClient client;
  final String token;
  final List<SyncEvent> events;
  final Future<bool> Function(String marker) processed;
  Future<Map<String, MlsMessage>>? _mlsBatch;
  final Map<String, Future<ReceivedMessageEnvelope?>> _envelopes =
      <String, Future<ReceivedMessageEnvelope?>>{};

  /// Requests made so far, for tests of the batching bound.
  int requests = 0;

  Future<MlsMessage> mlsMessage(SyncEvent event, String id) async {
    final batch = await (_mlsBatch ??= _loadMlsBatch());
    final found = batch[id];
    if (found != null) return found;
    return _fetchMlsMessage(event, id);
  }

  /// The envelope for a legacy event without an inline copy, or null when
  /// the server proves it expired.
  Future<ReceivedMessageEnvelope?> envelope(SyncEvent event, String id) =>
      _envelopes.putIfAbsent(id, () => _fetchEnvelope(event, id));

  Future<Map<String, MlsMessage>> _loadMlsBatch() async {
    final wanted = <String, int>{};
    for (final event in events) {
      if (event.type != 'mls.message.created') continue;
      final id = AppState._mlsMessageIdFromPayload(event.payload);
      if (id == null || await processed('mls:${event.id}:$id')) continue;
      wanted[id] = event.id;
    }
    final found = <String, MlsMessage>{};
    if (wanted.isEmpty) return found;
    final lastEventId = wanted.values.reduce(max);
    var after = wanted.values.reduce(min) - 1;
    try {
      for (var round = 0; round < _maxBatchRequests; round++) {
        requests++;
        final page = await client.mlsMessages(
          token,
          after: after,
          limit: _batchLimit,
        );
        for (final message in page) {
          if (wanted[message.id] == message.syncEventId) {
            found[message.id] = message;
          }
        }
        // A short page is not the end: the server also stops a page at
        // 16 MiB of payload (D146). Only an empty page, or one that reached
        // the last wanted event, ends the walk.
        if (found.length == wanted.length ||
            page.isEmpty ||
            page.last.syncEventId >= lastEventId ||
            page.last.syncEventId <= after) {
          break;
        }
        after = page.last.syncEventId;
      }
    } catch (err) {
      if (AppState._isTransientSyncError(err) ||
          (err is ApiException && err.statusCode == 401)) {
        rethrow;
      }
      // Anything else falls back to one request per missing message, which
      // classifies the failure for the event that needs it.
    }
    return found;
  }

  Future<MlsMessage> _fetchMlsMessage(SyncEvent event, String id) async {
    requests++;
    try {
      return await client.mlsMessage(token, id);
    } catch (err) {
      throw _classifyFetch(
        err,
        event,
        missing: SyncFailureKind.mlsControlMissing,
        malformed: SyncFailureKind.mlsControlMalformed,
      );
    }
  }

  Future<ReceivedMessageEnvelope?> _fetchEnvelope(
    SyncEvent event,
    String id,
  ) async {
    requests++;
    try {
      return await client.message(token, id);
    } catch (err) {
      if (err is ApiException &&
          err.statusCode == 410 &&
          err.serverCode == 'message_expired') {
        return null;
      }
      throw _classifyFetch(
        err,
        event,
        missing: SyncFailureKind.applicationMissing,
        malformed: SyncFailureKind.applicationUndecryptable,
      );
    }
  }

  Object _classifyFetch(
    Object err,
    SyncEvent event, {
    required SyncFailureKind missing,
    required SyncFailureKind malformed,
  }) {
    if (AppState._isTransientSyncError(err) ||
        (err is ApiException && err.statusCode == 401)) {
      return err;
    }
    return SyncEventFailure(
      err is ApiException ? missing : malformed,
      eventId: event.id,
      eventType: event.type,
      conversationId: event.conversationId,
    );
  }
}

extension FirstOrNull<T> on Iterable<T> {
  T? get firstOrNull {
    final iterator = this.iterator;
    if (!iterator.moveNext()) {
      return null;
    }
    return iterator.current;
  }
}

/// A random 128-bit id in hex, for attachment actions and temporary files.
String _randomHexId() {
  final random = Random.secure();
  return List<String>.generate(
    16,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

/// One conversation's D68 send hold.
class _RemovalHold {
  _RemovalHold({required this.epoch, this.listed = false, this.seq = 0});

  factory _RemovalHold.fromJson(Map<String, Object?> json) => _RemovalHold(
        epoch: json['epoch'] as int,
        listed: json['listed'] as bool? ?? true,
      )..accounts.addAll(
          (json['accounts'] as List? ?? const <Object?>[]).cast<String>(),
        );

  /// The epoch the removal was made or last listed at.
  int epoch;

  /// Whether the server listed the removal as a change to commit.
  bool listed;

  /// [AppState._removalHoldSeq] when the hold was last set.
  int seq;

  /// The removed accounts.
  final Set<String> accounts = <String>{};

  /// The pending-changes read that first left this removal out, since it
  /// was last set or listed. Not stored: after a restart a read sets it
  /// again.
  int? unlistedAt;

  Map<String, Object?> toJson() => <String, Object?>{
        'epoch': epoch,
        'listed': listed,
        'accounts': accounts.toList()..sort(),
      };
}

/// A conversation's own stream that breaks its rules (order, progress).
class _ConversationStreamInvalid implements Exception {
  const _ConversationStreamInvalid(this.what);
  final String what;

  @override
  String toString() => 'conversation sync stream: $what';
}
