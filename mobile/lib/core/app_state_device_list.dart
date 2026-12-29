part of 'app_state.dart';

// L1-3: the approved-device list on this device (D94,
// docs/designs/L1-approved-device-list.md, "Lifecycles"). This file signs the
// versions this device makes (genesis at setup and registration, an add at
// link approval, a removal at revoke and repair, the recovery key, recovery
// and the migration genesis) and keeps the pins fresh. The add gate, the leaf
// judgments and the approval hold live in the native crypto service.

/// The server, as [DeviceListPins] reads it, for whichever session is
/// active. No session or no API: unavailable (an exception).
class _AppDeviceListSource implements DeviceListSource {
  _AppDeviceListSource(this._app);
  final AppState _app;

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) {
    final current = _app.session;
    final client = _app.api;
    if (current == null || client == null) {
      throw StateError('no session to read device lists with');
    }
    return client.fetchDeviceList(current.token, accountId, after: after);
  }
}

/// How many times a version is re-signed after the head moved meanwhile
/// (409 `device_list_conflict`) before the action is reported as failed.
const int _deviceListSignAttempts = 3;

/// The most device lists read at once after revocations; the rest are read
/// before the next decision that needs them.
const int _maxRevokedListReads = 20;

/// The change-4 statement a K0-R completion signed and has not yet seen the
/// server take (JSON: account, device, base64 statement). Public bytes.
const String _recoveryStatementSetting = 'l1.recovery_list_statement';

/// Explicit session credentials are needed before a linked session is active.
class _EnrollmentListSource implements DeviceListSource {
  _EnrollmentListSource(this.client, this.current);
  final ApiClient client;
  final Session current;

  @override
  Future<DeviceListPage?> fetchDeviceList(
    String accountId, {
    required int after,
  }) =>
      client.fetchDeviceList(current.token, accountId, after: after);
}

extension AppStateDeviceList on AppState {
  DeviceListCryptoService? get _listCrypto => switch (cryptoService) {
        final DeviceListCryptoService lists => lists,
        _ => null,
      };

  /// L2-5 (D94): sends the own-device alerts the last judgments found due,
  /// one hidden `device_list_alert` per conversation and own list head,
  /// identified (it is about this account). Looked at on every sync pass; a
  /// failed send is tried again on the next pass.
  Future<void> _sendOwnDeviceAlerts(Session owner, int generation) async {
    final crypto = cryptoService;
    if (crypto is! OwnDeviceAlertCryptoService) return;
    final alerts = crypto as OwnDeviceAlertCryptoService;
    for (final due in await alerts.ownDeviceAlertsDue()) {
      if (!_syncOwnerActive(owner, generation)) return;
      if (!conversations.any((item) => item.id == due.conversationId)) {
        continue;
      }
      final sent = await _sendPayload(
        due.conversationId,
        AppPayloadType.deviceListAlert,
        due.body,
      );
      if (sent) {
        await alerts.markOwnDeviceAlertSent(
          due.conversationId,
          due.body['head_version'] as int,
        );
      }
    }
  }

  /// A change-1 genesis that lists only this (pending) device, signed by it,
  /// for setup and registration. Null with an engine without L1: the account
  /// then starts with no list, and peers add none of its devices until one
  /// of them signs a migration genesis (fail closed for peers).
  Future<Uint8List?> _signGenesis(EnrollmentReservation enrollment) async {
    final crypto = _listCrypto;
    if (crypto == null) return null;
    final key = await crypto.currentSigningKey();
    final device = idBytes(enrollment.deviceId);
    return crypto.signDeviceList(
      DeviceListBody(
        accountId: idBytes(enrollment.accountId),
        version: 1,
        prevHash: DeviceListBody.zeroHash,
        createdAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
        change: DeviceListChange.genesis,
        entries: [DeviceListPair(device, key)],
        // L2-3: the device's franking key is listed from the start, but only
        // while the server's sealed switch is on (condition A).
        frankKeys: await _ownFrankKeys(crypto, api, device),
      ),
    );
  }

  /// Condition A (`docs/crypto.md`, "Franking a sealed message"): this
  /// device's own franking key, for a list version it signs now (genesis,
  /// recovery, migration genesis), only while [client]'s server reports
  /// `sealed_sender` on. A key makes the version L1 format 2, which servers
  /// and apps without L2-3 refuse; with the switch off, or when the setup
  /// status cannot be read, the version stays format 1, byte for byte the
  /// earlier format, and the key is added later with change 7 by the first
  /// sealed token pass ([_sealedFrankContext]).
  Future<List<DeviceListFrankKey>> _ownFrankKeys(
    DeviceListCryptoService crypto,
    ApiClient? client,
    Uint8List device,
  ) async {
    if (client == null) return const <DeviceListFrankKey>[];
    try {
      final status = await client.setupStatus();
      if (status['sealed_sender'] != true) {
        return const <DeviceListFrankKey>[];
      }
    } catch (_) {
      return const <DeviceListFrankKey>[];
    }
    return [DeviceListFrankKey(device, await crypto.currentFrankKey())];
  }

  String _anchorJournalKey(Session current) =>
      'l1.activation.${base64UrlEncode(utf8.encode(jsonEncode([
            canonicalizeServerOrigin(current.baseUrl),
            current.accountId,
            current.deviceId
          ])))}';

  /// Write ahead of session persistence/promotion. Only public signed bytes.
  Future<void> _journalDeviceListAnchor(
    Session current,
    List<List<int>> statements,
  ) =>
      localStore.saveSetting(
        _anchorJournalKey(current),
        jsonEncode(
            [for (final statement in statements) base64Encode(statement)]),
      );

  /// Must finish before any active-session path can read server lists.
  /// Errors deliberately propagate: missing durable trust is not TOFU.
  Future<void> _resumeDeviceListAnchor(Session current) async {
    final raw = await localStore.loadSetting(_anchorJournalKey(current));
    if (raw == null || raw.isEmpty) return;
    final pins = _deviceListPins;
    if (pins == null) throw StateError('device-list verifier unavailable');
    final statements = [
      for (final value in jsonDecode(raw) as List)
        base64Decode(value as String),
    ];
    if (statements.isEmpty) throw StateError('empty activation anchor');
    await pins.pinChain(
      current.accountId!,
      statements,
      expectedHead: statements.last,
    );
  }

  Future<void> _clearDeviceListAnchorJournal(Session current) async {
    final key = _anchorJournalKey(current);
    final raw = await localStore.loadSetting(key);
    if (raw != null && raw.isNotEmpty) await localStore.saveSetting(key, '');
  }

  /// Looks after the server's copy of this account's own list. While it is
  /// current, this app keeps its versions; when it is older, as after a
  /// server restored from an older backup, the app sends what it lost
  /// ([_sendLostListVersions]). One at a time. Never throws, and never
  /// changes what is trusted here.
  ///
  /// [asked]: a person just acted on the list or typed the password, so what
  /// the server refused before is tried again.
  Future<void> _tendOwnDeviceList({bool asked = false}) async {
    while (_ownListTending != null) {
      await _ownListTending;
      // The one before saw it all, unless a read has begun or ended since.
      if (!asked &&
          _ownListRead == null &&
          !(_deviceListPins?.isBehind(session?.accountId ?? '') ?? false)) {
        return;
      }
    }
    final run = _trackBackground(() async {
      final pins = _deviceListPins;
      final current = session;
      final account = current?.accountId;
      if (pins == null || current == null || account == null) return;
      try {
        // While a read is under way the last answer says nothing.
        final status = asked || _ownListRead != null
            ? await _readOwnList(pins, current)
            : await pins.refresh(account);
        final pin = status.pin;
        if (status.state != DeviceListState.ok || pin == null) return;
        if (status.fresh) {
          await _ownListHistory?.keep(pin);
        } else if (pins.isBehind(account)) {
          await _sendLostListVersions(account, pin, asked: asked);
        }
      } on Object catch (err) {
        // Offline, or something unreadable: looked at again later.
        developer.log(
          'L1 own list not tended: ${err.runtimeType}',
          name: 'veritra.l1',
        );
      }
    });
    _ownListTending = run;
    try {
      await run;
    } finally {
      _ownListTending = null;
    }
  }

  /// Sends the versions after the server's newest one up to [pin], exactly as
  /// they were signed. Nothing is signed here, and nothing is sent unless the
  /// server's newest version is one [pin] grew from. The server decides what
  /// it takes; this device has to be on the list.
  Future<void> _sendLostListVersions(
    String account,
    DeviceListPin pin, {
    required bool asked,
  }) async {
    final pins = _deviceListPins;
    final crypto = _listCrypto;
    final history = _ownListHistory;
    final device = session?.deviceId;
    if (pins == null || crypto == null || history == null || device == null) {
      return;
    }
    final now = DateTime.now().toUtc();
    final last = _ownListSentAt;
    if (!asked &&
        last != null &&
        now.difference(last) < ownListRestoreInterval) {
      return;
    }
    final own = await crypto.currentSigningKey();
    if (pin.standing(idBytes(device), own) != PinStanding.approved) return;
    int? reached;
    for (var moved = 0; moved < _deviceListSignAttempts;) {
      final current = session;
      final client = api;
      if (client == null ||
          current?.accountId != account ||
          current?.deviceId != device) {
        return;
      }
      final token = current!.token;
      if (!asked &&
          _ownListRefused ==
              (
                token: token,
                server: pins.behindVersion(account),
                own: pin.version,
              )) {
        return;
      }
      _ownListSentAt = now;
      final lost = await history.lostVersions(pin);
      if (!identical(session, current)) {
        // Signed out, switched, or a new token while the server answered.
        moved++;
        continue;
      }
      if (lost == null) break;
      // Every answer has to bring the server's list further.
      if (reached != null && lost.after <= reached) break;
      try {
        final version = await client.restoreDeviceListHistory(
          token,
          lost.statements,
        );
        if (version >= pin.version) break;
        reached = lost.after;
      } on ApiException catch (err) {
        if (err.serverCode == 'device_list_conflict') {
          // Another device was faster: read again what is still missing.
          moved++;
          continue;
        }
        if (err.statusCode < 500 && err.statusCode != 429) {
          _ownListRefused =
              (token: token, server: lost.after, own: pin.version);
        }
        break;
      }
    }
    final current = session;
    if (current?.accountId != account) return;
    // A read that began before the server took them does not count.
    pins.invalidate(account);
    await _readOwnList(pins, current!);
  }

  /// Reads this account's own list anew. One read at a time, shared by all
  /// who ask meanwhile: two at once would overtake each other, and the
  /// overtaken one learns nothing. A read something else overtook is made
  /// again, a few times.
  Future<DeviceListStatus> _readOwnList(DeviceListPins pins, Session current) {
    if (_ownListRead case (:final owner, :final status)
        when identical(owner, current)) {
      return status;
    }
    Future<DeviceListStatus> read() async {
      final account = current.accountId ?? '';
      for (var left = _deviceListSignAttempts;; left--) {
        final status = await pins.refresh(account, force: true, own: true);
        if (!status.again || left <= 1 || !identical(session, current)) {
          return status;
        }
      }
    }

    final status = read();
    final mine = _ownListRead = (owner: current, status: status);
    void done() {
      if (identical(_ownListRead?.status, mine.status)) _ownListRead = null;
    }

    status.then((_) => done(), onError: (Object _) => done());
    return status;
  }

  /// Refreshes this account's own pin (forced). The head is null when the
  /// account has no list (an account from before L1) or it is unavailable.
  /// For something a person [asked] for, a server that lost versions gets
  /// them back first, and a read that gave no answer, perhaps one begun in
  /// the background, is made once more. The head may be signed on only while
  /// [_ownHeadConfirmed]; `failed` says why it is not: the last read failed,
  /// rather than being overtaken by another.
  Future<({DeviceListPin? head, bool failed})> _ownPin(
    Session current, {
    bool asked = false,
  }) async {
    final pins = _deviceListPins;
    if (pins == null) return (head: null, failed: false);
    final account = current.accountId ?? '';
    bool unanswered(DeviceListStatus status) =>
        asked &&
        !status.fresh &&
        !pins.isBehind(account) &&
        (status.state == DeviceListState.ok ||
            status.state == DeviceListState.unavailable) &&
        identical(session, current);
    var status = await _readOwnList(pins, current);
    if (unanswered(status)) status = await _readOwnList(pins, current);
    if (asked && pins.isBehind(account)) {
      await _tendOwnDeviceList(asked: true);
      status = await pins.refresh(account);
      if (unanswered(status)) status = await _readOwnList(pins, current);
    }
    if (status.state == DeviceListState.conflict) {
      throw UserFacingException(l10n.errorDeviceListConflict);
    }
    return (
      head: status.state == DeviceListState.ok ? status.pin : null,
      failed: !status.fresh && !status.again,
    );
  }

  /// Whether the newest check of this account's list confirmed the head it
  /// pinned. Asked right before signing: a check that failed, or that another
  /// one overtook, does not say what the server holds.
  bool _ownHeadConfirmed(DeviceListPin head) =>
      _deviceListPins?.isFresh(head.accountId) ?? false;

  /// The version after [head]. Every franking key the head lists for a
  /// device that stays is carried unchanged (L2-3: a listed key is fixed,
  /// and Rust refuses a version that drops or changes one); [ownFrankKey]
  /// adds this device's own, for change 7 and a recovery version.
  DeviceListBody _nextBody(
    DeviceListPin head,
    DeviceListChange change,
    List<DeviceListPair> entries, {
    Uint8List? recoveryKey,
    bool keepRecoveryKey = true,
    DeviceListFrankKey? ownFrankKey,
  }) =>
      DeviceListBody(
        accountId: idBytes(head.accountId),
        version: head.version + 1,
        prevHash: head.listHash,
        createdAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
        change: change,
        entries: entries,
        recoveryKey: keepRecoveryKey ? head.recoveryKey : recoveryKey,
        frankKeys: [
          for (final key in head.listed)
            if (key.frankKey != null &&
                entries
                    .any((pair) => _sameIdBytes(pair.deviceId, key.deviceId)))
              DeviceListFrankKey(key.deviceId, key.frankKey!),
          if (ownFrankKey != null) ownFrankKey,
        ],
      );

  /// L2-3 (`docs/crypto.md`, "Franking a sealed message"): what a sealed
  /// send designates with, read on the sealed token pass and never on a
  /// send. Null (so every message goes identified, fail safe) unless this
  /// device is on its own verified list with its signing key and the list
  /// names exactly this device's franking key. A listed device whose list
  /// names no franking key for it yet publishes change 7 first. The owner
  /// keys are the proof recipients this app pinned ([_pinnedOwnerKeys]),
  /// never a key fetched for the send.
  Future<SealedFrankContext?> _sealedFrankContext(String origin) async {
    // The owner listing is read here only to pin on first use and to show
    // differences; a failure keeps the pins as they are.
    try {
      await _observeOwnerKeys(origin);
    } catch (_) {
      // Quiet: the pins, and so the tags, stay as they were.
    }
    final current = session;
    final crypto = _listCrypto;
    final pins = _deviceListPins;
    final account = current?.accountId;
    final device = current?.deviceId;
    if (current == null ||
        crypto == null ||
        pins == null ||
        account == null ||
        device == null) {
      return null;
    }
    final own = await crypto.currentFrankKey();
    final ownSigning = await crypto.currentSigningKey();
    var status = await pins.refresh(account);
    var head = status.state == DeviceListState.ok ? status.pin : null;
    if (head == null ||
        head.conflict ||
        head.standing(idBytes(device), ownSigning) != PinStanding.approved) {
      return null;
    }
    if (head.listedFrankKey(idBytes(device)) == null) {
      await _publishOwnFrankKey(current, own);
      status = await pins.refresh(account);
      head = status.state == DeviceListState.ok ? status.pin : null;
      if (head == null || head.conflict) return null;
    }
    final listed = head.listedFrankKey(idBytes(device));
    if (listed == null || !_sameIdBytes(listed, own)) return null;
    return SealedFrankContext(
      listedKey: listed,
      ownerKeys: await _pinnedOwnerKeys(origin),
    );
  }

  /// L2-3 (owner decision 2026-11-12, auto-pin on first use): reads the
  /// instance owners' report keys the server lists now, through a `dm` or
  /// `group` conversation outside a community (members only), and hands
  /// them to [OwnerKeyWatch]: pinned as proof recipients (never as report
  /// pins) if this is the first sight, otherwise only recorded, so a change
  /// waits for the person. Only
  /// `report_inbox_unavailable` reads as "no owner has a key"; any other
  /// error records nothing.
  Future<void> _observeOwnerKeys(String origin) async {
    final current = session;
    final client = api;
    if (current == null ||
        client == null ||
        canonicalizeServerOrigin(client.baseUrl) !=
            canonicalizeServerOrigin(origin)) {
      return;
    }
    final watch = OwnerKeyWatch(localStore, origin);
    String? conversationId;
    for (final conversation in conversations) {
      if ((conversation.kind == 'dm' || conversation.kind == 'group') &&
          conversation.communityId == null &&
          conversation.channelId == null) {
        conversationId = conversation.id;
        break;
      }
    }
    if (conversationId != null) {
      ReportInbox? inbox;
      try {
        inbox = await client.getReportInbox(current.token, conversationId);
      } on ApiException catch (error) {
        if (error.serverCode == 'report_inbox_unavailable') {
          inbox = ReportInbox(
            kind: reportInboxInstanceOwner,
            recipients: const [],
          );
        }
      }
      if (inbox != null && _sameSession(current)) await watch.observe(inbox);
    }
    await _setOwnerKeyReview(watch);
  }

  /// The proof recipients for [origin] (`OwnerProofPins.effective`: the
  /// owner keys pinned for proofs on first use or on the sealed key screen,
  /// and otherwise the D95 report pins a person made), owner scope (no `:`
  /// in the id), at most [SealedFrankContext.maxOwnerKeys], in account
  /// order. Reports never read these; they read only the D95 pins.
  Future<List<List<int>>> _pinnedOwnerKeys(String origin) async {
    final owners = await OwnerProofPins(localStore, origin).effective();
    return [
      for (final pin in owners.take(SealedFrankContext.maxOwnerKeys))
        pin.publicKey,
    ];
  }

  /// Change 7: this device sets its own franking key on its list, once.
  /// Errors are left to the caller's pass (it tries again on the next one).
  Future<void> _publishOwnFrankKey(Session current, Uint8List frank) async {
    final client = api;
    final device = current.deviceId;
    if (client == null || device == null) return;
    await _signAndSend(
      current,
      (head) {
        final id = idBytes(device);
        if (head.listedKey(id) == null || head.listedFrankKey(id) != null) {
          return null;
        }
        return _nextBody(
          head,
          DeviceListChange.frankKey,
          _listedPairs(head),
          ownFrankKey: DeviceListFrankKey(id, frank),
        );
      },
      (statement) async {
        if (statement == null) return;
        await client.publishDeviceList(current.token, statement);
      },
      asked: false,
    );
  }

  List<DeviceListPair> _listedPairs(DeviceListPin head) => [
        for (final key in head.listed)
          DeviceListPair(key.deviceId, key.signingKey),
      ];

  /// Signs the version [build] makes from this account's head and hands it
  /// to [send]. When the head moved meanwhile (409 `device_list_conflict`)
  /// it refreshes, re-signs and retries without asking the user again.
  /// Returns the statement the server stored, or null when the account has
  /// no list yet (nothing is signed; [send] gets null). [asked] is false for
  /// a version no person asked for ([_ownPin]).
  Future<Uint8List?> _signAndSend(
    Session current,
    DeviceListBody? Function(DeviceListPin head) build,
    Future<void> Function(Uint8List? statement) send, {
    bool asked = true,
  }) async {
    final crypto = _listCrypto;
    if (crypto == null) {
      await send(null);
      return null;
    }
    Future<Uint8List?> change() =>
        _signOnOwnHead(crypto, current, build, send, asked: asked);
    final pins = _deviceListPins;
    return asked && pins != null
        ? pins.duringChange(current.accountId ?? '', change)
        : change();
  }

  Future<Uint8List?> _signOnOwnHead(
    DeviceListCryptoService crypto,
    Session current,
    DeviceListBody? Function(DeviceListPin head) build,
    Future<void> Function(Uint8List? statement) send, {
    required bool asked,
  }) async {
    for (var attempt = 1;; attempt++) {
      final (:head, :failed) = await _ownPin(current, asked: asked);
      final body = head == null ? null : build(head);
      if (body != null &&
          (_deviceListPins?.isBehind(head!.accountId) ?? false)) {
        // The server's list is still the older one: it could store nothing
        // made on this head, so nothing is signed.
        throw UserFacingException(l10n.errorOwnDeviceListBehind);
      }
      if (body != null && !_ownHeadConfirmed(head!)) {
        throw UserFacingException(
          failed ? l10n.errorUnreachable : l10n.errorOwnDeviceListUnsettled,
        );
      }
      if (body != null && !identical(session, current)) {
        // Signed out, switched, or a new token while the server answered:
        // this engine may be another device's by now.
        throw UserFacingException(l10n.errorOwnDeviceListUnsettled);
      }
      final statement = body == null ? null : await crypto.signDeviceList(body);
      try {
        await send(statement);
      } on ApiException catch (err) {
        if (err.serverCode == 'device_list_conflict' &&
            attempt < _deviceListSignAttempts) {
          _deviceListPins?.invalidate(current.accountId ?? '');
          continue;
        }
        rethrow;
      }
      if (statement != null) {
        await _deviceListPins?.pinOwnStep(current.accountId ?? '', statement);
      }
      return statement;
    }
  }

  /// The change-2 version a K2 link approval carries: this account's head
  /// plus the new device with the signing key the link's authenticated
  /// transcript names. Called only after the claim tag and the typed code
  /// verified (the approval request exists only then). [recipientDeviceId]
  /// and [recipientSigningKey] must be the pair whose recomputed transcript
  /// hash equals the one native verified; the caller checks that.
  Future<DeviceLinkV3Record> _approveLinkWithDeviceList(
    ApiClient client,
    Session current,
    DeviceLinkV3Record link,
    List<int> approvalTag, {
    required String recipientDeviceId,
    required List<int> recipientSigningKey,
  }) async {
    late DeviceLinkV3Record approved;
    final recipient = recipientDeviceId;
    final newKey = Uint8List.fromList(recipientSigningKey);
    await _signAndSend(
      current,
      (head) {
        if (head.listedKey(idBytes(recipient)) != null) return null;
        return _nextBody(head, DeviceListChange.add, [
          ..._listedPairs(head),
          DeviceListPair(idBytes(recipient), newKey),
        ]);
      },
      (statement) async {
        approved = await client.approveDeviceLinkV3(
          current,
          link,
          approvalTag,
          deviceList: statement,
        );
      },
    );
    return approved;
  }

  /// Revokes [deviceId] with the change-3 version that leaves it out. A
  /// device not on the list, or the last one, is revoked with no version.
  Future<void> _revokeWithDeviceList(
    ApiClient client,
    Session current,
    String deviceId,
  ) async {
    await _signAndSend(
      current,
      (head) {
        final listed = _listedPairs(head);
        final rest = [
          for (final pair in listed)
            if (!_sameIdBytes(pair.deviceId, idBytes(deviceId))) pair,
        ];
        if (rest.length == listed.length || rest.isEmpty) return null;
        return _nextBody(head, DeviceListChange.remove, rest);
      },
      (statement) =>
          client.revokeDevice(current.token, deviceId, deviceList: statement),
    );
  }

  /// `PUT /account/recovery-key` with the change-5 version that sets
  /// [rkListPub] as the list's recovery key.
  Future<RecoveryKeyStatus> _putRecoveryKeyWithDeviceList(
    ApiClient client,
    Session current,
    RecoveryKeyValues values,
  ) async {
    late RecoveryKeyStatus status;
    final listKey = values.rkListPub;
    await _signAndSend(
      current,
      (head) {
        if (listKey == null) return null;
        final same = head.recoveryKey != null &&
            _sameIdBytes(head.recoveryKey!, listKey);
        if (same) return null;
        return _nextBody(
          head,
          DeviceListChange.recoveryKey,
          _listedPairs(head),
          keepRecoveryKey: false,
          recoveryKey: listKey,
        );
      },
      (statement) async {
        status = await client.putRecoveryKey(
          current.token,
          rkAuthPub: values.rkAuthPub,
          rkId: values.rkId,
          deviceList: statement,
        );
      },
    );
    return status;
  }

  /// Repair (design, "Removing a device"): a listed sibling the server shows
  /// as revoked is taken off the list by this device. The server takes such
  /// a removal without recent auth only when every removed device is
  /// already revoked.
  Future<void> _repairDeviceList(List<Device> serverDevices) async {
    final current = session;
    final client = api;
    final crypto = _listCrypto;
    if (current == null || client == null || crypto == null) return;
    final revoked = {
      for (final device in serverDevices)
        if (device.revokedAt != null) device.id,
    };
    if (revoked.isEmpty) return;
    final (:head, failed: _) = await _ownPin(current);
    if (head == null) return;
    // A server with an older list takes no version made on this one; it gets
    // back what it lost ([_tendOwnDeviceList], which shares this read).
    if (!_ownHeadConfirmed(head) || !identical(session, current)) return;
    final listed = _listedPairs(head);
    final rest = [
      for (final pair in listed)
        if (!revoked.contains(_textId(pair.deviceId))) pair,
    ];
    if (rest.length == listed.length || rest.isEmpty) return;
    if (!rest.any(
      (pair) => _sameIdBytes(pair.deviceId, idBytes(current.deviceId ?? '')),
    )) {
      return; // This device is not on the list: it cannot sign.
    }
    final statement = await crypto.signDeviceList(
      _nextBody(head, DeviceListChange.remove, rest),
    );
    await client.publishDeviceList(current.token, statement);
    await _deviceListPins?.pinOwnStep(current.accountId ?? '', statement);
  }

  /// Validate before promotion; never let a server-selected chain become TOFU.
  Future<void> _journalLinkedDeviceAnchor(
    ApiClient client,
    Session current, {
    required List<int> signingKey,
    required String approverDeviceId,
    required List<int> approverSigningKey,
  }) async {
    final crypto = _listCrypto;
    if (crypto == null) throw StateError('device-list verifier unavailable');
    final pins = DeviceListPins(
      store: localStore,
      source: _EnrollmentListSource(client, current),
      verifier: crypto,
    );
    final statements = await pins.linkedAnchor(
      current.accountId!,
      deviceId: idBytes(current.deviceId!),
      signingKey: signingKey,
      approverDeviceId: idBytes(approverDeviceId),
      approverSigningKey: approverSigningKey,
    );
    await _journalDeviceListAnchor(current, statements);
  }

  /// K0-R completion (design, "Recovery when every device is lost"): signs
  /// change 4, listing only this device, with the held recovery seed and
  /// posts it. It chains from the head at completion; Rust refuses to sign
  /// unless that head's recovery key is the held seed's. Without a held seed
  /// nothing is posted and peers keep this device out (K0-R's no-peer state)
  /// until the recovery key is typed again. Never throws.
  ///
  /// Signing drops the held seed for good, so the signed statement is stored
  /// (it is public) before it is posted, and posted again from
  /// [_retryRecoveryDeviceList] until the server takes it or the head names
  /// this device: one failed request must not cost the only signature.
  Future<void> _postRecoveryDeviceList(Session recovered) async {
    final crypto = _listCrypto;
    final client = api;
    final pins = _deviceListPins;
    final account = recovered.accountId;
    final device = recovered.deviceId;
    if (crypto == null ||
        client == null ||
        pins == null ||
        account == null ||
        device == null) {
      return;
    }
    try {
      var statement = await _storedRecoveryStatement(account, device);
      if (statement == null) {
        // Read first what else goes in, so that the signature follows the
        // check of the head at once.
        final own = await crypto.currentSigningKey();
        final frankKeys = await _ownFrankKeys(crypto, client, idBytes(device));
        final status = await _readOwnList(pins, recovered);
        final head = status.pin;
        // Only on a head the server just showed: a seed spent on an older
        // one is refused. An unchecked list keeps the seed for the next
        // device refresh ([_retryRecoveryDeviceList]).
        if (status.state != DeviceListState.ok ||
            head == null ||
            !status.fresh) {
          unawaited(_refreshOwnListState().catchError((Object _) {}));
          return;
        }
        if (head.standing(idBytes(device), own) == PinStanding.approved) {
          return;
        }
        statement = await crypto.signRecoveryDeviceList(
          prev: head.headStatement,
          body: _nextBody(
            head,
            DeviceListChange.recovery,
            [DeviceListPair(idBytes(device), own)],
            ownFrankKey: frankKeys.firstOrNull,
          ),
          history: [
            for (final key in head.keys)
              DeviceListPair(key.deviceId, key.signingKey),
          ],
          // Stored with the seed's drop: a stop before the write below
          // must not cost the only signature.
          keep: (signed) => {
            _recoveryStatementSetting: _recoveryStatementValue(
              account,
              device,
              signed,
            ),
          },
        );
        await localStore.saveSetting(
          _recoveryStatementSetting,
          _recoveryStatementValue(account, device, statement),
        );
      }
      await _sendRecoveryStatement(recovered, statement);
    } on Object catch (err) {
      developer.log(
        'L1 recovery version not posted: ${err.runtimeType}',
        name: 'veritra.l1',
      );
      // No held seed, or one the head does not name: Settings asks for the
      // recovery key again (retype).
      unawaited(_refreshOwnListState().catchError((Object _) {}));
    }
  }

  /// Posts a stored change-4 statement again (start, device refresh).
  Future<void> _retryRecoveryDeviceList() async {
    final current = session;
    final account = current?.accountId;
    final device = current?.deviceId;
    if (current == null || account == null || device == null) return;
    final statement = await _storedRecoveryStatement(account, device);
    if (statement == null) {
      // A held seed that was never spent (the completion could not read
      // the list, or stopped before signing): try it again. Without a
      // held seed this changes nothing and Settings asks for the key.
      await _loadRecoveredMark();
      final pins = _deviceListPins;
      final own =
          _recoveredDevice ? await _listCrypto?.currentSigningKey() : null;
      if (pins == null || own == null) return;
      final pin = await pins.store.loadDeviceListPin(account);
      if (pin == null ||
          pin.standing(idBytes(device), own) != PinStanding.approved) {
        await _postRecoveryDeviceList(current);
      }
      return;
    }
    try {
      await _sendRecoveryStatement(current, statement);
    } on Object catch (err) {
      developer.log(
        'L1 recovery version not posted: ${err.runtimeType}',
        name: 'veritra.l1',
      );
    }
  }

  Future<void> _sendRecoveryStatement(
    Session current,
    Uint8List statement,
  ) async {
    final client = api;
    final pins = _deviceListPins;
    final account = current.accountId;
    if (client == null || pins == null || account == null) return;
    try {
      await client.publishDeviceList(current.token, statement);
    } on ApiException catch (err) {
      if (err.serverCode != 'device_list_conflict') rethrow;
      // Taken already (a lost answer), or the head moved: done only if the
      // head now names this device with its key.
      final status = await pins.refresh(account, force: true);
      if (await _ownKeyApproved(current, status.pin)) {
        await localStore.saveSetting(_recoveryStatementSetting, '');
        return;
      }
      final head = status.pin;
      if (head != null &&
          status.state == DeviceListState.ok &&
          !_chainsOnHead(statement, head)) {
        // The head moved past it and does not name this device: the stored
        // version can never be taken (review fix). It is dropped, so the
        // recovery key is asked for again and a fresh version is signed on
        // the current head.
        await localStore.saveSetting(_recoveryStatementSetting, '');
        unawaited(_refreshOwnListState().catchError((Object _) {}));
      }
      rethrow; // Not recovered yet, so never reported as done.
    }
    // The server took it. The statement stays until this device's own copy
    // of the list names it too: that write can fail or lose to another one,
    // and then the next start sends the same signed bytes again.
    await pins.pinOwnStep(account, statement);
    if (!await _ownKeyApproved(
      current,
      await localStore.loadDeviceListPin(account),
    )) {
      throw StateError('recovery device approval was not stored');
    }
    await localStore.saveSetting(_recoveryStatementSetting, '');
  }

  /// Whether [pin] is not in conflict and lists this device with its own key.
  Future<bool> _ownKeyApproved(Session current, DeviceListPin? pin) async {
    final own = await _listCrypto?.currentSigningKey();
    return own != null &&
        pin != null &&
        !pin.conflict &&
        pin.standing(idBytes(current.deviceId ?? ''), own) ==
            PinStanding.approved;
  }

  /// Whether [statement]'s `prev_hash` is [head]'s list hash, read from the
  /// VDL1 body (`"VDL1" | 1 | lp(account) | u64 version | prev_hash`). An
  /// unreadable statement does not chain.
  static bool _chainsOnHead(Uint8List statement, DeviceListPin head) {
    if (statement.length < 7) return false;
    final accountLength = (statement[5] << 8) | statement[6];
    final start = 7 + accountLength + 8;
    if (statement.length < start + 32) return false;
    final prev = statement.sublist(start, start + 32);
    if (head.listHash.length != 32) return false;
    var same = 0;
    for (var i = 0; i < 32; i++) {
      same |= prev[i] ^ head.listHash[i];
    }
    return same == 0;
  }

  static String _recoveryStatementValue(
    String account,
    String device,
    Uint8List statement,
  ) =>
      jsonEncode(<String, Object?>{
        'account_id': account,
        'device_id': device,
        'statement': base64Encode(statement),
      });

  Future<Uint8List?> _storedRecoveryStatement(
    String account,
    String device,
  ) async {
    final raw = await localStore.loadSetting(_recoveryStatementSetting);
    if (raw == null || raw.isEmpty) return null;
    try {
      final value = jsonDecode(raw);
      if (value is Map &&
          value['account_id'] == account &&
          value['device_id'] == device &&
          value['statement'] is String) {
        return base64Decode(value['statement'] as String);
      }
    } on FormatException {
      // Unreadable: nothing to retry.
    }
    return null;
  }

  /// Whether this account has no approved-device list yet (an account from
  /// before L1). Read again with the devices; shown in Settings.
  Future<void> _refreshOwnListState() async {
    final current = session;
    final pins = _deviceListPins;
    final account = current?.accountId;
    if (current == null || pins == null || account == null) return;
    final status = await pins.refresh(account);
    if (!identical(session, current)) return;
    final missing = status.state == DeviceListState.empty;
    final head = status.state == DeviceListState.ok ? status.pin : null;
    final noRecoveryKey = head != null && head.recoveryKey == null;
    var retype = false;
    final device = current.deviceId;
    if (head != null && device != null) {
      await _loadRecoveredMark();
      final own =
          _recoveredDevice ? await _listCrypto?.currentSigningKey() : null;
      retype = own != null &&
          head.standing(idBytes(device), own) != PinStanding.approved &&
          await _storedRecoveryStatement(account, device) == null;
    }
    if (!identical(session, current)) return;
    if (missing != ownDeviceListMissing ||
        noRecoveryKey != _ownHeadWithoutRecoveryKey ||
        retype != recoveryListNeedsRetype) {
      ownDeviceListMissing = missing;
      _ownHeadWithoutRecoveryKey = noRecoveryKey;
      recoveryListNeedsRetype = retype;
      notifyListeners();
    }
    await _tendOwnDeviceList();
  }

  /// A recovery key set before L1 (design, "Existing accounts"): the server
  /// has one, but the verified head names none, so recovery is refused for
  /// this account until the key is typed once on a device.
  bool get recoveryKeyNeedsConfirmation =>
      _ownHeadWithoutRecoveryKey &&
      !ownDeviceListMissing &&
      (recoveryKeyStatus?.configured ?? false);

  /// Confirms a pre-L1 recovery key: [typed] must be the key the server
  /// knows (same `rk_id`, compared in constant time); then the same key is
  /// set again with the change-5 version that names its list key. Needs
  /// recent auth. A wrong key sends nothing and fails under
  /// [Ops.recoveryKey].
  Future<RecoveryActionResult> confirmPreL1RecoveryKey(String typed) async {
    var needsRecentAuth = false;
    final ok = await _runScoped(Ops.recoveryKey, () async {
      final current = session;
      final client = api;
      final serverId = recoveryKeyStatus?.rkId;
      if (current == null || client == null) {
        throw UserFacingException(l10n.errorRelinkRequired);
      }
      final crypto = _recoveryCrypto;
      final Uint8List entropy;
      try {
        entropy = await crypto.decodeRecoveryKey(
          normalizeRecoveryKeyInput(typed),
        );
      } catch (_) {
        throw UserFacingException(l10n.recoveryKeyUnreadable);
      }
      final RecoveryKeyValues values;
      try {
        values = await crypto.deriveRecoveryKey(entropy);
      } finally {
        entropy.fillRange(0, entropy.length, 0);
      }
      try {
        if (serverId == null ||
            !_constantTimeBytesEqual(values.rkId, serverId)) {
          throw UserFacingException(l10n.recoveryKeyNotThisAccount);
        }
        final status = await _putRecoveryKeyWithDeviceList(
          client,
          current,
          values,
        );
        if (!identical(session, current)) return;
        recoveryKeyStatus = status;
        _ownHeadWithoutRecoveryKey = false;
      } on ApiException catch (err) {
        if (err.serverCode == 'recent_auth_required') {
          needsRecentAuth = true;
          return;
        }
        rethrow;
      } finally {
        values.rkPub.fillRange(0, values.rkPub.length, 0);
      }
    });
    if (needsRecentAuth) return RecoveryActionResult.needsRecentAuth;
    if (ok) unawaited(_refreshOwnListState().catchError((Object _) {}));
    return ok ? RecoveryActionResult.done : RecoveryActionResult.failed;
  }

  /// Recovery step 4 (retype): signs this device's change 4 from the typed
  /// recovery key, when the held seed is gone or does not match the head.
  /// Rust refuses a key whose list key is not the head's recovery key, so a
  /// wrong key signs nothing. Nothing derived from it is kept; the signed
  /// (public) statement is stored and posted as after a held-seed signing.
  Future<bool> finishRecoveryWithTypedKey(String typed) async {
    final ok = await _runScoped(Ops.recoveryKey, () async {
      final current = session;
      final crypto = _listCrypto;
      final pins = _deviceListPins;
      final account = current?.accountId;
      final device = current?.deviceId;
      if (current == null ||
          crypto == null ||
          pins == null ||
          account == null ||
          device == null) {
        throw UserFacingException(l10n.errorRelinkRequired);
      }
      final Uint8List entropy;
      try {
        entropy = await _recoveryCrypto.decodeRecoveryKey(
          normalizeRecoveryKeyInput(typed),
        );
      } catch (_) {
        throw UserFacingException(l10n.recoveryKeyUnreadable);
      }
      try {
        final own = await crypto.currentSigningKey();
        final frankKeys = await _ownFrankKeys(crypto, api, idBytes(device));
        final status = await _readOwnList(pins, current);
        final head = status.pin;
        if (status.state == DeviceListState.conflict) {
          throw UserFacingException(l10n.errorDeviceListConflict);
        }
        if (status.state != DeviceListState.ok || head == null) {
          throw UserFacingException(l10n.errorRelinkRequired);
        }
        if (head.standing(idBytes(device), own) == PinStanding.approved) {
          return; // Done already (another attempt landed).
        }
        if (!status.fresh) {
          throw UserFacingException(
            status.again
                ? l10n.errorOwnDeviceListUnsettled
                : l10n.errorUnreachable,
          );
        }
        final Uint8List statement;
        try {
          statement = await crypto.signRecoveryDeviceList(
            prev: head.headStatement,
            body: _nextBody(
                head,
                DeviceListChange.recovery,
                [
                  DeviceListPair(idBytes(device), own),
                ],
                ownFrankKey: frankKeys.firstOrNull),
            history: [
              for (final key in head.keys)
                DeviceListPair(key.deviceId, key.signingKey),
            ],
            entropy: entropy,
          );
        } on NativeCryptoException {
          // The head's recovery key is not this key's (or the body was
          // refused): nothing was signed.
          throw UserFacingException(l10n.recoveryKeyNotThisAccount);
        }
        await localStore.saveSetting(
          _recoveryStatementSetting,
          jsonEncode(<String, Object?>{
            'account_id': account,
            'device_id': device,
            'statement': base64Encode(statement),
          }),
        );
        await _sendRecoveryStatement(current, statement);
      } finally {
        entropy.fillRange(0, entropy.length, 0);
      }
    });
    if (ok) await _refreshOwnListState().catchError((Object _) {});
    return ok;
  }

  /// The migration genesis (design, "Existing accounts"): the user ticked
  /// [keepDeviceIds] among the account's devices; they become version 1 of
  /// its approved-device list, signed by this device, which must be one of
  /// them. The unticked devices are then revoked. Needs recent auth.
  Future<RecoveryActionResult> createApprovedDeviceList(
    Set<String> keepDeviceIds,
  ) async {
    var needsRecentAuth = false;
    final ok = await _runScoped(Ops.devices, () async {
      final current = session;
      final client = api;
      final crypto = _listCrypto;
      final account = current?.accountId;
      final own = current?.deviceId;
      if (current == null ||
          client == null ||
          crypto == null ||
          account == null ||
          own == null ||
          !keepDeviceIds.contains(own)) {
        throw UserFacingException(l10n.errorRelinkRequired);
      }
      final ownKey = await crypto.currentSigningKey();
      final entries = <DeviceListPair>[
        for (final device in devices)
          if (device.revokedAt == null &&
              keepDeviceIds.contains(device.id) &&
              device.id != own &&
              device.signingKey != null)
            DeviceListPair(idBytes(device.id), device.signingKey!),
        DeviceListPair(idBytes(own), ownKey),
      ];
      final statement = await crypto.signDeviceList(
        DeviceListBody(
          accountId: idBytes(account),
          version: 1,
          prevHash: DeviceListBody.zeroHash,
          createdAtMs: DateTime.now().toUtc().millisecondsSinceEpoch,
          change: DeviceListChange.migrationGenesis,
          entries: entries,
          // L2-3: only this device's own franking key, and only while the
          // sealed switch is on (condition A); the others set theirs with
          // change 7.
          frankKeys: await _ownFrankKeys(crypto, client, idBytes(own)),
        ),
      );
      try {
        await client.publishDeviceList(current.token, statement);
      } on ApiException catch (err) {
        if (err.serverCode == 'recent_auth_required') {
          needsRecentAuth = true;
          return;
        }
        rethrow;
      }
      await _deviceListPins?.pinChain(
          account,
          [
            statement,
          ],
          expectedHead: statement);
      ownDeviceListMissing = false;
      for (final device in devices) {
        if (device.revokedAt == null && !keepDeviceIds.contains(device.id)) {
          await _revokeWithDeviceList(client, current, device.id);
        }
      }
      await _refreshDevices();
    });
    if (needsRecentAuth) return RecoveryActionResult.needsRecentAuth;
    return ok ? RecoveryActionResult.done : RecoveryActionResult.failed;
  }

  /// Handles `device_list.updated` (own devices only): the own pin is
  /// refreshed and groups are judged again at their next use.
  /// The other account whose device [event] (`mls.revocation.pending`) says
  /// was revoked, or null.
  String? _revokedAccountOf(SyncEvent event) {
    final payload = event.payload;
    final account = payload is Map ? payload['account_id'] : null;
    return account is String &&
            account.isNotEmpty &&
            account != session?.accountId
        ? account
        : null;
  }

  /// Reads the device lists of [accounts], each of which just had a device
  /// revoked. Only an account's own devices are told of a new list version,
  /// so this is how the others learn it, a bot's retirement included, and
  /// before the commit that removes the leaf is applied. Best effort: a list
  /// that is not read now is read before the next decision that needs it.
  Future<void> _refreshRevokedLists(Set<String> accounts) async {
    final pins = _deviceListPins;
    if (pins == null || accounts.isEmpty) return;
    accounts.forEach(pins.invalidate);
    for (final account in accounts.take(_maxRevokedListReads)) {
      try {
        await pins.refresh(account, force: true).timeout(_l1RecheckTimeout);
      } on Object {
        // Read again before the next decision.
      }
    }
  }

  void _noteDeviceListUpdated() {
    final current = session;
    if (current == null) return;
    _deviceListPins?.invalidate(current.accountId ?? '');
    _mlsReconcileRequested = true;
  }
}

String? _textId(List<int> bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    return null;
  }
}

bool _sameIdBytes(List<int> a, List<int> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}
