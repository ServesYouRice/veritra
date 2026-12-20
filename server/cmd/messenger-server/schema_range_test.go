package main

import (
	"bytes"
	"encoding/json"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"

	"private-messenger/server/migrations"
)

// `messenger-server schema-range` is what release evidence records: one JSON
// line, no database opened and nothing written, even with a data directory
// configured.
func TestSchemaRangePrintsTheBinarysRangeWithoutTouchingData(t *testing.T) {
	dir := filepath.Join(t.TempDir(), "data")
	t.Setenv("PRIVATE_MESSENGER_DATA_DIR", dir)
	var stdout, stderr bytes.Buffer
	if err := run([]string{"schema-range"}, &stdout, &stderr); err != nil {
		t.Fatalf("schema-range: %v (stderr %q)", err, stderr.String())
	}
	if lines := strings.Count(stdout.String(), "\n"); lines != 1 {
		t.Fatalf("schema-range printed %d lines: %q", lines, stdout.String())
	}
	var got migrations.SchemaRange
	if err := json.Unmarshal(stdout.Bytes(), &got); err != nil {
		t.Fatalf("schema-range output is not JSON: %v: %q", err, stdout.String())
	}
	want, err := migrations.Range(migrations.FS)
	if err != nil {
		t.Fatal(err)
	}
	if !reflect.DeepEqual(got, want) || got.Format != "veritra-schema-range/1" || got.LatestMigration == "" || got.OldestCompatibleMigration == "" {
		t.Fatalf("schema-range = %+v, want %+v", got, want)
	}
	if _, err := os.Stat(dir); !os.IsNotExist(err) {
		t.Fatalf("schema-range touched the data directory: %v", err)
	}
}
