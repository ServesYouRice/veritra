import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:typed_data';

import '../crypto/native_crypto_bindings.dart'
    show
        DeviceListChainResult,
        DeviceListChange,
        DeviceListListedPair,
        DeviceListPair,
        DeviceListSummary,
        NativeCryptoError,
        NativeCryptoException;
import '../storage/local_store.dart';
import 'report_models.dart' show SenderFrankKey;

// L1-3: the client side of the approved-device list (D94,
// docs/designs/L1-approved-device-list.md, "Pins, rollback and forks").
//
// Every format and chain rule is checked in Rust ([DeviceListVerifier]); this
// file keeps the pins, decides what a fetch means and judges leaves. The
// server only stores and relays lists: anything it serves that does not
// verify changes nothing ("unavailable"), and only a validly signed
// disagreement with a pin is a conflict.

/// The Rust checks, behind an interface so the pin logic is testable.
abstract interface class DeviceListVerifier {
  DeviceListChainResult checkChain(
    String accountId,
    List<List<int>> statements,
  );

  DeviceListSummary checkStep({
    required String accountId,
    required List<int>? prev,
    required List<int> statement,
    required List<DeviceListPair> history,
  });
}

/// One page of `GET /api/v1/accounts/{id}/device-list?after=N`.
class DeviceListPage {
  const DeviceListPage({
    required this.headVersion,
    required this.statements,
    required this.more,
  });

  final int headVersion;
  final List<({int version, Uint8List statement})> statements;
  final bool more;

  factory DeviceListPage.fromJson(Map<String, Object?> json) {
    final head = json['head_version'];
    final more = json['more'];
    final raw = json['statements'];
    if (head is! int || head < 0 || more is! bool || raw is! List) {
      throw const FormatException('invalid device list page');
    }
    return DeviceListPage(
      headVersion: head,
      more: more,
      statements: [
        for (final item in raw)
          if (item is Map &&
              item['version'] is int &&
              item['statement'] is String)
            (
              version: item['version'] as int,
              statement: base64Decode(item['statement'] as String),
            )
          else
            throw const FormatException('invalid device list statement'),
      ],
    );
  }
}

/// Where lists come from (the server). Null means the account is unknown
/// or not readable by this account (the server's 404).
abstract interface class DeviceListSource {
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  });
}

/// What this device knows about an account's list after a refresh.
enum DeviceListState {
  /// A verified pin.
  ok,

  /// No list yet (an account from before L1): its devices are not added.
  empty,

  /// The list could not be fetched or did not verify. Nothing changed.
  unavailable,

  /// A validly signed statement disagreed with the pin (sticky).
  conflict,
}

/// A verified branch a conflict reset would pin
/// ([DeviceListPins.prepareServedBranch]).
class DeviceListResetPlan {
  const DeviceListResetPlan._({
    required this.accountId,
    required this.chain,
    required this.conflictedHead,
    required this.newDevices,
    required this.recoveryKeyChanges,
    required List<Uint8List> statements,
  }) : _statements = statements;

  final String accountId;

  /// The verified pin the reset writes.
  final DeviceListPin chain;

  /// The conflicted head the plan was made from.
  final List<int> conflictedHead;

  /// Devices (by pair) the branch lists that the conflicted pin does not
  /// list now: what trusting it newly approves. A device the pinned branch
  /// removed and the other lists again counts as new.
  final int newDevices;

  /// Whether the branch names another recovery key than the conflicted pin
  /// (set, replaced or removed). The recovery key signs a recovery version
  /// that replaces every device, so a branch can hand over the account
  /// without listing a single new device yet.
  final bool recoveryKeyChanges;

  /// The verified chain, version 1 first, to check the fork proofs against
  /// again at commit.
  final List<Uint8List> _statements;
}

/// The server's head for an account is older than this app's pin, as after
/// a server restored from an older backup ([DeviceListPins.isBehind]).
class _DeviceListBehind implements Exception {
  const _DeviceListBehind(this.headVersion);
  final int headVersion;
}

/// The server does not show a pinned account's list to this account
/// ([DeviceListPins.isNotShown]).
class _DeviceListNotShown implements Exception {
  const _DeviceListNotShown();
}

/// Why a conflict reset ([DeviceListPins.trustServedBranch]) changed
/// nothing. The conflict stays as it was.
class DeviceListResetRefused implements Exception {
  const DeviceListResetRefused(this.reason);
  final String reason;

  @override
  String toString() => 'DeviceListResetRefused($reason)';
}

class DeviceListStatus {
  const DeviceListStatus(
    this.state,
    this.pin, {
    this.fresh = false,
    this.again = false,
  });
  final DeviceListState state;
  final DeviceListPin? pin;

  /// Whether the last check with the server verified and left [pin] as the
  /// newest version it showed. False after a failed check, and until the next
  /// good one: the pin still judges what it already approved, but nothing new
  /// is added on it ([DeviceListPins.approvedKey]).
  final bool fresh;

  /// This check says nothing about the server's newest version, though it did
  /// not fail: a newer check or [DeviceListPins.invalidate] overtook it, or
  /// more versions follow. Only the check itself sets it.
  final bool again;
}

/// The longest chain fetched in one refresh, independent of the native
/// batch size. The native step verifier also caps accumulated key history.
const int deviceListMaxChain = 4096;

/// The Rust chain check's cap; longer chains continue with native steps.
const int _deviceListNativeBatch = 256;

class DeviceListPins {
  DeviceListPins({
    required this.store,
    required this.source,
    required this.verifier,
    DateTime Function()? clock,
    this.minRefresh = const Duration(minutes: 1),
    this.minForcedRefresh = const Duration(seconds: 5),
    this.onSendersMarked,
  }) : _clock = clock ?? (() => DateTime.now().toUtc());

  final LocalStore store;
  final DeviceListSource source;
  final DeviceListVerifier verifier;
  final Duration minRefresh;

  /// Called with the conversations whose stored messages
  /// [settleUncheckedSenders] marked.
  final void Function(Set<String> conversationIds)? onSendersMarked;

  /// The shortest gap between two fetches of one account when the pin does
  /// not approve a pair a decision needs (see [_refreshFor]).
  final Duration minForcedRefresh;
  final DateTime Function() _clock;
  final Map<String, DateTime> _lastFetch = <String, DateTime>{};
  final Map<String, DeviceListState> _lastState = <String, DeviceListState>{};

  /// Accounts whose last check succeeded ([DeviceListStatus.fresh]). Dropped
  /// when a check starts, so one that hangs or fails leaves the account out.
  final Set<String> _fresh = <String>{};

  /// Accounts whose newest check found the server's list older than the
  /// pin (owner, 2026-12-21: such an account is not added to new chats
  /// until the list catches up, and the person is told why).
  final Map<String, int> _behind = <String, int>{};

  /// Whether [accountId]'s newest check found the server's list older than
  /// the one this app pinned.
  bool isBehind(String accountId) => _behind.containsKey(accountId);

  /// The server's newest version then, while [isBehind]; null otherwise.
  int? behindVersion(String accountId) => _behind[accountId];

  /// Accounts found [isBehind], and not answered for since: a check that
  /// failed settles nothing, so the next one waits only [minForcedRefresh].
  final Set<String> _unsettled = <String>{};

  /// The newest check of each account that is still under way. While there is
  /// one, [_unsettled] starts no other: a slow server would never be waited
  /// for.
  final Map<String, ({int check, Future<DeviceListStatus> answer})> _underWay =
      <String, ({int check, Future<DeviceListStatus> answer})>{};

  /// Accounts whose list a person is changing, with what completes when the
  /// change is over ([duringChange]).
  final Map<String, Completer<void>> _changing = <String, Completer<void>>{};

  /// Runs [change], a change of [accountId]'s list a person asked for. Until
  /// it ends only its own reads ([refresh] with `own`) start a check: any
  /// other caller takes what is stored, or, when it forces a check or no pin
  /// is stored, the answer of the one under way. So nothing else can overtake
  /// the read the change is waiting for.
  Future<T> duringChange<T>(
    String accountId,
    Future<T> Function() change,
  ) async {
    while (_changing.containsKey(accountId)) {
      await changeOf(accountId);
    }
    final mine = _changing[accountId] = Completer<void>();
    try {
      return await change();
    } finally {
      _changing.remove(accountId);
      mine.complete();
    }
  }

  /// Completes when no person's change of [accountId]'s list is under way;
  /// null when there is none now.
  Future<void>? changeOf(String accountId) => _changing[accountId]?.future;

  /// Accounts whose newest check got the server's 404 for a pinned list.
  final Set<String> _notShown = <String>{};

  /// Whether [accountId]'s newest check was answered "unknown or not
  /// readable" (404): an honest server says so for every account this one
  /// shares no conversation with. It approves nothing: the pin is not fresh,
  /// so no device is added until a later check succeeds.
  bool isNotShown(String accountId) => _notShown.contains(accountId);

  /// Whether [accountId]'s newest check succeeded ([DeviceListStatus.fresh]).
  bool isFresh(String accountId) => _fresh.contains(accountId);

  /// Whether [accountId]'s newest check confirmed a list that names a
  /// device, so its devices may be added now ([approvedKey]). No network.
  Future<bool> isConfirmed(String accountId) async {
    final status = await _stored(accountId);
    return status.state == DeviceListState.ok &&
        status.fresh &&
        (status.pin?.listed.isNotEmpty ?? false);
  }

  /// Bumped by each check and [invalidate]: only the newest check of an
  /// account may set or clear [_fresh], so an older one that lands late
  /// counts for nothing.
  final Map<String, int> _checks = <String, int>{};
  int _nextCheck(String accountId) =>
      _checks[accountId] = (_checks[accountId] ?? 0) + 1;

  int get _nowMs => _clock().millisecondsSinceEpoch;

  /// Forgets the rate limit for [accountId] (a `device_list.updated` event,
  /// or this device just published a version).
  void invalidate(String accountId) {
    _lastFetch.remove(accountId);
    _nextCheck(accountId);
    _fresh.remove(accountId);
  }

  /// Refreshes [accountId]'s pin from the server, at most once per
  /// [minRefresh] unless [force]. Never throws for anything the server
  /// sends: an answer that does not verify is [DeviceListState.unavailable].
  /// [own]: a read of this account's own list, which a person's change may
  /// be waiting for ([duringChange]).
  Future<DeviceListStatus> refresh(
    String accountId, {
    bool force = false,
    bool own = false,
  }) async {
    final pin = await store.loadDeviceListPin(accountId);
    if (pin != null && pin.conflict) {
      return DeviceListStatus(DeviceListState.conflict, pin);
    }
    // A bot its owner retired: final, so there is nothing more to ask.
    if (pin != null && pin.retired) {
      return DeviceListStatus(DeviceListState.ok, pin, fresh: true);
    }
    if (!own && _changing.containsKey(accountId)) {
      // Only a caller that would have started a check waits for this one: a
      // message is judged by the stored pin, however slow the read is.
      final running = _underWay[accountId];
      return (force || pin == null) &&
              running != null &&
              running.check == _checks[accountId]
          ? running.answer
          : _stored(accountId);
    }
    final now = _clock();
    final last = _lastFetch[accountId];
    final wait =
        _unsettled.contains(accountId) && !_underWay.containsKey(accountId)
            ? minForcedRefresh
            : minRefresh;
    if (!force && last != null && now.difference(last) < wait) {
      return DeviceListStatus(
        pin == null
            ? (_lastState[accountId] ?? DeviceListState.unavailable)
            : DeviceListState.ok,
        pin,
        fresh: _fresh.contains(accountId),
      );
    }
    _lastFetch[accountId] = now;
    final check = _nextCheck(accountId);
    _fresh.remove(accountId);
    final answer = _check(accountId, pin, check);
    _underWay[accountId] = (check: check, answer: answer);
    return answer;
  }

  Future<DeviceListStatus> _check(
    String accountId,
    DeviceListPin? pin,
    int check,
  ) async {
    DeviceListStatus answer;
    try {
      answer = pin == null
          ? await _firstSight(accountId)
          : await _advance(accountId, pin);
    } on Object catch (err) {
      // The network, a bad page or a verify failure: the server can always
      // deny service, so this is not treated as an attack. A pin is kept for
      // what it already approved, but it is not fresh.
      answer = const DeviceListStatus(DeviceListState.unavailable, null);
      if (_checks[accountId] == check) {
        _fresh.remove(accountId);
        if (err is _DeviceListBehind || err is _DeviceListNotShown) {
          _unsettled.remove(accountId);
        } else if (_behind.containsKey(accountId)) {
          _unsettled.add(accountId);
        }
        err is _DeviceListBehind
            ? _behind[accountId] = err.headVersion
            : _behind.remove(accountId);
        err is _DeviceListNotShown
            ? _notShown.add(accountId)
            : _notShown.remove(accountId);
      }
      return _afterCheck(accountId, check, answer);
    }
    if (_checks[accountId] == check) {
      answer.fresh ? _fresh.add(accountId) : _fresh.remove(accountId);
      _behind.remove(accountId);
      _unsettled.remove(accountId);
      _notShown.remove(accountId);
    }
    return _afterCheck(accountId, check, answer);
  }

  /// Decides about the messages of [accountId] that arrived while its list
  /// could not be read ([UncheckedSenders]), now that the newest check read
  /// it. Does nothing while it did not. A failed write leaves the record for
  /// the next check: a mark must not stop the check itself.
  Future<void> settleUncheckedSenders(String accountId) async {
    if (!_fresh.contains(accountId)) return;
    try {
      final pin = await store.loadDeviceListPin(accountId);
      if (pin == null || pin.conflict) return;
      final marked = await store.settleUncheckedSenders(
        accountId,
        removed: (deviceId) => pin.removed(utf8.encode(deviceId)),
      );
      if (marked.isNotEmpty) onSendersMarked?.call(marked);
    } on Object catch (err) {
      developer.log(
        'l1_unchecked_senders_not_settled ${err.runtimeType}',
        name: 'veritra.l1',
      );
    }
  }

  /// What a finished check returns: the pin stored now, not the one read
  /// before the network answered. Another check, or a version this device
  /// signed, may have moved it meanwhile. It is fresh only when the newest
  /// check says so. A failed read here is passed on, so no caller decides on
  /// the earlier copy.
  Future<DeviceListStatus> _afterCheck(
    String accountId,
    int check,
    DeviceListStatus answer,
  ) async {
    if (_underWay[accountId]?.check == check) _underWay.remove(accountId);
    final pin = await store.loadDeviceListPin(accountId);
    final state = pin != null
        ? (pin.conflict ? DeviceListState.conflict : DeviceListState.ok)
        : answer.state == DeviceListState.empty
            ? DeviceListState.empty
            : DeviceListState.unavailable;
    _lastState[accountId] = state;
    final fresh = state == DeviceListState.ok && _fresh.contains(accountId);
    if (fresh) await settleUncheckedSenders(accountId);
    return DeviceListStatus(
      state,
      pin,
      fresh: fresh,
      again: !fresh &&
          (_checks[accountId] != check || answer.state == DeviceListState.ok),
    );
  }

  /// The versions the server shows after [after], in order and unverified.
  /// Null when it does not show the list. Throws when its head is older than
  /// [after] or its pages do not add up.
  Future<List<({int version, Uint8List statement})>?> statementsAfter(
    String accountId,
    int after,
  ) async {
    final out = <({int version, Uint8List statement})>[];
    var cursor = after;
    while (true) {
      final page = await source.fetchDeviceList(accountId, after: cursor);
      if (page == null) return null;
      for (final item in page.statements) {
        if (item.version != cursor + 1) {
          throw const FormatException('device list page out of order');
        }
        out.add(item);
        cursor = item.version;
      }
      if (out.length > deviceListMaxChain) {
        throw const FormatException('device list chain too long');
      }
      if (!page.more) {
        if (page.headVersion != cursor) {
          if (page.headVersion < cursor)
            throw _DeviceListBehind(page.headVersion);
          throw const FormatException('device list head mismatch');
        }
        return out;
      }
      if (page.statements.isEmpty) {
        throw const FormatException('device list page made no progress');
      }
    }
  }

  DeviceListPin _pinFrom(
    String accountId,
    DeviceListChainResult chain,
    List<int> headStatement,
  ) =>
      DeviceListPin(
        accountId: accountId,
        version: chain.head.version,
        listHash: chain.head.listHash,
        listId: chain.listId,
        headStatement: headStatement,
        conflict: false,
        checkedAt: _nowMs,
        recoveryKey: chain.head.recoveryKey,
        keys: [
          for (final DeviceListListedPair listed in chain.pairs)
            DeviceListKeyRow(
              deviceId: listed.pair.deviceId,
              signingKey: listed.pair.signingKey,
              addedVersion: listed.addedVersion,
              removedVersion: listed.removedVersion,
              frankKey: listed.frankKey,
            ),
        ],
      );

  DeviceListPin _verifyChain(String accountId, List<List<int>> statements) {
    if (statements.isEmpty || statements.length > deviceListMaxChain) {
      throw const FormatException('invalid device list chain length');
    }
    final batchLength = statements.length < _deviceListNativeBatch
        ? statements.length
        : _deviceListNativeBatch;
    final chain = verifier.checkChain(
      accountId,
      statements.sublist(0, batchLength),
    );
    var pin = _pinFrom(accountId, chain, statements[batchLength - 1]);
    for (final statement in statements.skip(batchLength)) {
      pin = _step(accountId, pin, statement);
    }
    return pin;
  }

  /// Trust on first use: the whole chain from version 1, verified in Rust.
  Future<DeviceListStatus> _firstSight(String accountId) async {
    final statements = await statementsAfter(accountId, 0);
    if (statements == null) {
      return const DeviceListStatus(DeviceListState.unavailable, null);
    }
    if (statements.isEmpty) {
      return const DeviceListStatus(DeviceListState.empty, null);
    }
    final pin = _verifyChain(accountId, [
      for (final item in statements) item.statement,
    ]);
    if (!await store.saveDeviceListPin(pin, expectedVersion: null)) {
      // Another refresh pinned it meanwhile: take what is stored.
      final stored = await store.loadDeviceListPin(accountId);
      return DeviceListStatus(
        stored == null
            ? DeviceListState.unavailable
            : stored.conflict
                ? DeviceListState.conflict
                : DeviceListState.ok,
        stored,
        fresh: stored != null && stored.version >= pin.version,
      );
    }
    return DeviceListStatus(DeviceListState.ok, pin, fresh: true);
  }

  /// Verifies a linked device's authenticated add without writing any pin.
  /// The caller journals the result before promoting the pending identity.
  Future<List<Uint8List>> linkedAnchor(
    String accountId, {
    required List<int> deviceId,
    required List<int> signingKey,
    required List<int> approverDeviceId,
    required List<int> approverSigningKey,
  }) async {
    final fetched = await statementsAfter(accountId, 0);
    if (fetched == null || fetched.isEmpty) {
      throw StateError('linked account list unavailable');
    }
    final statements = [for (final item in fetched) item.statement];
    final head = _verifyChain(accountId, statements);
    final own = head.keys.where(
      (key) =>
          _same(key.deviceId, deviceId) && _same(key.signingKey, signingKey),
    );
    if (head.conflict ||
        own.length != 1 ||
        !own.single.listed ||
        own.single.addedVersion <= 1) {
      throw StateError('linked key has no approved add');
    }
    final index = own.single.addedVersion - 1;
    final previous = _verifyChain(accountId, statements.sublist(0, index));
    final approver = previous.listedKey(approverDeviceId);
    if (approver == null || !_same(approver, approverSigningKey)) {
      throw StateError('linked add approver key disagrees');
    }
    final add = verifier.checkStep(
      accountId: accountId,
      prev: previous.headStatement,
      statement: statements[index],
      history: [
        for (final key in previous.keys)
          DeviceListPair(key.deviceId, key.signingKey),
      ],
    );
    if (add.change != DeviceListChange.add ||
        add.signerKind != 1 ||
        !_same(add.signerDeviceId, approverDeviceId)) {
      throw StateError('linked add was not signed by the approver');
    }
    return statements;
  }

  /// Pins the head [statement] of a chain this device just verified some
  /// other way (its own new version accepted by the server, or a linked
  /// device's anchor): checked as the step after the current pin, or as a
  /// whole chain when there is none. Returns whether the pin moved.
  Future<bool> pinOwnStep(String accountId, List<int> statement) async {
    final pin = await store.loadDeviceListPin(accountId);
    if (pin == null || pin.conflict) return false;
    // Sync may have verified and pinned our server-accepted statement while
    // its POST was returning. Only the identical signed bytes are a no-op;
    // a different statement still has to pass the native step verifier.
    if (_same(pin.headStatement, statement)) return false;
    final next = _step(accountId, pin, statement);
    final moved = await store.saveDeviceListPin(
      next,
      expectedVersion: pin.version,
    );
    invalidate(accountId);
    return moved;
  }

  /// Pins a whole verified chain as this device's own anchor (a newly
  /// linked device, whose head arrived authenticated with the link).
  /// [expectedHead] must be the chain's last statement.
  Future<DeviceListPin> pinChain(
    String accountId,
    List<List<int>> statements, {
    required List<int> expectedHead,
  }) async {
    if (statements.isEmpty || !_same(statements.last, expectedHead)) {
      throw const FormatException('the chain does not end in the head');
    }
    final pin = _verifyChain(accountId, statements);
    final stored = await store.loadDeviceListPin(accountId);
    if (stored != null) {
      // Importing an authenticated head is not permission to reset trust.
      // Require the exact pinned prefix, including for same-height imports.
      if (stored.conflict ||
          statements.length < stored.version ||
          !_same(statements[stored.version - 1], stored.headStatement)) {
        throw StateError('device list chain disagrees with the existing pin');
      }
      if (pin.version == stored.version) return stored;
    }
    if (!await store.saveDeviceListPin(pin, expectedVersion: stored?.version)) {
      throw StateError('device list pin changed meanwhile');
    }
    invalidate(accountId);
    return pin;
  }

  DeviceListPin _step(
    String accountId,
    DeviceListPin pin,
    List<int> statement, {
    DeviceListSummary? checked,
  }) {
    final summary = checked ??
        verifier.checkStep(
          accountId: accountId,
          prev: pin.headStatement,
          statement: statement,
          history: [
            for (final key in pin.keys)
              DeviceListPair(key.deviceId, key.signingKey),
          ],
        );
    // L2-3: a franking key is one device's for the whole chain. The native
    // step check sees only the version before; the pin holds the rest.
    for (final frank in summary.frankKeys) {
      if (pin.keys.any(
        (key) =>
            key.frankKey != null &&
            _same(key.frankKey!, frank.key) &&
            !_same(key.deviceId, frank.deviceId),
      )) {
        throw const NativeCryptoException(NativeCryptoError.deviceListRule);
      }
    }
    final keys = <DeviceListKeyRow>[];
    for (final key in pin.keys) {
      final still = summary.entries.any(
        (entry) =>
            _same(entry.deviceId, key.deviceId) &&
            _same(entry.signingKey, key.signingKey),
      );
      final listedFrank = still ? summary.frankKeyOf(key.deviceId) : null;
      keys.add(
        key.listed && !still
            ? key.removedAt(summary.version)
            : listedFrank != null && key.frankKey == null
                ? key.withFrankKey(listedFrank)
                : key,
      );
    }
    for (final entry in summary.entries) {
      final known = pin.keys.any(
        (key) =>
            _same(key.deviceId, entry.deviceId) &&
            _same(key.signingKey, entry.signingKey),
      );
      if (!known) {
        keys.add(
          DeviceListKeyRow(
            deviceId: entry.deviceId,
            signingKey: entry.signingKey,
            addedVersion: summary.version,
            removedVersion: 0,
            frankKey: summary.frankKeyOf(entry.deviceId),
          ),
        );
      }
    }
    return DeviceListPin(
      accountId: accountId,
      version: summary.version,
      listHash: summary.listHash,
      listId: pin.listId,
      headStatement: statement,
      conflict: false,
      checkedAt: _nowMs,
      keys: keys,
      recoveryKey: summary.recoveryKey,
    );
  }

  Future<DeviceListStatus> _advance(String accountId, DeviceListPin pin) async {
    // Ask from the version below the pin, so the server must show the
    // pinned head itself again: a different statement there is a fork.
    final after = pin.version - 1;
    final List<({int version, Uint8List statement})>? statements;
    try {
      statements = await statementsAfter(accountId, after);
    } on _DeviceListBehind {
      // A shorter list is not trusted, unless its owner ended it there.
      final retired = await _adoptRetirement(accountId, pin);
      if (retired == null) rethrow;
      return retired;
    }
    // A list not shown to this account, or a lower head: nothing changes,
    // and the pin is not fresh.
    if (statements == null) throw const _DeviceListNotShown();
    if (statements.isEmpty) {
      final retired = await _adoptRetirement(accountId, pin);
      if (retired == null) throw _DeviceListBehind(after);
      return retired;
    }
    if (!_same(statements.first.statement, pin.headStatement)) {
      return _maybeConflict(accountId, pin, statements.first.statement);
    }
    var next = pin;
    var complete = true;
    for (final item in statements.skip(1)) {
      final DeviceListSummary summary;
      try {
        summary = verifier.checkStep(
          accountId: accountId,
          prev: next.headStatement,
          statement: item.statement,
          history: [
            for (final key in next.keys)
              DeviceListPair(key.deviceId, key.signingKey),
          ],
        );
      } on NativeCryptoException {
        // A bad step after the pin: keep what verified so far.
        complete = false;
        break;
      }
      next = _step(accountId, next, item.statement, checked: summary);
    }
    if (next.version == pin.version) {
      await store.touchDeviceListPin(accountId, _nowMs);
      return DeviceListStatus(DeviceListState.ok, pin, fresh: complete);
    }
    if (!await store.saveDeviceListPin(next, expectedVersion: pin.version)) {
      final stored = await store.loadDeviceListPin(accountId);
      return DeviceListStatus(
        stored?.conflict ?? false
            ? DeviceListState.conflict
            : DeviceListState.ok,
        stored ?? pin,
        fresh: complete && stored != null && stored.version >= next.version,
      );
    }
    return DeviceListStatus(DeviceListState.ok, next, fresh: complete);
  }

  /// Pins the retirement (L1 change 8) of [accountId]'s list when that is
  /// what the server serves, on whichever branch it sits; null otherwise.
  ///
  /// The owner key is fixed by the genesis, so a verified retirement of the
  /// same list identity is the owner's word. It wins over every version a
  /// listed device signed, later ones included: the holder of a stolen bot
  /// key can sign versions of its own, and those must not hold it off.
  Future<DeviceListStatus?> _adoptRetirement(
    String accountId,
    DeviceListPin pin, [
    List<({int version, Uint8List statement})>? served,
  ]) async {
    final List<({int version, Uint8List statement})>? whole;
    try {
      whole = served ?? await statementsAfter(accountId, 0);
    } on Object {
      return null;
    }
    if (whole == null || whole.isEmpty) return null;
    final DeviceListPin chain;
    try {
      chain = _verifyChain(accountId, [
        for (final item in whole) item.statement,
      ]);
    } on NativeCryptoException {
      return null;
    }
    if (!chain.retired || !_same(chain.listId, pin.listId)) return null;
    if (!await store.retireDeviceListPin(chain)) return null;
    return DeviceListStatus(DeviceListState.ok, chain, fresh: true);
  }

  /// The server showed another statement at the pinned version. It is a
  /// conflict only if the whole chain it serves verifies and grows from the
  /// pinned list identity (the same version 1): the other statement is then
  /// validly signed by a key the pinned chain listed, which the server alone
  /// cannot make. A chain from another genesis is one the server could have
  /// made up by itself; it is treated as unavailable, the pin stays and
  /// nothing becomes sticky (owner decision 2026-11-08, L1-3 question 3),
  /// so a server cannot hold a contact's chats in conflict for good.
  Future<DeviceListStatus> _maybeConflict(
    String accountId,
    DeviceListPin pin,
    List<int> other,
  ) async {
    final whole = await statementsAfter(accountId, 0);
    final retired = await _adoptRetirement(accountId, pin, whole);
    if (retired != null) return retired;
    if (whole == null || whole.length < pin.version) {
      return DeviceListStatus(DeviceListState.ok, pin);
    }
    final DeviceListPin chain;
    try {
      chain = _verifyChain(accountId, [
        for (final item in whole) item.statement,
      ]);
    } on NativeCryptoException {
      return DeviceListStatus(DeviceListState.ok, pin);
    }
    if (!_same(chain.listId, pin.listId)) {
      return DeviceListStatus(DeviceListState.ok, pin);
    }
    if (!_same(whole[pin.version - 1].statement, other)) {
      return DeviceListStatus(DeviceListState.ok, pin);
    }
    await store.saveDeviceListConflict(
      accountId: accountId,
      version: pin.version,
      pinnedStatement: pin.headStatement,
      otherStatement: other,
      recordedAt: _nowMs,
    );
    final stored = await store.loadDeviceListPin(accountId);
    return DeviceListStatus(DeviceListState.conflict, stored ?? pin);
  }

  /// Step one of clearing [accountId]'s sticky conflict (design, "Pins,
  /// rollback and forks": the app re-pins from the branch the contact's
  /// devices show). Only another account's list is reset this way; the
  /// caller refuses its own. Nothing is written here.
  ///
  /// The whole chain the server shows now is fetched and verified (native
  /// chain and step checks, as at first sight). It must have the pinned
  /// list identity and, at every version a fork proof was kept for, carry
  /// one of that proof's two statements. A statement fixes its whole prefix
  /// by `prev_hash`, so the reset can only pick one of the two branches a
  /// listed key signed; a server holding no listed key cannot use it to
  /// bring in a chain of its own.
  ///
  /// The plan says how many devices the chosen branch lists that the
  /// conflicted pin does not list now, so the person is told before
  /// they confirm; [commitServedBranch] then pins exactly this chain, never
  /// one fetched after the confirmation.
  ///
  /// Throws [DeviceListResetRefused] otherwise.
  Future<DeviceListResetPlan> prepareServedBranch(String accountId) async {
    final stored = await store.loadDeviceListPin(accountId);
    if (stored == null || !stored.conflict) {
      throw const DeviceListResetRefused('no conflict to reset');
    }
    final proofs = await store.loadDeviceListConflicts(accountId);
    if (proofs.isEmpty) {
      throw const DeviceListResetRefused('no fork proof is kept');
    }
    _lastFetch[accountId] = _clock();
    final List<({int version, Uint8List statement})>? fetched;
    try {
      fetched = await statementsAfter(accountId, 0);
    } on Object {
      throw const DeviceListResetRefused('the list could not be read');
    }
    if (fetched == null || fetched.isEmpty) {
      throw const DeviceListResetRefused('the list could not be read');
    }
    final statements = [for (final item in fetched) item.statement];
    final DeviceListPin chain;
    try {
      chain = _verifyChain(accountId, statements);
    } on Object {
      throw const DeviceListResetRefused('the list does not verify');
    }
    if (!_same(chain.listId, stored.listId)) {
      throw const DeviceListResetRefused('another list identity');
    }
    // A retirement is the owner's word on either branch and approves nothing.
    if (!chain.retired) _checkProvenBranch(statements, proofs, stored);
    final newDevices = chain.listed
        .where(
          (key) => !stored.listed.any(
            (old) =>
                _same(old.deviceId, key.deviceId) &&
                _same(old.signingKey, key.signingKey),
          ),
        )
        .length;
    return DeviceListResetPlan._(
      accountId: accountId,
      chain: chain,
      conflictedHead: stored.headStatement,
      newDevices: newDevices,
      recoveryKeyChanges: !_sameOptional(chain.recoveryKey, stored.recoveryKey),
      statements: List.unmodifiable(statements),
    );
  }

  /// [statements] must carry one statement of every proof at its version,
  /// and, at the conflicted head's own version, that head or a statement a
  /// proof recorded at exactly that version names.
  ///
  /// The second rule matters when the proof lags the head: a refresh that
  /// found the fork at version v can mark the head conflicted after a
  /// concurrent refresh moved it to v + n (`_maybeConflict` writes the
  /// state on whatever head is stored). The proof at v alone would then
  /// accept the pinned branch cut back to v (a rollback that approves again
  /// what v + 1 .. v + n removed) or a branch that forks between v and the
  /// head, which no proof covers. With the rule, a lagging proof allows
  /// only the pinned head and what grows from it.
  static void _checkProvenBranch(
    List<Uint8List> statements,
    List<DeviceListConflictProof> proofs,
    DeviceListPin conflicted,
  ) {
    for (final proof in proofs) {
      if (statements.length < proof.version ||
          !proof.names(statements[proof.version - 1])) {
        throw const DeviceListResetRefused('not one of the proven branches');
      }
    }
    final version = conflicted.version;
    if (version < 1 || statements.length < version) {
      throw const DeviceListResetRefused('older than the pinned list');
    }
    final atHead = statements[version - 1];
    if (!_same(atHead, conflicted.headStatement) &&
        !proofs
            .any((proof) => proof.version == version && proof.names(atHead))) {
      throw const DeviceListResetRefused('not one of the proven branches');
    }
  }

  /// Step two: replaces the conflicted pin with [plan]'s chain in one
  /// compare-and-swap, only while the stored pin is still the conflicted
  /// head the plan was made from. Any failure leaves the conflict exactly as
  /// it was, so the account is never left without a pin. The fork proofs
  /// are kept, and the first-pin time restarts (a re-pin is a new first
  /// sight for report verdicts, review M2).
  Future<DeviceListPin> commitServedBranch(DeviceListResetPlan plan) async {
    final stored = await store.loadDeviceListPin(plan.accountId);
    if (stored == null ||
        !stored.conflict ||
        !_same(stored.headStatement, plan.conflictedHead)) {
      throw const DeviceListResetRefused('the pin changed meanwhile');
    }
    // A proof kept since the plan was made must hold for it too.
    final proofs = await store.loadDeviceListConflicts(plan.accountId);
    if (proofs.isEmpty) {
      throw const DeviceListResetRefused('no fork proof is kept');
    }
    if (!plan.chain.retired) {
      _checkProvenBranch(plan._statements, proofs, stored);
    }
    final now = _nowMs;
    final chain = plan.chain.copyWith(checkedAt: now, pinnedAt: now);
    if (!await store.replaceConflictedDeviceListPin(
      chain,
      plan.conflictedHead,
    )) {
      throw const DeviceListResetRefused('the pin changed meanwhile');
    }
    _lastState[plan.accountId] = DeviceListState.ok;
    invalidate(plan.accountId);
    return (await store.loadDeviceListPin(plan.accountId)) ?? chain;
  }

  /// [prepareServedBranch] and [commitServedBranch] at once, for callers
  /// that show nothing in between.
  Future<DeviceListPin> trustServedBranch(String accountId) async =>
      commitServedBranch(await prepareServedBranch(accountId));

  /// What the last refresh of [accountId] found, or null before any. Lets
  /// a caller tell an account with no list yet ([DeviceListState.empty])
  /// from one that could not be read.
  DeviceListState? lastState(String accountId) => _lastState[accountId];

  Future<DeviceListStatus> _stored(String accountId) async {
    final pin = await store.loadDeviceListPin(accountId);
    if (pin == null) {
      return DeviceListStatus(
        _lastState[accountId] ?? DeviceListState.unavailable,
        null,
      );
    }
    return DeviceListStatus(
      pin.conflict ? DeviceListState.conflict : DeviceListState.ok,
      pin,
      fresh: _fresh.contains(accountId),
    );
  }

  /// The key the pin lists now for [deviceId] of [accountId], after a
  /// refresh, or null (not approved, no list, unavailable or in conflict).
  /// The add gate stages only with this key, never one the server sent. An
  /// older pin is not enough here: while the last check failed, the list may
  /// have dropped the device, so the add waits for a good one.
  Future<Uint8List?> approvedKey(String accountId, String deviceId) async {
    final device = utf8.encode(deviceId);
    final status = await _refreshFor(
      accountId,
      (pin) => pin.listedKey(device) != null,
    );
    final pin = status.pin;
    if (status.state != DeviceListState.ok || !status.fresh || pin == null) {
      return null;
    }
    return pin.listedKey(device);
  }

  /// L2-3: the franking key [accountId]'s signed list gives [deviceId],
  /// listed now or removed since (a report about a sealed message may be
  /// older than a removal), and when this device first pinned that list.
  /// Null when the list names none for it, or is unavailable or in
  /// conflict: a report is never attributed on a list this app cannot
  /// trust. The list is fetched only when the pin does not already name a
  /// key for the device.
  ///
  /// Review M2: the first sight of an account's chain is trust on first
  /// use, so a list this call pinned for the first time gets the time of
  /// this call (a server could have made up the whole chain for it).
  Future<SenderFrankKey?> frankKeyOf(String accountId, String deviceId) async {
    final device = utf8.encode(deviceId);
    final before = await store.loadDeviceListPin(accountId);
    final status = await _refreshFor(
      accountId,
      (pin) => pin.frankKeyOf(device) != null,
    );
    final pin = status.pin;
    if (status.state != DeviceListState.ok || pin == null || pin.conflict) {
      return null;
    }
    final key = pin.frankKeyOf(device);
    if (key == null) return null;
    final stored =
        before == null ? null : await store.loadDeviceListPin(accountId);
    final pinnedMs = stored?.pinnedAt ?? stored?.checkedAt;
    return SenderFrankKey(
      key,
      pinnedAt: pinnedMs == null
          ? _clock()
          : DateTime.fromMillisecondsSinceEpoch(pinnedMs, isUtc: true),
    );
  }

  /// Device inventory comes from the signed list, never a server device roster.
  Future<List<DeviceListPair>> approvedDevices(
    String accountId, {
    bool refreshFirst = true,
  }) async {
    final status =
        refreshFirst ? await refresh(accountId) : await _stored(accountId);
    final pin = status.pin;
    if (status.state != DeviceListState.ok || pin == null) return const [];
    return [
      for (final key in pin.listed)
        DeviceListPair(key.deviceId, key.signingKey),
    ];
  }

  /// [refresh], then once more past the one-minute limit (but at most every
  /// [minForcedRefresh]) when the answer does not [satisfies] the decision.
  ///
  /// The design refreshes "at most once a minute per account", which turns
  /// a device linked within a minute of the last fetch into "unapproved" on
  /// a stale pin, and a message from it would be hidden for good. A leaf or
  /// an add the pin does not approve is itself the sign that the list may
  /// have moved, so it may fetch again, bounded per account so that leaves a
  /// member invents cannot make this device hammer the server.
  Future<DeviceListStatus> _refreshFor(
    String accountId,
    bool Function(DeviceListPin pin) satisfies,
  ) async {
    final status = await refresh(accountId);
    final pin = status.pin;
    // Only a stale pin is helped by fetching sooner; an unreachable or empty
    // list keeps the one-minute limit, so a hung server is not asked again
    // on every judgment.
    if (status.state != DeviceListState.ok || pin == null || satisfies(pin)) {
      return status;
    }
    final last = _lastFetch[accountId];
    if (last != null && _clock().difference(last) < minForcedRefresh) {
      return status;
    }
    return refresh(accountId, force: true);
  }

  /// Judges one leaf against its account's pin, refreshing it first when
  /// the pin alone does not approve the pair.
  ///
  /// With [refreshFirst] false only the stored pin is read (no network), for
  /// a caller that is out of time.
  Future<LeafVerdict> judge(
    List<int> accountId,
    List<int> deviceId,
    List<int> signingKey, {
    bool refreshFirst = true,
  }) async {
    final String account;
    try {
      account = utf8.decode(accountId);
    } on FormatException {
      // No account anyone can spell: never on a list.
      return LeafVerdict.unapproved;
    }
    final DeviceListPin pin;
    final status = refreshFirst
        ? await _refreshFor(
            account,
            (pin) => pin.standing(deviceId, signingKey) == PinStanding.approved,
          )
        : await _stored(account);
    switch (status.state) {
      case DeviceListState.empty:
      case DeviceListState.unavailable:
        return LeafVerdict.checking;
      case DeviceListState.conflict:
        return LeafVerdict.unapproved;
      case DeviceListState.ok:
        final stored = status.pin;
        // `ok` with no pin (a pin cleared since the last refresh): undecided.
        if (stored == null) return LeafVerdict.checking;
        pin = stored;
    }
    return switch (pin.standing(deviceId, signingKey)) {
      PinStanding.approved => LeafVerdict.approved,
      PinStanding.removed => LeafVerdict.removed,
      PinStanding.mismatch || PinStanding.unknown => LeafVerdict.unapproved,
    };
  }
}

bool _same(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _sameOptional(List<int>? a, List<int>? b) =>
    a == null || b == null ? a == b : _same(a, b);
