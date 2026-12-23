package main

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"private-messenger/server/internal/backupstatus"
	"private-messenger/server/internal/config"
)

// databaseOnly copies only the database out of a complete backup, the way an
// operator who kept just the .db file would have it.
func databaseOnly(t *testing.T, archive string) string {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join(archive, "database.db"))
	if err != nil {
		t.Fatal(err)
	}
	path := filepath.Join(t.TempDir(), "only.db")
	if err := os.WriteFile(path, raw, 0o600); err != nil {
		t.Fatal(err)
	}
	return path
}

// A database whose encrypted files are not in the backup is not a verified
// backup, and it must not turn the restore drill green (C10).
func TestVerifyBackupRefusesADatabaseWithoutItsBlobs(t *testing.T) {
	live := seedInstance(t, "live")
	archive := makeBackup(t, live)
	if err := verifyBackup(context.Background(), live, []string{archive}, &bytes.Buffer{}); err != nil {
		t.Fatalf("a complete backup failed: %v", err)
	}
	var output bytes.Buffer
	err := run([]string{"verify-backup", "-data-dir", live.DataDir, databaseOnly(t, archive)}, &output, &output)
	if err == nil || !strings.Contains(err.Error(), "1 of 1 referenced encrypted files") {
		t.Fatalf("database-only backup: err=%v output=%q", err, output.String())
	}
	if strings.Contains(output.String(), "backup verified") {
		t.Fatalf("database-only backup reported as verified: %q", output.String())
	}
	status, ok := backupstatus.Read(live.DataDir)
	if !ok || status.LastDrillAt == nil || status.LastDrillPassed {
		t.Fatalf("a partial backup left a passing drill: %#v", status)
	}
	expectNoStaging(t, live.DataDir)
}

// A raw database that references no encrypted file is complete.
func TestVerifyBackupAcceptsADatabaseWithNothingMissing(t *testing.T) {
	source := commandConfig(t.TempDir())
	if err := migrate(context.Background(), source, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	raw := databaseOnly(t, makeBackup(t, source))
	if err := verifyBackup(context.Background(), config.Config{DataDir: t.TempDir()}, []string{raw}, &bytes.Buffer{}); err != nil {
		t.Fatalf("a database without references failed: %v", err)
	}
}

// The legacy database-only restore stays available, but it says first that
// the result is partial, and doctor does not call such an instance healthy.
func TestDatabaseOnlyRestoreReportsAPartialResult(t *testing.T) {
	raw := databaseOnly(t, makeBackup(t, seedInstance(t, "backup")))
	target := commandConfig(t.TempDir())
	var output bytes.Buffer
	if err := restore(target, []string{raw}, &output); err != nil {
		t.Fatal(err)
	}
	if !strings.HasPrefix(output.String(), "PARTIAL RESTORE: 1 of 1 referenced encrypted files are missing") {
		t.Fatalf("output=%q", output.String())
	}
	var report bytes.Buffer
	err := doctor(context.Background(), target, &report)
	if err == nil || !strings.Contains(err.Error(), "1 of 1 referenced encrypted files") || strings.Contains(report.String(), "storage: ok") {
		t.Fatalf("doctor err=%v report=%q", err, report.String())
	}
}

// A truncated file is as lost as a missing one.
func TestDoctorReportsATruncatedBlob(t *testing.T) {
	live := seedInstance(t, "live")
	if err := doctor(context.Background(), live, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	if err := os.Truncate(filepath.Join(live.StoragePath, "blob_1"), 3); err != nil {
		t.Fatal(err)
	}
	if err := doctor(context.Background(), live, &bytes.Buffer{}); err == nil {
		t.Fatal("doctor passed an instance with a truncated encrypted file")
	}
}
