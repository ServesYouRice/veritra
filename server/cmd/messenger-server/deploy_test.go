package main

import (
	"bytes"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"

	"private-messenger/server/internal/config"
)

// Two data directories that share one overridden database or blob directory
// must not both get a server process (card I46).
func TestResourceLocksRejectSharedOverriddenStorage(t *testing.T) {
	shared := t.TempDir()
	first := commandConfig(t.TempDir())
	first.DatabasePath = filepath.Join(shared, "db", "private-messenger.db")
	first.StoragePath = filepath.Join(shared, "blobs")
	first, err := first.ResolvePaths()
	if err != nil {
		t.Fatal(err)
	}
	held, err := acquireResourceLocks(first)
	if err != nil {
		t.Fatal(err)
	}

	sameDatabase := commandConfig(t.TempDir())
	sameDatabase.DatabasePath = filepath.Join(shared, "db", "..", "db", "private-messenger.db")
	sameDatabase, err = sameDatabase.ResolvePaths()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := acquireResourceLocks(sameDatabase); err == nil || !strings.Contains(err.Error(), "multiple writers") {
		t.Fatalf("shared database lock error=%v", err)
	}
	sameBlobs := commandConfig(t.TempDir())
	sameBlobs.StoragePath = first.StoragePath
	if _, err := acquireResourceLocks(sameBlobs); err == nil || !strings.Contains(err.Error(), "blob storage") {
		t.Fatalf("shared blob lock error=%v", err)
	}

	if err := held.Release(); err != nil {
		t.Fatal(err)
	}
	again, err := acquireResourceLocks(sameDatabase)
	if err != nil {
		t.Fatalf("released locks could not be reacquired: %v", err)
	}
	if err := again.Release(); err != nil {
		t.Fatal(err)
	}
}

func TestStorageCommandsRejectOverlappingPaths(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("PRIVATE_MESSENGER_STORAGE_PATH", dir)
	var output bytes.Buffer
	err := run([]string{"migrate", "-data-dir", dir}, &output, &output)
	if err == nil || !strings.Contains(err.Error(), "blob storage path") {
		t.Fatalf("overlapping layout error=%v", err)
	}
}

func readDeployFile(t *testing.T, name string) string {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "deploy", name))
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

func TestSupportedComposeUsesDigestImageAndHardening(t *testing.T) {
	compose := readDeployFile(t, "docker-compose.yml")
	if regexp.MustCompile(`(?m)^\s*build:`).MatchString(compose) {
		t.Fatal("supported compose builds from a source checkout")
	}
	if !strings.Contains(compose, `image: "${VERITRA_IMAGE:?`) {
		t.Fatal("supported compose does not require the released image reference")
	}
	for _, want := range []string{"read_only: true", "- ALL", "no-new-privileges:true", `user: "65532:65532"`, "messenger-data:/data", "stop_grace_period: 30s", ":/run/secrets:ro"} {
		if !strings.Contains(compose, want) {
			t.Fatalf("compose lacks %q", want)
		}
	}
	// Secret values must not be interpolated into the service environment,
	// where `docker compose config` and `docker inspect` would show them.
	// The one-time setup token is the documented exception.
	for _, key := range config.SecretEnvKeys {
		if key == "PRIVATE_MESSENGER_SETUP_TOKEN" {
			continue
		}
		if strings.Contains(compose, key+":") {
			t.Fatalf("compose passes %s by value; use %s_FILE", key, key)
		}
	}
}

func TestSystemdUnitsAreHardened(t *testing.T) {
	for _, name := range []string{"systemd/private-messenger.service", "systemd/private-messenger-backup.service"} {
		unit := readDeployFile(t, name)
		for _, want := range []string{
			"NoNewPrivileges=true", "CapabilityBoundingSet=\n", "ProtectSystem=strict",
			"ReadWritePaths=%S/private-messenger", "StateDirectory=private-messenger",
			"ProtectHome=true", "PrivateTmp=true", "PrivateDevices=true",
			"RestrictNamespaces=true", "SystemCallFilter=@system-service", "UMask=0077",
		} {
			if !strings.Contains(unit, want) {
				t.Fatalf("%s lacks %q", name, strings.TrimSpace(want))
			}
		}
	}
	if unit := readDeployFile(t, "systemd/private-messenger.service"); !strings.Contains(unit, "TimeoutStopSec=30") {
		t.Fatal("server unit stop timeout no longer covers the shutdown budget")
	}
}

// Every supported server process has a memory limit and GOMEMLIMIT at about
// 75% of it, so Argon2id login bursts make the runtime collect instead of
// the kernel killing it. A change to one must change the other.
func TestDeployMemoryLimitsCarryGOMEMLIMIT(t *testing.T) {
	for name, pair := range map[string][2]string{
		"docker-compose.yml":                       {"mem_limit: 1g", "GOMEMLIMIT: 768MiB"},
		"systemd/private-messenger.service":        {"MemoryMax=1G", "Environment=GOMEMLIMIT=768MiB"},
		"systemd/private-messenger-backup.service": {"MemoryMax=512M", "Environment=GOMEMLIMIT=384MiB"},
	} {
		file := readDeployFile(t, name)
		if !strings.Contains(file, pair[0]) || !strings.Contains(file, pair[1]) || !strings.Contains(file, "GOMEMLIMIT") {
			t.Errorf("%s: want %q with %q", name, pair[0], pair[1])
		}
	}
}

// Account recovery and history backups stay off without the public origin,
// so Compose must hand it to the server and refuse to start while nobody has
// decided: an empty value turns recovery off on purpose (C11).
func TestComposeForwardsThePublicOrigin(t *testing.T) {
	compose := readDeployFile(t, "docker-compose.yml")
	messenger, _, found := strings.Cut(compose, "\n  backup:\n")
	if !found {
		t.Fatal("compose has no backup service after messenger")
	}
	if !regexp.MustCompile(`(?m)^      PRIVATE_MESSENGER_PUBLIC_ORIGIN: "\$\{PRIVATE_MESSENGER_PUBLIC_ORIGIN\?[^}]+\}"$`).MatchString(messenger) {
		t.Fatal("the messenger service does not require and forward PRIVATE_MESSENGER_PUBLIC_ORIGIN")
	}
	if !strings.Contains(readDeployFile(t, "private-messenger.env.example"), "PRIVATE_MESSENGER_PUBLIC_ORIGIN=") {
		t.Fatal("the systemd environment example does not mention PRIVATE_MESSENGER_PUBLIC_ORIGIN")
	}
}

// The backup service has no off-host directory until the operator names one,
// so a folder next to the data is never taken for a remote copy (C13).
func TestComposeHasNoDefaultOffsiteDirectory(t *testing.T) {
	compose := readDeployFile(t, "docker-compose.yml")
	if strings.Contains(compose, "./offsite") {
		t.Fatal("compose defaults the off-host copy to a local folder")
	}
	if !strings.Contains(compose, `PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR: "${PRIVATE_MESSENGER_BACKUP_OFFSITE_PATH:+/offsite}"`) {
		t.Fatal("the backup service reports an off-host directory although none is set")
	}
	for _, name := range []string{"docker-compose.yml", "systemd/private-messenger-backup.service"} {
		if !strings.Contains(readDeployFile(t, name), offsiteMarkerName) {
			t.Fatalf("%s does not name the marker file", name)
		}
	}
}

// Compose refuses to start without PRIVATE_MESSENGER_PUBLIC_ORIGIN, so every
// install step that tells people to set VERITRA_IMAGE and start the caddy
// profile names it too (second review A4).
func TestComposeInstallStepsNameThePublicOrigin(t *testing.T) {
	for _, name := range []string{"operations.md", "https-second-pc.md"} {
		raw, err := os.ReadFile(filepath.Join("..", "..", "..", "docs", name))
		if err != nil {
			t.Fatal(err)
		}
		// One install step is one numbered list item.
		for _, step := range regexp.MustCompile(`(?m)^\s*\d+\. `).Split(string(raw), -1) {
			if end := strings.Index(step, "\n#"); end >= 0 {
				step = step[:end]
			}
			if strings.Contains(step, "docker compose --profile caddy up") && !strings.Contains(step, "PRIVATE_MESSENGER_PUBLIC_ORIGIN") {
				t.Errorf("%s: an install step starts Compose without naming PRIVATE_MESSENGER_PUBLIC_ORIGIN:\n%s", name, step)
			}
		}
	}
}

func readDoc(t *testing.T, name string) string {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "docs", name))
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// docSection returns the text between two markers, with line breaks and the
// comment signs that follow them folded, so a phrase is found however it wraps.
func docSection(t *testing.T, text, from, to string) string {
	t.Helper()
	_, rest, found := strings.Cut(text, from)
	if !found {
		t.Fatalf("the text has no %q", from)
	}
	section, _, found := strings.Cut(rest, to)
	if !found {
		t.Fatalf("nothing ends %q", from)
	}
	return regexp.MustCompile(`\s*\n[\s#]*`).ReplaceAllString(section, " ")
}

// The job verifies the off-host copy by reading it back through the mount. A
// mount with a write cache on this host (rclone) answers from that cache, so
// a copy the storage refused counts as verified. No file may offer such a
// mount, and the docs show the copy and the check that ask the storage.
func TestOffsiteStorageIsNeverACachedMount(t *testing.T) {
	backups := docSection(t, readDoc(t, "operations.md"), "\n## Scheduled backups\n", "\n## ")
	for name, text := range map[string]string{
		"operations.md":                            backups,
		"docker-compose.yml":                       docSection(t, readDeployFile(t, "docker-compose.yml"), "# Scheduled backup (card I45)", "\n  backup:\n"),
		"systemd/private-messenger-backup.service": docSection(t, readDeployFile(t, "systemd/private-messenger-backup.service"), "# PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR", "\nEnvironmentFile="),
	} {
		if offer := regexp.MustCompile(`SMB, an? (rclone|restic)[^.]*`).FindString(text); offer != "" {
			t.Errorf("%s offers an rclone or restic mount as off-host storage: %q", name, offer)
		}
		if !strings.Contains(text, "never an rclone or restic mount") {
			t.Errorf("%s does not rule out rclone and restic mounts", name)
		}
	}
	for _, want := range []string{"rclone copy ", "rclone check ", "--one-way"} {
		if !strings.Contains(backups, want) {
			t.Errorf("the backup docs do not show %q", want)
		}
	}
}

// The upgrade note is the only place that tells an existing Compose install
// what stops working: the backup job needs the public origin as well, and
// storage mounted at the old default ./offsite-backups is not used any more.
func TestUpgradeNoteCoversTheComposeBackupJob(t *testing.T) {
	note := docSection(t, readDoc(t, "operations.md"), "**Upgrading a Compose install", "\n1. Run a completed backup")
	for _, want := range []string{
		"PRIVATE_MESSENGER_PUBLIC_ORIGIN", "the backup job included",
		"./offsite-backups", "PRIVATE_MESSENGER_BACKUP_OFFSITE_PATH", offsiteMarkerName,
	} {
		if !strings.Contains(note, want) {
			t.Errorf("the upgrade note does not name %q", want)
		}
	}
}
