part of 'app_state.dart';

// L1 complete adds (D94; docs/designs/L1-approved-devices.md, "Complete adds
// without a reported change" and "Incomplete-join notice"). The server's
// pending-change list is a hint, not the inventory: a conversation it never
// reports is still audited against the members' signed lists, and an
// approved device that stays out of a group is shown after a grace period.

/// Per conversation, per account: when discovery first found one of the
/// account's approved devices outside the group (JSON, milliseconds since
/// the epoch, UTC). Conversation and account ids only; no names or keys.
const String _l1MissingJoinsSetting = 'l1.missing_joins';

/// How many held groups one catch-up audits at most.
const int _l1JoinAuditBatch = 8;

/// The audit and notice state of one session. Cleared with the session.
class _L1JoinAudit {
  /// When each conversation may be audited again (memory only).
  final Map<String, DateTime> due = <String, DateTime>{};

  /// Conversation -> account -> first time a gap was seen.
  final Map<String, Map<String, DateTime>> missingSince =
      <String, Map<String, DateTime>>{};

  /// Conversations the last successful pending-change read reported. The
  /// reconcile pass covers them; the audit leaves them alone.
  Set<String> reported = <String>{};

  /// The session generation [missingSince] was read for.
  int? loadedFor;

  void clear() {
    due.clear();
    missingSince.clear();
    reported = <String>{};
    loadedFor = null;
  }
}

extension AppStateL1Joins on AppState {
  /// Accounts of [conversationId] with an approved device that has stayed
  /// out of the group for [l1IncompleteJoinGrace] or longer (design: "Some
  /// of <name>'s devices haven't joined yet").
  Set<String> incompleteJoinAccounts(String conversationId, {DateTime? now}) {
    final since = _l1Joins.missingSince[conversationId];
    if (since == null || since.isEmpty) return const <String>{};
    final at = now ?? DateTime.now().toUtc();
    return <String>{
      for (final entry in since.entries)
        if (at.difference(entry.value) >= l1IncompleteJoinGrace) entry.key,
    };
  }

  Future<void> _loadMissingJoins(Session current) async {
    final generation = _sessionGeneration;
    if (_l1Joins.loadedFor == generation) return;
    final loaded = <String, Map<String, DateTime>>{};
    try {
      final raw = await localStore.loadSetting(_l1MissingJoinsSetting);
      final stored = raw == null || raw.isEmpty ? null : jsonDecode(raw);
      // Another identity's clocks (a relink, another account) are not ours.
      final value =
          stored is Map && stored['owner'] == _missingJoinsOwner(current)
              ? stored['joins']
              : null;
      if (value is Map) {
        for (final conversation in value.entries) {
          final accounts = conversation.value;
          if (conversation.key is! String || accounts is! Map) continue;
          final map = <String, DateTime>{};
          for (final account in accounts.entries) {
            if (account.key is String && account.value is int) {
              map[account.key as String] = DateTime.fromMillisecondsSinceEpoch(
                account.value as int,
                isUtc: true,
              );
            }
          }
          if (map.isNotEmpty) loaded[conversation.key as String] = map;
        }
      }
    } on Object {
      // Unreadable: start the clocks again. The notice only comes later.
    }
    if (!_syncOwnerActive(current, generation)) return;
    // A gap seen in this session before the load finished keeps its time
    // unless the stored one is earlier.
    for (final entry in loaded.entries) {
      final live = _l1Joins.missingSince[entry.key];
      if (live == null) {
        _l1Joins.missingSince[entry.key] = entry.value;
        continue;
      }
      for (final account in entry.value.entries) {
        final seen = live[account.key];
        if (seen != null && account.value.isBefore(seen)) {
          live[account.key] = account.value;
        }
      }
    }
    _l1Joins.loadedFor = generation;
  }

  /// The identity the stored clocks belong to.
  static String _missingJoinsOwner(Session current) =>
      '${current.accountId}\u0000${current.deviceId}';

  Future<void> _saveMissingJoins() async {
    final current = session;
    if (current == null) return;
    final out = <String, Object?>{
      for (final conversation in _l1Joins.missingSince.entries)
        if (conversation.value.isNotEmpty)
          conversation.key: <String, int>{
            for (final account in conversation.value.entries)
              account.key: account.value.millisecondsSinceEpoch,
          },
    };
    try {
      await localStore.saveSetting(
        _l1MissingJoinsSetting,
        out.isEmpty
            ? ''
            : jsonEncode(<String, Object?>{
                'owner': _missingJoinsOwner(current),
                'joins': out,
              }),
      );
    } on Object catch (err) {
      // Memory still holds the clocks; the next change writes them again.
      developer.log(
        'l1_missing_joins_not_saved ${err.runtimeType}',
        name: 'veritra.l1',
      );
    }
  }

  /// Records one completed discovery of [conversationId]: [unresolved] are
  /// the accounts with an approved device that is not a leaf of the local
  /// tree. Every other account is complete. Only the tree resolves a gap: a
  /// claimed package or a staged commit does not (the server may refuse or
  /// never sequence the bundle), so the clock keeps running until the next
  /// discovery finds the device in the group.
  Future<void> _noteMissingJoins(
    String conversationId,
    Set<String> unresolved,
    DateTime now,
  ) async {
    final before =
        _l1Joins.missingSince[conversationId] ?? const <String, DateTime>{};
    final next = <String, DateTime>{
      for (final account in unresolved) account: before[account] ?? now,
    };
    final changed = next.length != before.length ||
        next.entries.any((entry) => before[entry.key] != entry.value);
    if (!changed) return;
    if (next.isEmpty) {
      _l1Joins.missingSince.remove(conversationId);
    } else {
      _l1Joins.missingSince[conversationId] = next;
    }
    await _saveMissingJoins();
    notifyListeners();
  }

  /// Second review of 2026-12-12: a new conversation is not created while
  /// a member account's stored list cannot be checked now, since its
  /// devices would be held and the chat would open without them. An account
  /// whose list the server shows older than the pin (a server restored from
  /// an older backup, owner 2026-12-21) gets its own words. Accounts this
  /// app never saw a list for, or with a conflict, pass. So does a list the
  /// server does not show (404), which is every contact no chat is shared
  /// with any more: only the new conversation makes it readable. The chat of
  /// one that passes and cannot be added is held and shown
  /// ([_setUpNewConversation]).
  /// The refusal names the account it is about, as in [names].
  Future<void> _requireCheckedLists(
    Iterable<String> accountIds, {
    Map<String, String> names = const <String, String>{},
  }) async {
    final pins = _deviceListPins;
    final self = session?.accountId;
    if (pins == null) return;
    for (final accountId in accountIds) {
      if (accountId == self) continue;
      if (await pins.store.loadDeviceListPin(accountId) == null) continue;
      var status = await pins.refresh(accountId);
      // A person asked for this chat: a check that did not succeed is tried
      // again now rather than after the one-minute limit.
      if (status.state == DeviceListState.ok && !status.fresh) {
        status = await pins.refresh(accountId, force: true);
      }
      if (status.state != DeviceListState.ok || status.fresh) continue;
      if (pins.isNotShown(accountId)) continue;
      final name = names[accountId] ?? accountId;
      throw UserFacingException(
        pins.isBehind(accountId)
            ? l10n.errorDeviceListBehind(name)
            : l10n.errorDeviceListsUnchecked(name),
      );
    }
  }

  NewConversationCryptoService? get _newConversations =>
      switch (cryptoService) {
        final NewConversationCryptoService service => service,
        _ => null,
      };

  /// Sets up the group of [conversation], just made with
  /// [memberAccountIds]. The lists that were not confirmed before it existed
  /// are checked again now that the server shows them, before any device is
  /// added. A stop before the group is there stays on record, so the next
  /// try sets it up rather than opening a chat without a group.
  ///
  /// An account that could not be added holds the conversation: nothing is
  /// sent that it could never read, and the chat says why. A DM waits for
  /// its peer whatever the reason. A group waits only for an account with no
  /// confirmed device; one whose confirmed device joins later is the usual
  /// "haven't joined yet", which does not stop the others. [dm] is what the
  /// person asked for: the server's word for it changes nothing here. Only
  /// its peer and this account's own devices are added to a DM, whoever else
  /// the server lists.
  ///
  /// With [repair] the DM existed before and nobody set it up; it is left
  /// alone unless [NewConversationCryptoService.beginRepair] allows it. A DM
  /// can be set up from several devices, and the server takes the first: one
  /// that is too late waits for the other's Welcome. Once the server said
  /// that this device was added, asking again only looks for that Welcome:
  /// another try would spend the contact's key packages for nothing.
  Future<void> _setUpNewConversation(
    Conversation conversation,
    Iterable<String> memberAccountIds, {
    required bool dm,
    bool repair = false,
  }) async {
    final self = session?.accountId;
    final asked = memberAccountIds.toSet()..remove(self);
    final record = dm || conversation.isDm || conversation.isGroup
        ? _newConversations
        : null;
    if ((await record?.unfinishedNewConversation(conversation.id))?.added ??
        false) {
      unawaited(_catchUpSyncEvents());
      await refreshApprovalHoldSummary(conversation.id);
      return;
    }
    if (repair) {
      if (record == null ||
          !await record.beginRepair(conversation.id, asked.single)) {
        return;
      }
    } else {
      await record?.beginNewConversation(conversation.id, asked, dm: dm);
    }
    for (final accountId in asked) {
      // Forgets the one-minute limit; the setup below reads the list.
      if (!(_deviceListPins?.isFresh(accountId) ?? true)) {
        _deviceListPins?.invalidate(accountId);
      }
    }
    var made = false;
    try {
      await _setUpConversationGroup(
        conversation.id,
        kind: conversation.kind,
        only: dm && self != null ? <String>{self, ...asked} : null,
        made: () async {
          made = true;
          await record?.finishNewConversation(
            conversation.id,
            waitFor: <String>{
              for (final accountId in asked)
                if (dm ||
                    !(await _deviceListPins?.isConfirmed(accountId) ?? false))
                  accountId,
            },
          );
        },
      );
    } catch (err) {
      if (!dm || record == null || made) rethrow;
      if (err is ApiException && err.serverCode == 'mls_not_in_group') {
        await record.newConversationElsewhere(conversation.id);
      } else if (await _mlsCrypto?.groupEpoch(conversation.id) == null) {
        rethrow;
      }
      // Else the other device's Welcome was joined meanwhile.
    }
    if (record == null) return;
    // The next catch-up tries again to add whoever is still missing.
    if ((await record.waitingAccounts(conversation.id)).isNotEmpty) {
      _mlsReconcileRequested = true;
    }
    await refreshApprovalHoldSummary(conversation.id);
  }

  /// The other person of the DM [conversationId], when it is one this device
  /// may set up if nobody did: an open chat (not a request, not blocked) that
  /// is not paused.
  String? _repairPeer(String conversationId) {
    final conversation =
        conversations.where((item) => item.id == conversationId).firstOrNull;
    final peer = conversation?.peerAccountId;
    if (conversation == null ||
        !conversation.isDm ||
        peer == null ||
        peer == session?.accountId ||
        requestBucket(conversation) != RequestBucket.chat ||
        conversationSyncPaused(conversationId)) {
      return null;
    }
    return peer;
  }

  /// Sets up the DM [conversationId] if nobody ever did (question A of
  /// 2026-12-22: the answer to "create" was lost, so the server has the chat
  /// and its group was never made). Runs only because the person asked, from
  /// the chat's notice or by starting the chat again; never on a device that
  /// is or was in it. [asked] is whom the person chose or saw it with: a chat
  /// that is with someone else, or whose person is not known, is left alone.
  Future<void> _repairDirectChat(
    String conversationId, {
    required String? asked,
    String? name,
  }) async {
    final record = _newConversations;
    if (record == null || !await record.neverSetUp(conversationId)) return;
    // Another device may have set it up already: its Welcome comes first.
    try {
      await _catchUpSyncEvents();
    } on Object {
      // The checks below say what is wrong.
    }
    await _runScoped(Ops.send, () async {
      final peer = _repairPeer(conversationId);
      final conversation =
          conversations.where((item) => item.id == conversationId).firstOrNull;
      if (conversation == null ||
          peer == null ||
          !await record.neverSetUp(conversationId)) {
        return;
      }
      if (asked != peer) throw DirectChatPersonException(conversationId);
      await _requireCheckedLists(
        <String>[peer],
        names: <String, String>{if (name != null) peer: name},
      );
      await _setUpNewConversation(
        conversation,
        <String>[peer],
        dm: true,
        repair: true,
      );
    });
  }

  /// The person asked, inside the chat, to finish setting it up
  /// ([ApprovalHoldReason.notSetUp]). [name] is the other person as shown.
  Future<void> finishChatSetup(String conversationId, {String? name}) async {
    if (!_l1Holds.rechecking.add(conversationId)) return;
    notifyListeners();
    try {
      await _repairDirectChat(
        conversationId,
        asked: _shownPerson(conversationId),
        name: name,
      );
      await refreshApprovalHoldSummary(conversationId);
    } finally {
      _l1Holds.rechecking.remove(conversationId);
      notifyListeners();
    }
  }

  /// Adds the devices [conversationIds] wait for as soon as they can be: a
  /// person asked (a check again, a list trusted), so no backoff is waited
  /// out. The reconcile pass judges every add as usual.
  void _requestWaitingJoins(Iterable<String> conversationIds) {
    if (conversationIds.isEmpty) return;
    for (final id in conversationIds) {
      _mlsReconcileNow.add(id);
      _mlsChangeRetries.remove(id);
    }
    _mlsReconcileRequested = true;
    unawaited(_catchUpSyncEvents());
  }

  /// The accounts [discovered] names.
  static Set<String> _gapAccounts(List<MlsDeviceRef> discovered) => <String>{
        for (final ref in discovered) ref.accountId,
      };

  /// Claims one package for each of [listed] by explicit ID. The server
  /// refuses a whole batch (403) when one device in it is revoked or off
  /// its head, which a stale pin can still list until repair: then each
  /// device is claimed alone and the refused ones are skipped, so one such
  /// device cannot keep its siblings out. Every answer must be a unique
  /// subset of what was asked. A device whose account's list could not be
  /// checked now is not claimed: its add would wait anyway, and the package
  /// would be spent.
  Future<List<DeviceKeyPackage>> _claimListedDevices(
    Session current,
    ApiClient client,
    String conversationId,
    List<MlsDeviceRef> listed, {
    bool Function()? stillOwner,
  }) async {
    final approved = (await _approvedForAdd(listed)).toSet();
    if (stillOwner != null && !stillOwner()) return const <DeviceKeyPackage>[];
    final requested = [
      for (final ref in listed)
        if (approved.contains(ref.deviceId)) ref,
    ];
    if (requested.isEmpty) return const <DeviceKeyPackage>[];
    List<DeviceKeyPackage> packages;
    try {
      packages = await client.claimDeviceKeyPackages(
        current.token,
        conversationId,
        [for (final ref in requested) ref.deviceId],
      );
    } on ApiException catch (err) {
      if (err.statusCode != 403 || requested.length == 1) rethrow;
      packages = <DeviceKeyPackage>[];
      ApiException? refused;
      var anyAnswered = false;
      for (final ref in requested) {
        if (stillOwner != null && !stillOwner()) break;
        try {
          packages.addAll(
            await client.claimDeviceKeyPackages(
              current.token,
              conversationId,
              <String>[ref.deviceId],
            ),
          );
          anyAnswered = true;
        } on ApiException catch (one) {
          if (one.statusCode != 403) rethrow;
          refused = one;
        }
      }
      // Refused one by one as well: the requester itself is not allowed.
      if (!anyAnswered && refused != null) throw refused;
    }
    _checkDiscoveredPackages(requested, packages);
    return packages;
  }

  /// Audits held groups the server did not report as pending: approved
  /// devices of member accounts that are not leaves are claimed by their
  /// explicit IDs and staged. Bounded per pass and per conversation; a
  /// revoked session (401) ends it, anything else waits a full interval.
  Future<void> _auditCompleteAdds(Session current, int ownerGeneration) async {
    final client = api;
    final mls = _mlsCrypto;
    if (client == null || mls == null) return;
    if (mls is! ApprovedDeviceDiscoveryCryptoService) return;
    final discovery = mls as ApprovedDeviceDiscoveryCryptoService;
    await _loadMissingJoins(current);
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    final now = DateTime.now().toUtc();
    final held = <String>{for (final c in conversations) c.id};
    // Records of conversations this account no longer has are dropped.
    final stale = _l1Joins.missingSince.keys
        .where((id) => !held.contains(id))
        .toList(growable: false);
    if (stale.isNotEmpty) {
      for (final id in stale) {
        _l1Joins.missingSince.remove(id);
      }
      await _saveMissingJoins();
    }
    _l1Joins.due.removeWhere((id, _) => !held.contains(id));
    final candidates = <String>[
      for (final id in held)
        if (!_l1Joins.reported.contains(id) &&
            !(_l1Joins.due[id]?.isAfter(now) ?? false))
          id,
    ]..sort((a, b) {
        // Never audited first, then the longest overdue.
        final da = _l1Joins.due[a];
        final db = _l1Joins.due[b];
        if (da == null || db == null) {
          return da == null ? (db == null ? a.compareTo(b) : -1) : 1;
        }
        return da.compareTo(db);
      });
    var staged = false;
    for (final id in candidates.take(_l1JoinAuditBatch)) {
      _l1Joins.due[id] = now.add(l1JoinAuditInterval);
      try {
        if (await _hasPendingMlsWork(id)) continue;
        final local = await mls.groupEpoch(id);
        // No group here, or a commit of this device is still out.
        if (local == null || local.pending) continue;
        final discovered = await _discoverApprovedAdds(
          current,
          client,
          discovery,
          id,
        );
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        if (discovered.isEmpty) {
          await _noteMissingJoins(id, const <String>{}, now);
          continue;
        }
        final accounts = _gapAccounts(discovered);
        final earlier = _l1Joins.missingSince[id];
        final firstSeen = <DateTime>[
          for (final account in accounts)
            if (earlier?[account] case final DateTime seen) seen,
        ].fold<DateTime>(now, (a, b) => b.isBefore(a) ? b : a);
        await _noteMissingJoins(id, accounts, now);
        // An honest server reports the change and names a coordinator:
        // give that the first turn.
        final waitUntil = firstSeen.add(reconcileFallback);
        if (now.isBefore(waitUntil)) {
          _l1Joins.due[id] = waitUntil.add(AppState._reconcileFallbackMargin);
          continue;
        }
        final adds = await _claimListedDevices(
          current,
          client,
          id,
          discovered,
          stillOwner: () => _syncOwnerActive(current, ownerGeneration),
        );
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        if (adds.isEmpty) continue;
        await mls.stageMembershipChange(
          id,
          adds: adds,
          removes: const <MlsDeviceRef>[],
        );
        staged = true;
      } catch (err) {
        if (err is ApiException && err.statusCode == 401) rethrow;
        if (!_syncOwnerActive(current, ownerGeneration)) return;
        // Body-free: no conversation, device or server text.
        developer.log(
          'l1_join_audit_failed '
          '${err is ApiException ? err.statusCode : err.runtimeType}',
          name: 'veritra.sync',
        );
      }
    }
    if (!_syncOwnerActive(current, ownerGeneration)) return;
    if (staged) await _flushMlsOutbox();
  }
}
