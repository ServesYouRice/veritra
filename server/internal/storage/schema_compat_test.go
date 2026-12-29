package storage

import (
	"context"
	"io/fs"
	"reflect"
	"strings"
	"testing"
	"testing/fstest"

	"private-messenger/server/migrations"
)

// The rollback rule, enforced (docs/operations.md, "The rollback rule"): a
// binary refuses to start on a database that records a contract migration it
// does not carry, and changes nothing when it refuses. A newer schema whose
// extra migrations are all additive still starts
// (TestOlderBinaryMigrateIsANoOpOnANewerSchema).
//
// These tests use only Migrate, SQL and error text, so they also build
// against a binary without the check and fail there because it starts.

// withExtra returns every embedded migration plus the given extra files: a
// newer release's migration set.
func withExtra(t *testing.T, extra map[string]string) fstest.MapFS {
	t.Helper()
	all, _ := migrationsUpTo(t, "9999")
	out := fstest.MapFS{}
	for name, file := range all.(fstest.MapFS) {
		out[name] = file
	}
	for name, sqlText := range extra {
		out[name] = &fstest.MapFile{Data: []byte(sqlText)}
	}
	return out
}

const (
	futureContract    = "9991_test_contract.sql"
	futureAdditive    = "9992_test_additive.sql"
	futureContractSQL = `-- A later release rebuilds a table an older binary reads.
-- rollback: contract
CREATE TABLE future_contract_probe (id TEXT PRIMARY KEY);
`
	futureAdditiveSQL = `-- A later release adds a table an older binary ignores.
-- rollback: additive
CREATE TABLE future_additive_probe (id TEXT PRIMARY KEY);
`
)

// currentContractSteps are the contract steps among the embedded migrations
// (docs/operations.md, "The rollback rule").
var currentContractSteps = []string{
	"0092_l2_device_list_frank_keys.sql",
	"0094_hash_invite_codes.sql",
	"0097_service_accounts.sql",
	"0098_d145_pq_key_sizes.sql",
	"0099_d145_mls_handshake_size.sql",
	"0100_l1_retired_lists.sql",
}

func contractStepRows(t *testing.T, ctx context.Context, store *Store) []string {
	t.Helper()
	rows, err := store.db.QueryContext(ctx, `SELECT version FROM schema_contract_steps ORDER BY version`)
	if err != nil {
		t.Fatalf("read schema_contract_steps: %v", err)
	}
	defer rows.Close()
	var out []string
	for rows.Next() {
		var version string
		if err := rows.Scan(&version); err != nil {
			t.Fatal(err)
		}
		out = append(out, version)
	}
	if err := rows.Err(); err != nil {
		t.Fatal(err)
	}
	return out
}

func requireRefusal(t *testing.T, err error, naming string) {
	t.Helper()
	if err == nil {
		t.Fatalf("an older binary started on a database past contract migration %s, which it does not carry", naming)
	}
	for _, want := range []string{naming, "does not carry", `"The rollback rule"`} {
		if !strings.Contains(err.Error(), want) {
			t.Fatalf("refusal %q does not say %q", err, want)
		}
	}
}

// The case the gate exists for: release N+1 adds a contract migration, the
// operator reverts to release N, and N must not start.
func TestOlderBinaryRefusesADatabasePastAContractStepItDoesNotCarry(t *testing.T) {
	ctx := context.Background()
	store := openBareStore(t)
	newer := withExtra(t, map[string]string{futureContract: futureContractSQL})
	if err := store.Migrate(ctx, newer); err != nil {
		t.Fatal(err)
	}
	history := appliedMigrationRows(t, ctx, store)
	for i := 0; i < 2; i++ {
		requireRefusal(t, store.Migrate(ctx, migrations.FS), futureContract)
	}
	if after := appliedMigrationRows(t, ctx, store); !reflect.DeepEqual(history, after) {
		t.Fatalf("a refused start changed the history:\nbefore %v\nafter  %v", history, after)
	}
	if rows := contractStepRows(t, ctx, store); len(rows) == 0 || rows[len(rows)-1] != futureContract {
		t.Fatalf("contract steps = %v, want the newer one kept", rows)
	}
	// The newer binary itself still starts.
	if err := store.Migrate(ctx, newer); err != nil {
		t.Fatalf("the binary that wrote the database: %v", err)
	}
}

// The same with the real migrations: 0100 is a contract step, so a binary
// that stops at 0099 must not start on a current database.
func TestBinaryWithoutTheNewestContractStepRefusesACurrentDatabase(t *testing.T) {
	ctx := context.Background()
	store := openBareStore(t)
	if err := store.Migrate(ctx, migrations.FS); err != nil {
		t.Fatal(err)
	}
	upTo0099, _ := migrationsUpTo(t, "0099")
	if _, err := fs.Stat(upTo0099, "0100_l1_retired_lists.sql"); err == nil {
		t.Fatal("the older set still holds 0100")
	}
	history := appliedMigrationRows(t, ctx, store)
	requireRefusal(t, store.Migrate(ctx, upTo0099), "0100_l1_retired_lists.sql")
	if after := appliedMigrationRows(t, ctx, store); !reflect.DeepEqual(history, after) {
		t.Fatalf("a refused start changed the history:\nbefore %v\nafter  %v", history, after)
	}
	if after := contractStepRows(t, ctx, store); !reflect.DeepEqual(after, currentContractSteps) {
		t.Fatalf("a refused start changed the marker: %v, want %v", after, currentContractSteps)
	}
}

// Every database migrated before the marker existed already holds the
// contract steps; the first start of a binary with the check records them.
func TestMarkerIsBackfilledForADatabaseMigratedBeforeIt(t *testing.T) {
	ctx := context.Background()
	store := openBareStore(t)
	if err := store.Migrate(ctx, migrations.FS); err != nil {
		t.Fatal(err)
	}
	want := currentContractSteps
	if got := contractStepRows(t, ctx, store); !reflect.DeepEqual(got, want) {
		t.Fatalf("contract steps after a fresh migrate = %v, want %v", got, want)
	}
	// What a database looks like after a release without the marker.
	if _, err := store.db.ExecContext(ctx, `DROP TABLE schema_contract_steps`); err != nil {
		t.Fatal(err)
	}
	upTo0099, _ := migrationsUpTo(t, "0099")
	if err := store.Migrate(ctx, upTo0099); err != nil {
		t.Fatalf("without a marker nothing can refuse yet: %v", err)
	}
	if got := contractStepRows(t, ctx, store); !reflect.DeepEqual(got, want[:len(want)-1]) {
		t.Fatalf("an 0099 binary recorded %v, want only the steps it carries %v", got, want[:len(want)-1])
	}
	if err := store.Migrate(ctx, migrations.FS); err != nil {
		t.Fatal(err)
	}
	if got := contractStepRows(t, ctx, store); !reflect.DeepEqual(got, want) {
		t.Fatalf("contract steps after the backfill = %v, want %v", got, want)
	}
	requireRefusal(t, store.Migrate(ctx, upTo0099), "0100_l1_retired_lists.sql")
}

// Migration numbers can land out of order across branches: a binary that
// carries a later additive migration but not an earlier contract one still
// refuses, because every recorded step must be carried, not just the newest.
func TestEveryRecordedContractStepMustBeCarried(t *testing.T) {
	ctx := context.Background()
	store := openBareStore(t)
	newer := withExtra(t, map[string]string{futureContract: futureContractSQL, futureAdditive: futureAdditiveSQL})
	if err := store.Migrate(ctx, newer); err != nil {
		t.Fatal(err)
	}
	skipped := withExtra(t, map[string]string{futureAdditive: futureAdditiveSQL})
	requireRefusal(t, store.Migrate(ctx, skipped), futureContract)
}

// A contract declaration counts only in the leading comment block, and an
// additive migration is never recorded.
func TestOnlyContractStepsAreRecorded(t *testing.T) {
	ctx := context.Background()
	store := openBareStore(t)
	late := `CREATE TABLE late_probe (id TEXT PRIMARY KEY);
-- rollback: contract
`
	if err := store.Migrate(ctx, fstest.MapFS{
		"0001_a.sql": {Data: []byte(futureAdditiveSQL)},
		"0002_b.sql": {Data: []byte(late)},
	}); err != nil {
		t.Fatal(err)
	}
	if got := contractStepRows(t, ctx, store); len(got) != 0 {
		t.Fatalf("contract steps = %v, want none", got)
	}
}
