package storage

import (
	"context"
	"strings"
	"testing"

	"private-messenger/server/migrations"
)

// D145, migration 0098: the device signing-key columns take only ML-DSA-87
// keys (2592 bytes) and signatures (4627 bytes). A database that still holds
// classical (Ed25519) device keys is refused and left as it was; one without
// them keeps every row, the cascades from the rebuilt parents, and the blob
// usage counters.

func migrateTo0096(t *testing.T, ctx context.Context) *Store {
	t.Helper()
	store := openBareStore(t)
	old, _ := migrationsUpTo(t, "0096")
	if err := store.Migrate(ctx, old); err != nil {
		t.Fatal(err)
	}
	for _, statement := range []string{
		`INSERT INTO accounts(id, username, password_hash, role, status, created_at) VALUES('acct_a', 'alice', 'h', 'owner', 'active', '2026-01-01T00:00:00Z')`,
		`INSERT INTO devices(id, account_id, name, key_package, created_at) VALUES('dev_a', 'acct_a', 'a', X'01', '2026-01-01T00:00:00Z')`,
	} {
		if _, err := store.db.ExecContext(ctx, statement); err != nil {
			t.Fatalf("seed %q: %v", statement[:40], err)
		}
	}
	return store
}

func TestMigration0098RefusesClassicalDeviceKeys(t *testing.T) {
	runBeside(t)
	ctx := context.Background()
	for name, seed := range map[string]string{
		"device":         `UPDATE devices SET signing_key = zeroblob(32) WHERE id = 'dev_a'`,
		"device list":    `INSERT INTO device_list_devices(account_id, device_id, signing_key, added_version) VALUES('acct_a', 'dev_a', zeroblob(32), 1)`,
		"list statement": `INSERT INTO device_list_versions(account_id, version, list_hash, statement, change, created_at) VALUES('acct_a', 1, zeroblob(32), X'56444C3102', 1, '2026-01-01T00:00:00Z')`,
		"recovery":       `INSERT INTO account_recovery_requests(id, account_id, device_id, device_name, key_package, signing_key, device_auth_hash, claim_token_hash, verified_password_hash, verified_auth_key, state, created_at, ready_at, expires_at) VALUES('rec', 'acct_a', 'dev_r', 'r', X'01', zeroblob(32), '` + strings.Repeat("a", 64) + `', '` + strings.Repeat("b", 64) + `', 'h', zeroblob(32), 'cancelled', '2026-01-01T00:00:00Z', '2026-01-01T00:00:00Z', '2026-01-02T00:00:00Z')`,
		"device link":    `INSERT INTO device_links_v3(id, code, account_id, source_device_id, server_origin, create_ttl_seconds, state, link_nonce, signing_key, created_at, expires_at) VALUES('link', '` + strings.Repeat("c", 64) + `', 'acct_a', 'dev_a', 'https://x', 60, 'claimed', zeroblob(32), zeroblob(32), '2026-01-01T00:00:00Z', '2026-01-02T00:00:00Z')`,
		"invite creator": `INSERT INTO conversations(id, kind, created_by, created_at) VALUES('conv', 'group', 'acct_a', '2026-01-01T00:00:00Z'); INSERT INTO membership_invites(id, conversation_id, created_by, created_by_device_id, creator_signing_key, binding_tag, locator_hash, max_uses, expires_at, created_at) VALUES('inv', 'conv', 'acct_a', 'dev_a', zeroblob(32), '` + strings.Repeat("d", 64) + `', '` + strings.Repeat("e", 64) + `', 1, '2026-01-02T00:00:00Z', '2026-01-01T00:00:00Z')`,
	} {
		t.Run(name, func(t *testing.T) {
			store := migrateTo0096(t, ctx)
			if _, err := store.db.ExecContext(ctx, seed); err != nil {
				t.Fatalf("seed: %v", err)
			}
			err := store.Migrate(ctx, migrations.FS)
			if err == nil || !strings.Contains(err.Error(), "0098_d145_pq_key_sizes.sql") ||
				!strings.Contains(err.Error(), "d145_classical_device_keys_present_reset_the_instance") {
				t.Fatalf("migrate with a classical key: %v", err)
			}
			if n := testRowCount(t, ctx, store, `SELECT COUNT(*) FROM schema_migrations WHERE version = '0098_d145_pq_key_sizes.sql'`); n != 0 {
				t.Fatal("the refused migration was recorded")
			}
			// Nothing changed: the old 32-byte CHECK is still in place.
			if _, err := store.db.ExecContext(ctx, `INSERT INTO device_list_devices(account_id, device_id, signing_key, added_version) VALUES('acct_a', 'dev_other', zeroblob(2592), 1)`); err == nil {
				t.Fatal("the refused migration left a widened table behind")
			}
		})
	}
}

func TestMigration0098KeepsRowsCascadesAndCounters(t *testing.T) {
	ctx := context.Background()
	store := migrateTo0096(t, ctx)
	// A pending link (no key yet) with an active history transfer and an
	// upload intent, which the usage triggers count; an invite-free
	// conversation; a waiting recovery cannot exist without a classical key.
	for _, statement := range []string{
		`INSERT INTO device_links_v3(id, code, account_id, source_device_id, server_origin, create_ttl_seconds, state, link_nonce, created_at, expires_at) VALUES('link', '` + strings.Repeat("c", 64) + `', 'acct_a', 'dev_a', 'https://x', 60, 'pending', zeroblob(32), '2026-01-01T00:00:00Z', '2026-01-02T00:00:00Z')`,
		`INSERT INTO device_history_transfers(link_id, transfer_id, account_id, source_device_id, recipient_device_id, claim_request_hash, transcript_hash, ciphertext_sha256, size_bytes, handoff, handoff_sha256, storage_key, state, created_at, expires_at) VALUES('link', 'tr', 'acct_a', 'dev_a', 'dev_b', 'h', zeroblob(32), 's', 100, X'01', 'hs', 'key_tr', 'active', '2026-01-01T00:00:00Z', '2026-01-02T00:00:00Z')`,
		`INSERT INTO device_history_upload_intents(storage_key, link_id, account_id, transfer_id, metadata_sha256, size_bytes, created_at, expires_at) VALUES('key_in', 'link', 'acct_a', 'tr', 'm', 50, '2026-01-01T00:00:00Z', '2026-01-02T00:00:00Z')`,
	} {
		if _, err := store.db.ExecContext(ctx, statement); err != nil {
			t.Fatalf("seed %q: %v", statement[:40], err)
		}
	}
	usage := func() (int, int) {
		return testRowCount(t, ctx, store, `SELECT size_bytes FROM blob_usage_accounts WHERE account_id = 'acct_a'`),
			testRowCount(t, ctx, store, `SELECT size_bytes FROM blob_usage_instance WHERE id = 1`)
	}
	accountBefore, instanceBefore := usage()
	if accountBefore != 150 {
		t.Fatalf("usage before = %d", accountBefore)
	}
	if err := store.Migrate(ctx, migrations.FS); err != nil {
		t.Fatal(err)
	}
	if account, instance := usage(); account != accountBefore || instance != instanceBefore {
		t.Fatalf("usage after the rebuild = %d/%d, want %d/%d", account, instance, accountBefore, instanceBefore)
	}
	if n := testRowCount(t, ctx, store, `SELECT (SELECT COUNT(*) FROM device_links_v3) + (SELECT COUNT(*) FROM device_history_transfers) + (SELECT COUNT(*) FROM device_history_upload_intents)`); n != 3 {
		t.Fatalf("rows after the rebuild = %d, want 3", n)
	}
	if n := testRowCount(t, ctx, store, `SELECT COUNT(*) FROM pragma_foreign_key_check`); n != 0 {
		t.Fatalf("%d foreign key violations", n)
	}
	// The new sizes are taken and the old ones refused.
	if _, err := store.db.ExecContext(ctx, `UPDATE device_links_v3 SET signing_key = zeroblob(2592) WHERE id = 'link'`); err != nil {
		t.Fatalf("ML-DSA-87 key refused: %v", err)
	}
	for _, statement := range []string{
		`UPDATE device_links_v3 SET signing_key = zeroblob(32) WHERE id = 'link'`,
		`INSERT INTO device_list_devices(account_id, device_id, signing_key, added_version) VALUES('acct_a', 'dev_a', zeroblob(32), 1)`,
		`INSERT INTO device_list_versions(account_id, version, list_hash, statement, change, created_at) VALUES('acct_a', 1, zeroblob(32), zeroblob(57345), 1, '2026-01-01T00:00:00Z')`,
	} {
		if _, err := store.db.ExecContext(ctx, statement); err == nil || !strings.Contains(err.Error(), "CHECK") {
			t.Fatalf("%q: err = %v, want a CHECK failure", statement[:40], err)
		}
	}
	for _, statement := range []string{
		`INSERT INTO device_list_devices(account_id, device_id, signing_key, added_version) VALUES('acct_a', 'dev_a', zeroblob(2592), 1)`,
		`INSERT INTO device_list_versions(account_id, version, list_hash, statement, change, created_at) VALUES('acct_a', 1, zeroblob(32), zeroblob(57344), 1, '2026-01-01T00:00:00Z')`,
	} {
		if _, err := store.db.ExecContext(ctx, statement); err != nil {
			t.Fatalf("%q: %v", statement[:40], err)
		}
	}
	// An invite takes an ML-DSA-87 creator key and signature, and its join
	// requests still cascade from it.
	for _, statement := range []string{
		`INSERT INTO conversations(id, kind, created_by, created_at) VALUES('conv', 'group', 'acct_a', '2026-01-01T00:00:00Z')`,
		`INSERT INTO membership_invites(id, conversation_id, created_by, created_by_device_id, creator_signing_key, binding_tag, locator_hash, max_uses, expires_at, created_at, binding_signature) VALUES('inv', 'conv', 'acct_a', 'dev_a', zeroblob(2592), '` + strings.Repeat("d", 64) + `', '` + strings.Repeat("e", 64) + `', 1, '2026-01-02T00:00:00Z', '2026-01-01T00:00:00Z', zeroblob(4627))`,
		`INSERT INTO membership_join_requests(id, invite_id, conversation_id, account_id, status, created_at) VALUES('jr', 'inv', 'conv', 'acct_a', 'pending', '2026-01-01T00:00:00Z')`,
		`DELETE FROM membership_invites WHERE id = 'inv'`,
	} {
		if _, err := store.db.ExecContext(ctx, statement); err != nil {
			t.Fatalf("%q: %v", statement[:40], err)
		}
	}
	if n := testRowCount(t, ctx, store, `SELECT COUNT(*) FROM membership_join_requests`); n != 0 {
		t.Fatal("a join request outlived its invite")
	}
	// The children still cascade from the rebuilt parent, and the recreated
	// triggers give the usage back.
	if _, err := store.db.ExecContext(ctx, `DELETE FROM device_links_v3 WHERE id = 'link'`); err != nil {
		t.Fatal(err)
	}
	if n := testRowCount(t, ctx, store, `SELECT (SELECT COUNT(*) FROM device_history_transfers) + (SELECT COUNT(*) FROM device_history_upload_intents)`); n != 0 {
		t.Fatalf("%d history rows outlived their link", n)
	}
	if account, instance := usage(); account != 0 || instance != instanceBefore-150 {
		t.Fatalf("usage after the cascade = %d/%d", account, instance)
	}
}

// D145, migration 0099: an MLS commit or Welcome may be MaxMLSHandshake
// (16 MiB). The rebuilt messages table keeps its rows, the revocations that
// point at them, and the legacy-evidence trigger.
func TestMigration0099KeepsMessagesRevocationsAndTrigger(t *testing.T) {
	ctx := context.Background()
	store := migrateTo0096(t, ctx)
	through0098, _ := migrationsUpTo(t, "0098")
	if err := store.Migrate(ctx, through0098); err != nil {
		t.Fatal(err)
	}
	for _, statement := range []string{
		`INSERT INTO devices(id, account_id, name, key_package, created_at) VALUES('dev_b', 'acct_a', 'b', X'01', '2026-01-01T00:00:00Z')`,
		`INSERT INTO conversations(id, kind, created_by, created_at) VALUES('conv', 'group', 'acct_a', '2026-01-01T00:00:00Z')`,
		`INSERT INTO conversation_mls_messages(id, conversation_id, sender_account_id, sender_device_id, kind, payload, idempotency_key, created_at) VALUES('m1', 'conv', 'acct_a', 'dev_a', 'commit', X'01', 'k1', '2026-01-01T00:00:00Z')`,
		`INSERT INTO mls_revocations(conversation_id, revoked_device_id, revoked_account_id, coordinator_device_id, state, commit_message_id, requested_at) VALUES('conv', 'dev_b', 'acct_a', 'dev_a', 'commit_submitted', 'm1', '2026-01-01T00:00:00Z')`,
		`INSERT INTO mls_revocation_required_devices(conversation_id, revoked_device_id, device_id) VALUES('conv', 'dev_b', 'dev_a')`,
	} {
		if _, err := store.db.ExecContext(ctx, statement); err != nil {
			t.Fatalf("seed %q: %v", statement[:40], err)
		}
	}
	// The old 4 MiB CHECK refuses a post-quantum Welcome.
	if _, err := store.db.ExecContext(ctx, `INSERT INTO conversation_mls_messages(id, conversation_id, sender_account_id, sender_device_id, recipient_device_id, kind, payload, idempotency_key, created_at) VALUES('m_big', 'conv', 'acct_a', 'dev_a', 'dev_b', 'welcome', zeroblob(4194305), 'k_big', '2026-01-01T00:00:00Z')`); err == nil {
		t.Fatal("0098 took a payload over 4 MiB")
	}
	marks := testRowCount(t, ctx, store, `SELECT COUNT(*) FROM mls_legacy_marks`)
	if err := store.Migrate(ctx, migrations.FS); err != nil {
		t.Fatal(err)
	}
	if n := testRowCount(t, ctx, store, `SELECT (SELECT COUNT(*) FROM conversation_mls_messages) + (SELECT COUNT(*) FROM mls_revocations WHERE commit_message_id = 'm1') + (SELECT COUNT(*) FROM mls_revocation_required_devices)`); n != 3 {
		t.Fatalf("rows after the rebuild = %d, want 3", n)
	}
	if n := testRowCount(t, ctx, store, `SELECT COUNT(*) FROM pragma_foreign_key_check`); n != 0 {
		t.Fatalf("%d foreign key violations", n)
	}
	if n := testRowCount(t, ctx, store, `SELECT COUNT(*) FROM mls_legacy_marks`); n != marks {
		t.Fatalf("the copy changed the legacy marks: %d, want %d", n, marks)
	}
	// The revocation still holds its commit message.
	if _, err := store.db.ExecContext(ctx, `DELETE FROM conversation_mls_messages WHERE id = 'm1'`); err == nil {
		t.Fatal("a commit message referenced by a revocation was deleted")
	}
	// A Welcome of exactly MaxMLSHandshake is taken, one byte more refused.
	insert := `INSERT INTO conversation_mls_messages(id, conversation_id, sender_account_id, sender_device_id, recipient_device_id, kind, payload, idempotency_key, created_at) VALUES(?, 'conv2', 'acct_a', 'dev_a', 'dev_b', 'welcome', zeroblob(?), ?, '2026-01-01T00:00:00Z')`
	if _, err := store.db.ExecContext(ctx, `INSERT INTO conversations(id, kind, created_by, created_at) VALUES('conv2', 'group', 'acct_a', '2026-01-01T00:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	if _, err := store.db.ExecContext(ctx, insert, "m_over", MaxMLSHandshake+1, "k_over"); err == nil || !strings.Contains(err.Error(), "CHECK") {
		t.Fatalf("payload over the cap: err = %v, want a CHECK failure", err)
	}
	if _, err := store.db.ExecContext(ctx, insert, "m_max", MaxMLSHandshake, "k_max"); err != nil {
		t.Fatalf("payload at the cap: %v", err)
	}
	// The recreated trigger marks the group-less conversation.
	if n := testRowCount(t, ctx, store, `SELECT COUNT(*) FROM mls_legacy_marks WHERE conversation_id = 'conv2'`); n != 1 {
		t.Fatalf("legacy marks for conv2 = %d, want 1", n)
	}
	// Removing the revoked device still cascades through the rebuilt children.
	if _, err := store.db.ExecContext(ctx, `DELETE FROM mls_revocations WHERE revoked_device_id = 'dev_b'`); err != nil {
		t.Fatal(err)
	}
	if n := testRowCount(t, ctx, store, `SELECT COUNT(*) FROM mls_revocation_required_devices`); n != 0 {
		t.Fatalf("%d required devices outlived their revocation", n)
	}
}
