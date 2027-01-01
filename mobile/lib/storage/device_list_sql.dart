part of 'encrypted_database.dart';

// Local schema 26 (L1-3, D94; docs/designs/L1-approved-device-list.md,
// "Pins, rollback and forks" and "The approval hold"). Raw SQL like the other
// later tables, so the generated drift code does not change. None of it goes
// into a backup, a history snapshot, a K2 transfer or a log.
//
// - `local_device_list_heads`: per account, the pinned head (version, its
//   `list_hash`, the list identity, the head statement), a state (`ok` or
//   `conflict`), when it was last checked and (schema 43, review M2) when
//   this device first pinned the chain.
// - `local_device_list_keys`: every pair the pinned chain ever listed, with
//   the version that added it and the one that removed it (0 while listed),
//   and (schema 43, L1 format 2) the franking key the chain gave it.
// - `local_device_list_conflicts`: the two statements that prove a fork.
// - `local_approval_leaves`: per conversation, every leaf of its group as
//   this device judged it. A conversation is held while any row is not
//   `approved` (the approval hold); a conversation with no rows was never
//   audited and is judged before it is used.
//
// Schema 45 (D145) rebuilds these tables and `local_invite_anchors` for
// ML-DSA-87 device keys (2592 bytes) and L1 format 3 statements (up to
// 56 KiB); see [_rebuildForPostQuantumKeys].

extension DeviceListSql on EncryptedLocalDatabase {
  Future<void> _createDeviceLists() async {
    await customStatement(
      'CREATE TABLE IF NOT EXISTS local_device_list_heads ('
      'account_id TEXT PRIMARY KEY NOT NULL '
      'CHECK(length(account_id) BETWEEN 1 AND 128), '
      'version INTEGER NOT NULL CHECK(version >= 1), '
      'list_hash BLOB NOT NULL CHECK(length(list_hash) = 32), '
      'list_id BLOB NOT NULL CHECK(length(list_id) = 32), '
      'head_statement BLOB NOT NULL '
      'CHECK(length(head_statement) BETWEEN 1 AND $deviceListMaxStatementBytes), '
      "state TEXT NOT NULL CHECK(state IN ('ok', 'conflict')), "
      'checked_at INTEGER NOT NULL, '
      'recovery_key BLOB CHECK(recovery_key IS NULL OR '
      'length(recovery_key) = 32))',
    );
    await customStatement(
      'CREATE TABLE IF NOT EXISTS local_device_list_keys ('
      'account_id TEXT NOT NULL, '
      'device_id BLOB NOT NULL CHECK(length(device_id) BETWEEN 1 AND 128), '
      'signing_key BLOB NOT NULL '
      'CHECK(length(signing_key) = $deviceSigningKeyBytes), '
      'added_version INTEGER NOT NULL CHECK(added_version >= 1), '
      'removed_version INTEGER NOT NULL CHECK(removed_version >= 0), '
      'PRIMARY KEY (account_id, device_id, signing_key))',
    );
    await customStatement(
      'CREATE TABLE IF NOT EXISTS local_device_list_conflicts ('
      'account_id TEXT NOT NULL, '
      'version INTEGER NOT NULL, '
      'pinned_statement BLOB NOT NULL, '
      'other_statement BLOB NOT NULL, '
      'recorded_at INTEGER NOT NULL, '
      'PRIMARY KEY (account_id, version))',
    );
    await customStatement(
      'CREATE TABLE IF NOT EXISTS local_approval_leaves ('
      'conversation_id TEXT NOT NULL '
      'CHECK(length(conversation_id) BETWEEN 1 AND 128), '
      'account_id BLOB NOT NULL CHECK(length(account_id) BETWEEN 1 AND 128), '
      'device_id BLOB NOT NULL CHECK(length(device_id) BETWEEN 1 AND 128), '
      'signing_key BLOB NOT NULL '
      'CHECK(length(signing_key) = $deviceSigningKeyBytes), '
      "verdict TEXT NOT NULL CHECK(verdict IN "
      "('approved', 'removed', 'unapproved', 'checking')), "
      'updated_at INTEGER NOT NULL, '
      'PRIMARY KEY (conversation_id, account_id, device_id))',
    );
  }

  /// Local schema 45 (D145): rebuilds the device-list tables and the invite
  /// anchors, made for 32-byte Ed25519 keys and 4 KiB statements, with the
  /// ML-DSA-87 sizes and the columns schema 43 added. A row is copied only
  /// when it meets the new checks: a key of [deviceSigningKeyBytes], and for
  /// a pin, every pair of its account copied too (a conflict goes with its
  /// pin). A store from before D145 holds no such row, so its pins, leaf
  /// verdicts and anchors go: they name Ed25519 keys and L1 statements of
  /// format 1 or 2, which crypto ABI 29 refuses. A group from before has no
  /// leaf rows afterwards and is judged before it is next used, as after
  /// schema 26. Runs inside the upgrade transaction.
  Future<void> _rebuildForPostQuantumKeys() async {
    const tables = [
      'local_device_list_heads',
      'local_device_list_keys',
      'local_device_list_conflicts',
      'local_approval_leaves',
      'local_invite_anchors',
    ];
    // A schema-43 draft store may lack pinned_at until _repairSchema43 runs
    // after the ladder; both adds are idempotent, so every old table has
    // the columns copied below.
    await _addDeviceListFrankKey();
    await _addDeviceListPinnedAt();
    for (final table in tables) {
      await customStatement('DROP TABLE IF EXISTS ${table}_d145');
      await customStatement('ALTER TABLE $table RENAME TO ${table}_d145');
    }
    await _createDeviceLists();
    await _addDeviceListFrankKey();
    await _addDeviceListPinnedAt();
    await _createInviteAnchors();
    const keyFits = 'length(signing_key) = $deviceSigningKeyBytes';
    // The accounts whose every pair fits; only their pins are kept.
    const whole = 'account_id NOT IN (SELECT account_id FROM '
        'local_device_list_keys_d145 WHERE NOT ($keyFits))';
    await customStatement(
      'INSERT INTO local_device_list_heads (account_id, version, list_hash, '
      'list_id, head_statement, state, checked_at, recovery_key, pinned_at) '
      'SELECT account_id, version, list_hash, list_id, head_statement, state, '
      'checked_at, recovery_key, pinned_at FROM local_device_list_heads_d145 '
      'WHERE $whole AND length(head_statement) <= $deviceListMaxStatementBytes',
    );
    await customStatement(
      'INSERT INTO local_device_list_keys (account_id, device_id, signing_key, '
      'added_version, removed_version, frank_key) '
      'SELECT account_id, device_id, signing_key, added_version, '
      'removed_version, frank_key FROM local_device_list_keys_d145 '
      'WHERE account_id IN (SELECT account_id FROM local_device_list_heads)',
    );
    await customStatement(
      'INSERT INTO local_device_list_conflicts (account_id, version, '
      'pinned_statement, other_statement, recorded_at) '
      'SELECT account_id, version, pinned_statement, other_statement, '
      'recorded_at FROM local_device_list_conflicts_d145 '
      'WHERE account_id IN (SELECT account_id FROM local_device_list_heads)',
    );
    await customStatement(
      'INSERT INTO local_approval_leaves (conversation_id, account_id, '
      'device_id, signing_key, verdict, updated_at) '
      'SELECT conversation_id, account_id, device_id, signing_key, verdict, '
      'updated_at FROM local_approval_leaves_d145 WHERE $keyFits',
    );
    await customStatement(
      'INSERT INTO local_invite_anchors (conversation_id, account_id, '
      'device_id, signing_key) '
      'SELECT conversation_id, account_id, device_id, signing_key '
      'FROM local_invite_anchors_d145 WHERE $keyFits',
    );
    for (final table in tables) {
      await customStatement('DROP TABLE ${table}_d145');
    }
  }

  Future<void> _clearDeviceLists() async {
    await customStatement('DELETE FROM local_device_list_heads');
    await customStatement('DELETE FROM local_device_list_keys');
    await customStatement('DELETE FROM local_device_list_conflicts');
    await customStatement('DELETE FROM local_approval_leaves');
    for (final prefix in const [
      'setting:$ownDeviceListHistoryPrefix',
      'setting:$uncheckedSendersPrefix',
    ]) {
      await customStatement(
        'DELETE FROM local_metadata '
        "WHERE substr(name, 1, ${prefix.length}) = '$prefix'",
      );
    }
  }

  Future<DeviceListPin?> readDeviceListPin(String accountId) async {
    final head = await customSelect(
      'SELECT * FROM local_device_list_heads WHERE account_id = ?',
      variables: [Variable.withString(accountId)],
    ).getSingleOrNull();
    if (head == null) return null;
    final keys = await customSelect(
      'SELECT * FROM local_device_list_keys WHERE account_id = ? '
      'ORDER BY added_version, device_id',
      variables: [Variable.withString(accountId)],
    ).get();
    return DeviceListPin(
      accountId: accountId,
      version: head.read<int>('version'),
      listHash: head.read<Uint8List>('list_hash'),
      listId: head.read<Uint8List>('list_id'),
      headStatement: head.read<Uint8List>('head_statement'),
      conflict: head.read<String>('state') == 'conflict',
      checkedAt: head.read<int>('checked_at'),
      pinnedAt:
          head.readNullable<int>('pinned_at') ?? head.read<int>('checked_at'),
      recoveryKey: head.read<Uint8List?>('recovery_key'),
      keys: [
        for (final row in keys)
          DeviceListKeyRow(
            deviceId: row.read<Uint8List>('device_id'),
            signingKey: row.read<Uint8List>('signing_key'),
            addedVersion: row.read<int>('added_version'),
            removedVersion: row.read<int>('removed_version'),
            frankKey: row.readNullable<Uint8List>('frank_key'),
          ),
      ],
    );
  }

  /// Replaces the pin of [pin.accountId] only while the stored one is still
  /// at [expectedVersion] (null: none stored), so a pin only moves forward
  /// along what this device verified. Returns whether it was written.
  Future<bool> writeDeviceListPin(
    DeviceListPin pin, {
    required int? expectedVersion,
  }) =>
      transaction(() async {
        final current = await customSelect(
          'SELECT version, state, pinned_at, checked_at '
          'FROM local_device_list_heads WHERE account_id = ?',
          variables: [Variable.withString(pin.accountId)],
        ).getSingleOrNull();
        final currentVersion = current?.read<int>('version');
        if (currentVersion != expectedVersion) return false;
        if (current != null && current.read<String>('state') == 'conflict') {
          // A conflict is sticky; only [resetDeviceListPin] clears it.
          return false;
        }
        if (currentVersion != null && pin.version < currentVersion) {
          return false;
        }
        // A retired list is final, whatever version a check that started
        // before the retirement verified meanwhile.
        if (await _deviceListRetired(pin.accountId)) return false;
        // Review M2: the first pin's time stays as the pin advances.
        final pinnedAt = current == null
            ? (pin.pinnedAt ?? pin.checkedAt)
            : (current.readNullable<int>('pinned_at') ??
                current.read<int>('checked_at'));
        await customStatement(
          'INSERT OR REPLACE INTO local_device_list_heads (account_id, '
          'version, list_hash, list_id, head_statement, state, checked_at, '
          'recovery_key, pinned_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)',
          [
            pin.accountId,
            pin.version,
            Uint8List.fromList(pin.listHash),
            Uint8List.fromList(pin.listId),
            Uint8List.fromList(pin.headStatement),
            pin.conflict ? 'conflict' : 'ok',
            pin.checkedAt,
            pin.recoveryKey == null
                ? null
                : Uint8List.fromList(pin.recoveryKey!),
            pinnedAt,
          ],
        );
        await customStatement(
          'DELETE FROM local_device_list_keys WHERE account_id = ?',
          [pin.accountId],
        );
        for (final key in pin.keys) {
          await customStatement(
            'INSERT INTO local_device_list_keys (account_id, device_id, '
            'signing_key, added_version, removed_version, frank_key) '
            'VALUES (?, ?, ?, ?, ?, ?)',
            [
              pin.accountId,
              Uint8List.fromList(key.deviceId),
              Uint8List.fromList(key.signingKey),
              key.addedVersion,
              key.removedVersion,
              key.frankKey == null ? null : Uint8List.fromList(key.frankKey!),
            ],
          );
        }
        return true;
      });

  /// Whether [accountId]'s stored list lists no device any more, which only
  /// a retirement (L1 change 8) leaves behind ([DeviceListPin.retired]).
  Future<bool> _deviceListRetired(String accountId) async {
    final row = await customSelect(
      'SELECT COUNT(*) AS known, '
      'COALESCE(SUM(removed_version = 0), 0) AS listed '
      'FROM local_device_list_keys WHERE account_id = ?',
      variables: [Variable.withString(accountId)],
    ).getSingle();
    return row.read<int>('known') > 0 && row.read<int>('listed') == 0;
  }

  /// Replaces the stored pin, whatever its state and version, with the
  /// retirement [pin] of the same list identity, in one transaction. The
  /// first-pin time stays. Returns whether the stored pin is retired now.
  Future<bool> retireDeviceListPin(DeviceListPin pin) => transaction(() async {
        final current = await customSelect(
          'SELECT list_id, pinned_at, checked_at FROM local_device_list_heads '
          'WHERE account_id = ?',
          variables: [Variable.withString(pin.accountId)],
        ).getSingleOrNull();
        if (current == null ||
            !pin.retired ||
            !_sameBytes(current.read<Uint8List>('list_id'), pin.listId)) {
          return false;
        }
        if (await _deviceListRetired(pin.accountId)) return true;
        await _replaceDeviceListPin(
          pin,
          current.readNullable<int>('pinned_at') ??
              current.read<int>('checked_at'),
        );
        return true;
      });

  /// Records when [accountId]'s pin was last checked (nothing newer seen).
  Future<void> touchDeviceListPin(String accountId, int checkedAt) =>
      customStatement(
        'UPDATE local_device_list_heads SET checked_at = ? '
        'WHERE account_id = ?',
        [checkedAt, accountId],
      );

  /// See [LocalStore.settleUncheckedSenders].
  Future<Set<String>> settleUncheckedSenders(
    String accountId, {
    required bool Function(String deviceId) removed,
  }) =>
      transaction(() async {
        final name = 'setting:$uncheckedSendersPrefix$accountId';
        final stored = await (select(localMetadata)
              ..where((t) => t.name.equals(name)))
            .getSingleOrNull();
        if (stored == null) return const <String>{};
        final written = <String, List<UncheckedRow>>{};
        for (final row in UncheckedSenders.decode(stored.value).rows) {
          if (removed(row.deviceId)) {
            (written[row.messageKey] ??= []).add(row);
          }
        }
        final rows = [
          for (final message in await (select(localMessages)
                ..where(
                  (t) =>
                      t.key.isIn(written.keys) &
                      t.senderAccountId.equals(accountId) &
                      (t.senderRemoved.isNull() |
                          t.senderRemoved.equals(false)),
                ))
              .get())
            if (written[message.key]!.any(
              (row) => UncheckedSenders.wrote(
                row,
                conversationId: message.conversationId,
                channelId: message.channelId,
                kind: message.kind,
                editedAt: message.editedAt,
                deletedAt: message.deletedAt,
              ),
            ))
              message,
        ];
        await (update(localMessages)
              ..where((t) => t.key.isIn([for (final row in rows) row.key])))
            .write(const LocalMessagesCompanion(senderRemoved: Value(true)));
        await (delete(localMetadata)..where((t) => t.name.equals(name))).go();
        return {for (final row in rows) row.conversationId};
      });

  /// Marks [accountId] as in conflict and keeps both statements as proof.
  Future<void> writeDeviceListConflict({
    required String accountId,
    required int version,
    required List<int> pinnedStatement,
    required List<int> otherStatement,
    required int recordedAt,
  }) =>
      transaction(() async {
        // Nothing disagrees with a retirement: it stays as it is.
        if (await _deviceListRetired(accountId)) return;
        await customStatement(
          "UPDATE local_device_list_heads SET state = 'conflict' "
          'WHERE account_id = ?',
          [accountId],
        );
        await customStatement(
          'INSERT OR IGNORE INTO local_device_list_conflicts (account_id, '
          'version, pinned_statement, other_statement, recorded_at) '
          'VALUES (?, ?, ?, ?, ?)',
          [
            accountId,
            version,
            Uint8List.fromList(pinnedStatement),
            Uint8List.fromList(otherStatement),
            recordedAt,
          ],
        );
      });

  /// The fork proofs kept for [accountId], oldest version first.
  Future<List<DeviceListConflictProof>> readDeviceListConflicts(
    String accountId,
  ) async {
    final rows = await customSelect(
      'SELECT * FROM local_device_list_conflicts WHERE account_id = ? '
      'ORDER BY version',
      variables: [Variable.withString(accountId)],
    ).get();
    return [
      for (final row in rows)
        DeviceListConflictProof(
          version: row.read<int>('version'),
          pinnedStatement: row.read<Uint8List>('pinned_statement'),
          otherStatement: row.read<Uint8List>('other_statement'),
          recordedAt: row.read<int>('recorded_at'),
        ),
    ];
  }

  /// Replaces a conflicted pin with [pin] (L1 conflict reset): only while
  /// the stored head is in `conflict`, has [pin]'s list identity and is
  /// still [conflictedHead], in one
  /// transaction, so a failure leaves the conflict exactly as it was. The
  /// first-pin time restarts at [pin]'s (review M2: the re-pin is a new
  /// first sight). The fork proofs are kept. Returns whether it was written.
  Future<bool> replaceConflictedDeviceListPin(
    DeviceListPin pin,
    List<int> conflictedHead,
  ) =>
      transaction(() async {
        final current = await customSelect(
          'SELECT state, list_id, head_statement FROM local_device_list_heads '
          'WHERE account_id = ?',
          variables: [Variable.withString(pin.accountId)],
        ).getSingleOrNull();
        if (current == null ||
            current.read<String>('state') != 'conflict' ||
            pin.conflict ||
            !_sameBytes(current.read<Uint8List>('list_id'), pin.listId) ||
            !_sameBytes(
              current.read<Uint8List>('head_statement'),
              conflictedHead,
            )) {
          return false;
        }
        await _replaceDeviceListPin(pin, pin.pinnedAt ?? pin.checkedAt);
        return true;
      });

  /// Writes [pin] and its keys in place of the stored ones, state `ok`. Only
  /// inside a transaction that decided to.
  Future<void> _replaceDeviceListPin(DeviceListPin pin, int pinnedAt) async {
    await customStatement(
      'DELETE FROM local_device_list_heads WHERE account_id = ?',
      [pin.accountId],
    );
    await customStatement(
      'INSERT INTO local_device_list_heads (account_id, version, '
      'list_hash, list_id, head_statement, state, checked_at, '
      "recovery_key, pinned_at) VALUES (?, ?, ?, ?, ?, 'ok', ?, ?, ?)",
      [
        pin.accountId,
        pin.version,
        Uint8List.fromList(pin.listHash),
        Uint8List.fromList(pin.listId),
        Uint8List.fromList(pin.headStatement),
        pin.checkedAt,
        pin.recoveryKey == null ? null : Uint8List.fromList(pin.recoveryKey!),
        pinnedAt,
      ],
    );
    await customStatement(
      'DELETE FROM local_device_list_keys WHERE account_id = ?',
      [pin.accountId],
    );
    for (final key in pin.keys) {
      await customStatement(
        'INSERT INTO local_device_list_keys (account_id, device_id, '
        'signing_key, added_version, removed_version, frank_key) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        [
          pin.accountId,
          Uint8List.fromList(key.deviceId),
          Uint8List.fromList(key.signingKey),
          key.addedVersion,
          key.removedVersion,
          key.frankKey == null ? null : Uint8List.fromList(key.frankKey!),
        ],
      );
    }
  }

  Future<List<ApprovalLeaf>> readApprovalLeaves(String conversationId) async {
    final rows = await customSelect(
      'SELECT * FROM local_approval_leaves WHERE conversation_id = ? '
      'ORDER BY account_id, device_id',
      variables: [Variable.withString(conversationId)],
    ).get();
    return rows.map(_leafFromRow).toList(growable: false);
  }

  Future<List<String>> readHeldConversations() async {
    final rows = await customSelect(
      'SELECT DISTINCT conversation_id FROM local_approval_leaves '
      "WHERE verdict != 'approved' ORDER BY conversation_id",
    ).get();
    return [for (final row in rows) row.read<String>('conversation_id')];
  }

  ApprovalLeaf _leafFromRow(QueryRow row) => ApprovalLeaf(
        conversationId: row.read<String>('conversation_id'),
        accountId: row.read<Uint8List>('account_id'),
        deviceId: row.read<Uint8List>('device_id'),
        signingKey: row.read<Uint8List>('signing_key'),
        verdict: LeafVerdict.values.byName(row.read<String>('verdict')),
        updatedAt: row.read<int>('updated_at'),
      );

  Future<void> writeApprovalLeaves(ApprovalLeafChange change) =>
      transaction(() => _writeApprovalLeavesInTransaction(change));

  Future<void> _writeApprovalLeavesInTransaction(
    ApprovalLeafChange? change,
  ) async {
    if (change == null) return;
    if (change.replaceAll) {
      await customStatement(
        'DELETE FROM local_approval_leaves WHERE conversation_id = ?',
        [change.conversationId],
      );
    }
    for (final leaf in change.leaves) {
      if (!leaf.isStorable) continue;
      await customStatement(
        'INSERT OR REPLACE INTO local_approval_leaves (conversation_id, '
        'account_id, device_id, signing_key, verdict, updated_at) '
        'VALUES (?, ?, ?, ?, ?, ?)',
        [
          change.conversationId,
          Uint8List.fromList(leaf.accountId),
          Uint8List.fromList(leaf.deviceId),
          Uint8List.fromList(leaf.signingKey),
          leaf.verdict.name,
          leaf.updatedAt,
        ],
      );
    }
  }

  Future<void> deleteApprovalLeaves(String conversationId) => customStatement(
        'DELETE FROM local_approval_leaves WHERE conversation_id = ?',
        [conversationId],
      );
}
