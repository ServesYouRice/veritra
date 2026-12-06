import 'dart:io';
import 'dart:typed_data';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:private_messenger/crypto/mls_limits.dart';
import 'package:private_messenger/storage/encrypted_database.dart';
import 'package:private_messenger/storage/invite_anchor.dart';
import 'package:sqlite3/sqlite3.dart' show sqlite3;

/// D145, local schema 45: the device-list pins, leaf verdicts and invite
/// anchors hold ML-DSA-87 keys (2592 bytes) and L1 format 3 statements (up
/// to 56 KiB). The upgrade rebuilds those tables and keeps only rows that
/// meet the new sizes, so none of the Ed25519-era rows; every other table
/// keeps its rows.
const _oldTables = <String>[
  'CREATE TABLE local_device_list_heads ('
      'account_id TEXT PRIMARY KEY NOT NULL '
      'CHECK(length(account_id) BETWEEN 1 AND 128), '
      'version INTEGER NOT NULL CHECK(version >= 1), '
      'list_hash BLOB NOT NULL CHECK(length(list_hash) = 32), '
      'list_id BLOB NOT NULL CHECK(length(list_id) = 32), '
      'head_statement BLOB NOT NULL '
      'CHECK(length(head_statement) BETWEEN 1 AND 4096), '
      "state TEXT NOT NULL CHECK(state IN ('ok', 'conflict')), "
      'checked_at INTEGER NOT NULL, '
      'recovery_key BLOB CHECK(recovery_key IS NULL OR '
      'length(recovery_key) = 32), pinned_at INTEGER)',
  'CREATE TABLE local_device_list_keys ('
      'account_id TEXT NOT NULL, '
      'device_id BLOB NOT NULL CHECK(length(device_id) BETWEEN 1 AND 128), '
      'signing_key BLOB NOT NULL CHECK(length(signing_key) = 32), '
      'added_version INTEGER NOT NULL CHECK(added_version >= 1), '
      'removed_version INTEGER NOT NULL CHECK(removed_version >= 0), '
      'frank_key BLOB CHECK(frank_key IS NULL OR length(frank_key) = 32), '
      'PRIMARY KEY (account_id, device_id, signing_key))',
  'CREATE TABLE local_device_list_conflicts ('
      'account_id TEXT NOT NULL, version INTEGER NOT NULL, '
      'pinned_statement BLOB NOT NULL, other_statement BLOB NOT NULL, '
      'recorded_at INTEGER NOT NULL, PRIMARY KEY (account_id, version))',
  'CREATE TABLE local_approval_leaves ('
      'conversation_id TEXT NOT NULL '
      'CHECK(length(conversation_id) BETWEEN 1 AND 128), '
      'account_id BLOB NOT NULL CHECK(length(account_id) BETWEEN 1 AND 128), '
      'device_id BLOB NOT NULL CHECK(length(device_id) BETWEEN 1 AND 128), '
      'signing_key BLOB NOT NULL CHECK(length(signing_key) = 32), '
      'verdict TEXT NOT NULL CHECK(verdict IN '
      "('approved', 'removed', 'unapproved', 'checking')), "
      'updated_at INTEGER NOT NULL, '
      'PRIMARY KEY (conversation_id, account_id, device_id))',
  'CREATE TABLE local_invite_anchors ('
      'conversation_id TEXT PRIMARY KEY NOT NULL, '
      'account_id TEXT NOT NULL, device_id TEXT NOT NULL, '
      'signing_key BLOB NOT NULL CHECK(length(signing_key) = 32))',
];

void main() {
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('veritra-d145-s45-');
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  Future<int> version(EncryptedLocalDatabase db) async =>
      (await db.customSelect('PRAGMA user_version').getSingle())
          .read<int>('user_version');

  Future<int> count(EncryptedLocalDatabase db, String table) async =>
      (await db.customSelect('SELECT COUNT(*) AS n FROM $table').getSingle())
          .read<int>('n');

  Uint8List key(int fill) =>
      Uint8List(deviceSigningKeyBytes)..fillRange(0, 8, fill);

  ApprovalLeaf leaf(List<int> signingKey) => ApprovalLeaf(
        conversationId: 'conv_1',
        accountId: 'acct_b'.codeUnits,
        deviceId: 'dev_b'.codeUnits,
        signingKey: signingKey,
        verdict: LeafVerdict.approved,
        updatedAt: 1,
      );

  DeviceListPin pin(
    List<int> signingKey,
    int statementBytes, {
    String accountId = 'acct_a',
  }) =>
      DeviceListPin(
        accountId: accountId,
        version: 1,
        listHash: Uint8List(32)..[0] = 1,
        listId: Uint8List(32)..[0] = 2,
        headStatement: Uint8List(statementBytes)..[0] = 3,
        conflict: false,
        checkedAt: 10,
        keys: [
          DeviceListKeyRow(
            deviceId: 'dev_a'.codeUnits,
            signingKey: signingKey,
            addedVersion: 1,
            removedVersion: 0,
            frankKey: Uint8List(32)..[0] = 4,
          ),
        ],
      );

  /// A schema 44 database: the five tables as schema 43 and 44 made them,
  /// one Ed25519-era row in each, and one message.
  Future<File> schema44() async {
    final file = File('${directory.path}/s44.db');
    final db = EncryptedLocalDatabase(NativeDatabase(file));
    await db.into(db.localMessages).insert(LocalMessagesCompanion.insert(
          key: 'dev_b:m1',
          conversationId: 'conv_1',
          senderAccountId: 'acct_b',
          senderDeviceId: 'dev_b',
          kind: 'text',
          body: const Value('kept words'),
          createdAt: 1,
          state: 'received',
        ));
    for (final table in const [
      'local_device_list_heads',
      'local_device_list_keys',
      'local_device_list_conflicts',
      'local_approval_leaves',
      'local_invite_anchors',
    ]) {
      await db.customStatement('DROP TABLE $table');
    }
    for (final statement in _oldTables) {
      await db.customStatement(statement);
    }
    final old = Uint8List(32)..[0] = 9;
    await db.customStatement(
      'INSERT INTO local_device_list_heads VALUES (?, 1, ?, ?, ?, ?, 10, NULL, 10)',
      <Object?>['acct_a', Uint8List(32), Uint8List(32), Uint8List(70), 'ok'],
    );
    await db.customStatement(
      'INSERT INTO local_device_list_keys VALUES (?, ?, ?, 1, 0, NULL)',
      <Object?>['acct_a', Uint8List.fromList('dev_a'.codeUnits), old],
    );
    await db.customStatement(
      'INSERT INTO local_device_list_conflicts VALUES (?, 2, ?, ?, 10)',
      <Object?>['acct_a', Uint8List(70), Uint8List(70)],
    );
    await db.customStatement(
      'INSERT INTO local_approval_leaves VALUES (?, ?, ?, ?, ?, 1)',
      <Object?>[
        'conv_1',
        Uint8List.fromList('acct_b'.codeUnits),
        Uint8List.fromList('dev_b'.codeUnits),
        old,
        'approved',
      ],
    );
    await db.customStatement(
      'INSERT INTO local_invite_anchors VALUES (?, ?, ?, ?)',
      <Object?>['conv_1', 'acct_b', 'dev_b', old],
    );
    await db.customStatement('PRAGMA user_version = 44');
    await db.close();
    return file;
  }

  test('a new database takes ML-DSA-87 keys and refuses Ed25519 ones',
      () async {
    final db = EncryptedLocalDatabase(NativeDatabase.memory());
    addTearDown(db.close);
    expect(EncryptedLocalDatabase.currentSchemaVersion, 45);
    expect(await version(db), 45);

    expect(
      await db.writeDeviceListPin(
        pin(key(1), deviceListMaxStatementBytes),
        expectedVersion: null,
      ),
      isTrue,
    );
    final read = (await db.readDeviceListPin('acct_a'))!;
    expect(read.headStatement, hasLength(deviceListMaxStatementBytes));
    expect(read.keys.single.signingKey, key(1));
    expect(read.keys.single.frankKey, Uint8List(32)..[0] = 4);
    expect(read.pinnedAt, isNotNull);

    await expectLater(
      db.customStatement(
        'INSERT INTO local_device_list_keys (account_id, device_id, '
        'signing_key, added_version, removed_version) VALUES (?, ?, ?, 1, 0)',
        <Object?>['acct_x', Uint8List(2), Uint8List(32)],
      ),
      throwsA(anything),
    );
    await expectLater(
      db.writeDeviceListPin(
        pin(key(2), deviceListMaxStatementBytes + 1, accountId: 'acct_c'),
        expectedVersion: null,
      ),
      throwsA(anything),
    );

    await db.writeApprovalLeaves(ApprovalLeafChange(
      conversationId: 'conv_1',
      leaves: [leaf(key(5))],
      replaceAll: true,
    ));
    expect((await db.readApprovalLeaves('conv_1')).single.signingKey, key(5));
    // An Ed25519-sized leaf is not storable and is skipped, never written.
    await db.writeApprovalLeaves(ApprovalLeafChange(
      conversationId: 'conv_1',
      leaves: [leaf(Uint8List(32))],
      replaceAll: true,
    ));
    expect(await db.readApprovalLeaves('conv_1'), isEmpty);

    await db.writeInviteAnchor(InviteAnchor(
      conversationId: 'conv_1',
      accountId: 'acct_b',
      deviceId: 'dev_b',
      signingKey: key(6),
    ));
    expect((await db.readInviteAnchor('conv_1'))!.signingKey, key(6));
    expect(
      () => InviteAnchor(
        conversationId: 'conv_1',
        accountId: 'acct_b',
        deviceId: 'dev_b',
        signingKey: Uint8List(32),
      ),
      throwsArgumentError,
    );
  });

  test('upgrading from 44 drops the Ed25519-era rows and keeps the rest',
      () async {
    final file = await schema44();
    final db = EncryptedLocalDatabase(NativeDatabase(file));
    addTearDown(db.close);
    expect(await version(db), 45);
    for (final table in const [
      'local_device_list_heads',
      'local_device_list_keys',
      'local_device_list_conflicts',
      'local_approval_leaves',
      'local_invite_anchors',
    ]) {
      expect(await count(db, table), 0, reason: table);
    }
    expect((await db.readMessage('dev_b:m1'))!.body, 'kept words');

    // The rebuilt tables have the schema 43 columns and the new sizes.
    expect(
      await db.writeDeviceListPin(
        pin(key(1), deviceListMaxStatementBytes),
        expectedVersion: null,
      ),
      isTrue,
    );
    final read = (await db.readDeviceListPin('acct_a'))!;
    expect(read.keys.single.frankKey, Uint8List(32)..[0] = 4);
    expect(read.pinnedAt, isNotNull);
    await db.writeInviteAnchor(InviteAnchor(
      conversationId: 'conv_1',
      accountId: 'acct_b',
      deviceId: 'dev_b',
      signingKey: key(6),
    ));
    expect((await db.readInviteAnchor('conv_1'))!.signingKey, key(6));
    await expectLater(
      db.customStatement(
        'INSERT INTO local_invite_anchors VALUES (?, ?, ?, ?)',
        <Object?>['conv_2', 'acct_b', 'dev_b', Uint8List(32)],
      ),
      throwsA(anything),
    );
  });

  test('a crash in the step keeps schema 44 whole; the next open upgrades',
      () async {
    final file = await schema44();
    final failing = _FailAfterRebuild(NativeDatabase(file));
    await expectLater(failing.readMessages('conv_1'), throwsA(anything));
    await failing.close();

    final raw = sqlite3.open(file.path);
    try {
      expect(raw.select('PRAGMA user_version').single['user_version'], 44);
      expect(
        raw
            .select('SELECT COUNT(*) AS n FROM local_approval_leaves')
            .single['n'],
        1,
      );
    } finally {
      raw.close();
    }

    final db = EncryptedLocalDatabase(NativeDatabase(file));
    addTearDown(db.close);
    expect(await version(db), 45);
    expect(await count(db, 'local_approval_leaves'), 0);
    expect((await db.readMessage('dev_b:m1'))!.body, 'kept words');
  });
}

/// Fails the upgrade right after the schema 45 step moved its first table.
class _FailAfterRebuild extends EncryptedLocalDatabase {
  _FailAfterRebuild(super.executor);

  @override
  Future<void> customStatement(String statement, [List<dynamic>? args]) async {
    await super.customStatement(statement, args);
    if (statement.startsWith(
      'ALTER TABLE local_device_list_heads RENAME',
    )) {
      throw StateError('crash in the middle of the schema 45 step');
    }
  }
}
