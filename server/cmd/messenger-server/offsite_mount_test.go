package main

import (
	"bytes"
	"context"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"private-messenger/server/internal/backupstatus"
	"private-messenger/server/internal/config"
)

// mountedOffsite is a directory that stands for mounted off-host storage: it
// carries the marker file, and the test treats it as another file system.
func mountedOffsite(t *testing.T) string {
	t.Helper()
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, offsiteMarkerName), nil, 0o600); err != nil {
		t.Fatal(err)
	}
	previous := sameFileSystem
	sameFileSystem = func(a, b string) (bool, error) {
		if a == dir || b == dir {
			return false, nil
		}
		return previous(a, b)
	}
	t.Cleanup(func() { sameFileSystem = previous })
	return dir
}

// offsiteEntries lists what a run left at the off-host directory, without
// the marker.
func offsiteEntries(t *testing.T, dir string) []string {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, entry := range entries {
		if entry.Name() != offsiteMarkerName {
			names = append(names, entry.Name())
		}
	}
	return names
}

// An off-host copy that would land on the server's own disk is refused
// before anything is copied or pruned, and the run says so instead of
// reporting success; the local backup of the same run still counts (C13).
func TestScheduledBackupRefusesAnOffsiteDirectoryThatIsNotAMount(t *testing.T) {
	marked := func(t *testing.T) string {
		dir := t.TempDir()
		if err := os.WriteFile(filepath.Join(dir, offsiteMarkerName), nil, 0o600); err != nil {
			t.Fatal(err)
		}
		return dir
	}
	for name, tc := range map[string]struct {
		dir  func(t *testing.T) string
		want string
	}{
		// The mount point itself is gone: it must not be created.
		"absent": {func(t *testing.T) string { return filepath.Join(t.TempDir(), "not-mounted") }, "is not there"},
		// The storage is not mounted, so the empty mount point shows through.
		"unmounted": {func(t *testing.T) string { return t.TempDir() }, offsiteMarkerName},
		// A plain folder next to the data, marker or not.
		"same disk": {marked, "same file system"},
	} {
		t.Run(name, func(t *testing.T) {
			if name == "same disk" && runtime.GOOS == "windows" {
				t.Skip("file systems are not compared on Windows; the marker decides there")
			}
			source := seedInstance(t, "live")
			clock := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
			offsite := tc.dir(t)
			options := scheduledBackupOptions{
				LocalDir: filepath.Join(source.DataDir, "backups"), OffsiteDir: offsite, Keep: 1,
				Now: func() time.Time { return clock },
			}
			// An older copy there must survive a refused run.
			older := filepath.Join(offsite, "veritra-20200101T000000Z")
			if _, err := os.Stat(offsite); err == nil {
				if err := os.Rename(makeBackup(t, source), older); err != nil {
					t.Fatal(err)
				}
			}
			var output bytes.Buffer
			err := scheduledBackup(context.Background(), source, options, &output)
			if err == nil || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("err=%v output=%q", err, output.String())
			}
			if _, statErr := os.Stat(offsite); name == "absent" && !os.IsNotExist(statErr) {
				t.Fatalf("the missing mount point was created: %v", statErr)
			}
			if name != "absent" {
				if left := offsiteEntries(t, offsite); len(left) != 1 || left[0] != filepath.Base(older) {
					t.Fatalf("off-host directory holds %v", left)
				}
			}
			status, _ := backupstatus.Read(source.DataDir)
			if status.LastSuccessAt != nil || status.LastOffsiteSuccessAt != nil || status.LastFailureStep != backupstatus.StepOffsite {
				t.Fatalf("status=%#v", status)
			}
			if status.LastLocalSuccessAt == nil || !status.LastLocalSuccessAt.Equal(clock) || !status.OffsiteConfigured {
				t.Fatalf("the verified local backup is not recorded: %#v", status)
			}
		})
	}
}

func TestScheduledBackupRecordsLocalAndOffsiteSeparately(t *testing.T) {
	source := seedInstance(t, "live")
	clock := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), Keep: 2,
		Now: func() time.Time { return clock },
	}
	var output bytes.Buffer
	if err := scheduledBackup(context.Background(), source, options, &output); err != nil {
		t.Fatal(err)
	}
	status, _ := backupstatus.Read(source.DataDir)
	if status.LastLocalSuccessAt == nil || status.OffsiteConfigured || status.LastOffsiteSuccessAt != nil {
		t.Fatalf("local-only run: %#v", status)
	}
	if !strings.Contains(output.String(), "off-host copy: NONE") {
		t.Fatalf("a local-only run does not say that the copy stays on this host: %q", output.String())
	}

	options.OffsiteDir = mountedOffsite(t)
	clock = clock.Add(time.Hour)
	output.Reset()
	if err := scheduledBackup(context.Background(), source, options, &output); err != nil {
		t.Fatal(err)
	}
	status, _ = backupstatus.Read(source.DataDir)
	if !status.OffsiteConfigured || status.LastOffsiteSuccessAt == nil || !status.LastOffsiteSuccessAt.Equal(clock) || status.LastOffsiteDrillAt != nil {
		t.Fatalf("run with an off-host copy: %#v", status)
	}
	if !strings.Contains(output.String(), "off-host copy: verified") {
		t.Fatalf("output=%q", output.String())
	}

	// Losing the mount later keeps the last off-host success as it was.
	if err := os.Remove(filepath.Join(options.OffsiteDir, offsiteMarkerName)); err != nil {
		t.Fatal(err)
	}
	copied := clock
	clock = clock.Add(time.Hour)
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err == nil {
		t.Fatal("the run passed without its off-host mount")
	}
	status, _ = backupstatus.Read(source.DataDir)
	if !status.LastLocalSuccessAt.Equal(clock) || !status.LastOffsiteSuccessAt.Equal(copied) {
		t.Fatalf("status after the mount went away: %#v", status)
	}
}

// A drill of an off-host copy is recorded as one, and it restores on a host
// that has nothing but that copy.
func TestVerifyBackupRecordsAnOffsiteDrill(t *testing.T) {
	source := seedInstance(t, "live")
	clock := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
	offsite := mountedOffsite(t)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), OffsiteDir: offsite, Keep: 2,
		Now: func() time.Time { return clock },
	}
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR", offsite)
	local := filepath.Join(options.LocalDir, backupName(clock))
	if err := run([]string{"verify-backup", "-data-dir", source.DataDir, local}, &bytes.Buffer{}, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	if status, _ := backupstatus.Read(source.DataDir); status.LastOffsiteDrillAt != nil {
		t.Fatalf("a drill of the local copy counts as an off-host one: %#v", status)
	}
	remote := filepath.Join(offsite, backupName(clock))
	if err := run([]string{"verify-backup", "-data-dir", source.DataDir, remote}, &bytes.Buffer{}, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	status, _ := backupstatus.Read(source.DataDir)
	if status.LastOffsiteDrillAt == nil || !status.LastOffsiteDrillPassed || status.LastDrillAt == nil {
		t.Fatalf("off-host drill not recorded: %#v", status)
	}

	// The host is lost; only the off-host copy is left.
	if err := os.RemoveAll(source.DataDir); err != nil {
		t.Fatal(err)
	}
	clean := commandConfig(t.TempDir())
	if err := restore(clean, []string{remote}, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	expectLive(t, clean, "live")
	if err := doctor(context.Background(), clean, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
}

// An off-host directory that cannot be written fails the run and leaves
// nothing behind there.
func TestScheduledBackupReportsAnUnwritableOffsiteDirectory(t *testing.T) {
	if runtime.GOOS == "windows" || os.Geteuid() == 0 {
		t.Skip("needs a directory mode that stops this user from writing")
	}
	source := seedInstance(t, "live")
	offsite := mountedOffsite(t)
	if err := os.Chmod(offsite, 0o500); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.Chmod(offsite, 0o700) })
	options := scheduledBackupOptions{LocalDir: filepath.Join(source.DataDir, "backups"), OffsiteDir: offsite, Keep: 1, Now: time.Now}
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err == nil {
		t.Fatal("the run passed with an off-host directory it cannot write")
	}
	status, _ := backupstatus.Read(source.DataDir)
	if status.LastOffsiteSuccessAt != nil || status.LastLocalSuccessAt == nil || status.LastFailureStep != backupstatus.StepOffsite {
		t.Fatalf("status=%#v", status)
	}
	if left := offsiteEntries(t, offsite); len(left) != 0 {
		t.Fatalf("off-host directory holds %v", left)
	}
}

// doctor reports the three results apart, so an operator without Prometheus
// sees whether the host can be lost.
func TestDoctorReportsBackupsByPlace(t *testing.T) {
	live := seedInstance(t, "live")
	report := func(cfg config.Config) string {
		var output bytes.Buffer
		if err := doctor(context.Background(), cfg, &output); err != nil {
			t.Fatal(err)
		}
		return output.String()
	}
	if got := report(live); !strings.Contains(got, "backups: none recorded") {
		t.Fatalf("doctor output=%q", got)
	}
	at := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
	if err := backupstatus.RecordLocalSuccess(live.DataDir, true, at); err != nil {
		t.Fatal(err)
	}
	got := report(live)
	for _, want := range []string{
		"last verified local backup: 2026-12-20T03:15:00Z",
		"last verified off-host copy: never",
		"last restore test of an off-host copy: never",
	} {
		if !strings.Contains(got, want) {
			t.Fatalf("doctor output=%q lacks %q", got, want)
		}
	}
}

// With no off-host copy set up, the status says once that the backups share
// this host's fate. The run still counts as a success, and both commands still
// end without an error: a timer or a monitor that watches them sees no change.
func TestDoctorWarnsWithoutAnOffsiteCopy(t *testing.T) {
	const warning = "warning: no off-host copy is set up"
	live := seedInstance(t, "live")
	warnings := func() int {
		t.Helper()
		var output bytes.Buffer
		if err := doctor(context.Background(), live, &output); err != nil {
			t.Fatal(err)
		}
		return strings.Count(output.String(), warning)
	}
	clock := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(live.DataDir, "backups"), Keep: 2,
		Now: func() time.Time { return clock },
	}
	run := func() {
		t.Helper()
		clock = clock.Add(time.Hour)
		if err := scheduledBackup(context.Background(), live, options, &bytes.Buffer{}); err != nil {
			t.Fatal(err)
		}
		status, _ := backupstatus.Read(live.DataDir)
		if status.LastSuccessAt == nil || !status.LastSuccessAt.Equal(clock) || status.ConsecutiveFailures != 0 {
			t.Fatalf("the run does not count as done: %#v", status)
		}
	}
	if got := warnings(); got != 0 {
		t.Fatalf("before any backup: %d warnings", got)
	}
	run()
	if got := warnings(); got != 1 {
		t.Fatalf("after a local-only backup: %d warnings, want 1", got)
	}
	options.OffsiteDir = mountedOffsite(t)
	run()
	if got := warnings(); got != 0 {
		t.Fatalf("with an off-host copy: %d warnings", got)
	}
	// Off on purpose is no copy either; the last one only gets older.
	options.OffsiteDir, options.OffsiteOff = "", true
	run()
	if got := warnings(); got != 1 {
		t.Fatalf("with the off-host copy turned off: %d warnings, want 1", got)
	}
}

// A status file from before the places were recorded apart does not say
// whether an off-host copy is set up, so nothing is claimed about it.
func TestDoctorDoesNotGuessAboutTheOffsiteCopy(t *testing.T) {
	live := seedInstance(t, "live")
	if err := backupstatus.RecordSuccess(live.DataDir, time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)); err != nil {
		t.Fatal(err)
	}
	var output bytes.Buffer
	if err := doctor(context.Background(), live, &output); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(output.String(), "no off-host copy is set up") {
		t.Fatalf("doctor output=%q", output.String())
	}
}

// Once a copy reached the off-host storage, a run without the off-host
// directory (a cron entry or a manual run missing the variable) is a failure,
// not a quiet local-only success that switches the off-host alert off
// (second review A2). Only PRIVATE_MESSENGER_BACKUP_OFFSITE=off turns it off.
func TestScheduledBackupWithoutItsOffsiteDirectoryKeepsTheAlertOn(t *testing.T) {
	source := seedInstance(t, "live")
	offsite := mountedOffsite(t)
	clock := time.Date(2026, 12, 20, 3, 15, 0, 0, time.UTC)
	options := scheduledBackupOptions{
		LocalDir: filepath.Join(source.DataDir, "backups"), OffsiteDir: offsite, Keep: 2,
		Now: func() time.Time { return clock },
	}
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	copied := clock

	clock = clock.Add(time.Hour)
	options.OffsiteDir = ""
	var output bytes.Buffer
	err := scheduledBackup(context.Background(), source, options, &output)
	if err == nil || !strings.Contains(err.Error(), "PRIVATE_MESSENGER_BACKUP_OFFSITE=off") {
		t.Fatalf("a run without the off-host directory after an off-host copy: err=%v output=%q", err, output.String())
	}
	status, _ := backupstatus.Read(source.DataDir)
	if !status.OffsiteConfigured || status.ConsecutiveFailures != 1 || status.LastFailureStep != backupstatus.StepOffsite ||
		!status.LastSuccessAt.Equal(copied) || !status.LastOffsiteSuccessAt.Equal(copied) || !status.LastLocalSuccessAt.Equal(clock) {
		t.Fatalf("status=%#v", status)
	}

	// Turned off on purpose: a local-only success, and the alert stops.
	clock = clock.Add(time.Hour)
	options.OffsiteOff = true
	output.Reset()
	if err := scheduledBackup(context.Background(), source, options, &output); err != nil {
		t.Fatal(err)
	}
	status, _ = backupstatus.Read(source.DataDir)
	if status.OffsiteConfigured || !status.LastSuccessAt.Equal(clock) || status.ConsecutiveFailures != 0 {
		t.Fatalf("status after turning the off-host copy off: %#v", status)
	}
	if !strings.Contains(output.String(), "off-host copy: OFF") {
		t.Fatalf("output=%q", output.String())
	}

	// "off" is gone again but the directory is not back: a copy once reached
	// the off-host storage, so this is a lost setting and the alert returns.
	off := clock
	clock = clock.Add(time.Hour)
	options.OffsiteOff = false
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err == nil || !strings.Contains(err.Error(), "PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR is not set") {
		t.Fatalf("a run after the off switch was removed: err=%v", err)
	}
	status, _ = backupstatus.Read(source.DataDir)
	if !status.OffsiteConfigured || status.ConsecutiveFailures != 1 || status.LastFailureStep != backupstatus.StepOffsite ||
		!status.LastSuccessAt.Equal(off) || !status.LastOffsiteSuccessAt.Equal(copied) || !status.LastLocalSuccessAt.Equal(clock) {
		t.Fatalf("status after the off switch was removed: %#v", status)
	}

	// The directory is back too: the copy is made and the failures end.
	clock = clock.Add(time.Hour)
	options.OffsiteDir = offsite
	if err := scheduledBackup(context.Background(), source, options, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	status, _ = backupstatus.Read(source.DataDir)
	if !status.OffsiteConfigured || status.ConsecutiveFailures != 0 || !status.LastOffsiteSuccessAt.Equal(clock) {
		t.Fatalf("status after the off-host directory came back: %#v", status)
	}
}

func TestScheduledBackupOptionsReadTheOffSwitch(t *testing.T) {
	t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR", "")
	t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE", "off")
	options := scheduledBackupOptionsFromEnv(commandConfig(t.TempDir()))
	if !options.OffsiteOff || options.OffsiteErr != nil {
		t.Fatalf("options=%#v", options)
	}
	t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR", "/offsite")
	if options := scheduledBackupOptionsFromEnv(commandConfig(t.TempDir())); options.OffsiteErr == nil || options.OffsiteOff {
		t.Fatalf("an off-host directory together with the off switch was accepted: options=%#v", options)
	}
	t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR", "")
	t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE", "maybe")
	if options := scheduledBackupOptionsFromEnv(commandConfig(t.TempDir())); options.OffsiteErr == nil || options.OffsiteOff {
		t.Fatalf("an unknown off switch value was accepted: options=%#v", options)
	}
}

// A wrong off-host setting costs the off-host copy, never the local backup:
// the run makes and verifies that one, then fails at the off-host step where
// the status and the alerts see it, and touches nothing off-host.
func TestScheduledBackupWithAWrongOffSettingStillBacksUpLocally(t *testing.T) {
	for name, tc := range map[string]struct {
		value   string
		withDir bool
	}{
		"off with the directory still set": {"off", true},
		"capitals":                         {"OFF", false},
		"capitals with the directory set":  {"OFF", true},
		"unknown value":                    {"no", false},
	} {
		t.Run(name, func(t *testing.T) {
			source := seedInstance(t, "live")
			offsite := mountedOffsite(t)
			t.Setenv("PRIVATE_MESSENGER_BACKUP_KEEP", "")
			t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE", tc.value)
			t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR", "")
			if tc.withDir {
				t.Setenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR", offsite)
			}
			var output bytes.Buffer
			err := run([]string{"scheduled-backup", "-data-dir", source.DataDir}, &output, &output)
			if err == nil || !strings.Contains(err.Error(), "PRIVATE_MESSENGER_BACKUP_OFFSITE") {
				t.Fatalf("err=%v output=%q", err, output.String())
			}
			if local := scheduledBackups(t, filepath.Join(source.DataDir, "backups")); len(local) != 1 {
				t.Fatalf("local backups=%v, want the one of this run", local)
			}
			status, _ := backupstatus.Read(source.DataDir)
			if status.LastLocalSuccessAt == nil || !status.LastDrillPassed || status.LastSuccessAt != nil ||
				status.LastFailureStep != backupstatus.StepOffsite || status.ConsecutiveFailures != 1 || status.OffsiteConfigured != tc.withDir {
				t.Fatalf("status=%#v", status)
			}
			if left := offsiteEntries(t, offsite); len(left) != 0 {
				t.Fatalf("off-host directory holds %v", left)
			}
		})
	}
}
