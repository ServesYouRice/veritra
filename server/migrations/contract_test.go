package migrations

import (
	"io/fs"
	"os"
	"reflect"
	"regexp"
	"sort"
	"strings"
	"testing"
	"testing/fstest"
)

func embeddedNames(t *testing.T) []string {
	t.Helper()
	entries, err := fs.ReadDir(FS, ".")
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, entry := range entries {
		if strings.HasSuffix(entry.Name(), ".sql") {
			names = append(names, entry.Name())
		}
	}
	sort.Strings(names)
	return names
}

// Every migration after LastUndeclared says whether an older binary may run
// on a database that has it. A missing line would let a contract step slip
// past the start-up check, so it is refused here, not defaulted.
func TestMigrationsDeclareTheirRollbackKind(t *testing.T) {
	for _, name := range embeddedNames(t) {
		sqlBytes, err := fs.ReadFile(FS, name)
		if err != nil {
			t.Fatal(err)
		}
		_, lines := RollbackDeclaration(sqlBytes)
		if name[:4] <= LastUndeclared {
			if len(lines) != 0 {
				t.Errorf("%s is released and checksummed; its kind belongs in legacyContract, not in a header line %q", name, lines)
			}
			continue
		}
		if len(lines) != 1 || (lines[0] != rollbackAdditive && lines[0] != rollbackContract) {
			t.Errorf("%s must declare its kind in its leading comment block with exactly one line, %q or %q (server/migrations/contract.go); it has %q",
				name, rollbackAdditive, rollbackContract, lines)
		}
	}
}

func TestLegacyContractStepsAreReleasedMigrations(t *testing.T) {
	names := map[string]bool{}
	for _, name := range embeddedNames(t) {
		names[name] = true
	}
	for name := range legacyContract {
		if !names[name] {
			t.Errorf("legacyContract names %s, which is not a migration", name)
		}
		if name[:4] > LastUndeclared {
			t.Errorf("legacyContract names %s, after %s: declare it in its header instead", name, LastUndeclared)
		}
	}
	// A released migration whose own header calls it a contract step is listed.
	for name := range names {
		sqlBytes, err := fs.ReadFile(FS, name)
		if err != nil {
			t.Fatal(err)
		}
		if name[:4] <= LastUndeclared && strings.Contains(string(sqlBytes), "contract step") && !legacyContract[name] {
			t.Errorf("%s calls itself a contract step but legacyContract does not list it", name)
		}
	}
}

// docs/operations.md "The rollback rule" names exactly the contract steps
// the server enforces, so operators and the check agree.
func TestRollbackRuleNamesEveryContractStep(t *testing.T) {
	raw, err := os.ReadFile("../../docs/operations.md")
	if err != nil {
		t.Fatal(err)
	}
	doc := strings.ReplaceAll(string(raw), "\r\n", "\n")
	start := strings.Index(doc, "**The rollback rule.**")
	if start < 0 {
		t.Fatal(`docs/operations.md has no "**The rollback rule.**" paragraph`)
	}
	paragraph := doc[start:]
	if end := strings.Index(paragraph, "\n\n"); end >= 0 {
		paragraph = paragraph[:end]
	}
	documented := map[string]bool{}
	for _, number := range regexp.MustCompile(`\b\d{4}\b`).FindAllString(paragraph, -1) {
		documented[number] = true
	}
	schema, err := Range(FS)
	if err != nil {
		t.Fatal(err)
	}
	enforced := map[string]bool{}
	for _, name := range schema.ContractMigrations {
		enforced[name[:4]] = true
	}
	if !reflect.DeepEqual(documented, enforced) {
		t.Fatalf("\"The rollback rule\" names migrations %v; the server enforces contract steps %v. Keep them the same: list a new contract step in that paragraph, and no other migration numbers",
			sortedKeys(documented), sortedKeys(enforced))
	}
}

func sortedKeys(set map[string]bool) []string {
	out := make([]string, 0, len(set))
	for key := range set {
		out = append(out, key)
	}
	sort.Strings(out)
	return out
}

func TestRangeOfTheEmbeddedMigrations(t *testing.T) {
	names := embeddedNames(t)
	schema, err := Range(FS)
	if err != nil {
		t.Fatal(err)
	}
	if schema.Format != SchemaRangeFormat || schema.LatestMigration != names[len(names)-1] {
		t.Fatalf("range = %+v, want latest %s", schema, names[len(names)-1])
	}
	if len(schema.ContractMigrations) == 0 || schema.OldestCompatibleMigration != schema.ContractMigrations[len(schema.ContractMigrations)-1] {
		t.Fatalf("oldest compatible %q is not the newest contract step of %v", schema.OldestCompatibleMigration, schema.ContractMigrations)
	}
}

func TestRangeFollowsHeaderDeclarations(t *testing.T) {
	schema, err := Range(fstest.MapFS{
		"0100_a.sql": {Data: []byte("-- one\n-- rollback: contract\nCREATE TABLE a (id TEXT);\n")},
		"0101_b.sql": {Data: []byte("\n-- rollback: additive\nCREATE TABLE b (id TEXT);\n")},
		"0102_c.sql": {Data: []byte("CREATE TABLE c (id TEXT);\n-- rollback: contract\n")},
	})
	if err != nil {
		t.Fatal(err)
	}
	want := SchemaRange{Format: SchemaRangeFormat, LatestMigration: "0102_c.sql", OldestCompatibleMigration: "0100_a.sql", ContractMigrations: []string{"0100_a.sql"}}
	if !reflect.DeepEqual(schema, want) {
		t.Fatalf("range = %+v, want %+v", schema, want)
	}
	if _, err := Range(fstest.MapFS{}); err == nil {
		t.Fatal("an empty migration set has a range")
	}
}
