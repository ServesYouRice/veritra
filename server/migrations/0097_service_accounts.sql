-- M6 service accounts (docs/sdk.md §5, D139). A service account is an
-- ordinary account with kind 'service', owned by a human account, with no
-- password: its devices sign a server challenge for short-lived scoped
-- tokens. Nothing here stores or reads message content.
--
-- This migration rebuilds enrollment_reservations, so it is a contract step
-- (docs/operations.md, "The rollback rule"): going back past it is roll
-- forward or restore, never a revert. A revert would also hand any live
-- service token to a binary that reads it as an unscoped session.

-- kind and owner_account_id are fixed at insert (trigger below). A service
-- account always names its owner, a person never does, and a service account
-- is always role 'member'.
ALTER TABLE accounts ADD COLUMN kind TEXT NOT NULL DEFAULT 'person' CHECK(kind IN ('person', 'service'));
ALTER TABLE accounts ADD COLUMN owner_account_id TEXT REFERENCES accounts(id)
  CHECK((kind = 'service') = (owner_account_id IS NOT NULL) AND (kind = 'person' OR role = 'member'));
CREATE INDEX idx_accounts_owner ON accounts(owner_account_id) WHERE owner_account_id IS NOT NULL;
CREATE TRIGGER accounts_kind_fixed
BEFORE UPDATE OF kind, owner_account_id ON accounts
WHEN NEW.kind IS NOT OLD.kind OR NEW.owner_account_id IS NOT OLD.owner_account_id
BEGIN
  SELECT RAISE(ABORT, 'account kind is fixed');
END;

-- One-use enrollment codes an owner or admin creates for one service
-- account. Only the code's hash is kept (as for invites, invite_code_hash.go);
-- the code is shown once. A code is bound to its creator and the username it
-- was made for, and expires within seven days.
CREATE TABLE service_enrollment_codes (
  id TEXT PRIMARY KEY,
  code_hash TEXT NOT NULL UNIQUE CHECK(length(code_hash) = 64),
  owner_account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  username TEXT NOT NULL CHECK(length(username) BETWEEN 3 AND 32),
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  consumed_at TEXT,
  account_id TEXT REFERENCES accounts(id) ON DELETE SET NULL
);
-- At most one unused code per username at a time.
CREATE UNIQUE INDEX idx_service_enrollment_codes_live_username
ON service_enrollment_codes(username) WHERE consumed_at IS NULL;
CREATE INDEX idx_service_enrollment_codes_expiry ON service_enrollment_codes(expires_at, id);

-- Enrollment reservations gain the 'service' kind, bound to the code that
-- reserved them (as 'register' is bound to its invite).
CREATE TABLE enrollment_reservations_new (
  id TEXT PRIMARY KEY,
  kind TEXT NOT NULL CHECK(kind IN ('owner', 'register', 'recovery', 'service')),
  account_id TEXT NOT NULL,
  device_id TEXT NOT NULL UNIQUE,
  invite_id TEXT REFERENCES invites(id) ON DELETE CASCADE,
  challenge BLOB NOT NULL CHECK(length(challenge) BETWEEN 32 AND 1024),
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  consumed_at TEXT,
  service_enrollment_id TEXT REFERENCES service_enrollment_codes(id) ON DELETE CASCADE,
  CHECK((kind = 'service') = (service_enrollment_id IS NOT NULL))
);
INSERT INTO enrollment_reservations_new(id, kind, account_id, device_id, invite_id, challenge, created_at, expires_at, consumed_at)
SELECT id, kind, account_id, device_id, invite_id, challenge, created_at, expires_at, consumed_at FROM enrollment_reservations;
DROP TABLE enrollment_reservations;
ALTER TABLE enrollment_reservations_new RENAME TO enrollment_reservations;
CREATE UNIQUE INDEX idx_enrollment_reservations_account
ON enrollment_reservations(account_id) WHERE kind <> 'recovery';
CREATE INDEX idx_enrollment_reservations_expiry
ON enrollment_reservations(expires_at, id)
WHERE consumed_at IS NULL;
CREATE INDEX idx_enrollment_reservations_retention
ON enrollment_reservations(expires_at, consumed_at, id);

-- Scopes of a service session: NULL for every person session (full rights,
-- as before), and a canonical sorted comma list for a service token.
ALTER TABLE sessions ADD COLUMN scopes TEXT CHECK(scopes IS NULL OR length(scopes) BETWEEN 1 AND 256);

-- Sign-in challenges for service devices: one use, about a minute.
CREATE TABLE service_auth_challenges (
  id TEXT PRIMARY KEY,
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  challenge BLOB NOT NULL CHECK(length(challenge) = 32),
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  used_at TEXT
);
CREATE INDEX idx_service_auth_challenges_device ON service_auth_challenges(device_id, created_at);
CREATE INDEX idx_service_auth_challenges_expiry ON service_auth_challenges(expires_at, id);

-- Consent backstop (D106): a service account is only ever a plain member
-- of a plain group conversation, never of a DM, a community or a channel,
-- and never an admin or owner (so neither a transfer nor succession hands it
-- a group). The store refuses these first with a typed error; these catch
-- any path that does not.
CREATE TRIGGER memberships_service_accounts_groups_only
BEFORE INSERT ON memberships
WHEN EXISTS (SELECT 1 FROM accounts WHERE id = NEW.account_id AND kind = 'service')
  AND (NEW.role <> 'member'
       OR NEW.conversation_id IS NULL
       OR NOT EXISTS (SELECT 1 FROM conversations
                      WHERE id = NEW.conversation_id AND kind = 'group' AND community_id IS NULL))
BEGIN
  SELECT RAISE(ABORT, 'service_account_not_allowed');
END;
CREATE TRIGGER memberships_service_accounts_member_role
BEFORE UPDATE OF role ON memberships
WHEN NEW.role <> 'member'
  AND EXISTS (SELECT 1 FROM accounts WHERE id = NEW.account_id AND kind = 'service')
BEGIN
  SELECT RAISE(ABORT, 'service_account_not_allowed');
END;
