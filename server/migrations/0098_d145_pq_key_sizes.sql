-- D145: MLS is post-quantum only (MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87),
-- so a device's signing key is the leaf's ML-DSA-87 key: 2592 bytes, and its
-- signatures are 4627 bytes (docs/crypto.md, D145). The columns that held a
-- 32-byte Ed25519 device key, or a 64-byte signature by one, are widened to
-- exactly the new sizes, and the L1 statement cap follows the format 3
-- parser (server devicelist.MaxStatementBytes, 56 KiB). The recovery key and
-- the recovery-side columns (verified_auth_key) stay 32 bytes.
--
-- Classical data is not carried over. A device with an Ed25519 key cannot
-- sign in, publish a device list or join a post-quantum group, so a database
-- holding one cannot keep working, and deleting its rows here would leave
-- accounts with devices and no device list. The migration refuses instead:
-- it fails (and rolls back) while any row holds a classical device key, a
-- signature by one, or a device-list statement older than format 3. Reset
-- the instance's data first (docs/demo.md). An empty or new database
-- migrates as usual.
--
-- SQLite cannot change a column CHECK in place, so each table is rebuilt.
-- device_links_v3 and membership_invites have children that cascade on
-- delete, so the children are rebuilt with them (the new child points at the
-- new parent before the old tables go, and renaming the parent rewrites the
-- child's reference). DROP TABLE fires no triggers, and the blob usage
-- triggers on the history tables are recreated after their rows are copied,
-- so the usage counters do not move.

CREATE TEMP TABLE d145_guard (
  classical_rows INTEGER NOT NULL
    CONSTRAINT d145_classical_device_keys_present_reset_the_instance CHECK (classical_rows = 0)
);
INSERT INTO d145_guard(classical_rows) SELECT
  (SELECT COUNT(*) FROM devices WHERE signing_key IS NOT NULL AND length(signing_key) <> 2592) +
  (SELECT COUNT(*) FROM device_list_devices WHERE length(signing_key) <> 2592) +
  (SELECT COUNT(*) FROM device_list_versions WHERE length(statement) < 5 OR substr(statement, 5, 1) <> X'03') +
  (SELECT COUNT(*) FROM device_links_v3 WHERE signing_key IS NOT NULL AND length(signing_key) <> 2592) +
  (SELECT COUNT(*) FROM account_recovery_requests WHERE length(signing_key) <> 2592) +
  (SELECT COUNT(*) FROM membership_invites
    WHERE length(creator_signing_key) <> 2592
       OR (binding_signature IS NOT NULL AND length(binding_signature) <> 4627));
DROP TABLE d145_guard;

-- L1 device lists (0051, 0092).
CREATE TABLE device_list_devices_d145 (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  device_id TEXT NOT NULL,
  signing_key BLOB NOT NULL CHECK (length(signing_key) = 2592),
  added_version INTEGER NOT NULL CHECK (added_version >= 1),
  removed_version INTEGER CHECK (removed_version IS NULL OR removed_version > added_version),
  PRIMARY KEY (account_id, device_id),
  UNIQUE (account_id, signing_key)
) WITHOUT ROWID;
INSERT INTO device_list_devices_d145(account_id, device_id, signing_key, added_version, removed_version)
  SELECT account_id, device_id, signing_key, added_version, removed_version FROM device_list_devices;
DROP TABLE device_list_devices;
ALTER TABLE device_list_devices_d145 RENAME TO device_list_devices;

CREATE TABLE device_list_versions_d145 (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  version INTEGER NOT NULL CHECK (version >= 1),
  list_hash BLOB NOT NULL CHECK (length(list_hash) = 32),
  statement BLOB NOT NULL CHECK (length(statement) <= 57344),
  change INTEGER NOT NULL CHECK (change BETWEEN 1 AND 7),
  signer_device_id TEXT,
  created_at TEXT NOT NULL,
  PRIMARY KEY (account_id, version)
) WITHOUT ROWID;
INSERT INTO device_list_versions_d145(account_id, version, list_hash, statement, change, signer_device_id, created_at)
  SELECT account_id, version, list_hash, statement, change, signer_device_id, created_at FROM device_list_versions;
DROP TABLE device_list_versions;
ALTER TABLE device_list_versions_d145 RENAME TO device_list_versions;

-- K0 account recovery (0045).
CREATE TABLE account_recovery_requests_d145 (
  id TEXT PRIMARY KEY,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  device_id TEXT NOT NULL UNIQUE,
  device_name TEXT NOT NULL,
  key_package BLOB NOT NULL,
  signing_key BLOB NOT NULL CHECK(length(signing_key) = 2592),
  device_auth_hash TEXT NOT NULL CHECK(length(device_auth_hash) = 64),
  claim_token_hash TEXT NOT NULL UNIQUE CHECK(length(claim_token_hash) = 64),
  verified_password_hash TEXT NOT NULL,
  verified_auth_key BLOB NOT NULL CHECK(length(verified_auth_key) = 32),
  state TEXT NOT NULL CHECK(state IN ('waiting', 'completed', 'cancelled', 'expired')),
  created_at TEXT NOT NULL,
  ready_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  cancelled_by TEXT,
  completed_at TEXT
);
INSERT INTO account_recovery_requests_d145(id, account_id, device_id, device_name, key_package, signing_key, device_auth_hash,
    claim_token_hash, verified_password_hash, verified_auth_key, state, created_at, ready_at, expires_at, cancelled_by, completed_at)
  SELECT id, account_id, device_id, device_name, key_package, signing_key, device_auth_hash,
    claim_token_hash, verified_password_hash, verified_auth_key, state, created_at, ready_at, expires_at, cancelled_by, completed_at
  FROM account_recovery_requests;
DROP TABLE account_recovery_requests;
ALTER TABLE account_recovery_requests_d145 RENAME TO account_recovery_requests;
CREATE UNIQUE INDEX idx_account_recovery_requests_waiting
ON account_recovery_requests(account_id) WHERE state = 'waiting';
CREATE INDEX idx_account_recovery_requests_retention
ON account_recovery_requests(expires_at, id);

-- Membership invites (0048, 0066) and their join requests.
CREATE TABLE membership_invites_d145 (
  id TEXT PRIMARY KEY,
  community_id TEXT REFERENCES communities(id) ON DELETE CASCADE,
  conversation_id TEXT REFERENCES conversations(id) ON DELETE CASCADE,
  created_by TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  created_by_device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  creator_signing_key BLOB NOT NULL CHECK (length(creator_signing_key) = 2592),
  binding_tag TEXT NOT NULL CHECK (length(binding_tag) = 64),
  locator_hash TEXT NOT NULL UNIQUE CHECK (length(locator_hash) = 64),
  max_uses INTEGER NOT NULL CHECK (max_uses BETWEEN 1 AND 1000),
  uses INTEGER NOT NULL DEFAULT 0 CHECK (uses >= 0),
  expires_at TEXT NOT NULL,
  created_at TEXT NOT NULL,
  revoked_at TEXT,
  binding_signature BLOB CHECK (binding_signature IS NULL OR length(binding_signature) = 4627),
  CHECK ((community_id IS NULL) <> (conversation_id IS NULL))
);
INSERT INTO membership_invites_d145(id, community_id, conversation_id, created_by, created_by_device_id, creator_signing_key,
    binding_tag, locator_hash, max_uses, uses, expires_at, created_at, revoked_at, binding_signature)
  SELECT id, community_id, conversation_id, created_by, created_by_device_id, creator_signing_key,
    binding_tag, locator_hash, max_uses, uses, expires_at, created_at, revoked_at, binding_signature
  FROM membership_invites;
CREATE TABLE membership_join_requests_d145 (
  id TEXT PRIMARY KEY,
  invite_id TEXT NOT NULL REFERENCES membership_invites_d145(id) ON DELETE CASCADE,
  community_id TEXT REFERENCES communities(id) ON DELETE CASCADE,
  conversation_id TEXT REFERENCES conversations(id) ON DELETE CASCADE,
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  status TEXT NOT NULL CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled')),
  created_at TEXT NOT NULL,
  decided_by TEXT REFERENCES accounts(id) ON DELETE SET NULL,
  decided_at TEXT,
  CHECK ((community_id IS NULL) <> (conversation_id IS NULL)),
  CHECK ((status = 'pending') = (decided_at IS NULL))
);
INSERT INTO membership_join_requests_d145(id, invite_id, community_id, conversation_id, account_id, status, created_at, decided_by, decided_at)
  SELECT id, invite_id, community_id, conversation_id, account_id, status, created_at, decided_by, decided_at FROM membership_join_requests;
DROP TABLE membership_join_requests;
DROP TABLE membership_invites;
ALTER TABLE membership_invites_d145 RENAME TO membership_invites;
ALTER TABLE membership_join_requests_d145 RENAME TO membership_join_requests;
CREATE INDEX idx_membership_invites_community ON membership_invites(community_id, created_at) WHERE community_id IS NOT NULL;
CREATE INDEX idx_membership_invites_conversation ON membership_invites(conversation_id, created_at) WHERE conversation_id IS NOT NULL;
CREATE INDEX idx_membership_invites_creator ON membership_invites(created_by);
CREATE INDEX idx_membership_invites_retention ON membership_invites(expires_at);
CREATE UNIQUE INDEX uniq_join_request_pending_community ON membership_join_requests(account_id, community_id) WHERE status = 'pending' AND community_id IS NOT NULL;
CREATE UNIQUE INDEX uniq_join_request_pending_conversation ON membership_join_requests(account_id, conversation_id) WHERE status = 'pending' AND conversation_id IS NOT NULL;
CREATE INDEX idx_join_requests_community ON membership_join_requests(community_id, status, created_at) WHERE community_id IS NOT NULL;
CREATE INDEX idx_join_requests_conversation ON membership_join_requests(conversation_id, status, created_at) WHERE conversation_id IS NOT NULL;
CREATE INDEX idx_join_requests_account ON membership_join_requests(account_id, created_at);
CREATE INDEX idx_join_requests_invite ON membership_join_requests(invite_id);
CREATE INDEX idx_join_requests_retention ON membership_join_requests(decided_at) WHERE decided_at IS NOT NULL;

-- Device links (0038, 0083, 0090) and their history transfers (0039, 0084).
CREATE TABLE device_links_v3_d145 (
  id TEXT PRIMARY KEY,
  code TEXT NOT NULL UNIQUE CHECK(length(code) = 64),
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  source_device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  server_origin TEXT NOT NULL,
  create_ttl_seconds INTEGER NOT NULL CHECK(create_ttl_seconds BETWEEN 1 AND 1800),
  state TEXT NOT NULL CHECK(state IN ('pending','claimed','approved','consumed','revoked')),
  link_nonce BLOB NOT NULL CHECK(length(link_nonce) = 32),
  reservation_request_id TEXT CHECK(reservation_request_id IS NULL OR length(reservation_request_id) = 64),
  recipient_device_id TEXT UNIQUE,
  claim_challenge BLOB,
  device_name TEXT,
  key_package BLOB,
  signing_key BLOB CHECK(signing_key IS NULL OR length(signing_key) = 2592),
  transfer_public_key BLOB CHECK(transfer_public_key IS NULL OR length(transfer_public_key) = 32),
  transcript_hash BLOB CHECK(transcript_hash IS NULL OR length(transcript_hash) = 32),
  claim_tag BLOB CHECK(claim_tag IS NULL OR length(claim_tag) = 32),
  approval_tag BLOB CHECK(approval_tag IS NULL OR length(approval_tag) = 32),
  claim_token_hash TEXT UNIQUE CHECK(claim_token_hash IS NULL OR length(claim_token_hash) = 64),
  device_secret_hash TEXT CHECK(device_secret_hash IS NULL OR length(device_secret_hash) = 64),
  initial_session_token_hash TEXT UNIQUE CHECK(initial_session_token_hash IS NULL OR length(initial_session_token_hash) = 64),
  claim_request_hash TEXT CHECK(claim_request_hash IS NULL OR length(claim_request_hash) = 64),
  created_at TEXT NOT NULL,
  expires_at TEXT NOT NULL,
  claimed_at TEXT,
  approved_at TEXT,
  transfer_expires_at TEXT,
  completed_at TEXT,
  revoked_at TEXT,
  history_cancelled_at TEXT,
  source_commitment BLOB CHECK(source_commitment IS NULL OR length(source_commitment) = 32),
  recipient_random BLOB CHECK(recipient_random IS NULL OR length(recipient_random) = 32),
  source_random BLOB CHECK(source_random IS NULL OR length(source_random) = 32),
  revealed_at TEXT
);
INSERT INTO device_links_v3_d145(id, code, account_id, source_device_id, server_origin, create_ttl_seconds, state, link_nonce,
    reservation_request_id, recipient_device_id, claim_challenge, device_name, key_package, signing_key, transfer_public_key,
    transcript_hash, claim_tag, approval_tag, claim_token_hash, device_secret_hash, initial_session_token_hash, claim_request_hash,
    created_at, expires_at, claimed_at, approved_at, transfer_expires_at, completed_at, revoked_at, history_cancelled_at,
    source_commitment, recipient_random, source_random, revealed_at)
  SELECT id, code, account_id, source_device_id, server_origin, create_ttl_seconds, state, link_nonce,
    reservation_request_id, recipient_device_id, claim_challenge, device_name, key_package, signing_key, transfer_public_key,
    transcript_hash, claim_tag, approval_tag, claim_token_hash, device_secret_hash, initial_session_token_hash, claim_request_hash,
    created_at, expires_at, claimed_at, approved_at, transfer_expires_at, completed_at, revoked_at, history_cancelled_at,
    source_commitment, recipient_random, source_random, revealed_at
  FROM device_links_v3;
CREATE TABLE device_history_transfers_d145 (
 link_id TEXT PRIMARY KEY REFERENCES device_links_v3_d145(id) ON DELETE CASCADE,
 transfer_id TEXT NOT NULL UNIQUE,
 account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 source_device_id TEXT NOT NULL,
 recipient_device_id TEXT NOT NULL,
 claim_request_hash TEXT NOT NULL,
 transcript_hash BLOB NOT NULL,
 ciphertext_sha256 TEXT NOT NULL,
 size_bytes INTEGER NOT NULL CHECK(size_bytes BETWEEN 1 AND 104857600),
 handoff BLOB,
 handoff_sha256 TEXT NOT NULL,
 storage_key TEXT UNIQUE,
 chunk_digests BLOB,
 state TEXT NOT NULL CHECK(state IN ('active','acknowledged','cancelled','expired')),
 created_at TEXT NOT NULL,
 expires_at TEXT NOT NULL,
 terminal_at TEXT,
 CHECK((state='active' AND storage_key IS NOT NULL AND handoff IS NOT NULL) OR
       (state<>'active' AND storage_key IS NULL AND handoff IS NULL AND chunk_digests IS NULL))
);
INSERT INTO device_history_transfers_d145(link_id, transfer_id, account_id, source_device_id, recipient_device_id, claim_request_hash,
    transcript_hash, ciphertext_sha256, size_bytes, handoff, handoff_sha256, storage_key, chunk_digests, state, created_at, expires_at, terminal_at)
  SELECT link_id, transfer_id, account_id, source_device_id, recipient_device_id, claim_request_hash,
    transcript_hash, ciphertext_sha256, size_bytes, handoff, handoff_sha256, storage_key, chunk_digests, state, created_at, expires_at, terminal_at
  FROM device_history_transfers;
CREATE TABLE device_history_upload_intents_d145 (
 storage_key TEXT PRIMARY KEY,
 link_id TEXT NOT NULL UNIQUE REFERENCES device_links_v3_d145(id) ON DELETE CASCADE,
 account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
 transfer_id TEXT NOT NULL,
 metadata_sha256 TEXT NOT NULL,
 size_bytes INTEGER NOT NULL CHECK(size_bytes BETWEEN 1 AND 104857600),
 created_at TEXT NOT NULL,
 expires_at TEXT NOT NULL
);
INSERT INTO device_history_upload_intents_d145(storage_key, link_id, account_id, transfer_id, metadata_sha256, size_bytes, created_at, expires_at)
  SELECT storage_key, link_id, account_id, transfer_id, metadata_sha256, size_bytes, created_at, expires_at FROM device_history_upload_intents;
DROP TABLE device_history_upload_intents;
DROP TABLE device_history_transfers;
DROP TABLE device_links_v3;
ALTER TABLE device_links_v3_d145 RENAME TO device_links_v3;
ALTER TABLE device_history_transfers_d145 RENAME TO device_history_transfers;
ALTER TABLE device_history_upload_intents_d145 RENAME TO device_history_upload_intents;
CREATE INDEX idx_device_links_v3_account_state ON device_links_v3(account_id, state, expires_at);
CREATE INDEX idx_device_links_v3_deadline ON device_links_v3(COALESCE(transfer_expires_at,expires_at), id);
CREATE INDEX idx_history_transfer_deadline ON device_history_transfers(state,expires_at,link_id);
CREATE INDEX idx_history_intent_expiry ON device_history_upload_intents(expires_at,storage_key);
CREATE TRIGGER history_usage_insert AFTER INSERT ON device_history_transfers WHEN NEW.state='active'
BEGIN
 INSERT INTO blob_usage_accounts(account_id,size_bytes) VALUES(NEW.account_id,NEW.size_bytes)
 ON CONFLICT(account_id) DO UPDATE SET size_bytes=size_bytes+excluded.size_bytes;
 UPDATE blob_usage_instance SET size_bytes=size_bytes+NEW.size_bytes WHERE id=1;
END;
CREATE TRIGGER history_usage_delete AFTER DELETE ON device_history_transfers WHEN OLD.state='active'
BEGIN
 UPDATE blob_usage_accounts SET size_bytes=size_bytes-OLD.size_bytes WHERE account_id=OLD.account_id;
 UPDATE blob_usage_instance SET size_bytes=size_bytes-OLD.size_bytes WHERE id=1;
END;
CREATE TRIGGER history_usage_terminal AFTER UPDATE OF state ON device_history_transfers WHEN OLD.state='active' AND NEW.state<>'active'
BEGIN
 UPDATE blob_usage_accounts SET size_bytes=size_bytes-OLD.size_bytes WHERE account_id=OLD.account_id;
 UPDATE blob_usage_instance SET size_bytes=size_bytes-OLD.size_bytes WHERE id=1;
END;
CREATE TRIGGER history_intent_usage_insert AFTER INSERT ON device_history_upload_intents
BEGIN
 INSERT INTO blob_usage_accounts(account_id,size_bytes) VALUES(NEW.account_id,NEW.size_bytes)
 ON CONFLICT(account_id) DO UPDATE SET size_bytes=size_bytes+excluded.size_bytes;
 UPDATE blob_usage_instance SET size_bytes=size_bytes+NEW.size_bytes WHERE id=1;
END;
CREATE TRIGGER history_intent_usage_delete AFTER DELETE ON device_history_upload_intents
BEGIN
 UPDATE blob_usage_accounts SET size_bytes=size_bytes-OLD.size_bytes WHERE account_id=OLD.account_id;
 UPDATE blob_usage_instance SET size_bytes=size_bytes-OLD.size_bytes WHERE id=1;
END;
