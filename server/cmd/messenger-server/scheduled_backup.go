package main

// Scheduled backups (card I45, T45B). One run takes a backup, proves it with
// a disposable restore drill, copies it to the off-host directory, verifies
// the copy, and prunes old local backups. Only a run that passes all of that
// counts as a success in the status file the server reports from, which also
// records the local backup and the off-host copy apart.
//
// The off-host destination is a directory that the host mounts (NFS or SMB),
// so no storage credential passes through this process, its environment or its
// logs. A mount that is missing looks like an ordinary folder on the server's
// own disk, so requireOffsiteMount checks it before anything is copied or
// pruned there. The copy is verified by reading it back, which proves nothing
// on a mount that answers from a write cache on this host, as an rclone mount
// can: docs/operations.md sends object storage through a separate copy.

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"private-messenger/server/internal/backupstatus"
	"private-messenger/server/internal/config"
)

const (
	backupNamePrefix  = "veritra-"
	defaultBackupKeep = 7
	// offsiteMarkerName is the empty file the operator creates once on the
	// off-host storage. It is absent while that storage is not mounted.
	offsiteMarkerName = "veritra-off-host"
)

// sameFileSystem is a variable so tests, which have one disk, can stand in
// for mounted storage.
var sameFileSystem = onSameFileSystem

// requireOffsiteMount reports why dir is not the mounted off-host storage:
// it is absent, it lacks the operator's marker, or it is on the disk that
// holds the live data, so losing that disk would lose the copy as well.
func requireOffsiteMount(cfg config.Config, dir string) error {
	info, err := os.Stat(dir)
	if os.IsNotExist(err) {
		return errors.New("the off-host directory is not there; is its storage mounted?")
	}
	if err != nil {
		return err
	}
	if !info.IsDir() {
		return errors.New("the off-host path is not a directory")
	}
	marker, err := os.Lstat(filepath.Join(dir, offsiteMarkerName))
	if os.IsNotExist(err) || (err == nil && !marker.Mode().IsRegular()) {
		return fmt.Errorf("the off-host directory has no %s file, so its storage does not look mounted; on the mounted storage, create that empty file once", offsiteMarkerName)
	}
	if err != nil {
		return err
	}
	for _, live := range []string{cfg.DataDir, filepath.Dir(cfg.DatabasePath), cfg.StoragePath} {
		same, err := sameFileSystem(dir, live)
		if err != nil {
			return err
		}
		if same {
			return errors.New("the off-host directory is on the same file system as the live data, so it would be lost with this host; mount separate storage there")
		}
	}
	return nil
}

type scheduledBackupOptions struct {
	LocalDir   string
	OffsiteDir string
	// OffsiteOff says the operator turned the off-host copy off on purpose
	// (PRIVATE_MESSENGER_BACKUP_OFFSITE=off). Without it, a run with no
	// off-host directory after an off-host copy once succeeded fails.
	OffsiteOff bool
	// OffsiteErr is a wrong off-host setting. It costs the run its off-host
	// step, never the local backup that comes first.
	OffsiteErr error
	Keep       int
	// KeepErr is a wrong keep count. The run still backs up and copies
	// off-host, prunes nothing in either place, and fails at the prune step.
	KeepErr error
	Now     func() time.Time
}

// scheduledBackupOptionsFromEnv reads the job's settings. A wrong one is kept
// in the options for the step it belongs to, so that no setting can stop the
// run before its local backup.
func scheduledBackupOptionsFromEnv(cfg config.Config) scheduledBackupOptions {
	options := scheduledBackupOptions{
		LocalDir:   filepath.Join(cfg.DataDir, "backups"),
		OffsiteDir: strings.TrimSpace(os.Getenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR")),
		Keep:       defaultBackupKeep,
		Now:        time.Now,
	}
	switch value := strings.TrimSpace(os.Getenv("PRIVATE_MESSENGER_BACKUP_OFFSITE")); value {
	case "":
	case "off":
		if options.OffsiteDir != "" {
			options.OffsiteErr = errors.New("PRIVATE_MESSENGER_BACKUP_OFFSITE=off and PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR are both set; choose one")
		} else {
			options.OffsiteOff = true
		}
	default:
		options.OffsiteErr = errors.New("PRIVATE_MESSENGER_BACKUP_OFFSITE takes only the value off, in lower case")
	}
	if value := strings.TrimSpace(os.Getenv("PRIVATE_MESSENGER_BACKUP_KEEP")); value != "" {
		keep, err := strconv.Atoi(value)
		if err != nil || keep < 1 || keep > 365 {
			options.KeepErr = fmt.Errorf("PRIVATE_MESSENGER_BACKUP_KEEP is %q; it must be between 1 and 365, and no older backup is removed until it is", value)
		} else {
			options.Keep = keep
		}
	}
	return options
}

func scheduledBackup(ctx context.Context, cfg config.Config, options scheduledBackupOptions, stdout io.Writer) error {
	fail := func(step string, err error) error {
		if recordErr := backupstatus.RecordFailure(cfg.DataDir, step, options.Now()); recordErr != nil {
			err = errors.Join(err, recordErr)
		}
		return fmt.Errorf("scheduled backup failed at %s: %w", step, err)
	}
	name := backupNamePrefix + options.Now().UTC().Format("20060102T150405Z")
	local := filepath.Join(options.LocalDir, name)
	if err := backup(ctx, cfg, []string{local}, io.Discard); err != nil {
		return fail(backupstatus.StepBackup, err)
	}
	// From here this run has added a local backup, and LocalDir defaults to
	// the live data volume: every failure still prunes it to Keep, unless
	// Keep itself is wrong. The failure keeps its own step; a prune error is
	// joined to it. The off-host directory is left alone when the copy there
	// failed.
	failAfterBackup := func(step string, err error) error {
		pruneErr := options.KeepErr
		if pruneErr == nil {
			pruneErr = pruneBackups(options.LocalDir, options.Keep, name, options.Now())
		}
		if pruneErr != nil {
			err = errors.Join(err, fmt.Errorf("prune local backups: %w", pruneErr))
		}
		return fail(step, err)
	}
	drillErr := verifyBackup(ctx, cfg, []string{local}, io.Discard)
	if drillErr != nil {
		// A backup that failed its restore drill is not counted toward Keep,
		// where it could push out a verified one. backup() refuses an
		// existing destination, so local is this run's own directory.
		if err := os.RemoveAll(local); err != nil {
			drillErr = errors.Join(drillErr, fmt.Errorf("remove the backup that failed its restore drill: %w", err))
		}
	}
	if err := backupstatus.RecordDrill(cfg.DataDir, drillErr == nil, options.Now()); err != nil {
		return failAfterBackup(backupstatus.StepVerify, errors.Join(drillErr, err))
	}
	if drillErr != nil {
		return failAfterBackup(backupstatus.StepVerify, drillErr)
	}
	// Once this job has had an off-host directory, a run without one is a
	// lost setting, not a choice: it fails and keeps the off-host alert on,
	// unless the operator turned the copy off explicitly.
	previous, _ := backupstatus.Read(cfg.DataDir)
	expectOffsite := options.OffsiteDir != "" ||
		(!options.OffsiteOff && (previous.OffsiteConfigured || previous.LastOffsiteSuccessAt != nil))
	if err := backupstatus.RecordLocalSuccess(cfg.DataDir, expectOffsite, options.Now()); err != nil {
		return failAfterBackup(backupstatus.StepVerify, err)
	}
	if options.OffsiteErr != nil {
		return failAfterBackup(backupstatus.StepOffsite, options.OffsiteErr)
	}
	if expectOffsite && options.OffsiteDir == "" {
		return failAfterBackup(backupstatus.StepOffsite, errors.New("earlier runs copied backups off-host, but PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR is not set; set it again, or set PRIVATE_MESSENGER_BACKUP_OFFSITE=off to stop the off-host copy"))
	}
	if options.OffsiteDir != "" {
		if err := requireOffsiteMount(cfg, options.OffsiteDir); err != nil {
			return failAfterBackup(backupstatus.StepOffsite, err)
		}
		if err := copyBackupOffsite(local, filepath.Join(options.OffsiteDir, name)); err != nil {
			return failAfterBackup(backupstatus.StepOffsite, err)
		}
		if err := backupstatus.RecordOffsiteSuccess(cfg.DataDir, options.Now()); err != nil {
			return failAfterBackup(backupstatus.StepOffsite, err)
		}
	}
	if options.KeepErr != nil {
		return fail(backupstatus.StepPrune, options.KeepErr)
	}
	// A place that cannot be pruned does not stop the other one, which would
	// otherwise grow with every run until the first is settled.
	pruneErr := pruneBackups(options.LocalDir, options.Keep, name, options.Now())
	if options.OffsiteDir != "" {
		// The storage may have gone away since the copy.
		err := requireOffsiteMount(cfg, options.OffsiteDir)
		if err == nil {
			err = pruneBackups(options.OffsiteDir, options.Keep, name, options.Now())
		}
		pruneErr = errors.Join(pruneErr, err)
	}
	if pruneErr != nil {
		return fail(backupstatus.StepPrune, pruneErr)
	}
	if err := backupstatus.RecordSuccess(cfg.DataDir, options.Now()); err != nil {
		return err
	}
	fmt.Fprintf(stdout, "scheduled backup verified: %s\n", name)
	if options.OffsiteDir != "" {
		fmt.Fprintln(stdout, "off-host copy: verified")
	} else if options.OffsiteOff {
		fmt.Fprintln(stdout, "off-host copy: OFF (PRIVATE_MESSENGER_BACKUP_OFFSITE=off); this backup is lost with this host unless something else copies it")
	} else {
		fmt.Fprintln(stdout, "off-host copy: NONE (PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR is not set); this backup is lost with this host unless something else copies it")
	}
	return nil
}

// recordStandaloneOffsiteDrill records a `verify-backup` result as a drill of
// the off-host copy when path is in the mounted off-host directory.
func recordStandaloneOffsiteDrill(cfg config.Config, path string, passed bool, now time.Time, stderr io.Writer) {
	offsite := strings.TrimSpace(os.Getenv("PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR"))
	if offsite == "" || requireOffsiteMount(cfg, offsite) != nil {
		return
	}
	if _, err := os.Stat(cfg.DatabasePath); err != nil {
		return
	}
	root, rootErr := filepath.EvalSymlinks(offsite)
	target, targetErr := filepath.EvalSymlinks(path)
	if rootErr != nil || targetErr != nil {
		return
	}
	root, rootErr = filepath.Abs(root)
	target, targetErr = filepath.Abs(target)
	if rootErr != nil || targetErr != nil || filepath.Dir(target) != root {
		return
	}
	if err := backupstatus.RecordOffsiteDrill(cfg.DataDir, passed, now); err != nil {
		fmt.Fprintln(stderr, "warning: could not record the off-host restore drill result in backup-status.json")
	}
}

// reportBackups prints what backup-status.json holds, with the local backup,
// the off-host copy and its restore test apart: only the last two say whether
// this host can be lost. It warns when no off-host copy is set up at all.
func reportBackups(cfg config.Config, stdout io.Writer) {
	status, ok := backupstatus.Read(cfg.DataDir)
	if !ok {
		fmt.Fprintln(stdout, "backups: none recorded")
		return
	}
	at := func(when *time.Time) string {
		if when == nil {
			return "never"
		}
		return when.UTC().Format(time.RFC3339)
	}
	fmt.Fprintf(stdout, "last verified local backup: %s\n", at(status.LastLocalSuccessAt))
	fmt.Fprintf(stdout, "last verified off-host copy: %s\n", at(status.LastOffsiteSuccessAt))
	drill := at(status.LastOffsiteDrillAt)
	if status.LastOffsiteDrillAt != nil && !status.LastOffsiteDrillPassed {
		drill += " (FAILED)"
	}
	fmt.Fprintf(stdout, "last restore test of an off-host copy: %s\n", drill)
	// Only a run that recorded its local backup also recorded whether it has an
	// off-host directory. A warning, never an error: the backup itself is done.
	if status.LastLocalSuccessAt != nil && !status.OffsiteConfigured {
		fmt.Fprintln(stdout, "warning: no off-host copy is set up; if this host is lost, its backups are lost with it, unless something else copies them")
	}
}

// recordStandaloneDrill records a `verify-backup` result in the status the
// server reports, but only when the data directory belongs to an instance
// (its database exists), so a drill in scratch space leaves no status file.
// Recording is best effort: the drill's own result decides the exit status.
func recordStandaloneDrill(cfg config.Config, passed bool, now time.Time, stderr io.Writer) {
	if _, err := os.Stat(cfg.DatabasePath); err != nil {
		return
	}
	if err := backupstatus.RecordDrill(cfg.DataDir, passed, now); err != nil {
		fmt.Fprintln(stderr, "warning: could not record the restore drill result in backup-status.json")
	}
}

// copyBackupOffsite copies a verified backup into a staging directory at the
// destination, checks every file against the manifest there, and only then
// publishes it under its final name.
func copyBackupOffsite(source, destination string) error {
	if _, err := os.Lstat(destination); err == nil {
		return errors.New("off-host backup already exists")
	} else if !os.IsNotExist(err) {
		return err
	}
	manifest, err := readAndValidateBackupManifest(source)
	if err != nil {
		return err
	}
	parent := filepath.Dir(destination)
	var need int64
	if info, err := os.Stat(filepath.Join(source, manifest.DatabaseFile)); err == nil {
		need = info.Size()
	}
	for _, blob := range manifest.Blobs {
		need += blob.SizeBytes
	}
	if err := os.MkdirAll(parent, 0o700); err != nil {
		return err
	}
	if err := requireFreeSpace(parent, need); err != nil {
		return err
	}
	stage, err := makeStagingDir(parent, ".veritra-offsite-")
	if err != nil {
		return err
	}
	defer removeStagingDir(stage)
	if err := os.Mkdir(filepath.Join(stage, "blobs"), 0o700); err != nil {
		return err
	}
	files := []string{manifest.DatabaseFile, "manifest.json"}
	for _, blob := range manifest.Blobs {
		files = append(files, filepath.Join("blobs", blob.StorageKey))
	}
	for _, file := range files {
		if err := faultHook("offsite:copy"); err != nil {
			return err
		}
		if err := copyFile(filepath.Join(source, file), filepath.Join(stage, file), 0o600); err != nil {
			return err
		}
	}
	sum, _, err := fileSHA256(filepath.Join(stage, manifest.DatabaseFile))
	if err != nil || !strings.EqualFold(sum, manifest.DatabaseSHA256) {
		return errors.New("off-host database copy failed verification")
	}
	for _, blob := range manifest.Blobs {
		sum, size, err := fileSHA256(filepath.Join(stage, "blobs", blob.StorageKey))
		if err != nil || size != blob.SizeBytes || !strings.EqualFold(sum, blob.SHA256) {
			return fmt.Errorf("off-host copy of blob %s failed verification", blob.StorageKey)
		}
	}
	if err := syncDir(filepath.Join(stage, "blobs")); err != nil {
		return err
	}
	if err := syncDir(stage); err != nil {
		return err
	}
	if err := os.Remove(filepath.Join(stage, stagingMarkerName)); err != nil {
		return err
	}
	if err := os.Rename(stage, destination); err != nil {
		_ = os.WriteFile(filepath.Join(stage, stagingMarkerName), nil, 0o600)
		return err
	}
	return syncDir(parent)
}

// pruneBackups keeps the newest keep backups in dir. Only directories named
// like a scheduled backup that hold a valid manifest are candidates; nothing
// else in dir is ever removed.
//
// own is the name of the calling run's backup. Only older ones are removed,
// so a run never deletes its own backup or one that finished after it. Any
// other backup dated after now comes from a wrong clock, and its name does not
// say how old it is: it is neither counted nor removed, and the prune reports
// it after it is done with the rest.
func pruneBackups(dir string, keep int, own string, now time.Time) error {
	entries, err := os.ReadDir(dir)
	if os.IsNotExist(err) {
		return nil
	}
	if err != nil {
		return err
	}
	var names, future []string
	for _, entry := range entries {
		name := entry.Name()
		if !entry.IsDir() || !strings.HasPrefix(name, backupNamePrefix) {
			continue
		}
		dated, err := time.Parse("20060102T150405Z", strings.TrimPrefix(name, backupNamePrefix))
		if err != nil {
			continue
		}
		if _, err := readAndValidateBackupManifest(filepath.Join(dir, name)); err != nil {
			continue
		}
		if dated.After(now) && name != own {
			future = append(future, name)
		} else {
			names = append(names, name)
		}
	}
	sort.Strings(names)
	sort.Strings(future)
	for len(names) > keep && names[0] < own {
		if err := os.RemoveAll(filepath.Join(dir, names[0])); err != nil {
			return err
		}
		names = names[1:]
	}
	if len(future) > 0 {
		return fmt.Errorf("backups in %s are dated in the future (%s), so this host's clock was wrong when they were made or is wrong now; check the clock, then move or delete them", dir, strings.Join(future, ", "))
	}
	return nil
}
