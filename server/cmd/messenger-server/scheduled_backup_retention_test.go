package main

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"syscall"
	"testing"
	"time"

	"private-messenger/server/internal/backupstatus"
)

// scheduledBackups lists the directories pruneBackups counts toward Keep.
func scheduledBackups(t *testing.T, dir string) []string {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, entry := range entries {
		name := entry.Name()
		if !entry.IsDir() || len(name) != len(backupNamePrefix)+len("20060102T150405Z") || name[:len(backupNamePrefix)] != backupNamePrefix {
			continue
		}
		if _, err := readAndValidateBackupManifest(filepath.Join(dir, name)); err == nil {
			names = append(names, name)
		}
	}
	return names
}

func backupName(at time.Time) string {
	return backupNamePrefix + at.UTC().Format("20060102T150405Z")
}

// The default local directory is on the live data volume: an off-host
// outage must not let local backups grow past Keep.
func TestScheduledBackupOffsiteFailureKeepsLocalRetention(t *testing.T) {
	source := seedInstance(t, "live")
	clock := time.Date(2026, 10, 25, 0, 0, 0, 0, time.UTC)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), OffsiteDir: mountedOffsite(t), Keep: 2,
		Now: func() time.Time { return clock },
	}
	withFault(t, "offsite:copy", &os.PathError{Op: "write", Path: "x", Err: syscall.ENOSPC})
	for run := 1; run <= 4; run++ {
		clock = clock.Add(time.Hour)
		if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err == nil {
			t.Fatal("scheduled backup succeeded despite the off-host failure")
		}
		status, _ := backupstatus.Read(source.DataDir)
		if status.LastFailureStep != backupstatus.StepOffsite || status.ConsecutiveFailures != run || status.LastSuccessAt != nil {
			t.Fatalf("run %d status=%#v", run, status)
		}
	}
	local := scheduledBackups(t, options.LocalDir)
	if len(local) > options.Keep || !slices.Contains(local, backupName(clock)) {
		t.Fatalf("local backups after repeated off-host failures: %v (keep %d, newest %s)", local, options.Keep, backupName(clock))
	}
	if entries := offsiteEntries(t, options.OffsiteDir); len(entries) != 0 {
		t.Fatalf("off-host directory changed: %v", entries)
	}
}

// A backup that failed its restore drill must not take the place of a
// verified one under Keep.
func TestScheduledBackupDrillFailureDoesNotCountTowardKeep(t *testing.T) {
	source := seedInstance(t, "live")
	clock := time.Date(2026, 10, 25, 0, 0, 0, 0, time.UTC)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), Keep: 2,
		Now: func() time.Time { return clock },
	}
	var verified []string
	for range 2 {
		clock = clock.Add(time.Hour)
		if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
			t.Fatal(err)
		}
		verified = append(verified, backupName(clock))
	}
	clock = clock.Add(time.Hour)
	failed := backupName(clock)
	withFault(t, "restore:stage-database", &os.PathError{Op: "write", Path: "x", Err: syscall.EIO})
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err == nil {
		t.Fatal("scheduled backup succeeded although its restore drill failed")
	}
	faultHook = func(string) error { return nil }
	if status, _ := backupstatus.Read(source.DataDir); status.LastFailureStep != backupstatus.StepVerify || status.LastDrillPassed {
		t.Fatalf("status=%#v", status)
	}
	if local := scheduledBackups(t, options.LocalDir); !slices.Equal(local, verified) {
		t.Fatalf("local backups after a failed drill: %v, want the verified %v", local, verified)
	}
	if _, err := os.Lstat(filepath.Join(options.LocalDir, failed)); !os.IsNotExist(err) {
		t.Fatalf("the backup that failed its drill is still there: %v", err)
	}
	// The next good run prunes the oldest verified backup, not the failed one.
	clock = clock.Add(time.Hour)
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	if local, want := scheduledBackups(t, options.LocalDir), []string{verified[1], backupName(clock)}; !slices.Equal(local, want) {
		t.Fatalf("local backups=%v want %v", local, want)
	}
}

// A run that cannot record its drill result still keeps LocalDir to Keep.
func TestScheduledBackupStatusFailureKeepsLocalRetention(t *testing.T) {
	source := seedInstance(t, "live")
	clock := time.Date(2026, 10, 25, 0, 0, 0, 0, time.UTC)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), Keep: 1,
		Now: func() time.Time { return clock },
	}
	clock = clock.Add(time.Hour)
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	// The status file cannot be replaced.
	status := filepath.Join(source.DataDir, "backup-status.json")
	if err := os.Remove(status); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll(filepath.Join(status, "blocked"), 0o700); err != nil {
		t.Fatal(err)
	}
	clock = clock.Add(time.Hour)
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err == nil {
		t.Fatal("scheduled backup succeeded although its status could not be recorded")
	}
	if local, want := scheduledBackups(t, options.LocalDir), []string{backupName(clock)}; !slices.Equal(local, want) {
		t.Fatalf("local backups=%v want %v", local, want)
	}
}

// After a clock that ran ahead, the backups it dated are newer by name than
// every later run's. They must not push out this run's own backup, and the
// run must not report success while they are there.
func TestScheduledBackupKeepsItsOwnBackupBesideFutureDatedOnes(t *testing.T) {
	source := seedInstance(t, "live")
	today := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
	clock := today.AddDate(1, 0, 0)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), OffsiteDir: mountedOffsite(t), Keep: 2,
		Now: func() time.Time { return clock },
	}
	var future []string
	for range options.Keep {
		if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
			t.Fatal(err)
		}
		future = append(future, backupName(clock))
		clock = clock.Add(24 * time.Hour)
	}

	// The clock is right again.
	clock = today
	var current []string
	for run := 1; run <= options.Keep+1; run++ {
		var output bytes.Buffer
		err := scheduledBackup(context.Background(), source, options, &output)
		// Each run's own backup is there, the right-dated ones stay within
		// Keep, and the others wait for the operator.
		current = append(current, backupName(clock))
		want := append(slices.Clone(current[max(0, len(current)-options.Keep):]), future...)
		for _, dir := range []string{options.LocalDir, options.OffsiteDir} {
			if got := scheduledBackups(t, dir); !slices.Equal(got, want) {
				t.Errorf("run %d: %s holds %v, want %v", run, dir, got, want)
			}
			if err != nil && !strings.Contains(err.Error(), dir) {
				t.Errorf("run %d: the error does not name %s: %v", run, dir, err)
			}
		}
		if err == nil || !strings.Contains(err.Error(), future[0]) || strings.Contains(output.String(), "verified") {
			t.Fatalf("run %d: err=%v output=%q", run, err, output.String())
		}
		status, _ := backupstatus.Read(source.DataDir)
		if status.LastFailureStep != backupstatus.StepPrune || status.ConsecutiveFailures != run || !status.LastLocalSuccessAt.Equal(clock) || !status.LastOffsiteSuccessAt.Equal(clock) {
			t.Fatalf("run %d: status=%#v", run, status)
		}
		clock = clock.Add(24 * time.Hour)
	}

	// The operator removes them, and the next run is a success again.
	for _, name := range future {
		for _, dir := range []string{options.LocalDir, options.OffsiteDir} {
			if err := os.RemoveAll(filepath.Join(dir, name)); err != nil {
				t.Fatal(err)
			}
		}
	}
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
}

// Another backup that finishes while this run is under way is newer than the
// run's own, but not dated in the future: both stay, and nothing fails.
func TestScheduledBackupKeepsItsOwnBackupBesideAConcurrentOne(t *testing.T) {
	source := seedInstance(t, "live")
	start := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
	clock := start
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), Keep: 1,
		Now: func() time.Time { return clock },
	}
	concurrent := start.Add(10 * time.Minute)
	other := makeBackup(t, source)
	previous := faultHook
	t.Cleanup(func() { faultHook = previous })
	faultHook = func(step string) error {
		if step != "restore:stage-database" {
			return nil
		}
		clock = start.Add(20 * time.Minute)
		return os.Rename(other, filepath.Join(options.LocalDir, backupName(concurrent)))
	}
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	if local, want := scheduledBackups(t, options.LocalDir), []string{backupName(start), backupName(concurrent)}; !slices.Equal(local, want) {
		t.Fatalf("local backups=%v want %v", local, want)
	}
}

// A clock set back while the run is under way dates the run's own backup in
// the future. It is still this run's fresh backup: the run must not tell the
// operator to delete it.
func TestScheduledBackupDoesNotReportItsOwnBackupWhenTheClockIsSetBack(t *testing.T) {
	source := seedInstance(t, "live")
	start := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
	clock := start.Add(-24 * time.Hour)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), Keep: 1,
		Now: func() time.Time { return clock },
	}
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	clock = start
	previous := faultHook
	t.Cleanup(func() { faultHook = previous })
	faultHook = func(step string) error {
		if step == "restore:stage-database" {
			clock = start.Add(-time.Minute)
		}
		return nil
	}
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	if local, want := scheduledBackups(t, options.LocalDir), []string{backupName(start)}; !slices.Equal(local, want) {
		t.Fatalf("local backups=%v want %v", local, want)
	}
}

// A wrong PRIVATE_MESSENGER_BACKUP_KEEP says nothing about how many backups
// may go, so the run removes none in either place. It still makes, verifies
// and copies its own backup, and then fails where the status and the alerts
// see it.
func TestScheduledBackupWithAWrongKeepStillBacksUpAndPrunesNothing(t *testing.T) {
	for name, tc := range map[string]struct {
		value      string
		offsiteOff string
		step       string
		copied     int
	}{
		"zero":                      {"0", "", backupstatus.StepPrune, 1},
		"above the limit":           {"366", "", backupstatus.StepPrune, 1},
		"not a number":              {"seven", "", backupstatus.StepPrune, 1},
		"beside a wrong off switch": {"seven", "off", backupstatus.StepOffsite, 0},
	} {
		t.Run(name, func(t *testing.T) {
			source := seedInstance(t, "live")
			local, offsite := filepath.Join(source.DataDir, "backups"), mountedOffsite(t)
			t.Setenv("PRIVATE_MESSENGER_BACKUP_KEEP", tc.value)
			t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE", tc.offsiteOff)
			t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR", offsite)
			// More than the default, so pruning to that shows as well.
			older := makeBackup(t, source)
			for day := range defaultBackupKeep + 2 {
				for _, dir := range []string{local, offsite} {
					if err := os.CopyFS(filepath.Join(dir, backupName(time.Date(2026, 1, 1+day, 0, 0, 0, 0, time.UTC))), os.DirFS(older)); err != nil {
						t.Fatal(err)
					}
				}
			}
			var output bytes.Buffer
			err := run([]string{"scheduled-backup", "-data-dir", source.DataDir}, &output, &output)
			if err == nil || !strings.Contains(err.Error(), "PRIVATE_MESSENGER_BACKUP_KEEP") || !strings.Contains(err.Error(), `"`+tc.value+`"`) {
				t.Errorf("err=%v output=%q", err, output.String())
			}
			if got, want := len(scheduledBackups(t, local)), defaultBackupKeep+3; got != want {
				t.Errorf("%d local backups, want %d: all older ones and this run's", got, want)
			}
			if got, want := len(scheduledBackups(t, offsite)), defaultBackupKeep+2+tc.copied; got != want {
				t.Errorf("%d off-host backups, want %d", got, want)
			}
			status, _ := backupstatus.Read(source.DataDir)
			if status.LastLocalSuccessAt == nil || !status.LastDrillPassed || (status.LastOffsiteSuccessAt != nil) != (tc.copied == 1) ||
				status.LastSuccessAt != nil || status.LastFailureStep != tc.step || status.ConsecutiveFailures != 1 {
				t.Errorf("status=%#v", status)
			}
		})
	}
}
