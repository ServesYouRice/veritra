import 'dart:convert';
import 'dart:typed_data';

import '../crypto/native_crypto_bindings.dart'
    show DeviceListPair, NativeCryptoException;
import '../storage/local_store.dart';
import 'device_lists.dart';

/// The versions of this account's own list the server lost, ready to send.
class LostDeviceListVersions {
  const LostDeviceListVersions(this.after, this.statements);

  /// The server's newest version.
  final int after;

  /// The versions after it, in order and as they were signed: up to the
  /// pinned head, or as many as one request takes.
  final List<Uint8List> statements;
}

/// The newest versions of this account's own list, as they were signed
/// (docs/designs/L1-approved-device-list.md, "After a server restore").
///
/// A pin holds the newest version only. A server restored from an older
/// backup needs every version since, so this app keeps them for its own
/// account. Nothing here is signed or decided: each version was served by the
/// server before and verified against the pin when it was kept, and is
/// verified again before it is sent.
class OwnDeviceListHistory {
  OwnDeviceListHistory(this._pins);

  final DeviceListPins _pins;

  /// How many versions are kept, and the most the server takes at once
  /// (its `DeviceListHistoryMax`).
  static const int maxVersions = 64;

  /// The most statement bytes in one request: base64 and JSON on top stay
  /// under the server's 1 MiB body limit.
  static const int maxRequestBytes = 700 * 1024;

  /// The record of [accountId], in the encrypted store. Dropped with the
  /// pins when the identity is ([LocalStore] knows the prefix).
  static String settingOf(String accountId) =>
      '$ownDeviceListHistoryPrefix$accountId';

  /// The head the record was last seen to end at, so a refresh that changed
  /// nothing reads nothing.
  Uint8List? _keptHead;

  /// Brings the record up to [pin], a head the server just confirmed. What is
  /// missing is read from the server and must lead from the record to exactly
  /// that head. Changes nothing when it does not.
  Future<void> keep(DeviceListPin pin) async {
    if (pin.conflict || _same(_keptHead, pin.headStatement)) return;
    final record = await _load(pin.accountId);
    if (_endsAt(record, pin)) {
      _keptHead = pin.headStatement;
      return;
    }
    final grown = await _grow(record, pin) ?? await _grow(const [], pin);
    if (grown == null) return;
    await _pins.store.saveSetting(
      settingOf(pin.accountId),
      jsonEncode(<String, Object?>{
        'version': pin.version,
        'statements': [for (final item in grown) base64Encode(item.statement)],
      }),
    );
    _keptHead = pin.headStatement;
  }

  /// [record] and the versions after it up to [pin], or null when the server
  /// does not show them or they do not verify. An empty [record] starts at
  /// version 1, or as far back as the record goes.
  Future<List<_Version>?> _grow(
      List<_Version> record, DeviceListPin pin) async {
    // The version before the oldest one kept is only read to check that one.
    final oldest = pin.version - maxVersions;
    var from = record.isEmpty ? 0 : record.last.version;
    if (from < oldest) {
      record = const [];
      from = oldest - 1;
    }
    if (from >= pin.version) return null;
    final served = await _pins.statementsAfter(pin.accountId, from);
    if (served == null || served.length < pin.version - from) return null;
    final fetched = served.sublist(0, pin.version - from);
    if (!_same(fetched.last.statement, pin.headStatement)) return null;
    final anchored = record.isEmpty && from > 0;
    final next = anchored ? fetched.sublist(1) : fetched;
    final before = anchored ? fetched.first : record.lastOrNull;
    if (!_verifies(pin, before?.statement, next)) return null;
    final all = [...record, ...next];
    return all.length <= maxVersions
        ? all
        : all.sublist(all.length - maxVersions);
  }

  /// What the server lost of [pin]'s list, read from the server now. Null
  /// when it lost nothing, when it has no list, when a version in between was
  /// not kept, and when its newest version is not one [pin] grew from: then
  /// the histories disagree and nothing may be sent.
  Future<LostDeviceListVersions?> lostVersions(DeviceListPin pin) async {
    if (pin.conflict) return null;
    final page = await _pins.source.fetchDeviceList(
      pin.accountId,
      after: pin.version - 1,
    );
    final head = page?.headVersion ?? 0;
    if (head < 1 || head >= pin.version) return null;
    final served = await _pins.statementsAfter(pin.accountId, head - 1);
    if (served == null || served.length != 1) return null;
    final record = await _load(pin.accountId);
    final lost = <_Version>[
      for (final item in record)
        if (item.version > head && item.version < pin.version) item,
      (version: pin.version, statement: pin.headStatement),
    ];
    for (var i = 0; i < lost.length; i++) {
      if (lost[i].version != head + 1 + i) return null;
    }
    if (!_verifies(pin, served.single.statement, lost)) return null;
    final request = <Uint8List>[];
    var bytes = 0;
    for (final item in lost.take(maxVersions)) {
      bytes += item.statement.length;
      if (request.isNotEmpty && bytes > maxRequestBytes) break;
      request.add(item.statement);
    }
    return LostDeviceListVersions(head, request);
  }

  /// Whether [versions] follow [before] (null for a genesis) one by one, by
  /// the native chain rules, on [pin]'s chain.
  bool _verifies(
    DeviceListPin pin,
    List<int>? before,
    List<_Version> versions,
  ) {
    var prev = before;
    for (final item in versions) {
      try {
        final summary = _pins.verifier.checkStep(
          accountId: pin.accountId,
          prev: prev,
          statement: item.statement,
          history: [
            for (final key in pin.keys)
              if (key.addedVersion < item.version)
                DeviceListPair(key.deviceId, key.signingKey),
          ],
        );
        if (summary.version != item.version) return false;
      } on NativeCryptoException {
        return false;
      }
      prev = item.statement;
    }
    return true;
  }

  Future<List<_Version>> _load(String accountId) async {
    final raw = await _pins.store.loadSetting(settingOf(accountId));
    if (raw == null || raw.isEmpty) return const [];
    try {
      final value = jsonDecode(raw) as Map<String, dynamic>;
      final statements = value['statements'] as List;
      final first = (value['version'] as int) - statements.length + 1;
      return [
        for (var i = 0; i < statements.length; i++)
          (
            version: first + i,
            statement: base64Decode(statements[i] as String),
          ),
      ];
    } on Object {
      // Unreadable: read from the server again.
      return const [];
    }
  }

  static bool _endsAt(List<_Version> record, DeviceListPin pin) =>
      record.isNotEmpty &&
      record.last.version == pin.version &&
      _same(record.last.statement, pin.headStatement);

  static bool _same(List<int>? a, List<int> b) {
    if (a == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

typedef _Version = ({int version, Uint8List statement});
