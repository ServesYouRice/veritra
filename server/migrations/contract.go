package migrations

import (
	"bufio"
	"bytes"
	"errors"
	"fmt"
	"io/fs"
	"sort"
	"strings"
)

// Contract steps (docs/operations.md, "The rollback rule"). A contract
// migration rebuilds, drops, renames or rewrites something an earlier binary
// reads, so that binary must not run on a database that has it. Migrate
// records each applied contract step in schema_contract_steps, and a binary
// refuses to start on a database that records one it does not carry.
//
// Migrations up to LastUndeclared are released: their bytes are checksummed
// in every deployed database, so they cannot gain a header line. Their
// contract steps are listed here, and the list never changes. Every later
// migration declares its kind in its leading comment block with exactly one
// of these lines, and TestMigrationsDeclareTheirRollbackKind refuses a file
// without one:
//
//	-- rollback: additive
//	-- rollback: contract
//
// Additive means the migration only adds tables, columns, indexes or
// triggers that an older binary can ignore. Anything else is a contract
// step, and docs/operations.md "The rollback rule" must name it.
const LastUndeclared = "0099"

// legacyContract lists the contract steps among the undeclared migrations.
// Older non-additive migrations (0082, 0084 and others) are left out: every
// binary that checks the marker carries them.
var legacyContract = map[string]bool{
	"0092_l2_device_list_frank_keys.sql": true,
	"0094_hash_invite_codes.sql":         true,
	"0097_service_accounts.sql":          true,
	"0098_d145_pq_key_sizes.sql":         true,
	"0099_d145_mls_handshake_size.sql":   true,
}

const (
	rollbackPrefix   = "-- rollback:"
	rollbackAdditive = "-- rollback: additive"
	rollbackContract = "-- rollback: contract"
)

// IsContract reports whether the migration file name with contents sqlBytes
// is a contract step: listed above, or declared in its header.
func IsContract(name string, sqlBytes []byte) bool {
	if legacyContract[name] {
		return true
	}
	declared, _ := RollbackDeclaration(sqlBytes)
	return declared == rollbackContract
}

// RollbackDeclaration returns the "-- rollback:" lines of the leading
// comment block (blank lines and "--" lines before the first statement),
// trimmed. The first one is returned on its own; all of them are returned
// for the declaration test.
func RollbackDeclaration(sqlBytes []byte) (string, []string) {
	var found []string
	scanner := bufio.NewScanner(bytes.NewReader(sqlBytes))
	scanner.Buffer(make([]byte, 0, 4096), 1<<20)
	for scanner.Scan() {
		line := strings.TrimSpace(scanner.Text())
		if line == "" {
			continue
		}
		if !strings.HasPrefix(line, "--") {
			break
		}
		if strings.HasPrefix(line, rollbackPrefix) {
			found = append(found, line)
		}
	}
	if len(found) == 0 {
		return "", nil
	}
	return found[0], found
}

// SchemaRange is what a release records about its schema
// (`messenger-server schema-range`). LatestMigration is the newest migration
// the binary carries. ContractMigrations are the contract steps it carries,
// and a database it has migrated records all of them. OldestCompatibleMigration
// is the newest of those (empty when there are none), as a one-line summary.
//
// The rule, exactly as the start-up check applies it: rolling back from
// release N to release M by swapping the binary alone is safe only when every
// name in N's ContractMigrations is also in M's. Comparing numbers is not
// enough when migrations merged out of number order. A release without a
// recorded range (any release built before this check) is unknown: treat it
// as unsafe. Otherwise roll forward, or restore the backup taken before the
// upgrade together with the binary that wrote it.
type SchemaRange struct {
	Format                    string   `json:"format"`
	LatestMigration           string   `json:"latest_migration"`
	OldestCompatibleMigration string   `json:"oldest_compatible_migration"`
	ContractMigrations        []string `json:"contract_migrations"`
}

// SchemaRangeFormat names the layout of SchemaRange for release records.
const SchemaRangeFormat = "veritra-schema-range/1"

// Range computes the SchemaRange of the migrations in fsys, in name order.
func Range(fsys fs.FS) (SchemaRange, error) {
	entries, err := fs.ReadDir(fsys, ".")
	if err != nil {
		return SchemaRange{}, err
	}
	out := SchemaRange{Format: SchemaRangeFormat, ContractMigrations: []string{}}
	var names []string
	for _, entry := range entries {
		if !entry.IsDir() && strings.HasSuffix(entry.Name(), ".sql") {
			names = append(names, entry.Name())
		}
	}
	if len(names) == 0 {
		return SchemaRange{}, errors.New("no migrations")
	}
	sort.Strings(names)
	for _, name := range names {
		sqlBytes, err := fs.ReadFile(fsys, name)
		if err != nil {
			return SchemaRange{}, fmt.Errorf("read migration %s: %w", name, err)
		}
		if IsContract(name, sqlBytes) {
			out.ContractMigrations = append(out.ContractMigrations, name)
			out.OldestCompatibleMigration = name
		}
	}
	out.LatestMigration = names[len(names)-1]
	return out, nil
}
