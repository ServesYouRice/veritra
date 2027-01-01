import 'dart:convert';
import 'dart:typed_data';

import '../crypto/mls_limits.dart';

// Plain records for the L1 approved-device list tables (local schema 26).
// See `device_list_sql.dart` and docs/designs/L1-approved-device-list.md.

/// Settings that hold the newest versions of an account's own list (one per
/// account id, `OwnDeviceListHistory`). They are dropped with the pins.
const String ownDeviceListHistoryPrefix = 'l1.own_history.';

/// Settings that hold, per sender account, the messages accepted while that
/// account's list could not be checked ([UncheckedSenders]). They are dropped
/// with the pins.
const String uncheckedSendersPrefix = 'l1.unchecked_senders.';

/// One message in [UncheckedSenders]: the device that wrote it, or that
/// edited it at [editedAt].
typedef UncheckedRow = ({
  String deviceId,
  String messageKey,
  int? editedAt,
  String? conversationId,
  String? channelId,
});

/// The messages of one account that were judged by its stored list, because
/// the list could not be read when they arrived. The next list that is read
/// decides about them, and the record ends
/// ([LocalStore.settleUncheckedSenders]).
class UncheckedSenders {
  UncheckedSenders(Iterable<UncheckedRow> rows)
      : rows = List.unmodifiable(rows);

  /// The stored form, or no rows when it does not read.
  factory UncheckedSenders.decode(String? raw) {
    if (raw == null || raw.isEmpty) return UncheckedSenders(const []);
    try {
      return UncheckedSenders([
        for (final row in jsonDecode(raw) as List)
          (
            deviceId: (row as List)[0] as String,
            messageKey: row[1] as String,
            editedAt: row[2] as int?,
            conversationId: row[3] as String?,
            channelId: row[4] as String?,
          ),
      ]);
    } on Object {
      return UncheckedSenders(const []);
    }
  }

  /// The most messages remembered for one account. Past it the oldest are
  /// forgotten and keep no mark: a server that answers for no list for long
  /// must not make every further message more expensive to store.
  static const int limit = 200;

  /// Oldest first.
  final List<UncheckedRow> rows;

  UncheckedSenders adding(Iterable<UncheckedRow> more) {
    final next = [
      ...rows,
      for (final row in more)
        if (!rows.contains(row)) row,
    ];
    return UncheckedSenders(
      next.length > limit ? next.sublist(next.length - limit) : next,
    );
  }

  String encode() => jsonEncode([
        for (final row in rows)
          [
            row.deviceId,
            row.messageKey,
            row.editedAt,
            row.conversationId,
            row.channelId,
          ],
      ]);

  /// Whether [row] is why a message with these values reads as it does. An
  /// edit the store refused (another kind of message, a deleted one, one of
  /// another conversation or channel) changed nothing, so it marks nothing.
  static bool wrote(
    UncheckedRow row, {
    required String conversationId,
    required String? channelId,
    required String kind,
    required int? editedAt,
    required int? deletedAt,
  }) {
    final at = row.editedAt;
    return at == null ||
        (kind == 'text' &&
            deletedAt == null &&
            (row.conversationId ?? conversationId) == conversationId &&
            row.channelId == channelId &&
            editedAt != null &&
            editedAt >= at);
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

/// A pair the pinned chain listed: added at [addedVersion], removed at
/// [removedVersion] (0 while it is listed).
class DeviceListKeyRow {
  DeviceListKeyRow({
    required List<int> deviceId,
    required List<int> signingKey,
    required this.addedVersion,
    required this.removedVersion,
    List<int>? frankKey,
  })  : deviceId = Uint8List.fromList(deviceId),
        signingKey = Uint8List.fromList(signingKey),
        frankKey = frankKey == null ? null : Uint8List.fromList(frankKey);

  final Uint8List deviceId;
  final Uint8List signingKey;
  final int addedVersion;
  final int removedVersion;

  /// L2-3: the X25519 franking key the chain gave this device (L1 format 2),
  /// fixed once set; null while it has none.
  final Uint8List? frankKey;

  DeviceListKeyRow withFrankKey(List<int>? key) => DeviceListKeyRow(
        deviceId: deviceId,
        signingKey: signingKey,
        addedVersion: addedVersion,
        removedVersion: removedVersion,
        frankKey: key,
      );

  DeviceListKeyRow removedAt(int version) => DeviceListKeyRow(
        deviceId: deviceId,
        signingKey: signingKey,
        addedVersion: addedVersion,
        removedVersion: version,
        frankKey: frankKey,
      );

  bool get listed => removedVersion == 0;
}

/// The verified head this device pinned for an account, and every pair the
/// chain ever listed.
class DeviceListPin {
  DeviceListPin({
    required this.accountId,
    required this.version,
    required List<int> listHash,
    required List<int> listId,
    required List<int> headStatement,
    required this.conflict,
    required this.checkedAt,
    required this.keys,
    List<int>? recoveryKey,
    this.pinnedAt,
  })  : listHash = Uint8List.fromList(listHash),
        listId = Uint8List.fromList(listId),
        headStatement = Uint8List.fromList(headStatement),
        recoveryKey =
            recoveryKey == null ? null : Uint8List.fromList(recoveryKey);

  /// The head's recovery key (`rk_list_pub`), or null when it names none.
  final Uint8List? recoveryKey;

  /// The pairs the head lists now.
  List<DeviceListKeyRow> get listed => [
        for (final key in keys)
          if (key.listed) key,
      ];

  /// Whether the owner of a bot retired this list (L1 change 8): it lists
  /// no device any more, and no other version ever replaces this pin. Only
  /// that change can leave a list with no device.
  bool get retired => keys.isNotEmpty && keys.every((key) => !key.listed);

  DeviceListPin copyWith({bool? conflict, int? checkedAt, int? pinnedAt}) =>
      DeviceListPin(
        accountId: accountId,
        version: version,
        listHash: listHash,
        listId: listId,
        headStatement: headStatement,
        conflict: conflict ?? this.conflict,
        checkedAt: checkedAt ?? this.checkedAt,
        keys: keys,
        recoveryKey: recoveryKey,
        pinnedAt: pinnedAt ?? this.pinnedAt,
      );

  final String accountId;
  final int version;
  final Uint8List listHash;
  final Uint8List listId;
  final Uint8List headStatement;

  /// A sticky fork: a validly signed statement disagreed with the pin.
  final bool conflict;
  final int checkedAt;

  /// Review M2: when this device first pinned the account's chain (its
  /// clock, milliseconds since the epoch), kept as the pin advances. The
  /// first sight is trust on first use: the server could have shown any
  /// chain then. Null on a pin not yet stored: the store sets it to
  /// [checkedAt] when it writes the first pin for the account. Pins from
  /// before this field carry their last check, a later time, so they err
  /// toward the weaker report verdict.
  final int? pinnedAt;
  final List<DeviceListKeyRow> keys;

  /// What the pin says about `(deviceId, signingKey)`.
  PinStanding standing(List<int> deviceId, List<int> signingKey) {
    var seen = false;
    for (final key in keys) {
      final sameDevice = _same(key.deviceId, deviceId);
      final sameKey = _same(key.signingKey, signingKey);
      if (sameDevice && sameKey) {
        return key.listed ? PinStanding.approved : PinStanding.removed;
      }
      // The id with another key, or the key under another id: never this
      // pair (one key, one device; a leaf never changes its key).
      if (sameDevice || sameKey) seen = true;
    }
    return seen ? PinStanding.mismatch : PinStanding.unknown;
  }

  /// L2-3: the franking key the pinned chain gave [deviceId], listed now or
  /// removed since (a report may be older than a removal), or null.
  Uint8List? frankKeyOf(List<int> deviceId) {
    for (final key in keys) {
      if (key.frankKey != null && _same(key.deviceId, deviceId)) {
        return key.frankKey;
      }
    }
    return null;
  }

  /// L2-3: the franking key the head lists for [deviceId], or null.
  Uint8List? listedFrankKey(List<int> deviceId) {
    for (final key in keys) {
      if (key.listed && _same(key.deviceId, deviceId)) return key.frankKey;
    }
    return null;
  }

  /// Whether the chain listed [deviceId] once and lists it no more.
  bool removed(List<int> deviceId) {
    final own = keys.where((key) => _same(key.deviceId, deviceId));
    return own.isNotEmpty && own.every((key) => !key.listed);
  }

  /// The signing key the pin lists now for [deviceId], or null.
  Uint8List? listedKey(List<int> deviceId) {
    for (final key in keys) {
      if (key.listed && _same(key.deviceId, deviceId)) return key.signingKey;
    }
    return null;
  }
}

/// The two validly signed statements that proved a fork of an account's
/// pinned chain at [version]: the one pinned then and the other one the
/// server showed. Kept after a reset, as the record of what was chosen from.
class DeviceListConflictProof {
  DeviceListConflictProof({
    required this.version,
    required List<int> pinnedStatement,
    required List<int> otherStatement,
    required this.recordedAt,
  })  : pinnedStatement = Uint8List.fromList(pinnedStatement),
        otherStatement = Uint8List.fromList(otherStatement);

  final int version;
  final Uint8List pinnedStatement;
  final Uint8List otherStatement;
  final int recordedAt;

  /// Whether [statement] is one of the two proven statements.
  bool names(List<int> statement) =>
      _same(pinnedStatement, statement) || _same(otherStatement, statement);
}

enum PinStanding { approved, removed, mismatch, unknown }

/// How this device judged a leaf of a group (D94).
enum LeafVerdict {
  /// On its account's list now.
  approved,

  /// On the list once, removed since.
  removed,

  /// Never on its account's list (or the account's list is in conflict).
  unapproved,

  /// Not decided yet: the list could not be fetched or verified.
  checking,
}

class ApprovalLeaf {
  ApprovalLeaf({
    required this.conversationId,
    required List<int> accountId,
    required List<int> deviceId,
    required List<int> signingKey,
    required this.verdict,
    required this.updatedAt,
  })  : accountId = Uint8List.fromList(accountId),
        deviceId = Uint8List.fromList(deviceId),
        signingKey = Uint8List.fromList(signingKey);

  final String conversationId;
  final Uint8List accountId;
  final Uint8List deviceId;
  final Uint8List signingKey;
  final LeafVerdict verdict;
  final int updatedAt;

  bool get isStorable =>
      accountId.isNotEmpty &&
      accountId.length <= 128 &&
      deviceId.isNotEmpty &&
      deviceId.length <= 128 &&
      signingKey.length == deviceSigningKeyBytes;

  bool sameLeaf(List<int> account, List<int> device) =>
      _same(accountId, account) && _same(deviceId, device);

  ApprovalLeaf withVerdict(LeafVerdict next, int at) => ApprovalLeaf(
        conversationId: conversationId,
        accountId: accountId,
        deviceId: deviceId,
        signingKey: signingKey,
        verdict: next,
        updatedAt: at,
      );
}

/// Leaf verdicts to write for one conversation. With [replaceAll] the rows
/// are the conversation's whole group (after a commit or a Welcome) and any
/// other row is deleted (a leaf that left).
class ApprovalLeafChange {
  const ApprovalLeafChange({
    required this.conversationId,
    required this.leaves,
    required this.replaceAll,
  });

  final String conversationId;
  final List<ApprovalLeaf> leaves;
  final bool replaceAll;
}
