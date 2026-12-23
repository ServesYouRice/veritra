package storage

import (
	"context"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"sync"
	"time"

	_ "modernc.org/sqlite"

	"private-messenger/server/internal/admission"
	"private-messenger/server/internal/config"
	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/opmetrics"
	migrationspkg "private-messenger/server/migrations"
)

var (
	ErrAlreadySetup        = errors.New("instance already has an owner")
	ErrInviteInvalid       = errors.New("invite is invalid, expired, revoked, or fully used")
	ErrUnauthorized        = errors.New("unauthorized")
	ErrForbidden           = errors.New("forbidden")
	ErrPostingRestricted   = errors.New("posting is limited to admins")
	ErrNotFound            = errors.New("not found")
	ErrNotMember           = errors.New("account is not a conversation member")
	ErrInvalidInput        = errors.New("invalid input")
	ErrCallVersion         = errors.New("call version is stale")
	ErrLastOwner           = errors.New("cannot delete the last active owner")
	ErrIdempotencyConflict = errors.New("idempotency key was reused for a different message")
	ErrDeviceLinkInvalid   = errors.New("device link is invalid, expired, revoked, or already used")
	ErrDeviceLinkNotReady  = errors.New("device link is not approved yet")
	ErrStorageQuota        = errors.New("encrypted storage quota exceeded")
	ErrSyncCursorExpired   = errors.New("sync cursor is older than retained history")
	ErrMessageExpired      = errors.New("message envelope has expired")
	ErrEnrollmentInvalid   = errors.New("enrollment reservation is invalid, expired, or already used")

	// ErrDeviceLinkVerificationFailed is returned when the approver does not
	// supply the same credential-bound transcript hash committed by the claimant.
	ErrDeviceLinkVerificationFailed = errors.New("device link transcript does not match")
)

type Store struct {
	db       *dbRouter
	sessions sessionPolicy
	// limits are the admission limits with defaults applied; admission
	// counts their refusals (admission_store.go).
	limits    config.Limits
	admission *admission.Counters
	// communityLayout makes CreateCommunity use the shared-group layout
	// (community_layout_store.go). Routing of communities already in that
	// layout does not depend on it.
	communityLayout bool
	// c7History turns on the C7 sealed-body rule (c7_body_store.go).
	c7History bool

	// redactCursor is where the next PruneExpiredContent looks for message
	// sync events that outlived their envelope (redactOrphanedMessageEvents).
	// It lives in memory: a restart only repeats a cheap, bounded scan.
	redactMu     sync.Mutex
	redactCursor int64

	// afterPendingChangesRead is a test seam: ListMLSPendingChanges calls it
	// between its list queries and its coordinator read, inside its snapshot.
	afterPendingChangesRead func()
}

type dbRouter struct {
	reader *sql.DB
	writer *sql.DB
	// writerAcquire times BeginTx on the one-connection writer pool, which
	// is the wait for the instance's single SQLite writer (card I47).
	writerAcquire *opmetrics.Histogram
}

func (db *dbRouter) ExecContext(ctx context.Context, query string, args ...interface{}) (sql.Result, error) {
	return db.writer.ExecContext(ctx, query, args...)
}

func (db *dbRouter) QueryContext(ctx context.Context, query string, args ...interface{}) (*sql.Rows, error) {
	return db.reader.QueryContext(ctx, query, args...)
}

func (db *dbRouter) QueryRowContext(ctx context.Context, query string, args ...interface{}) *sql.Row {
	return db.reader.QueryRowContext(ctx, query, args...)
}

func (db *dbRouter) BeginTx(ctx context.Context, opts *sql.TxOptions) (*sql.Tx, error) {
	started := time.Now()
	tx, err := db.writer.BeginTx(ctx, opts)
	db.writerAcquire.Observe(time.Since(started))
	return tx, err
}

func (db *dbRouter) PingContext(ctx context.Context) error {
	if err := db.writer.PingContext(ctx); err != nil {
		return err
	}
	return db.reader.PingContext(ctx)
}

func (db *dbRouter) Close() error {
	return errors.Join(db.reader.Close(), db.writer.Close())
}

func Open(ctx context.Context, cfg config.Config) (*Store, error) {
	if err := os.MkdirAll(filepath.Dir(cfg.DatabasePath), 0o700); err != nil {
		return nil, err
	}
	dsn := sqliteDSN(cfg.DatabasePath)
	writer, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, err
	}
	writer.SetMaxOpenConns(1)
	writer.SetMaxIdleConns(1)
	if _, err := writer.ExecContext(ctx, "PRAGMA journal_mode = WAL;"); err != nil {
		_ = writer.Close()
		return nil, err
	}

	readerConns := runtime.NumCPU()
	if readerConns < 4 {
		readerConns = 4
	}
	if readerConns > 16 {
		readerConns = 16
	}
	reader, err := sql.Open("sqlite", dsn)
	if err != nil {
		_ = writer.Close()
		return nil, err
	}
	reader.SetMaxOpenConns(readerConns)
	reader.SetMaxIdleConns(readerConns)

	// Query calls use their own pool. SQLite's WAL mode gives those reads
	// deferred transactions by default, while writes stay serialized through
	// the single writer connection.
	store := &Store{db: &dbRouter{reader: reader, writer: writer, writerAcquire: newWriterAcquireHistogram()},
		sessions: newSessionPolicy(cfg), limits: resolveLimits(cfg.Limits), admission: &admission.Counters{}, communityLayout: cfg.CommunityLayout, c7History: cfg.C7History}
	return store, nil
}

func sqliteDSN(path string) string {
	separator := "?"
	if strings.Contains(path, "?") {
		separator = "&"
	}
	return path + separator + "_pragma=foreign_keys(1)&_pragma=busy_timeout(5000)"
}

func (s *Store) Close() error {
	return s.db.Close()
}

func (s *Store) Check(ctx context.Context) error {
	return s.db.PingContext(ctx)
}

func (s *Store) CheckReady(ctx context.Context) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var migrations int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM schema_migrations`).Scan(&migrations); err != nil {
		return err
	}
	if migrations == 0 {
		return errors.New("database has no applied migrations")
	}
	return nil
}

// rowIterator is the part of *sql.Rows that eachRow needs.
type rowIterator interface {
	Next() bool
	Scan(dest ...any) error
	Err() error
	Close() error
}

// eachRow calls visit for every row and closes rows. database/sql ends Next
// on a step error or a cancelled context and keeps that error for Err only,
// after which Close reports nothing, so a loop that checks Close alone takes
// a failed read for the end of the data. eachRow returns the visit error, or
// else Err joined with the Close error.
func eachRow(rows rowIterator, visit func(rows rowIterator) error) error {
	for rows.Next() {
		if err := visit(rows); err != nil {
			rows.Close()
			return err
		}
	}
	return errors.Join(rows.Err(), rows.Close())
}

// checkQuickCheckRows reads the result of PRAGMA quick_check: it must be one
// "ok" row or a list of problems. No row at all means the check did not run,
// which is not a pass.
func checkQuickCheckRows(rows rowIterator) error {
	count := 0
	err := eachRow(rows, func(rows rowIterator) error {
		var result string
		if err := rows.Scan(&result); err != nil {
			return err
		}
		count++
		if result != "ok" {
			return fmt.Errorf("sqlite quick_check: %s", result)
		}
		return nil
	})
	if err != nil {
		return err
	}
	if count == 0 {
		return errors.New("sqlite quick_check returned no result")
	}
	return nil
}

func ValidateDatabaseFile(ctx context.Context, path string) error {
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?mode=ro&_pragma=foreign_keys(1)")
	if err != nil {
		return err
	}
	defer db.Close()
	rows, err := db.QueryContext(ctx, `PRAGMA quick_check`)
	if err != nil {
		return err
	}
	if err := checkQuickCheckRows(rows); err != nil {
		return err
	}
	var requiredTables int
	if err := db.QueryRowContext(ctx, `SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name IN ('schema_migrations', 'instances', 'accounts', 'message_envelopes')`).Scan(&requiredTables); err != nil {
		return err
	}
	if requiredTables != 4 {
		return errors.New("backup does not contain the required Veritra schema")
	}
	foreignKeys, err := db.QueryContext(ctx, `PRAGMA foreign_key_check`)
	if err != nil {
		return err
	}
	defer foreignKeys.Close()
	if foreignKeys.Next() {
		return errors.New("backup contains foreign-key violations")
	}
	return foreignKeys.Err()
}

// ProbeDatabaseExclusive reports whether the database at path can be locked
// for writing right now: it fails while another connection holds a write
// lock. It is an extra check, not proof that no server runs: in WAL mode an
// idle or reading connection does not stop it, so callers that need to exclude
// a running server must also take the server's process locks. It never
// creates a database: a missing path is an error.
func ProbeDatabaseExclusive(ctx context.Context, path string) error {
	if _, err := os.Stat(path); err != nil {
		return err
	}
	// mode=rw opens an existing file only, so a path that vanishes after the
	// check still does not become a new empty database.
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?mode=rw&_pragma=foreign_keys(1)&_pragma=busy_timeout(5000)")
	if err != nil {
		return err
	}
	defer db.Close()
	db.SetMaxOpenConns(1)
	if _, err := db.ExecContext(ctx, `PRAGMA busy_timeout = 250; BEGIN EXCLUSIVE`); err != nil {
		return err
	}
	_, err = db.ExecContext(ctx, `ROLLBACK`)
	return err
}

type BackupBlobReference struct {
	StorageKey string `json:"storage_key"`
	SHA256     string `json:"sha256"`
	SizeBytes  int64  `json:"size_bytes"`
}

func ListDatabaseBlobReferences(ctx context.Context, path string) ([]BackupBlobReference, []string, error) {
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(path)+"?mode=ro&_pragma=foreign_keys(1)")
	if err != nil {
		return nil, nil, err
	}
	defer db.Close()
	query := `
		SELECT storage_key, ciphertext_sha256, size_bytes FROM attachment_envelopes
		UNION ALL
		SELECT storage_key, ciphertext_sha256, size_bytes FROM backup_blobs`
	var historyTable bool
	if err := db.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type='table' AND name='device_history_transfers')`).Scan(&historyTable); err != nil {
		return nil, nil, err
	}
	if historyTable {
		query += ` UNION ALL SELECT storage_key,ciphertext_sha256,size_bytes FROM device_history_transfers WHERE state='active'`
	}
	rows, err := db.QueryContext(ctx, query+` ORDER BY storage_key`)
	if err != nil {
		return nil, nil, err
	}
	references := make([]BackupBlobReference, 0)
	if err := eachRow(rows, func(rows rowIterator) error {
		var reference BackupBlobReference
		if err := rows.Scan(&reference.StorageKey, &reference.SHA256, &reference.SizeBytes); err != nil {
			return err
		}
		references = append(references, reference)
		return nil
	}); err != nil {
		return nil, nil, err
	}
	migrationsRows, err := db.QueryContext(ctx, `SELECT version FROM schema_migrations ORDER BY version`)
	if err != nil {
		return nil, nil, err
	}
	migrations := make([]string, 0)
	if err := eachRow(migrationsRows, func(rows rowIterator) error {
		var version string
		if err := rows.Scan(&version); err != nil {
			return err
		}
		migrations = append(migrations, version)
		return nil
	}); err != nil {
		return nil, nil, err
	}
	return references, migrations, nil
}

// BackupTo writes an atomic single-file copy of the database to dest using
// SQLite's VACUUM INTO. The destination must not already exist. This holds
// a read lock for the duration of the copy but does not block writers.
func (s *Store) BackupTo(ctx context.Context, dest string) error {
	if strings.TrimSpace(dest) == "" {
		return fmt.Errorf("backup destination required")
	}
	if _, err := os.Stat(dest); err == nil {
		return fmt.Errorf("backup destination already exists: %s", dest)
	}
	// VACUUM INTO does not accept parameter binding for the filename literal,
	// so quote it. Single-quotes are the SQL string delimiter; double them
	// inside the literal to escape per SQLite syntax. The path comes from a
	// trusted operator (CLI flag), not user input.
	escaped := strings.ReplaceAll(dest, "'", "''")
	_, err := s.db.reader.ExecContext(ctx, fmt.Sprintf("VACUUM INTO '%s'", escaped))
	return err
}

// ErrIncompatibleSchema is returned (wrapped) by Migrate when the database
// records a contract migration this binary does not carry: a newer server
// rebuilt or rewrote something this binary reads, so it must not run there.
var ErrIncompatibleSchema = errors.New("database schema is incompatible with this binary")

// readMigrations returns the migration file names, sorted, and their bytes.
func readMigrations(migrations fs.FS) ([]string, map[string][]byte, error) {
	entries, err := fs.ReadDir(migrations, ".")
	if err != nil {
		return nil, nil, err
	}
	var names []string
	for _, entry := range entries {
		if !entry.IsDir() && strings.HasSuffix(entry.Name(), ".sql") {
			names = append(names, entry.Name())
		}
	}
	sort.Strings(names)
	contents := make(map[string][]byte, len(names))
	for _, name := range names {
		sqlBytes, err := fs.ReadFile(migrations, name)
		if err != nil {
			return nil, nil, err
		}
		contents[name] = sqlBytes
	}
	return names, contents, nil
}

// CheckSchemaCompatible returns the error Migrate would refuse to start
// with (wrapping ErrIncompatibleSchema) when the database records a contract
// migration that migrations does not carry. It only reads, so doctor can
// run the same check as serve.
func (s *Store) CheckSchemaCompatible(ctx context.Context, migrations fs.FS) error {
	names, contents, err := readMigrations(migrations)
	if err != nil {
		return err
	}
	return s.checkContractSteps(ctx, contents, names)
}

func (s *Store) Migrate(ctx context.Context, migrations fs.FS) error {
	// Read every migration before writing anything, so the compatibility
	// check knows the whole set and the legacy backfill below knows all the
	// checksums.
	names, contents, err := readMigrations(migrations)
	if err != nil {
		return err
	}
	// Refuse before writing anything, so a refused start changes nothing.
	if err := s.checkContractSteps(ctx, contents, names); err != nil {
		return err
	}
	if _, err := s.db.ExecContext(ctx, `CREATE TABLE IF NOT EXISTS schema_migrations (version TEXT PRIMARY KEY, checksum_sha256 TEXT NOT NULL, applied_at TEXT NOT NULL)`); err != nil {
		return err
	}
	if err := s.ensureMigrationChecksums(ctx, contents); err != nil {
		return err
	}
	if err := s.recordAppliedContractSteps(ctx, contents, names); err != nil {
		return err
	}
	for _, name := range names {
		sqlBytes := contents[name]
		checksum := migrationChecksum(sqlBytes)
		appliedChecksum, applied, err := s.appliedMigrationChecksum(ctx, name)
		if err != nil {
			return err
		}
		if applied {
			if appliedChecksum == "" {
				return fmt.Errorf("migration %s has no stored checksum", name)
			}
			if !strings.EqualFold(appliedChecksum, checksum) {
				return fmt.Errorf("migration %s checksum mismatch: applied %s, current %s", name, appliedChecksum, checksum)
			}
			continue
		}
		tx, err := s.db.BeginTx(ctx, nil)
		if err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, string(sqlBytes)); err != nil {
			_ = tx.Rollback()
			return fmt.Errorf("apply migration %s: %w", name, err)
		}
		if _, err := tx.ExecContext(ctx, `INSERT INTO schema_migrations(version, checksum_sha256, applied_at) VALUES(?, ?, ?)`, name, checksum, nowString()); err != nil {
			_ = tx.Rollback()
			return err
		}
		if migrationspkg.IsContract(name, sqlBytes) {
			if _, err := tx.ExecContext(ctx, `INSERT OR IGNORE INTO schema_contract_steps(version, recorded_at) VALUES(?, ?)`, name, nowString()); err != nil {
				_ = tx.Rollback()
				return err
			}
		}
		if err := tx.Commit(); err != nil {
			return err
		}
	}
	return nil
}

// schema_contract_steps is the compatibility marker (docs/operations.md,
// "The rollback rule"). It holds one row per applied contract migration,
// written in the same transaction as the migration, never updated or
// deleted. Created here, not by a numbered migration, and only ever added
// to: binaries released before it ignore it.
const createContractStepsTable = `CREATE TABLE IF NOT EXISTS schema_contract_steps (version TEXT PRIMARY KEY, recorded_at TEXT NOT NULL)`

// checkContractSteps refuses a database that records a contract migration
// this binary does not carry. It only reads, and reads nothing but
// migration names. Unknown additive migrations pass: warnNewerSchema in the
// app logs those, and the older binary starts (the documented rollback).
func (s *Store) checkContractSteps(ctx context.Context, contents map[string][]byte, names []string) error {
	var hasTable bool
	if err := s.db.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'schema_contract_steps')`).Scan(&hasTable); err != nil {
		return fmt.Errorf("read schema compatibility marker: %w", err)
	}
	if !hasTable {
		return nil
	}
	rows, err := s.db.QueryContext(ctx, `SELECT version FROM schema_contract_steps ORDER BY version`)
	if err != nil {
		return fmt.Errorf("read schema compatibility marker: %w", err)
	}
	var unknown []string
	if err := eachRow(rows, func(rows rowIterator) error {
		var version string
		if err := rows.Scan(&version); err != nil {
			return err
		}
		if _, ok := contents[version]; !ok {
			unknown = append(unknown, version)
		}
		return nil
	}); err != nil {
		return fmt.Errorf("read schema compatibility marker: %w", err)
	}
	if len(unknown) == 0 {
		return nil
	}
	newest := "none"
	if len(names) > 0 {
		newest = names[len(names)-1]
	}
	return fmt.Errorf("%w: a newer server applied contract migration %s, which this binary does not carry (its newest migration is %s); it will not start on this database. Roll forward to a release that carries it, or stop, restore the backup taken before the upgrade and start the binary that wrote it (docs/operations.md, \"The rollback rule\")",
		ErrIncompatibleSchema, strings.Join(unknown, ", "), newest)
}

// recordAppliedContractSteps creates the marker table and records every
// contract migration that is already applied, which covers databases
// migrated before the marker existed. Insert-only, as one transaction.
func (s *Store) recordAppliedContractSteps(ctx context.Context, contents map[string][]byte, names []string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	if _, err := tx.ExecContext(ctx, createContractStepsTable); err != nil {
		return err
	}
	now := nowString()
	for _, name := range names {
		if !migrationspkg.IsContract(name, contents[name]) {
			continue
		}
		if _, err := tx.ExecContext(ctx, `INSERT OR IGNORE INTO schema_contract_steps(version, recorded_at) SELECT version, ? FROM schema_migrations WHERE version = ?`, now, name); err != nil {
			return err
		}
	}
	return tx.Commit()
}

// UnknownAppliedMigrations lists the applied migrations this binary does not
// carry, oldest first: a database that a newer server has migrated. Migrate
// leaves them alone and the older binary starts (docs/operations.md, "Upgrade
// and rollback") unless one of them is a recorded contract step; that only
// works if the newer migrations were additive, so the caller says so in the
// log. Names only, never row data.
func (s *Store) UnknownAppliedMigrations(ctx context.Context, migrations fs.FS) ([]string, error) {
	entries, err := fs.ReadDir(migrations, ".")
	if err != nil {
		return nil, err
	}
	known := make(map[string]bool, len(entries))
	for _, entry := range entries {
		known[entry.Name()] = true
	}
	rows, err := s.db.QueryContext(ctx, `SELECT version FROM schema_migrations ORDER BY version`)
	if err != nil {
		return nil, err
	}
	var unknown []string
	if err := eachRow(rows, func(rows rowIterator) error {
		var version string
		if err := rows.Scan(&version); err != nil {
			return err
		}
		if !known[version] {
			unknown = append(unknown, version)
		}
		return nil
	}); err != nil {
		return nil, err
	}
	return unknown, nil
}

// ensureMigrationChecksums adds the checksum column to a schema_migrations
// table that predates it and backfills every applied row from contents (the
// current migration files by name), as one transaction. An interruption, or a
// failure of the backfill, leaves the table as it was, so the next start
// repeats the whole step. Once it has committed, a row without a checksum can
// only belong to a database that already had the column, and Migrate refuses
// it: nothing repairs that silently.
func (s *Store) ensureMigrationChecksums(ctx context.Context, contents map[string][]byte) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	rows, err := tx.QueryContext(ctx, `PRAGMA table_info(schema_migrations)`)
	if err != nil {
		return err
	}
	hasChecksum := false
	if err := eachRow(rows, func(rows rowIterator) error {
		var cid int
		var name, columnType string
		var notNull int
		var defaultValue interface{}
		var pk int
		if err := rows.Scan(&cid, &name, &columnType, &notNull, &defaultValue, &pk); err != nil {
			return err
		}
		if name == "checksum_sha256" {
			hasChecksum = true
		}
		return nil
	}); err != nil {
		return err
	}
	if hasChecksum {
		return nil
	}
	if _, err := tx.ExecContext(ctx, `ALTER TABLE schema_migrations ADD COLUMN checksum_sha256 TEXT`); err != nil {
		return err
	}
	names := make([]string, 0, len(contents))
	for name := range contents {
		names = append(names, name)
	}
	sort.Strings(names)
	for _, name := range names {
		if _, err := tx.ExecContext(ctx, `UPDATE schema_migrations SET checksum_sha256 = ? WHERE version = ? AND (checksum_sha256 IS NULL OR checksum_sha256 = '')`, migrationChecksum(contents[name]), name); err != nil {
			return err
		}
	}
	return tx.Commit()
}

func (s *Store) appliedMigrationChecksum(ctx context.Context, version string) (string, bool, error) {
	var checksum sql.NullString
	err := s.db.QueryRowContext(ctx, `SELECT checksum_sha256 FROM schema_migrations WHERE version = ?`, version).Scan(&checksum)
	if err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return "", false, nil
		}
		return "", false, err
	}
	if !checksum.Valid {
		return "", true, nil
	}
	return checksum.String, true, nil
}

func migrationChecksum(sqlBytes []byte) string {
	sum := sha256.Sum256(sqlBytes)
	return hex.EncodeToString(sum[:])
}

func (s *Store) SetupRequired(ctx context.Context) (bool, error) {
	var count int
	if err := s.db.QueryRowContext(ctx, `SELECT COUNT(*) FROM accounts`).Scan(&count); err != nil {
		return false, err
	}
	return count == 0, nil
}

func (s *Store) InstanceName(ctx context.Context) (string, error) {
	var name string
	if err := s.db.QueryRowContext(ctx, `SELECT name FROM instances WHERE id = 1 AND setup_complete = 1`).Scan(&name); err != nil {
		if errors.Is(err, sql.ErrNoRows) {
			return "", ErrNotFound
		}
		return "", err
	}
	return name, nil
}

type CreateOwnerInput struct {
	EnrollmentReservationID string
	InstanceName            string
	Username                string
	Email                   *string
	PasswordHash            string
	DeviceName              string
	KeyPackage              []byte
	SigningKey              []byte
	DeviceAuthHash          string
	SessionHash             string
	SessionExpiry           time.Time
	// DeviceList is the optional change-1 genesis the new device signed
	// (L1, docs/designs/L1-approved-device-list.md).
	DeviceList []byte
}

type AccountDevice struct {
	Account domain.Account `json:"account"`
	Device  domain.Device  `json:"device"`
}

func scanAccountDevice(rows scanner) (AccountDevice, error) {
	var account domain.Account
	var email, accountDeleted, accountCreated sql.NullString
	var device domain.Device
	var signing []byte
	var deviceCreated string
	var lastSeen, revoked sql.NullString
	if err := rows.Scan(
		&account.ID, &account.Username, &email, &account.Role, &account.Status, &accountCreated, &accountDeleted,
		&device.ID, &device.AccountID, &device.Name, &device.KeyPackage, &signing, &deviceCreated, &lastSeen, &revoked,
	); err != nil {
		return AccountDevice{}, err
	}
	account.Email = stringPtr(email)
	account.CreatedAt = parseTime(accountCreated.String)
	account.DeletedAt = parseOptionalTime(accountDeleted)
	device.SigningKey = signing
	device.CreatedAt = parseTime(deviceCreated)
	device.LastSeenAt = parseOptionalTime(lastSeen)
	device.RevokedAt = parseOptionalTime(revoked)
	return AccountDevice{Account: account, Device: device}, nil
}

func scanDevice(rows scanner) (domain.Device, error) {
	var device domain.Device
	var signing []byte
	var lastSeen, revoked sql.NullString
	var created string
	if err := rows.Scan(&device.ID, &device.AccountID, &device.Name, &device.KeyPackage, &signing, &created, &lastSeen, &revoked); err != nil {
		return domain.Device{}, err
	}
	device.SigningKey = signing
	device.CreatedAt = parseTime(created)
	device.LastSeenAt = parseOptionalTime(lastSeen)
	device.RevokedAt = parseOptionalTime(revoked)
	return device, nil
}

func scanDeviceLink(rows scanner, link *domain.DeviceLink) error {
	var code, createdByDeviceID, claimedDeviceName, approvedDeviceID, claimedDeviceID sql.NullString
	var legacyVerificationCode string
	var created, expires, claimed, approved, consumed, revoked sql.NullString
	if err := rows.Scan(
		&link.ID, &code, &link.AccountID, &createdByDeviceID, &link.State,
		&legacyVerificationCode, &claimedDeviceName, &approvedDeviceID,
		&created, &expires, &claimed, &approved, &consumed, &revoked,
		&link.ProtocolVersion, &link.LinkNonce, &claimedDeviceID,
		&link.ClaimedSigningKey, &link.TranscriptHash, &link.ExistingSigningKey, &link.ClaimTag, &link.ApprovalTag,
	); err != nil {
		return err
	}
	if code.Valid {
		link.Code = code.String
	}
	if createdByDeviceID.Valid {
		link.CreatedByDeviceID = createdByDeviceID.String
	}
	link.ClaimedDeviceName = stringPtr(claimedDeviceName)
	if claimedDeviceID.Valid {
		link.ClaimedDeviceID = claimedDeviceID.String
	}
	link.ApprovedDeviceID = stringPtr(approvedDeviceID)
	link.CreatedAt = parseTime(created.String)
	link.ExpiresAt = parseTime(expires.String)
	link.ClaimedAt = parseOptionalTime(claimed)
	link.ApprovedAt = parseOptionalTime(approved)
	link.ConsumedAt = parseOptionalTime(consumed)
	link.RevokedAt = parseOptionalTime(revoked)
	return nil
}

func scanDeviceLinkForApproval(rows scanner, link *domain.DeviceLink, deviceName *string, keyPackage *[]byte, authSecretHash *string) error {
	var code, createdByDeviceID, claimedDeviceName, approvedDeviceID, claimedDeviceID, claimedDeviceNameForDevice sql.NullString
	var legacyVerificationCode string
	var created, expires, claimed, approved, consumed, revoked sql.NullString
	if err := rows.Scan(
		&link.ID, &code, &link.AccountID, &createdByDeviceID, &link.State,
		&legacyVerificationCode, &claimedDeviceName, &approvedDeviceID,
		&created, &expires, &claimed, &approved, &consumed, &revoked,
		&link.ProtocolVersion, &link.LinkNonce, &claimedDeviceID,
		&link.ClaimedSigningKey, &link.TranscriptHash, &link.ExistingSigningKey, &link.ClaimTag, &link.ApprovalTag,
		&claimedDeviceNameForDevice, keyPackage, authSecretHash,
	); err != nil {
		return err
	}
	if code.Valid {
		link.Code = code.String
	}
	if createdByDeviceID.Valid {
		link.CreatedByDeviceID = createdByDeviceID.String
	}
	link.ClaimedDeviceName = stringPtr(claimedDeviceName)
	if claimedDeviceID.Valid {
		link.ClaimedDeviceID = claimedDeviceID.String
	}
	link.ApprovedDeviceID = stringPtr(approvedDeviceID)
	link.CreatedAt = parseTime(created.String)
	link.ExpiresAt = parseTime(expires.String)
	link.ClaimedAt = parseOptionalTime(claimed)
	link.ApprovedAt = parseOptionalTime(approved)
	link.ConsumedAt = parseOptionalTime(consumed)
	link.RevokedAt = parseOptionalTime(revoked)
	if claimedDeviceNameForDevice.Valid {
		*deviceName = claimedDeviceNameForDevice.String
	}
	return nil
}

func scanConversation(rows scanner) (domain.Conversation, error) {
	var c domain.Conversation
	var title, communityID, channelID, created sql.NullString
	var retention sql.NullInt64
	if err := rows.Scan(&c.ID, &c.Kind, &title, &communityID, &channelID, &c.CreatedBy, &retention, &created); err != nil {
		return domain.Conversation{}, err
	}
	c.Title = stringPtr(title)
	c.CommunityID = stringPtr(communityID)
	c.ChannelID = stringPtr(channelID)
	if retention.Valid {
		c.RetentionSeconds = &retention.Int64
	}
	c.CreatedAt = parseTime(created.String)
	return c, nil
}

func scanConversationWithRole(rows scanner) (domain.Conversation, error) {
	var c domain.Conversation
	var title, communityID, channelID, created, lastMessage sql.NullString
	var peerAccountID, peerUsername sql.NullString
	var retention sql.NullInt64
	var unread int64
	if err := rows.Scan(&c.ID, &c.Kind, &title, &communityID, &channelID,
		&c.CreatedBy, &retention, &created, &c.CurrentRole, &lastMessage,
		&unread, &peerAccountID, &peerUsername); err != nil {
		return domain.Conversation{}, err
	}
	c.PeerAccountID = peerAccountID.String
	c.PeerUsername = peerUsername.String
	c.Title = stringPtr(title)
	c.CommunityID = stringPtr(communityID)
	c.ChannelID = stringPtr(channelID)
	if retention.Valid {
		c.RetentionSeconds = &retention.Int64
	}
	c.CreatedAt = parseTime(created.String)
	if lastMessage.Valid && lastMessage.String != "" {
		t := parseTime(lastMessage.String)
		c.LastMessageAt = &t
	}
	c.UnreadCount = unread
	return c, nil
}

func scanMessage(rows scanner) (domain.MessageEnvelope, error) {
	var msg domain.MessageEnvelope
	var cryptoMetadata, attachmentRefs string
	var frankCommit []byte
	var replyTo, threadRoot, created, edited, deleted, expires sql.NullString
	if err := rows.Scan(&msg.ID, &msg.ConversationID, &msg.SenderAccountID, &msg.SenderDeviceID, &msg.IdempotencyKey, &msg.Ciphertext, &msg.CryptoProtocol, &cryptoMetadata, &frankCommit, &attachmentRefs, &replyTo, &threadRoot, &created, &edited, &deleted, &expires); err != nil {
		return domain.MessageEnvelope{}, err
	}
	msg.CryptoMetadata = json.RawMessage(cryptoMetadata)
	if len(frankCommit) > 0 {
		msg.FrankCommit = frankCommit
	}
	msg.AttachmentRefs = json.RawMessage(attachmentRefs)
	msg.ReplyToID = stringPtr(replyTo)
	msg.ThreadRootID = stringPtr(threadRoot)
	msg.CreatedAt = parseTime(created.String)
	msg.EditedAt = parseOptionalTime(edited)
	msg.DeletedAt = parseOptionalTime(deleted)
	msg.ExpiresAt = parseOptionalTime(expires)
	return msg, nil
}

// scanAttachment reads the standard attachment columns, then any extra
// columns into extra.
func scanAttachment(rows scanner, extra ...any) (domain.AttachmentEnvelope, error) {
	var attachment domain.AttachmentEnvelope
	var conversationID sql.NullString
	var metadata, created string
	if err := rows.Scan(append([]any{&attachment.ID, &attachment.OwnerAccountID, &conversationID, &attachment.StorageKey, &attachment.CiphertextSHA256, &attachment.SizeBytes, &metadata, &created}, extra...)...); err != nil {
		return domain.AttachmentEnvelope{}, err
	}
	attachment.ConversationID = stringPtr(conversationID)
	attachment.CryptoMetadata = json.RawMessage(metadata)
	attachment.CreatedAt = parseTime(created)
	return attachment, nil
}

// scanBackup reads the standard backup columns, then any extra columns
// into extra.
func scanBackup(rows scanner, extra ...any) (domain.BackupBlob, error) {
	var backup domain.BackupBlob
	var deviceID sql.NullString
	var metadata, created string
	if err := rows.Scan(append([]any{&backup.ID, &backup.AccountID, &deviceID, &backup.StorageKey, &backup.CiphertextSHA256, &backup.SizeBytes, &metadata, &created}, extra...)...); err != nil {
		return domain.BackupBlob{}, err
	}
	backup.DeviceID = stringPtr(deviceID)
	backup.KeyDerivationMetadata = json.RawMessage(metadata)
	backup.CreatedAt = parseTime(created)
	return backup, nil
}

func scanCall(rows scanner) (domain.CallSession, error) {
	var call domain.CallSession
	var metadata, created string
	var ended, expires sql.NullString
	if err := rows.Scan(&call.ID, &call.ConversationID, &call.CreatedBy, &call.InvitedAccountID, &call.State, &metadata, &created, &ended, &expires, &call.Version, &call.CreateActionID, &call.CreateActionHash, &call.LastActionID, &call.LastActionHash); err != nil {
		return domain.CallSession{}, err
	}
	call.Metadata = json.RawMessage(metadata)
	call.CreatedAt = parseTime(created)
	call.EndedAt = parseOptionalTime(ended)
	call.ExpiresAt = parseOptionalTime(expires)
	return call, nil
}

func scanSyncEvent(rows scanner) (domain.SyncEvent, error) {
	var event domain.SyncEvent
	var accountID, conversationID, created sql.NullString
	var payload string
	if err := rows.Scan(&event.ID, &event.Type, &accountID, &conversationID, &payload, &created); err != nil {
		return domain.SyncEvent{}, err
	}
	event.AccountID = stringPtr(accountID)
	if conversationID.Valid {
		event.ConversationID = conversationID.String
	}
	event.Payload = json.RawMessage(payload)
	event.CreatedAt = parseTime(created.String)
	return event, nil
}

func nullableString(value *string) sql.NullString {
	if value == nil || strings.TrimSpace(*value) == "" {
		return sql.NullString{}
	}
	return sql.NullString{String: strings.TrimSpace(*value), Valid: true}
}

func nullableEmptyString(value string) sql.NullString {
	if strings.TrimSpace(value) == "" {
		return sql.NullString{}
	}
	return sql.NullString{String: strings.TrimSpace(value), Valid: true}
}

func nullableTime(value *time.Time) sql.NullString {
	if value == nil {
		return sql.NullString{}
	}
	return sql.NullString{String: formatTime(value.UTC()), Valid: true}
}

func nullableInt64(value *int64) sql.NullInt64 {
	if value == nil {
		return sql.NullInt64{}
	}
	return sql.NullInt64{Int64: *value, Valid: true}
}

func nullableBytes(value []byte) interface{} {
	if len(value) == 0 {
		return nil
	}
	return value
}

func stringPtr(value sql.NullString) *string {
	if !value.Valid {
		return nil
	}
	v := value.String
	return &v
}

func parseOptionalTime(value sql.NullString) *time.Time {
	if !value.Valid {
		return nil
	}
	t := parseTime(value.String)
	return &t
}

func parseTime(value string) time.Time {
	t, err := time.Parse(time.RFC3339Nano, value)
	if err != nil {
		return time.Time{}
	}
	return t
}

func nowString() string {
	return formatTime(time.Now().UTC())
}

func formatTime(t time.Time) string {
	return t.UTC().Format("2006-01-02T15:04:05.000000000Z")
}
