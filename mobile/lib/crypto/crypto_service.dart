import 'dart:convert';
import 'dart:typed_data';

import '../core/models.dart';
import '../core/roles/governance.dart' show GovernanceState;
import '../core/roles/governance_commands.dart'
    show GovernanceCommands, GovernanceObservations;
import '../storage/encrypted_database.dart'
    show EnrollmentPromotionOutcome, HistoryTransferProgress;
import '../storage/local_store.dart'
    show PendingMlsMessage, StoredCryptoState, SyncEventCommit;
import '../core/device_lists.dart' show DeviceListPins, DeviceListVerifier;
import 'mls_commit_bundle.dart';
import 'mls_limits.dart';
import 'native_crypto_bindings.dart'
    show BackupHeaderInfo, DeviceListBody, DeviceListPair, OpenedBackup;
import 'app_payload.dart';
import 'c7_move.dart' show C7Move;
import 'community_info_codec.dart' show CommunityInfoCodec;
import 'profile_record_codec.dart' show ProfileRecordCodec;

class ConversationSafetyNumber {
  const ConversationSafetyNumber({
    required this.digits,
    required this.transcriptHash,
    required this.qrPayload,
  });
  final String digits;
  final List<int> transcriptHash;
  final String qrPayload;
}

class EncryptedCallSignal {
  const EncryptedCallSignal(this.metadata);
  final Map<String, Object?> metadata;
}

abstract class CryptoService {
  Future<String> deviceLinkLocator(List<int> secret);
  Future<EnrollmentCredential> createEnrollmentCredential(
    EnrollmentReservation reservation,
  );
  Future<MessageEnvelope> encrypt(String conversationId, String plaintext);
  // The v2 link derivation was retired with ABI 18 (L1-3): device links run
  // on K2TransferCryptoService, whose SAS needs the source's committed random.

  /// The verified role record for [conversationId], if this service holds one
  /// (C4, ABI 20). Returns null without a record or when not supported.
  GovernanceState? governanceOf(String conversationId) => null;
}

abstract class MlsConversationCryptoService implements CryptoService {
  Future<void> activateSession(Session session);
  Future<List<List<int>>> createReplenishmentKeyPackages({int count = 5});
  Future<void> initializeConversation(
    String conversationId,
    List<DeviceKeyPackage> claimedPackages,
  );
  Future<void> processMlsMessage(MlsMessage message);
  Future<void> createRevocationCommit(MlsRevocation revocation);

  /// Stages one commit adding [adds] and removing [removes] and queues it as
  /// a commit bundle (card I51). The commit is merged only once the server
  /// accepts it.
  Future<void> stageMembershipChange(
    String conversationId, {
    List<DeviceKeyPackage> adds,
    List<MlsDeviceRef> removes,
  });

  /// The server accepted the queued commit [bundle]: merge it and remove the
  /// outbox item in one step.
  Future<void> completeCommitBundle(PendingMlsMessage bundle);

  /// The server refused the queued commit [bundle] (another commit won), or
  /// the person discarded it after it failed for good (D134): drop the
  /// staged commit and the outbox item in one step.
  Future<void> abandonCommitBundle(PendingMlsMessage bundle);

  /// The local epoch of a group and whether a staged commit waits, or null
  /// when this device has no such group.
  Future<({int epoch, bool pending})?> groupEpoch(String conversationId);
  Future<ConversationSafetyNumber> conversationSafetyNumber(
    String conversationId,
  );
  Future<EncryptedCallSignal> encryptCallSignal(
    String conversationId,
    Map<String, Object?> signal,
  );
  Future<Map<String, Object?>?> processCallSignal(
    CallSession call,
    int syncEventId,
  );

  /// [attachmentRefs] names the uploaded ciphertext blobs the message
  /// refers to, so the server expires them with it.
  /// [draftText] is the original composer text, before formatting markers
  /// are stripped. It stays local and clears that draft atomically with send.
  Future<MessageEnvelope> encryptPayload(
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body, {
    List<String> attachmentRefs = const <String>[],
    String? draftText,
  });
  Future<List<int>?> processApplicationMessage(
    ReceivedMessageEnvelope envelope,
    int syncEventId,
  );
  Future<void> dispose();
}

/// Inbound-only operations authorized by one short-lived background permit.
/// The captured synchronous fence is checked at native mutation boundaries
/// and by the same atomic storage transaction. It must throw when ownership
/// or the permit has ended; callers still drain that transaction normally.
abstract interface class BoundedMlsConversationCryptoService
    implements MlsConversationCryptoService {
  Future<void> activateExistingSessionBounded(
    Session session, {
    required void Function() checkCanCommit,
  });
  Future<void> processMlsMessageBounded(
    MlsMessage message, {
    required void Function() checkCanCommit,
  });
  Future<List<int>?> processApplicationMessageBounded(
    ReceivedMessageEnvelope envelope,
    int syncEventId, {
    required void Function() checkCanCommit,
  });
  Future<Map<String, Object?>?> processCallSignalBounded(
    CallSession call,
    int syncEventId, {
    required void Function() checkCanCommit,
  });
}

/// Periodic MLS self-update (docs/crypto.md, change log 2026-10-31). Kept
/// apart from [MlsConversationCryptoService] so a service that cannot
/// refresh keys is simply never asked to.
abstract interface class MlsSelfUpdateCryptoService {
  /// Stages one commit that adds and removes no one and gives this device's
  /// leaf a fresh key in [conversationId], and queues it as an update-only
  /// commit bundle. Like every staged commit (D28) it is merged only once
  /// the server accepts it, and dropped when the server refuses it.
  Future<void> stageSelfUpdate(String conversationId);
}

/// Upkeep of the stored MLS state (D70 S4). Kept apart from
/// [MlsConversationCryptoService] so a service without per-group state is
/// simply never asked.
abstract interface class MlsStateMaintenanceCryptoService {
  /// Drops key packages that expired more than 24 hours before [now] and
  /// stores the change. Returns how many went.
  Future<int> pruneExpiredKeyPackages(DateTime now);

  /// Drops this device's state for [conversationId] and settles that
  /// conversation's queued MLS control messages. Only the user's own leave
  /// or delete may call this, never a server event (docs/crypto.md,
  /// "Rejoining a conversation"). Returns whether a group was stored.
  Future<bool> deleteConversationState(String conversationId);
}

/// The L1 approved-device list (D94) through the native engine. Only an
/// engine that does real MLS implements it, and that engine gates every add
/// and judges every leaf against [deviceListPins]: until they are set, it
/// stages no add and judges every leaf as "checking" (fail closed).
abstract interface class DeviceListCryptoService implements DeviceListVerifier {
  /// The pins the add gate and the leaf judge use. Set by the app once the
  /// session's API and store are known; null again on sign-out.
  set deviceListPins(DeviceListPins? pins);

  /// Signs [body] as this device and returns the whole statement. Works for
  /// a pending enrollment too, so a genesis can travel with setup or
  /// registration.
  Future<Uint8List> signDeviceList(DeviceListBody body);

  /// The current (possibly pending) device's MLS signing key.
  Future<Uint8List> currentSigningKey();

  /// L2-3: the current (possibly pending) device's X25519 franking key, the
  /// one its L1 entry lists (set by genesis, recovery or change 7). Public.
  Future<Uint8List> currentFrankKey();

  /// Keeps the recovery list seed derived from [entropy] in the sealed
  /// pending enrollment (K0-R claim, D94 question 1).
  Future<void> holdRecoveryListSeed(Uint8List entropy);

  /// Signs change 4 from the held seed, or from [entropy] when given.
  /// [keep] names settings, made from the signed statement, that are stored
  /// in the same write that drops a held seed, so a stop in between never
  /// loses both the seed and the signature.
  Future<Uint8List> signRecoveryDeviceList({
    required List<int> prev,
    required DeviceListBody body,
    required List<DeviceListPair> history,
    Uint8List? entropy,
    Map<String, String> Function(Uint8List statement)? keep,
  });

  /// Drops a held recovery list seed. Returns whether one was held.
  Future<bool> dropRecoveryListHold();

  /// Whether [conversationId] is held because one of its leaves is not
  /// approved now (judging it again first). While held, nothing is
  /// encrypted to it; a removal may still be committed.
  Future<bool> refreshApprovalHold(String conversationId);
}

/// Discovers additions independently of the server's device enumeration.
/// L2-5 (D94): the own-device alert. A device that finds a leaf of its own
/// account its list does not approve tells the group, with the list head it
/// holds (`device_list_alert`, `docs/crypto.md` §4).
abstract interface class OwnDeviceAlertCryptoService {
  /// The alerts owed: one per conversation and own list head not yet sent.
  Future<List<({String conversationId, Map<String, Object?> body})>>
      ownDeviceAlertsDue();

  /// Records that [conversationId] was alerted at own head [headVersion].
  Future<void> markOwnDeviceAlertSent(String conversationId, int headVersion);
}

abstract interface class ApprovedDeviceDiscoveryCryptoService {
  /// Lists currently approved devices of member [accountIds] absent from the
  /// actual MLS tree. Null [conversationId] means a new group with only self.
  ///
  /// Every account that already has a leaf in the tree is examined too, so
  /// a server that leaves an account out of the member list cannot hide its
  /// new approved device; [excluding] names accounts whose removal is
  /// pending, which never gain a device.
  Future<List<MlsDeviceRef>> missingApprovedDevices(
    String? conversationId,
    Iterable<String> accountIds, {
    Set<String> excluding = const <String>{},
  });
}

/// A conversation this device made and has not set up: the accounts it was
/// made with, whether it was asked for as a DM, whether the server answered
/// that another device set it up, and whether it said that device added this
/// one, so that its Welcome is all there is to wait for.
typedef UnfinishedConversation = ({
  Set<String> accounts,
  bool dm,
  bool elsewhere,
  bool added,
});

/// What this device still owes a conversation it made. The server creates a
/// conversation before its MLS group exists, so a stop in between leaves a
/// conversation only this device can set up. And an account it was made with
/// may have no device that can be added yet: what is sent then, that person
/// could never read, so the conversation is held until one of its devices
/// is in the group. Kept apart from [MlsConversationCryptoService] so a
/// service that cannot store it is simply never asked.
abstract interface class NewConversationCryptoService {
  /// Records durably, before the group is made, that this device made
  /// [conversationId] with [accountIds] and sets its group up now. Until
  /// [finishNewConversation] it waits for every one of them. [dm] is what
  /// the person asked for, never what the server calls it. Throws
  /// [ConversationNotNewException] for a group that would be a direct chat or
  /// anything else this device was in before.
  Future<void> beginNewConversation(
    String conversationId,
    Set<String> accountIds, {
    required bool dm,
  });

  /// Whether something here shows that [conversationId] was set up before:
  /// the evidence [neverSetUp] looks for. A new conversation has none, so one
  /// the server calls new is not set up again when it has.
  Future<bool> everSetUp(String conversationId);

  /// Whether nothing here shows that [conversationId] was ever set up: this
  /// device holds no group for it and never did, has no message of it, no
  /// invitation it could not open, no pause and no record of making it. Local
  /// evidence only. The server's word is not asked, and when unsure the
  /// answer is no.
  Future<bool> neverSetUp(String conversationId);

  /// As [beginNewConversation] for a DM with [accountId] that exists and that
  /// the person asked this device to set up now, because nobody did (the
  /// answer to "create" was lost, say). Decided and recorded in one step;
  /// false, with nothing recorded, unless [neverSetUp].
  Future<bool> beginRepair(String conversationId, String accountId);

  /// The server answered that another device set [conversationId] up, so this
  /// one waits for that device's Welcome. The hold stays as it is.
  Future<void> newConversationElsewhere(String conversationId);

  /// The server refused [item], the first commit of a DM set up here, because
  /// another device's came first. Gives up this device's group, so the other
  /// device's Welcome can be joined, and settles [item]; the hold stays.
  /// Only a DM group still at its first epoch goes: nobody else was ever in
  /// it and nothing was sent in it. False, with nothing changed, for any
  /// other. [added] is whether the server said the other device added this
  /// one: a Welcome of it that this device kept is then joined at once.
  Future<bool> abandonNewConversation(
    PendingMlsMessage item, {
    required bool added,
  });

  /// What [conversationId] was made with, when this device made it and
  /// stopped before its group was there. Null for any other, also one
  /// another device of the account made.
  Future<UnfinishedConversation?> unfinishedNewConversation(
    String conversationId,
  );

  /// The group of [conversationId] is set up, and only the accounts of
  /// [waitFor] still hold it. Nothing changes while this device has no such
  /// group.
  Future<void> finishNewConversation(
    String conversationId, {
    required Set<String> waitFor,
  });

  /// The accounts [conversationId] was made with that hold it because none
  /// of their approved devices is in the group (local state only). While any
  /// is left, nothing is encrypted to it, as in
  /// [DeviceListCryptoService.refreshApprovalHold].
  Future<Set<String>> waitingAccounts(String conversationId);
}

/// A conversation as the server lists it: whether it calls it a direct chat,
/// and whom it names as the other person.
typedef ListedChat = ({String id, bool direct, String? person});

/// What this device can tell about a direct chat and the person asked for.
enum DirectChatMatch {
  /// It is with that person, or nobody was ever in it: from now on it is with
  /// them or with nobody.
  theirs,

  /// It is with someone else, or it is no direct chat.
  someoneElse,

  /// It was in use before, or another device of this account made it, and
  /// nothing here shows with whom.
  unsure,
}

/// Who each direct chat is with, as this device can tell by itself. It is
/// sure when it made the chat with them, or once an approved device of theirs
/// is the only other one in the chat's group. Until then the person asked for
/// here, or else the first name the server lists, is only shown: they are not
/// added, and nothing is sent. A person asked for or sure never changes, and
/// neither does whether a conversation is a direct chat. Only the two people
/// are ever added to a direct chat; anyone else in its group holds it.
/// Kept apart from [MlsConversationCryptoService] so a service without it is
/// simply never asked.
abstract interface class DirectChatCryptoService {
  /// The other person of [conversationId], or null when it is not known here
  /// to be a direct chat (nothing is read; see [learnDirectChats]).
  String? directPerson(String conversationId);

  /// Whether this device is sure whom [conversationId] is with, so
  /// [directPerson] can be added and sent to.
  bool directPersonChecked(String conversationId);

  /// Whether [directPerson] never changes: this device is sure of them, or
  /// the person here asked for them.
  bool directPersonFixed(String conversationId);

  /// Whether [conversationId] is a direct chat, or null while nothing is
  /// known about it here (nothing is read; see [learnDirectChats]).
  bool? knownDirect(String conversationId);

  /// Finds out which conversations of [listed] are direct chats and with
  /// whom, before they are shown.
  Future<void> learnDirectChats(Iterable<ListedChat> listed);

  /// The person asked for a chat with [accountId] and the server answered
  /// with [conversationId], naming [listed] as its other person if anyone.
  /// Nothing is changed unless the answer is [DirectChatMatch.theirs].
  Future<DirectChatMatch> claimDirectChat(
    String conversationId,
    String accountId, {
    String? listed,
  });

  /// The accounts whose devices may be added to [conversationId]: the two
  /// people of a direct chat (this one alone while this device is not sure of
  /// the other), or null for any other conversation.
  Future<Set<String>?> directChatPeople(String conversationId);
}

/// Encryption to a direct chat was refused because the app shows it with
/// someone other than the person it is with or, when [unsure], because this
/// device cannot tell yet who that is. Nothing was encrypted.
class DirectChatPersonException implements Exception {
  const DirectChatPersonException(this.conversationId, {this.unsure = false});
  final String conversationId;
  final bool unsure;

  @override
  String toString() => 'DirectChatPersonException';
}

/// The server answered a request for a new group with a conversation this
/// device already knows. Nothing was changed.
class ConversationNotNewException implements Exception {
  const ConversationNotNewException(this.conversationId);
  final String conversationId;

  @override
  String toString() => 'ConversationNotNewException';
}

/// A membership change named only people who are not in the direct chat.
/// Nothing was staged.
class DirectChatAddRefusedException implements Exception {
  const DirectChatAddRefusedException(this.conversationId);
  final String conversationId;

  @override
  String toString() => 'DirectChatAddRefusedException';
}

/// A membership change named only devices that are not on their accounts'
/// approved-device lists now (L1, D94). Nothing was staged; the change stays
/// pending and is offered again.
class DeviceListNotApprovedException implements Exception {
  const DeviceListNotApprovedException(this.deviceIds);
  final List<String> deviceIds;

  @override
  String toString() => 'DeviceListNotApprovedException';
}

/// Encryption to a conversation was refused because one of its devices is
/// not on its account's approved-device list (the approval hold, D94).
class ConversationApprovalHeldException implements Exception {
  const ConversationApprovalHeldException(this.conversationId);
  final String conversationId;

  @override
  String toString() => 'ConversationApprovalHeldException';
}

/// Whether the native device handle still answers (C1 prerequisite 1).
/// After one conversation's event fails and its group is restored, sync
/// pauses only that conversation; if the handle itself is gone (a failed
/// restore, a poisoned native lock) every conversation would fail next, so
/// the caller stops the whole device instead.
abstract interface class MlsDeviceHealthCryptoService {
  Future<bool> deviceHandleUsable();
}

/// The public values derived from a K0 recovery key (ABI 11). [rkPub] is
/// kept for K1 and never sent; [rkAuthPub] and [rkId] are what
/// `PUT /api/v1/account/recovery-key` takes.
class RecoveryKeyValues {
  const RecoveryKeyValues({
    required this.rkPub,
    required this.rkId,
    required this.rkAuthPub,
    this.rkListPub,
  });

  final Uint8List rkPub;
  final Uint8List rkId;
  final Uint8List rkAuthPub;

  /// The L1 recovery signer's public key (ABI 14), which a change-5 version
  /// puts on the account's approved-device list. Null from an engine
  /// without L1.
  final Uint8List? rkListPub;
}

/// K1 automatic backups (ABI 19): seals a history snapshot to the
/// account's recovery key as a VHC1 kind-1 container. The file key is fresh
/// per backup and never leaves the engine; padding is applied inside.
abstract interface class BackupSealCryptoService {
  /// The sealed container. [plaintext] belongs to the caller, who wipes it.
  Future<Uint8List> sealK1Backup({
    required String accountId,
    required String sourceDeviceId,
    required int createdAtMs,
    required int counter,
    required Uint8List rkPub,
    required Uint8List plaintext,
  });

  /// The largest snapshot [sealK1Backup] takes.
  int get k1BackupMaxPlaintextBytes;
}

/// Reading a K1 backup (K1-4). Kept apart from [BackupSealCryptoService] so a
/// build that can only seal, and every test fake, stays as it is.
abstract interface class BackupOpenCryptoService {
  /// The unauthenticated header from the first 416 bytes of a container.
  BackupHeaderInfo peekK1Backup(Uint8List prefix);

  /// Opens a container with the typed recovery key [entropy] (the caller
  /// wipes it). [sourceDeviceId] pins the device the server row names.
  /// The caller wipes [OpenedBackup.plaintext].
  Future<OpenedBackup> openK1Backup({
    required Uint8List ciphertext,
    required Uint8List entropy,
    required String accountId,
    String? sourceDeviceId,
  });
}

/// K0 recovery (docs/designs/K0-recovery-enrollment.md, R3/R4). Kept apart
/// from [CryptoService] so a build without the native library is simply
/// never asked: [UnavailableCryptoService] implements it only to refuse.
///
/// Every [Uint8List] of recovery key entropy belongs to the caller, who
/// wipes it once used. Nothing here stores or logs a key.
abstract interface class RecoveryCryptoService {
  /// Fresh 30-byte recovery key entropy from the OS RNG.
  Future<Uint8List> generateRecoveryKey();

  /// The canonical 52-character display of [entropy].
  Future<String> encodeRecoveryKey(Uint8List entropy);

  /// Decodes typed key text (already normalised) to its entropy. A typo
  /// throws, before any network call.
  Future<Uint8List> decodeRecoveryKey(String text);

  Future<RecoveryKeyValues> deriveRecoveryKey(Uint8List entropy);

  /// The recovery proof for a claim, over [origin], the canonical origin
  /// the app uses for this server.
  Future<Uint8List> signRecoveryProof({
    required Uint8List entropy,
    required List<int> challenge,
    required List<int> signingKey,
    required List<int> keyPackage,
    required String origin,
  });

  /// Seals the identity [CryptoService.createEnrollmentCredential] just
  /// made, once, so a recovery claim can wait days and survive a restart.
  /// The same state is what activation later stores.
  Future<StoredCryptoState> sealPendingEnrollment();

  /// Opens [state] (from [sealPendingEnrollment]) as the pending identity of
  /// [accountId]/[deviceId], ready for activation.
  Future<void> resumePendingEnrollment({
    required String accountId,
    required String deviceId,
    required StoredCryptoState state,
  });

  /// Drops a pending (not yet activated) enrollment identity.
  Future<void> abandonPendingEnrollment();
}

/// The public signing key of this device's MLS credential (the one the server
/// holds as the device's `signing_key`). C1 binds an invitation to it (D90),
/// and the binding is checked against the key the server registered. Reads
/// the existing `pm_crypto_device_signing_public_key`; no signing happens.
/// Callers check for it like the other capabilities, so
/// [UnavailableCryptoService] (`PM_CRYPTO_UNAVAILABLE`) is never asked.
abstract interface class DeviceSigningKeyCryptoService {
  /// The ML-DSA-87 public key (2592 bytes, D145) of the active device, which must be
  /// [accountId]/[deviceId]; any other active identity throws.
  Future<Uint8List> deviceSigningPublicKey({
    required String accountId,
    required String deviceId,
  });
}

/// The signing domain of invitation binding v2 (C1, ABI 13 allowlist entry).
/// The native side prepends it to the message; the app never builds
/// `domain | message` itself.
const String inviteBindingSigningDomain = 'veritra-invite-binding-v2';

/// C1 invitation binding v2 (`docs/designs/C1-invite-format.md`): the device
/// signature on an invitation and its check, through the ABI 13 credential-key
/// sign and verify, plus the roster read that anchors the key. Implemented by
/// the native engine only; callers check for it like the other capabilities,
/// so [UnavailableCryptoService] (`PM_CRYPTO_UNAVAILABLE`) is never asked and a
/// build without the engine neither makes nor accepts an invitation.
abstract interface class InviteBindingCryptoService {
  /// Signs [message] under [inviteBindingSigningDomain] with the active
  /// device's credential key (an ML-DSA-87 signature, 4627 bytes, D145). The
  /// active identity must be
  /// [accountId]/[deviceId]; any other throws.
  Future<Uint8List> signInviteBinding({
    required String accountId,
    required String deviceId,
    required List<int> message,
  });

  /// Strict ML-DSA-87 verification of [signature] over [message] under
  /// [inviteBindingSigningDomain] and the 2592-byte [signingKey] (D145). `false` for
  /// any invalid signature or malformed key, and also when the engine does not
  /// know the domain (an older library), so the caller fails closed.
  Future<bool> verifyInviteBinding({
    required List<int> signingKey,
    required List<int> message,
    required List<int> signature,
  });

  /// The signature key of the member device [accountId]/[deviceId] in the
  /// current tree of the MLS group of [conversationId] on this device, or
  /// null when this device holds no such group or the group has no such
  /// member. Reads local MLS state only; the server is not asked.
  Future<Uint8List?> memberSigningKey({
    required String conversationId,
    required String accountId,
    required String deviceId,
  });
}

/// K2/K0 (local schema 18): the one step that makes the pending identity
/// this device's active one, with a promotion-ledger row, so its frozen
/// pre-join MLS state can never become active again (review finding 4 on
/// schema 17). Implemented by the native engine only; callers check for it
/// like the other capabilities.
abstract interface class EnrollmentPromotionCryptoService {
  /// Promotes the pending enrollment of [kind] this service holds open
  /// (after [RecoveryCryptoService.resumePendingEnrollment] or a fresh
  /// enrollment) as [session], in one local transaction. [promotionId] is
  /// the K2 claim request digest or the K0 request ID; a retry with the
  /// same one after a lost outcome answers
  /// [EnrollmentPromotionOutcome.alreadyPromoted] and opens the stored
  /// state, never the frozen one. [transfer] is an incoming K2 transfer to
  /// start with the identity.
  Future<EnrollmentPromotionOutcome> promotePendingEnrollment(
    Session session, {
    required String kind,
    required String promotionId,
    HistoryTransferProgress? transfer,
  });
}

/// C6 reports (docs/designs/C6-reports-franking.md, D80): the HPKE seal a
/// report travels in, sealed to the recipient's key so the server carries
/// ciphertext only, and the franking commitment that proves a reported
/// message. Kept apart from [CryptoService] so a build without the native
/// library is never asked: [UnavailableCryptoService] implements it only to
/// refuse. Nothing here stores, sends or logs a seed, a report or a payload.
abstract interface class ReportCryptoService {
  /// A fresh 32-byte report key seed. The caller owns it, keeps it only in
  /// protected storage and wipes every copy once used.
  Future<Uint8List> generateReportKeySeed();

  /// The 32-byte X25519 report public key for [seed].
  Future<Uint8List> reportPublicKey(Uint8List seed);

  /// Seals [plaintext] to [recipientPublicKey] with [aad] bound.
  Future<Uint8List> sealReport({
    required List<int> recipientPublicKey,
    required List<int> aad,
    required Uint8List plaintext,
  });

  /// Opens [sealed] with [seed]; throws unless it is unaltered and [aad]
  /// matches. The caller wipes the result.
  Future<Uint8List> openReport({
    required Uint8List seed,
    required List<int> aad,
    required List<int> sealed,
  });

  /// The franking commitment over the canonical payload bytes [payload]
  /// (`docs/crypto.md`, "Franking v1").
  Future<Uint8List> frankCommit({
    required Uint8List key,
    required String conversationId,
    required String senderDeviceId,
    required String actionId,
    required Uint8List payload,
  });
}

/// A change would make one sealed record of the MLS state larger than its
/// cap (D70, native `PM_CRYPTO_RECORD_LIMIT`). Nothing was stored and the
/// operation was rolled back. [conversationId] names the conversation when
/// the record is its group; null for the device record or a key package.
class CryptoRecordLimitExceeded implements Exception {
  const CryptoRecordLimitExceeded({this.conversationId});
  final String? conversationId;
  @override
  String toString() => 'encrypted state record is over its size limit';
}

/// L2-3: the sealed sender tokens a send may spend (AppState keeps them,
/// fetched on the foreground sync pass).
abstract interface class SealedTokenSource {
  /// Takes a token for the next message in [conversationId], or null to send
  /// it identified (sealed off, no token held, the issuer key changed).
  Future<SealedToken?> takeFor(String conversationId);

  /// Returns a token that was taken but never posted (the encrypt failed).
  Future<void> putBack(SealedToken token);

  /// What a sealed message is designated with, as the last token pass found
  /// it. Read at encrypt time without any I/O; null sends identified (this
  /// device's franking key is not, or not verifiably, on its own L1 list).
  SealedFrankContext? get frankContext;
}

/// L2-3 (`docs/crypto.md`, "Franking a sealed message"): what a sealed send
/// designates its commitment to, read on the token pass and kept until the
/// next one, so a send makes no request and reads no pin.
class SealedFrankContext {
  SealedFrankContext({
    required List<int> listedKey,
    required List<List<int>> ownerKeys,
  })  : listedKey = Uint8List.fromList(listedKey),
        ownerKeys = List<Uint8List>.unmodifiable([
          for (final key in ownerKeys) Uint8List.fromList(key),
        ]) {
    if (this.listedKey.length != 32 ||
        this.ownerKeys.length > maxOwnerKeys ||
        this.ownerKeys.any((key) => key.length != 32)) {
      throw ArgumentError('invalid sealed franking context');
    }
  }

  /// This device's franking key exactly as its verified L1 entry lists it.
  final Uint8List listedKey;

  /// The instance owners' report keys this app pinned, at most
  /// [maxOwnerKeys]. Empty: no owner can be designated, and a sealed message
  /// goes in the plain form, provable to nobody.
  final List<Uint8List> ownerKeys;

  static const int maxOwnerKeys = 16;
}

/// Checks a sealed message's designation for a report (L2-3), with the
/// owner's report seed. Returns 1 valid, 0 mismatch, 2 not designated to
/// this owner's key.
abstract interface class SealedReportCryptoService {
  Future<int> frankDesignationVerdict({
    required List<int> seed,
    required List<int> senderFrankKey,
    required String conversationId,
    required String accountId,
    required String deviceId,
    required List<int> commit,
    required List<int> designation,
  });
}

/// A crypto service that can send sealed (L2-3).
abstract interface class SealedSendingCryptoService {
  set sealedTokenSource(SealedTokenSource? source);

  /// L2-3 (review M2): encrypts the queued sealed message [sealed] again, as
  /// a fresh identified message under the same idempotency key (a new MLS
  /// ciphertext and franking key, no token, no sealed signature), and puts
  /// it in that outbox entry's place. Only for the one answer that proves
  /// the sealed route stored nothing under the key (`sealed_not_eligible`),
  /// and only once the person chose "Send normally" (owner decision
  /// 2026-11-12): never on that answer alone.
  /// Null when the message cannot be sent identified (its plaintext is no
  /// longer kept, or the entry is gone); the caller then fails it.
  Future<MessageEnvelope?> reencryptSealedAsIdentified(MessageEnvelope sealed);

  /// Applies a `message.sealed.created` envelope ([envelope] must be
  /// sealed; its server sender fields are ignored). Returns the envelope
  /// with the sender MLS authenticated, this device's own for its own post,
  /// or with no sender when it became a placeholder.
  Future<ReceivedMessageEnvelope> processSealedApplicationMessage(
    ReceivedMessageEnvelope envelope,
    int syncEventId, {
    void Function()? checkCanCommit,
  });

  /// Blinds [count] fresh token nonces (1 to 32) for the server's
  /// [publicKey]. `state` holds the blinds for [sealedTokenFinalize]; the
  /// caller wipes it. `request` goes to the server.
  ({Uint8List state, Uint8List request}) sealedTokenRequest({
    required List<int> publicKey,
    required String conversationId,
    required int epoch,
    required int count,
  });

  /// Checks the server's batch proof against the key in [state] and
  /// returns the tokens. Throws when the proof does not verify; no token
  /// is returned then.
  List<SealedToken> sealedTokenFinalize({
    required List<int> state,
    required List<int> response,
    required String conversationId,
    required String keyId,
    required int epoch,
  });
}

/// Cached server roles today; C4 will replace this source with encrypted roles.
abstract interface class ConversationAuthority {
  String? roleOf(String conversationId, String accountId);
  Set<String> memberAccounts(String conversationId);
  String? conversationKind(String conversationId);
  String? conversationChannel(String conversationId);
}

/// Whom the app shows each direct chat with. An authority that is one is
/// asked right before anything is encrypted to a direct chat, so nothing goes
/// to a person under someone else's name ([DirectChatPersonException]).
abstract interface class DirectChatSource {
  /// The other person shown for [conversationId]; null when it shows none.
  String? shownDirectPerson(String conversationId);

  /// Whether [conversationId] is shown as something else than when the person
  /// last opened it. Nothing is encrypted to it then.
  bool nameOutOfDate(String conversationId);

  /// What is known about the person of [conversationId] just changed.
  void directPersonLearned(String conversationId);
}

/// Sends into one channel of a community's shared group (C0). Kept apart
/// from [MlsConversationCryptoService.encryptPayload] so that method, which
/// every other conversation uses, does not change. The channel and the layout
/// generation go into the clear envelope metadata (the server routes by them)
/// and the channel again into the encrypted payload (the receiver checks it).
abstract interface class ChannelRoutedCryptoService {
  Future<MessageEnvelope> encryptChannelPayload(
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body, {
    required String channelId,
    required int layoutGeneration,
    List<String> attachmentRefs = const <String>[],
    String? draftText,
  });
}

/// A crypto service that can put the sender's own expiry inside the encrypted
/// payload (TASK-106). The expiry is the sender's signed word for when a
/// disappearing message ends; receivers use the shorter of it and the
/// server-stamped time. A service without this keeps sending payloads with no
/// expiry, and receivers then trust the server time as before. [channelId]
/// and [layoutGeneration] are given exactly for a post in a shared group, as
/// for [ChannelRoutedCryptoService].
abstract interface class ExpiringPayloadCryptoService {
  Future<MessageEnvelope> encryptExpiringPayload(
    String conversationId,
    AppPayloadType type,
    Map<String, Object?> body, {
    required DateTime expiresAt,
    String? channelId,
    int? layoutGeneration,
    List<String> attachmentRefs = const <String>[],
    String? draftText,
  });
}

/// C3: seals and opens community info records. Only the native service
/// offers it, so the app never names that service directly.
abstract interface class CommunityInfoCryptoService {
  CommunityInfoCodec get communityInfoCodec;
}

/// The accounts in a conversation's MLS group, read from the group's own
/// tree (never the server's member list). Null when the group is unknown.
/// C3 uses it to tell when no owner or admin is in a private channel.
abstract interface class MlsRosterSource {
  Set<String>? groupMemberAccounts(String conversationId);
}

/// W11: the service that owns the native library also hands out the profile
/// record codec, which seals records with the library's chunk AEAD. A build
/// without it has no profiles.
abstract interface class ProfileCodecSource {
  ProfileRecordCodec get profileCodec;
}

abstract interface class ConversationAuthorityConsumer {
  set conversationAuthority(ConversationAuthority authority);
}

/// The community a conversation belongs to (C7 signs it into every post).
/// An authority that is not one leaves C7 off.
abstract interface class ConversationCommunitySource {
  String? conversationCommunity(String conversationId);

  /// The private channel whose own group (C0 layout) is [conversationId], or
  /// null (a shared group, a legacy channel, or anything else). With C7 on,
  /// that group's posts name the channel in their envelope metadata, so the
  /// server applies slow mode and admins-only posting to them.
  String? privateGroupChannel(String conversationId);
}

/// C7 (docs/designs/C7-channel-history.md): off by default. AppState turns
/// it on when the server reports `c7_history` (PRIVATE_MESSENGER_C7_HISTORY),
/// and then every application message in a community conversation is sent
/// as an MLS reference plus a sealed body. Receiving two-part messages needs
/// no switch.
abstract interface class C7HistoryConsumer {
  bool get c7SealedBodies;
  set c7SealedBodies(bool enabled);
}

/// C7: the channels of a community conversation as the server lists them
/// (open channels of a shared group; a private channel's own group has one).
/// AppState answers it; a `history_sync` names these besides the channels
/// this device keeps state for. Not MLS-ordered (decision 5, "Channels
/// named, not assumed").
abstract interface class C7ChannelListSource {
  List<String> c7Channels(String conversationId);
}

/// One piece of C7 work due now ([C7HistoryService.c7DueWork]).
sealed class C7Due {
  const C7Due(this.conversationId);
  final String conversationId;
}

/// Send the `history_sync` for the membership commit that produced
/// [forEpoch] (the committer at once; others after a jittered delay).
final class C7DueSync extends C7Due {
  const C7DueSync(super.conversationId, this.forEpoch);
  final int forEpoch;
}

/// A newcomer asks for the `history_sync` of its join.
final class C7DueRequest extends C7Due {
  const C7DueRequest(super.conversationId, this.forEpoch);
  final int forEpoch;
}

/// This device's own record came back stale (sent before a membership
/// commit, sequenced after it): propose it again at the current epoch.
final class C7DueRepropose extends C7Due {
  const C7DueRepropose(
    super.conversationId,
    this.channelId, {
    required this.full,
  });
  final String channelId;
  final bool full;
}

/// C3 conversion (decision 11): this device moved [channelId] here from
/// [fromConversationId] and owes its `move` record, now that the new
/// group's epoch is above 0. The app proposes it
/// ([C7HistoryService.c7ProposeMove]) with the channel's layout generation.
final class C7DueMove extends C7Due {
  const C7DueMove(
    super.conversationId,
    this.channelId,
    this.fromConversationId,
  );
  final String channelId;
  final String fromConversationId;
}

/// One body the history route served (C7, decision 10): a body sync did
/// not give this device, in its conversation's stream for [channelId] (null:
/// the group-level stream, which holds `history_sync` messages and their
/// requests). [epoch] is the route's `mls_epoch`, null when the body named
/// none.
final class C7HistoryRow {
  const C7HistoryRow({
    required this.messageId,
    required this.senderDeviceId,
    required this.actionId,
    required this.channelId,
    required this.createdAt,
    required this.epoch,
    required this.body,
  });

  /// A row of `GET /conversations/{id}/history`; throws [FormatException]
  /// on a malformed one.
  factory C7HistoryRow.fromJson(Map<String, Object?> json) {
    final channel = json['channel_id'];
    final epoch = json['epoch'];
    final created = json['created_at'];
    if (json['message_id'] is! String ||
        json['sender_device_id'] is! String ||
        json['action_id'] is! String ||
        json['body'] is! String ||
        created is! String ||
        (channel != null && channel is! String) ||
        (epoch != null && epoch is! int)) {
      throw const FormatException('C7 history row');
    }
    return C7HistoryRow(
      messageId: json['message_id']! as String,
      senderDeviceId: json['sender_device_id']! as String,
      actionId: json['action_id']! as String,
      channelId: channel == '' ? null : channel as String?,
      createdAt: DateTime.parse(created).toUtc(),
      epoch: epoch as int?,
      body: Uint8List.fromList(base64Decode(json['body']! as String)),
    );
  }

  final String messageId;
  final String senderDeviceId;
  final String actionId;
  final String? channelId;
  final DateTime createdAt;
  final int? epoch;
  final Uint8List body;
}

/// One page of one stream as the app fetched it, newest first. [complete]:
/// the route had nothing older (the fetch stopped at the end of the data,
/// not at a count or byte limit).
final class C7HistoryPage {
  const C7HistoryPage(
    this.rows, {
    required this.complete,
    this.cursors = const <String>[],
  });
  final List<C7HistoryRow> rows;
  final bool complete;

  /// The ids of the page's oldest messages, the oldest first, malformed rows
  /// included: the next page starts before the first one the server still
  /// holds. Read only for a move's earlier posts.
  final List<String> cursors;
}

/// A device the server says posted in the conversation and is no longer in
/// its group (`GET /conversations/{id}/former-member-keys`; owner decision
/// B). Used only for posts, never for records or slots, and only for a
/// device that holds no leaf in the current tree.
final class C7FormerKey {
  const C7FormerKey({
    required this.deviceId,
    required this.accountId,
    required this.signingKey,
  });

  /// A row of the former-member key route, or null when it is malformed.
  static C7FormerKey? tryParse(Map<String, Object?> json) {
    final key = json['signing_key'];
    if (json['device_id'] is! String ||
        json['account_id'] is! String ||
        key is! String) {
      return null;
    }
    final Uint8List bytes;
    try {
      bytes = Uint8List.fromList(base64Decode(key));
    } on FormatException {
      return null;
    }
    if (bytes.length != deviceSigningKeyBytes) return null;
    return C7FormerKey(
      deviceId: json['device_id']! as String,
      accountId: json['account_id']! as String,
      signingKey: bytes,
    );
  }

  final String deviceId;
  final String accountId;
  final Uint8List signingKey;
}

/// What the app shows about one channel's history setting.
final class C7ChannelView {
  const C7ChannelView({
    required this.full,
    required this.status,
    required this.pending,
    this.ownNotice,
    this.recorded = true,
  });

  /// The setting this device holds (the head's mode).
  final bool full;

  /// `ok`, `keyless`, `unsure` or `closed`.
  final String status;

  /// This device's own proposal has not come back yet.
  final bool pending;

  /// `lost` (another admin's record took the seq), `stale` or `timeout`,
  /// or null.
  final String? ownNotice;

  /// The channel has a record (its `create` came through): a change is a
  /// switch. False for a channel made before C7, whose first record is a
  /// `create`.
  final bool recorded;
}

/// C7 full mode as the app drives it (docs/designs/C7-channel-history.md):
/// records, the channel view, and the `history_sync` duties. Records,
/// rekeys and handovers themselves happen inside sync.
abstract interface class C7HistoryService {
  /// Proposes a record for [channelId] in [conversationId]: a `create` when
  /// [create], else a switch, to `full` when [full]. [layoutGeneration] is
  /// given exactly for a channel of a shared group. The record applies only
  /// when it comes back in sync order.
  Future<MessageEnvelope> c7ProposeRecord(
    String conversationId,
    String channelId, {
    required bool full,
    bool create = false,
    int? layoutGeneration,
  });

  /// The setting this device holds for a channel, or null when C7 is off.
  Future<C7ChannelView?> c7ChannelView(String conversationId, String channelId);

  /// What is due now in [conversationIds] (the community conversations the
  /// app holds): `history_sync` duties, a newcomer's request, and own
  /// records that came back stale (the app proposes those again, with the
  /// channel's layout generation).
  Future<List<C7Due>> c7DueWork(Iterable<String> conversationIds);

  /// Sends a due `history_sync` or request; returns the envelope it queued,
  /// or null when nothing was owed any more.
  Future<MessageEnvelope?> c7Send(C7Due due);

  /// The server says a `history_sync` for [forEpoch] was already delivered
  /// to the devices its commit added (owner answer Q3: members never see
  /// it): this device's duty for it is settled with nothing sent.
  Future<void> c7SyncDelivered(String conversationId, int forEpoch);

  /// Commits [tombstone], sync passing over a message of its conversation
  /// that its expiry proves gone (I33), with every `full` channel of that
  /// group marked `unsure` in the same transaction (decision 5: a message
  /// passed over as expired is one this device could not fully apply).
  Future<void> c7CommitExpiredSkip(SyncEventCommit tombstone);

  /// The record messages in [conversationId] that changed a channel's
  /// setting, by local message key, with the setting each opened (`true`
  /// for `full`): the timeline draws them as system lines (decision 1).
  Future<Map<String, bool>> c7HistoryLines(String conversationId);

  /// When the next `history_sync` duty or newcomer request in
  /// [conversationIds] falls due, or null when none is waiting.
  Future<DateTime?> c7NextDueAt(Iterable<String> conversationIds);

  /// The conversations in [conversationIds] whose newcomer import is due:
  /// this device joined by a Welcome, applied the `history_sync` of its
  /// join, and has not imported yet. Whatever the channels' modes (decision
  /// 10): the app then fetches the same first page of every channel and of
  /// the group-level stream, and the former-member keys.
  Future<List<String>> c7ImportDue(Iterable<String> conversationIds);

  /// Imports what the app fetched for [conversationId] (decision 10): walks
  /// back through the stored `history_sync` slots in [groupLevel], opens
  /// each channel's bodies under the generation whose window holds the
  /// route epoch, checks the signature, and applies what is left in two
  /// passes, in one local transaction with the generations it adopted and
  /// the paging cursors. [first]: the import at join (marks it done; the
  /// former-member keys are kept for paging); otherwise a page of earlier
  /// posts for the channels named. Safe to run again. Returns the number of
  /// posts imported.
  Future<int> c7ImportHistory(
    String conversationId, {
    required C7HistoryPage groupLevel,
    required Map<String, C7HistoryPage> channels,
    List<C7FormerKey> formerKeys = const <C7FormerKey>[],
    bool first = true,
  });

  /// The history message to page before for "Load earlier posts" in
  /// [channelId] (owner answer Q1), or null: the channel is not `full` here,
  /// the import has not run, or the route has nothing older.
  Future<String?> c7EarlierCursor(String conversationId, String channelId);

  /// C3 conversion (decision 11): the server moved [channelId] from
  /// [fromConversationId] to [toConversationId]. [own]: this device made
  /// the move and owes its `move` record ([C7DueMove]). Idempotent.
  Future<void> c7NoteMove({
    required String channelId,
    required String fromConversationId,
    required String toConversationId,
    required bool own,
  });

  /// Proposes the `move` record [due] owes: it continues the channel's
  /// chain from the old group and, when both modes are `full` and this
  /// device holds the old key, wraps the old group's current generation.
  /// Null when nothing is owed any more.
  Future<MessageEnvelope?> c7ProposeMove(
    C7DueMove due, {
    int? layoutGeneration,
  });

  /// The moves whose earlier posts this device has yet to import: a `move`
  /// record with a fitting wrap reached it, live or in its own import, and
  /// it does not hold the old group itself. The app fetches the old
  /// conversation's channel stream and group-level stream up to the
  /// server's cutoff and the old posters' keys, then calls
  /// [c7ImportMoved].
  Future<List<C7Move>> c7MovedImportsDue();

  /// Imports the old group's posts of [move] into its new conversation:
  /// the wrap's generation and the earlier ones the old group's stored
  /// slots name ([groupLevel]), each body opened and its signature checked
  /// with the old group's ids and route epoch, inside the wrap's window.
  /// A sender key comes from the new group's tree, else from [keys] (the
  /// server's list for the old conversation; such posts are marked like a
  /// former member's). Returns the posts imported.
  ///
  /// One page a call: [move] is what [c7MovedImportsDue] gave, and [channel]
  /// the page before its `progress`. The page and the progress are stored
  /// together; the move is marked imported with the last page, or after
  /// [c7MovedPageLimit] pages. [groupLevel] is read with the first page
  /// only. A page that does not follow the stored progress is not taken.
  Future<int> c7ImportMoved(
    C7Move move, {
    required C7HistoryPage channel,
    required C7HistoryPage groupLevel,
    List<C7FormerKey> keys = const <C7FormerKey>[],
  });
}

/// Off by default. AppState enables this only for the current verified
/// subscription's local-decryption capability. The service freezes the grant
/// for each queued inbound operation, never enabling capture halfway through.
abstract interface class NoticeCaptureConsumer {
  bool get noticeCaptureEnabled;
  set noticeCaptureEnabled(bool enabled);
}

/// A local owner/capability ended before commit. Retrying under the current
/// owner is safe; this is not evidence of a malformed or undecryptable message.
class CryptoOperationCancelled implements Exception {
  const CryptoOperationCancelled();
  @override
  String toString() => 'crypto operation ownership changed';
}

/// The protected MLS state on this device was sealed in a format this build
/// cannot read (ABI 9 `PM_CRYPTO_STATE_FORMAT_UNSUPPORTED`). The state stays
/// refused; linking the device again is the way forward. The format version
/// is not authenticated, so this never relaxes a check.
class CryptoStateFormatUnsupported implements Exception {
  const CryptoStateFormatUnsupported();
  @override
  String toString() => 'protected MLS state format is unsupported';
}

/// Fails closed: no recovery key, proof, pending identity, report key, sealed
/// report or franking commitment exists without the reviewed native engine
/// (`PM_CRYPTO_UNAVAILABLE`).
class UnavailableCryptoService
    implements CryptoService, RecoveryCryptoService, ReportCryptoService {
  static Never _recoveryUnavailable() =>
      throw StateError('Account recovery is unavailable');
  static Never _reportsUnavailable() =>
      throw StateError('Reporting is unavailable');

  @override
  Future<Uint8List> generateReportKeySeed() async => _reportsUnavailable();
  @override
  Future<Uint8List> reportPublicKey(Uint8List seed) async =>
      _reportsUnavailable();
  @override
  Future<Uint8List> sealReport({
    required List<int> recipientPublicKey,
    required List<int> aad,
    required Uint8List plaintext,
  }) async =>
      _reportsUnavailable();
  @override
  Future<Uint8List> openReport({
    required Uint8List seed,
    required List<int> aad,
    required List<int> sealed,
  }) async =>
      _reportsUnavailable();
  @override
  Future<Uint8List> frankCommit({
    required Uint8List key,
    required String conversationId,
    required String senderDeviceId,
    required String actionId,
    required Uint8List payload,
  }) async =>
      _reportsUnavailable();

  @override
  Future<Uint8List> generateRecoveryKey() async => _recoveryUnavailable();
  @override
  Future<String> encodeRecoveryKey(Uint8List entropy) async =>
      _recoveryUnavailable();
  @override
  Future<Uint8List> decodeRecoveryKey(String text) async =>
      _recoveryUnavailable();
  @override
  Future<RecoveryKeyValues> deriveRecoveryKey(Uint8List entropy) async =>
      _recoveryUnavailable();
  @override
  Future<Uint8List> signRecoveryProof({
    required Uint8List entropy,
    required List<int> challenge,
    required List<int> signingKey,
    required List<int> keyPackage,
    required String origin,
  }) async =>
      _recoveryUnavailable();
  @override
  Future<StoredCryptoState> sealPendingEnrollment() async =>
      _recoveryUnavailable();
  @override
  Future<void> resumePendingEnrollment({
    required String accountId,
    required String deviceId,
    required StoredCryptoState state,
  }) async =>
      _recoveryUnavailable();
  @override
  Future<void> abandonPendingEnrollment() async {}

  @override
  Future<String> deviceLinkLocator(List<int> secret) async =>
      throw StateError("Device linking is unavailable");
  @override
  Future<EnrollmentCredential> createEnrollmentCredential(
    EnrollmentReservation reservation,
  ) async {
    throw StateError(
      'Production MLS/OpenMLS enrollment signing is not integrated',
    );
  }

  @override
  Future<MessageEnvelope> encrypt(
    String conversationId,
    String plaintext,
  ) async {
    throw StateError('Production MLS/OpenMLS encryption is not integrated');
  }

  @override
  GovernanceState? governanceOf(String conversationId) => null;
}

/// C4: a group's verified role record with the MLS account roster it was
/// read with and this device's own clocks for it.
class GovernanceView {
  const GovernanceView({
    required this.record,
    required this.roster,
    required this.observations,
  });

  final GovernanceState record;
  final Set<String> roster;
  final GovernanceObservations? observations;
}

/// A remote commit the C4 rules refuse (docs/crypto.md, "C4 app wiring"). It
/// is an invalid MLS control message: the conversation pauses on it (I33).
class GovernanceRefusedException implements Exception {
  const GovernanceRefusedException(this.reason);
  final String reason;
  @override
  String toString() => 'GovernanceRefusedException($reason)';
}

/// A remote commit the C4 rules cannot accept *yet*: the evidence it needs
/// may still arrive (a removal proof, or an approved-device list that
/// approves the committer's leaf). Never a permanent refusal: the
/// conversation pauses on it as `SyncFailureKind.governanceHeld`, is shown
/// as waiting, and sync applies the commit again by itself with backoff
/// (docs/crypto.md, "C4 app wiring", held commits). The device never merges
/// it unverified, and never skips it.
class GovernanceHeldException implements Exception {
  const GovernanceHeldException(this.reason);
  final String reason;
  @override
  String toString() => 'GovernanceHeldException($reason)';
}

/// This device cannot prove the departure of a governing account its
/// change would remove; the removal stays pending for a device that can.
class GovernanceRemovalUnprovenException implements Exception {
  const GovernanceRemovalUnprovenException(this.conversationId);
  final String conversationId;
  @override
  String toString() => 'GovernanceRemovalUnprovenException';
}

/// C6: the accounts that hold a leaf in a conversation's MLS group, read from
/// this device's own group state. A private channel's reports go only to the
/// moderators in this roster (docs/designs/C6-reports-franking.md, "Private
/// channels").
abstract interface class MlsRosterCryptoService {
  /// [conversationId]'s MLS account roster, or null when this device holds
  /// no group for it or a member id is not text.
  Set<String>? mlsAccountsOf(String conversationId);
}

/// C4 role commands: role-only commits built by [GovernanceCommands] from the
/// group's current record and MLS roster, queued like any staged commit.
abstract interface class RoleCommandCryptoService {
  /// The record, roster and clocks of [groupId], or null without a record.
  Future<GovernanceView?> governanceView(String groupId);

  /// Builds the next record with [build] (which throws
  /// `GovernanceCommandException` to refuse) and stages it as a commit.
  Future<void> stageRoleChange(
    String groupId,
    GovernanceState Function(
      GovernanceCommands commands,
      GovernanceObservations? observed,
      DateTime now,
    ) build,
  );
}
