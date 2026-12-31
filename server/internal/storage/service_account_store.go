package storage

import (
	"context"
	"crypto/rand"
	"database/sql"
	"errors"
	"strings"
	"time"

	"private-messenger/server/internal/domain"
)

// M6 service accounts (docs/sdk.md §5, D139, migration 0097). A service
// account is an ordinary account of kind 'service', owned by a person, with
// an ordinary MLS device and no password or device secret. Its device signs
// a server challenge (internal/serviceauth) for a short-lived scoped token.

const (
	// ServiceEnrollmentDefaultLifetime and ServiceEnrollmentMaxLifetime bound
	// a service enrollment code.
	ServiceEnrollmentDefaultLifetime = 24 * time.Hour
	ServiceEnrollmentMaxLifetime     = 7 * 24 * time.Hour
	// ServiceChallengeLifetime is how long a sign-in challenge can be used.
	ServiceChallengeLifetime = 60 * time.Second
	// ServiceChallengeBytes is the size of a sign-in challenge.
	ServiceChallengeBytes = 32
	// ServiceChallengeIssuesPerMinute is how many challenges one device is
	// issued in serviceChallengeIssueWindow. Past it the route answers with
	// the same decoy a device that does not exist gets and stores nothing,
	// so asking in a bot's name can delay its next sign-in but never takes
	// away a challenge it already holds.
	ServiceChallengeIssuesPerMinute = 30
	// ServiceChallengesPerDevice caps the challenges a device holds, as a
	// backstop only: a challenge lives no longer than the issue window, so
	// the issue rate keeps a device far below the cap and the oldest-first
	// eviction never runs (TestServiceChallengeCapIsUnreachable).
	ServiceChallengesPerDevice = 64
	// ServiceTokenLifetime is a service token's whole life: it is never
	// extended by use and never carries recent authentication.
	ServiceTokenLifetime = 15 * time.Minute
	// serviceChallengeIssueWindow is the window ServiceChallengeIssuesPerMinute
	// counts over. It must be at least ServiceChallengeLifetime, so every
	// challenge still stored is counted.
	serviceChallengeIssueWindow = time.Minute

	// servicePasswordMarker is the password hash a service account holds:
	// not a hash, so no password can ever match it (deleted accounts use
	// the same marker).
	servicePasswordMarker = "!"
)

var (
	// ErrServiceAccountNotAllowed is a service account where none may be:
	// a DM, a community or channel, or a role above member (D106).
	ErrServiceAccountNotAllowed = errors.New("service account not allowed here")
	// ErrUsernameTaken is a username an account or a live enrollment code
	// already holds.
	ErrUsernameTaken = errors.New("username taken")
	// ErrServiceEnrollmentInvalid is an unknown, used or expired code.
	ErrServiceEnrollmentInvalid = errors.New("invalid service enrollment code")
)

// IsServiceAccountNotAllowed reports ErrServiceAccountNotAllowed, including
// the refusal of migration 0097's membership triggers, which reach Go as
// a database error carrying the same code.
func IsServiceAccountNotAllowed(err error) bool {
	return errors.Is(err, ErrServiceAccountNotAllowed) ||
		(err != nil && strings.Contains(err.Error(), "service_account_not_allowed"))
}

// memberKindLabel is the kind shown to clients: "service" for a service
// account and empty (omitted) for a person, so older clients see nothing new.
func memberKindLabel(kind string) string {
	if kind == domain.AccountKindService {
		return domain.AccountKindService
	}
	return ""
}

type rowQueryerContext interface {
	QueryRowContext(ctx context.Context, query string, args ...interface{}) *sql.Row
}

// isServiceAccountTx reports whether accountID is a service account. An
// unknown id is not one.
func isServiceAccountTx(ctx context.Context, q rowQueryerContext, accountID string) (bool, error) {
	var service bool
	err := q.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM accounts WHERE id = ? AND kind = 'service')`, strings.TrimSpace(accountID)).Scan(&service)
	return service, err
}

// serviceMembershipAllowedTx refuses a service account joining anything but
// a plain group conversation.
func serviceMembershipAllowedTx(ctx context.Context, tx *sql.Tx, conversationID, accountID string) error {
	service, err := isServiceAccountTx(ctx, tx, accountID)
	if err != nil || !service {
		return err
	}
	var plainGroup bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM conversations WHERE id = ? AND kind = 'group' AND community_id IS NULL)`, conversationID).Scan(&plainGroup); err != nil {
		return err
	}
	if !plainGroup {
		return ErrServiceAccountNotAllowed
	}
	return nil
}

// ServiceEnrollmentCode is a code as created; Code is returned once and
// never stored.
type ServiceEnrollmentCode struct {
	ID             string
	Code           string
	OwnerAccountID string
	ExpiresAt      time.Time
}

// CreateServiceEnrollmentCode makes a one-use code that enrols one service
// account named username, owned by ownerAccountID, which must be an active
// person with the owner or admin role. The username must be free: no
// account (deleted ones included, as for registration) and no other live
// code holds it.
func (s *Store) CreateServiceEnrollmentCode(ctx context.Context, ownerAccountID, username string, lifetime time.Duration) (ServiceEnrollmentCode, error) {
	if lifetime <= 0 {
		lifetime = ServiceEnrollmentDefaultLifetime
	}
	if lifetime > ServiceEnrollmentMaxLifetime {
		return ServiceEnrollmentCode{}, ErrInvalidInput
	}
	username = domain.NormalizeUsername(username)
	code, err := domain.NewInviteCode()
	if err != nil {
		return ServiceEnrollmentCode{}, err
	}
	id, err := domain.NewID("svcenr")
	if err != nil {
		return ServiceEnrollmentCode{}, err
	}
	now := time.Now().UTC()
	expiresAt := now.Add(lifetime)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ServiceEnrollmentCode{}, err
	}
	defer tx.Rollback()
	if err := requireServiceManagerTx(ctx, tx, ownerAccountID); err != nil {
		return ServiceEnrollmentCode{}, err
	}
	var taken bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM accounts WHERE username = ?)`, username).Scan(&taken); err != nil {
		return ServiceEnrollmentCode{}, err
	}
	if taken {
		return ServiceEnrollmentCode{}, ErrUsernameTaken
	}
	// An expired, unused code no longer holds its username.
	if _, err := tx.ExecContext(ctx, `DELETE FROM service_enrollment_codes WHERE username = ? AND consumed_at IS NULL AND expires_at <= ?`, username, formatTime(now)); err != nil {
		return ServiceEnrollmentCode{}, err
	}
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM service_enrollment_codes WHERE username = ? AND consumed_at IS NULL)`, username).Scan(&taken); err != nil {
		return ServiceEnrollmentCode{}, err
	}
	if taken {
		return ServiceEnrollmentCode{}, ErrUsernameTaken
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO service_enrollment_codes(id, code_hash, owner_account_id, username, created_at, expires_at) VALUES(?, ?, ?, ?, ?, ?)`,
		id, inviteCodeHash(code), ownerAccountID, username, formatTime(now), formatTime(expiresAt)); err != nil {
		return ServiceEnrollmentCode{}, err
	}
	if err := tx.Commit(); err != nil {
		return ServiceEnrollmentCode{}, err
	}
	return ServiceEnrollmentCode{ID: id, Code: code, OwnerAccountID: ownerAccountID, ExpiresAt: expiresAt}, nil
}

// requireServiceManagerTx refuses anyone but an active person with the
// instance owner or admin role.
func requireServiceManagerTx(ctx context.Context, q rowQueryerContext, accountID string) error {
	var role string
	err := q.QueryRowContext(ctx, `SELECT role FROM accounts WHERE id = ? AND kind = 'person' AND status = 'active' AND deleted_at IS NULL`, accountID).Scan(&role)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrForbidden
	}
	if err != nil {
		return err
	}
	if !domain.CanManageInvites(role) {
		return ErrForbidden
	}
	return nil
}

type liveServiceEnrollment struct {
	id, ownerAccountID, username string
}

func liveServiceEnrollmentTx(ctx context.Context, q rowQueryerContext, code string) (liveServiceEnrollment, error) {
	var live liveServiceEnrollment
	err := q.QueryRowContext(ctx, `SELECT id, owner_account_id, username FROM service_enrollment_codes
		WHERE code_hash = ? AND consumed_at IS NULL AND expires_at > ?`,
		inviteCodeHash(code), nowString()).Scan(&live.id, &live.ownerAccountID, &live.username)
	if errors.Is(err, sql.ErrNoRows) {
		return liveServiceEnrollment{}, ErrServiceEnrollmentInvalid
	}
	return live, err
}

// ReserveServiceEnrollment reserves the enrollment (account id, device id,
// challenge) a live service enrollment code allows, as
// ReserveRegistrationEnrollment does for an invite.
func (s *Store) ReserveServiceEnrollment(ctx context.Context, code string) (EnrollmentReservation, error) {
	if strings.TrimSpace(code) == "" {
		return EnrollmentReservation{}, ErrServiceEnrollmentInvalid
	}
	live, err := liveServiceEnrollmentTx(ctx, s.db, code)
	if err != nil {
		return EnrollmentReservation{}, err
	}
	accountID, err := domain.NewID("acct")
	if err != nil {
		return EnrollmentReservation{}, err
	}
	reservation, err := s.createEnrollmentReservationWith(ctx, "service", nil, &live.id, accountID)
	if err != nil {
		// Cancelled since it was read: the reservation has no code to point at.
		if _, gone := liveServiceEnrollmentTx(ctx, s.db, code); errors.Is(gone, ErrServiceEnrollmentInvalid) {
			return EnrollmentReservation{}, gone
		}
		return EnrollmentReservation{}, err
	}
	return reservation, nil
}

// RegisterServiceInput is a service device's enrollment.
type RegisterServiceInput struct {
	EnrollmentReservationID string
	EnrollmentCode          string
	DeviceName              string
	KeyPackage              []byte
	SigningKey              []byte
	// DeviceList is the optional change-1 genesis the new device signed.
	DeviceList []byte
}

// RegisterServiceAccount creates the service account a live code allows,
// with its one device, initial key package and optional genesis device
// list, and consumes the code and the reservation, all in one transaction.
// The account has no usable password, the device no device secret, and no
// session is created. The code's creator must still be an active owner or
// admin.
func (s *Store) RegisterServiceAccount(ctx context.Context, input RegisterServiceInput) (AccountDevice, error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return AccountDevice{}, err
	}
	defer tx.Rollback()
	live, err := liveServiceEnrollmentTx(ctx, tx, input.EnrollmentCode)
	if err != nil {
		return AccountDevice{}, err
	}
	reservation, err := enrollmentReservationForTx(ctx, tx, input.EnrollmentReservationID, "service")
	if err != nil {
		return AccountDevice{}, err
	}
	var boundCode sql.NullString
	if err := tx.QueryRowContext(ctx, `SELECT service_enrollment_id FROM enrollment_reservations WHERE id = ?`, reservation.ID).Scan(&boundCode); err != nil {
		return AccountDevice{}, err
	}
	if !boundCode.Valid || boundCode.String != live.id {
		return AccountDevice{}, ErrEnrollmentInvalid
	}
	if err := requireServiceManagerTx(ctx, tx, live.ownerAccountID); err != nil {
		return AccountDevice{}, ErrServiceEnrollmentInvalid
	}
	var taken bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM accounts WHERE username = ?)`, live.username).Scan(&taken); err != nil {
		return AccountDevice{}, err
	}
	if taken {
		return AccountDevice{}, ErrUsernameTaken
	}
	accountID := reservation.AccountID
	deviceID := reservation.DeviceID
	createdAt := nowString()
	deviceName := strings.TrimSpace(input.DeviceName)
	if _, err := tx.ExecContext(ctx, `INSERT INTO accounts(id, username, email, password_hash, role, status, created_at, kind, owner_account_id) VALUES(?, ?, NULL, ?, 'member', 'active', ?, 'service', ?)`,
		accountID, live.username, servicePasswordMarker, createdAt, live.ownerAccountID); err != nil {
		return AccountDevice{}, err
	}
	if _, err := tx.ExecContext(ctx, `INSERT INTO devices(id, account_id, name, key_package, signing_key, auth_secret_hash, created_at) VALUES(?, ?, ?, ?, ?, NULL, ?)`,
		deviceID, accountID, deviceName, input.KeyPackage, input.SigningKey, createdAt); err != nil {
		return AccountDevice{}, err
	}
	if err := insertInitialDeviceKeyPackage(ctx, tx, deviceID, input.KeyPackage, createdAt); err != nil {
		return AccountDevice{}, err
	}
	if _, err := optionalDeviceListTx(ctx, tx, accountID, input.DeviceList, genesisDeviceListRule(deviceID, input.SigningKey), false, createdAt); err != nil {
		return AccountDevice{}, err
	}
	result, err := tx.ExecContext(ctx, `UPDATE service_enrollment_codes SET consumed_at = ?, account_id = ? WHERE id = ? AND consumed_at IS NULL`, createdAt, accountID, live.id)
	if err != nil {
		return AccountDevice{}, err
	}
	if rows, _ := result.RowsAffected(); rows != 1 {
		return AccountDevice{}, ErrServiceEnrollmentInvalid
	}
	if err := consumeEnrollmentReservation(ctx, tx, reservation.ID); err != nil {
		return AccountDevice{}, err
	}
	if err := tx.Commit(); err != nil {
		return AccountDevice{}, err
	}
	created := parseTime(createdAt)
	return AccountDevice{
		Account: domain.Account{ID: accountID, Username: live.username, Role: domain.RoleMember, Status: "active", CreatedAt: created,
			Kind: domain.AccountKindService, OwnerAccountID: live.ownerAccountID},
		Device: domain.Device{ID: deviceID, AccountID: accountID, Name: deviceName, KeyPackage: input.KeyPackage, SigningKey: input.SigningKey, CreatedAt: created},
	}, nil
}

// liveServiceDevice is the SQL tail that admits only an active device of an
// active service account whose owner is an active person (aliases d, a).
const liveServiceDevice = `
		  AND d.revoked_at IS NULL AND d.signing_key IS NOT NULL
		  AND a.kind = 'service' AND a.status = 'active' AND a.deleted_at IS NULL
		  AND EXISTS (SELECT 1 FROM accounts o WHERE o.id = a.owner_account_id
		              AND o.kind = 'person' AND o.status = 'active' AND o.deleted_at IS NULL)`

// ServiceChallenge is an issued sign-in challenge.
type ServiceChallenge struct {
	ID        string
	Challenge []byte
	ExpiresAt time.Time
}

// IssueServiceChallenge stores a fresh challenge for deviceID when it is a
// live service device that has been issued fewer than
// ServiceChallengeIssuesPerMinute challenges in the last minute, and returns
// ErrNotFound otherwise (the caller answers with a decoy, the same shape).
//
// Every call runs the same transaction, live device or not: the same reads,
// the same deletes (which take the write lock) and a commit; only the insert
// is left out for a decoy. What still differs is that committing a stored
// challenge writes a page to the WAL and a decoy writes none
// (docs/operations.md, "Service accounts").
func (s *Store) IssueServiceChallenge(ctx context.Context, deviceID string) (ServiceChallenge, error) {
	deviceID = strings.TrimSpace(deviceID)
	challenge := make([]byte, ServiceChallengeBytes)
	if _, err := rand.Read(challenge); err != nil {
		return ServiceChallenge{}, err
	}
	id, err := domain.NewID("svcch")
	if err != nil {
		return ServiceChallenge{}, err
	}
	now := time.Now().UTC()
	expiresAt := now.Add(ServiceChallengeLifetime)
	nowValue := formatTime(now)
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ServiceChallenge{}, err
	}
	defer tx.Rollback()
	var live bool
	if err := tx.QueryRowContext(ctx, `SELECT EXISTS(SELECT 1 FROM devices d JOIN accounts a ON a.id = d.account_id
		WHERE d.id = ?`+liveServiceDevice+`)`, deviceID).Scan(&live); err != nil {
		return ServiceChallenge{}, err
	}
	// Only an expired challenge goes here. A used one stays until it
	// expires, so it still counts toward the issue rate below.
	if _, err := tx.ExecContext(ctx, `DELETE FROM service_auth_challenges WHERE device_id = ? AND expires_at <= ?`, deviceID, nowValue); err != nil {
		return ServiceChallenge{}, err
	}
	var recent int
	if err := tx.QueryRowContext(ctx, `SELECT COUNT(*) FROM service_auth_challenges WHERE device_id = ? AND created_at > ?`,
		deviceID, formatTime(now.Add(-serviceChallengeIssueWindow))).Scan(&recent); err != nil {
		return ServiceChallenge{}, err
	}
	// Backstop cap (ServiceChallengesPerDevice): leave room for one more.
	if _, err := tx.ExecContext(ctx, `DELETE FROM service_auth_challenges WHERE id IN (
		SELECT id FROM service_auth_challenges WHERE device_id = ?
		ORDER BY created_at DESC, id DESC LIMIT -1 OFFSET ?)`, deviceID, ServiceChallengesPerDevice-1); err != nil {
		return ServiceChallenge{}, err
	}
	issue := live && recent < ServiceChallengeIssuesPerMinute
	if issue {
		if _, err := tx.ExecContext(ctx, `INSERT INTO service_auth_challenges(id, device_id, challenge, created_at, expires_at) VALUES(?, ?, ?, ?, ?)`,
			id, deviceID, challenge, nowValue, formatTime(expiresAt)); err != nil {
			return ServiceChallenge{}, err
		}
	}
	if err := tx.Commit(); err != nil {
		return ServiceChallenge{}, err
	}
	if !issue {
		return ServiceChallenge{}, ErrNotFound
	}
	return ServiceChallenge{ID: id, Challenge: challenge, ExpiresAt: expiresAt}, nil
}

// ServiceChallengeProof is what a token request is checked against: the
// challenge it answered and the device's stored credential key and ids.
type ServiceChallengeProof struct {
	Challenge  []byte
	AccountID  string
	DeviceID   string
	SigningKey []byte
}

// ConsumeServiceChallenge uses up challenge challengeID of deviceID, whatever
// the signature then shows, and returns what the signature must match. An
// unknown, used, expired or other device's challenge, or a device that is
// no longer a live service device, is ErrUnauthorized.
func (s *Store) ConsumeServiceChallenge(ctx context.Context, challengeID, deviceID string) (ServiceChallengeProof, error) {
	challengeID = strings.TrimSpace(challengeID)
	deviceID = strings.TrimSpace(deviceID)
	if challengeID == "" || deviceID == "" {
		return ServiceChallengeProof{}, ErrUnauthorized
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return ServiceChallengeProof{}, err
	}
	defer tx.Rollback()
	now := nowString()
	proof := ServiceChallengeProof{DeviceID: deviceID}
	err = tx.QueryRowContext(ctx, `UPDATE service_auth_challenges SET used_at = ?
		WHERE id = ? AND device_id = ? AND used_at IS NULL AND expires_at > ?
		RETURNING challenge`, now, challengeID, deviceID, now).Scan(&proof.Challenge)
	if errors.Is(err, sql.ErrNoRows) {
		return ServiceChallengeProof{}, ErrUnauthorized
	}
	if err != nil {
		return ServiceChallengeProof{}, err
	}
	err = tx.QueryRowContext(ctx, `SELECT a.id, d.signing_key FROM devices d JOIN accounts a ON a.id = d.account_id
		WHERE d.id = ?`+liveServiceDevice, deviceID).Scan(&proof.AccountID, &proof.SigningKey)
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return ServiceChallengeProof{}, err
	}
	// The challenge is spent either way.
	if commitErr := tx.Commit(); commitErr != nil {
		return ServiceChallengeProof{}, commitErr
	}
	if errors.Is(err, sql.ErrNoRows) {
		return ServiceChallengeProof{}, ErrUnauthorized
	}
	return proof, nil
}

// CreateServiceSession stores a service token's session: scopes (canonical,
// non-empty), ServiceTokenLifetime from now with no idle extension, no
// recent authentication. It inserts nothing, and returns ErrUnauthorized,
// unless the device is still a live service device of accountID.
func (s *Store) CreateServiceSession(ctx context.Context, tokenHash, accountID, deviceID string, scopes []string) (time.Time, error) {
	canonical, err := domain.ParseScopes(scopes)
	if err != nil || tokenHash == "" {
		return time.Time{}, ErrInvalidInput
	}
	now := time.Now().UTC()
	nowValue := formatTime(now)
	expiresAt := now.Add(ServiceTokenLifetime)
	expires := formatTime(expiresAt)
	result, err := s.db.ExecContext(ctx, `INSERT INTO sessions(token_hash, account_id, device_id, expires_at, created_at, recent_auth_at, last_used_at, absolute_expires_at, scopes)
		SELECT ?, a.id, d.id, ?, ?, NULL, ?, ?, ? FROM devices d JOIN accounts a ON a.id = d.account_id
		WHERE d.id = ? AND a.id = ?`+liveServiceDevice,
		tokenHash, expires, nowValue, nowValue, expires, domain.ScopesColumn(canonical), deviceID, accountID)
	if err != nil {
		return time.Time{}, err
	}
	if rows, _ := result.RowsAffected(); rows != 1 {
		return time.Time{}, ErrUnauthorized
	}
	return expiresAt, nil
}

// ServiceAccountRecord is one service account and who may manage it.
type ServiceAccountRecord struct {
	ID             string
	OwnerAccountID string
	Status         string
}

// ServiceAccount returns a service account that is not deleted, or
// ErrNotFound.
func (s *Store) ServiceAccount(ctx context.Context, accountID string) (ServiceAccountRecord, error) {
	record := ServiceAccountRecord{}
	err := s.db.QueryRowContext(ctx, `SELECT id, owner_account_id, status FROM accounts WHERE id = ? AND kind = 'service' AND deleted_at IS NULL`,
		strings.TrimSpace(accountID)).Scan(&record.ID, &record.OwnerAccountID, &record.Status)
	if errors.Is(err, sql.ErrNoRows) {
		return ServiceAccountRecord{}, ErrNotFound
	}
	return record, err
}

// ServiceAccountListMax is how many service accounts, and how many open
// enrollment codes, one listing names.
const ServiceAccountListMax = 500

// ListServiceAccounts lists service accounts with their devices, and the
// enrollment codes that can still be used: those ownerAccountID owns, or
// every one when all is set (instance owner or admin). Deleted accounts are
// left out. Those with a live device come first, so a list that is cut at
// ServiceAccountListMax drops the revoked ones before any that can still
// sign in; Truncated says that it was cut.
func (s *Store) ListServiceAccounts(ctx context.Context, ownerAccountID string, all bool) (domain.ServiceAccountList, error) {
	list := domain.ServiceAccountList{ServiceAccounts: []domain.ServiceAccount{}, EnrollmentCodes: []domain.ServiceEnrollmentCodeInfo{}}
	tx, err := s.db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return list, err
	}
	defer tx.Rollback()
	index := map[string]int{}
	err = queryEach(ctx, tx, func(rows *sql.Rows) error {
		if len(list.ServiceAccounts) == ServiceAccountListMax {
			list.Truncated = true
			return nil
		}
		account := domain.ServiceAccount{Devices: []domain.ServiceAccountDevice{}}
		var created string
		if err := rows.Scan(&account.ID, &account.Username, &account.OwnerAccountID, &account.Status, &created, &account.OwnerSuspended); err != nil {
			return err
		}
		account.CreatedAt = parseTime(created)
		index[account.ID] = len(list.ServiceAccounts)
		list.ServiceAccounts = append(list.ServiceAccounts, account)
		return nil
	}, `SELECT a.id, a.username, a.owner_account_id, a.status, a.created_at,
		NOT EXISTS (SELECT 1 FROM accounts o WHERE o.id = a.owner_account_id AND o.status = 'active' AND o.deleted_at IS NULL)
		FROM accounts a
		WHERE a.kind = 'service' AND a.deleted_at IS NULL AND (? OR a.owner_account_id = ?)
		ORDER BY EXISTS (SELECT 1 FROM devices d WHERE d.account_id = a.id AND d.revoked_at IS NULL) DESC, a.created_at, a.id
		LIMIT ?`, all, ownerAccountID, ServiceAccountListMax+1)
	if err != nil {
		return list, err
	}
	err = queryEach(ctx, tx, func(rows *sql.Rows) error {
		var device domain.ServiceAccountDevice
		var accountID, created string
		var revoked sql.NullString
		if err := rows.Scan(&device.ID, &accountID, &created, &revoked); err != nil {
			return err
		}
		position, ok := index[accountID]
		if !ok {
			return nil
		}
		device.CreatedAt = parseTime(created)
		device.RevokedAt = parseOptionalTime(revoked)
		list.ServiceAccounts[position].Devices = append(list.ServiceAccounts[position].Devices, device)
		return nil
	}, `SELECT d.id, d.account_id, d.created_at, d.revoked_at FROM devices d
		JOIN accounts a ON a.id = d.account_id
		WHERE a.kind = 'service' AND a.deleted_at IS NULL AND (? OR a.owner_account_id = ?)
		ORDER BY d.created_at, d.id`, all, ownerAccountID)
	if err != nil {
		return list, err
	}
	// Never the code's hash: a listing holds nothing a code can be found from.
	err = queryEach(ctx, tx, func(rows *sql.Rows) error {
		if len(list.EnrollmentCodes) == ServiceAccountListMax {
			list.Truncated = true
			return nil
		}
		var code domain.ServiceEnrollmentCodeInfo
		var created, expires string
		if err := rows.Scan(&code.ID, &code.Username, &code.OwnerAccountID, &created, &expires); err != nil {
			return err
		}
		code.CreatedAt = parseTime(created)
		code.ExpiresAt = parseTime(expires)
		list.EnrollmentCodes = append(list.EnrollmentCodes, code)
		return nil
	}, `SELECT id, username, owner_account_id, created_at, expires_at FROM service_enrollment_codes
		WHERE consumed_at IS NULL AND expires_at > ? AND (? OR owner_account_id = ?)
		ORDER BY expires_at, id LIMIT ?`, nowString(), all, ownerAccountID, ServiceAccountListMax+1)
	return list, err
}

// queryEach runs each for every row of query.
func queryEach(ctx context.Context, tx *sql.Tx, each func(*sql.Rows) error, query string, args ...interface{}) error {
	rows, err := tx.QueryContext(ctx, query, args...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		if err := each(rows); err != nil {
			return err
		}
	}
	return rows.Err()
}

// CancelServiceEnrollmentCode drops an enrollment code nobody used yet, and
// with it any enrollment that code reserved: a bot program half way through
// is refused too. The code's name is free again. Only the code's creator, or
// anyone when all is set (instance owner or admin), may; every other id,
// a used code's included, is ErrNotFound. The audit row holds ids only.
func (s *Store) CancelServiceEnrollmentCode(ctx context.Context, actorAccountID string, all bool, codeID string) error {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	var owner string
	// enrollment_reservations.service_enrollment_id cascades.
	err = tx.QueryRowContext(ctx, `DELETE FROM service_enrollment_codes
		WHERE id = ? AND consumed_at IS NULL AND (? OR owner_account_id = ?)
		RETURNING owner_account_id`, strings.TrimSpace(codeID), all, actorAccountID).Scan(&owner)
	if errors.Is(err, sql.ErrNoRows) {
		return ErrNotFound
	}
	if err != nil {
		return err
	}
	if err := insertAuditEvent(ctx, tx, &actorAccountID, "service_account.enrollment_cancelled",
		map[string]string{"owner_account_id": owner, "enrollment_id": strings.TrimSpace(codeID)}); err != nil {
		return err
	}
	return tx.Commit()
}

// RevokeServiceDevice revokes one device of a service account, as
// RevokeDeviceWithDeviceList does. already is true, and nothing changed,
// when it was revoked before: there is then no event to announce and nothing
// to log a second time. The audit rows, in actorAccountID's name, commit with
// the revocation, as nothing would write them later.
func (s *Store) RevokeServiceDevice(ctx context.Context, actorAccountID, accountID, deviceID string) (revoked AccountDeviceRevocation, already bool, err error) {
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return AccountDeviceRevocation{}, false, err
	}
	defer tx.Rollback()
	err = tx.QueryRowContext(ctx, `SELECT revoked_at IS NOT NULL FROM devices WHERE id = ? AND account_id = ?`, deviceID, accountID).Scan(&already)
	if errors.Is(err, sql.ErrNoRows) {
		return AccountDeviceRevocation{}, false, ErrNotFound
	}
	if err != nil || already {
		return AccountDeviceRevocation{}, already, err
	}
	eventID, queued, err := revokeDeviceQueuedTx(ctx, tx, accountID, deviceID, "device.revoked", nowString())
	if err != nil {
		return AccountDeviceRevocation{}, false, err
	}
	if err := auditServiceDeviceRevokedTx(ctx, tx, actorAccountID, accountID, deviceID); err != nil {
		return AccountDeviceRevocation{}, false, err
	}
	if err := tx.Commit(); err != nil {
		return AccountDeviceRevocation{}, false, err
	}
	return AccountDeviceRevocation{AccountID: accountID, DeviceID: deviceID, EventID: eventID, MLSRevocations: queued}, false, nil
}

func auditServiceDeviceRevokedTx(ctx context.Context, tx *sql.Tx, actorAccountID, accountID, deviceID string) error {
	if err := insertAuditEvent(ctx, tx, &actorAccountID, "device.revoked", map[string]string{"device_id": deviceID}); err != nil {
		return err
	}
	return insertAuditEvent(ctx, tx, &actorAccountID, "service_account.revoked", map[string]string{"account_id": accountID, "device_id": deviceID})
}

// SetServiceAccountStatus suspends or reactivates a service account. A
// suspension ends its sessions and drops its open challenges at once.
func (s *Store) SetServiceAccountStatus(ctx context.Context, accountID, status string, audit AuditEvent, actorAccountID string) error {
	if status != "active" && status != "suspended" {
		return ErrInvalidInput
	}
	tx, err := s.db.BeginTx(ctx, nil)
	if err != nil {
		return err
	}
	defer tx.Rollback()
	result, err := tx.ExecContext(ctx, `UPDATE accounts SET status = ? WHERE id = ? AND kind = 'service' AND deleted_at IS NULL`, status, accountID)
	if err != nil {
		return err
	}
	if rows, _ := result.RowsAffected(); rows != 1 {
		return ErrNotFound
	}
	if status == "suspended" {
		if _, err := tx.ExecContext(ctx, `DELETE FROM sessions WHERE account_id = ?`, accountID); err != nil {
			return err
		}
		if _, err := tx.ExecContext(ctx, `DELETE FROM service_auth_challenges WHERE device_id IN (SELECT id FROM devices WHERE account_id = ?)`, accountID); err != nil {
			return err
		}
	}
	if err := insertAuditEvent(ctx, tx, &actorAccountID, audit.Type, audit.Metadata); err != nil {
		return err
	}
	return tx.Commit()
}
