-- D145: one MLS commit or Welcome may be up to 16 MiB (server
-- storage.MaxMLSHandshake, crypto core MAX_HANDSHAKE_BYTES). The 4 MiB
-- column CHECK from 0021 refused the post-quantum sizes measured in release
-- (crypto/rust/tests/d145_pq_sizes.rs): a 1,000-leaf Welcome is 10,593,027
-- bytes. Rows are kept.
--
-- SQLite cannot change a column CHECK in place, so the table is rebuilt.
-- mls_revocations points at it and mls_revocation_required_devices at
-- mls_revocations, so both are rebuilt with it: the new children point at
-- the new parents before the old tables go (children first, so the implicit
-- DELETE of a DROP violates nothing), and renaming a parent rewrites its
-- child's reference. DROP TABLE fires no triggers; the one trigger on the
-- messages (0096 mls_legacy_message_evidence) is recreated after the rows
-- are copied, so the copy adds no evidence.

CREATE TABLE conversation_mls_messages_d145 (
  id TEXT PRIMARY KEY,
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  sender_account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  sender_device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  recipient_device_id TEXT REFERENCES devices(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('welcome', 'commit')),
  payload BLOB NOT NULL CHECK(length(payload) BETWEEN 1 AND 16777216),
  idempotency_key TEXT NOT NULL,
  sync_event_id INTEGER UNIQUE REFERENCES sync_events(id) ON DELETE CASCADE,
  created_at TEXT NOT NULL,
  revocation_device_id TEXT REFERENCES devices(id),
  UNIQUE(sender_device_id, idempotency_key)
);
INSERT INTO conversation_mls_messages_d145(id, conversation_id, sender_account_id, sender_device_id,
  recipient_device_id, kind, payload, idempotency_key, sync_event_id, created_at, revocation_device_id)
SELECT id, conversation_id, sender_account_id, sender_device_id,
  recipient_device_id, kind, payload, idempotency_key, sync_event_id, created_at, revocation_device_id
FROM conversation_mls_messages;

CREATE TABLE mls_revocations_d145 (
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  revoked_device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  revoked_account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  coordinator_device_id TEXT NOT NULL REFERENCES devices(id),
  state TEXT NOT NULL CHECK(state IN ('pending', 'commit_submitted', 'completed')),
  commit_message_id TEXT REFERENCES conversation_mls_messages_d145(id),
  requested_at TEXT NOT NULL,
  completed_at TEXT,
  PRIMARY KEY(conversation_id, revoked_device_id)
);
INSERT INTO mls_revocations_d145(conversation_id, revoked_device_id, revoked_account_id,
  coordinator_device_id, state, commit_message_id, requested_at, completed_at)
SELECT conversation_id, revoked_device_id, revoked_account_id,
  coordinator_device_id, state, commit_message_id, requested_at, completed_at
FROM mls_revocations;

CREATE TABLE mls_revocation_required_devices_d145 (
  conversation_id TEXT NOT NULL,
  revoked_device_id TEXT NOT NULL,
  device_id TEXT NOT NULL REFERENCES devices(id) ON DELETE CASCADE,
  confirmed_at TEXT,
  PRIMARY KEY(conversation_id, revoked_device_id, device_id),
  FOREIGN KEY(conversation_id, revoked_device_id)
    REFERENCES mls_revocations_d145(conversation_id, revoked_device_id) ON DELETE CASCADE
);
INSERT INTO mls_revocation_required_devices_d145(conversation_id, revoked_device_id, device_id, confirmed_at)
SELECT conversation_id, revoked_device_id, device_id, confirmed_at
FROM mls_revocation_required_devices;

DROP TABLE mls_revocation_required_devices;
DROP TABLE mls_revocations;
DROP TABLE conversation_mls_messages;

ALTER TABLE conversation_mls_messages_d145 RENAME TO conversation_mls_messages;
ALTER TABLE mls_revocations_d145 RENAME TO mls_revocations;
ALTER TABLE mls_revocation_required_devices_d145 RENAME TO mls_revocation_required_devices;

CREATE INDEX idx_mls_messages_conversation_event
ON conversation_mls_messages(conversation_id, sync_event_id);

CREATE INDEX idx_mls_messages_recipient_event
ON conversation_mls_messages(recipient_device_id, sync_event_id);

CREATE INDEX idx_mls_revocations_state
ON mls_revocations(state, coordinator_device_id);

-- As 0096: the mark goes first, so the sender of a group's first message
-- (which existed before it) has evidence when its Welcome is judged.
CREATE TRIGGER mls_legacy_message_evidence AFTER INSERT ON conversation_mls_messages
WHEN NOT EXISTS (SELECT 1 FROM conversation_mls_groups g WHERE g.conversation_id = NEW.conversation_id)
BEGIN
  INSERT OR IGNORE INTO mls_legacy_marks(conversation_id, oldest_message_at)
  VALUES(NEW.conversation_id, NEW.created_at);
  INSERT OR IGNORE INTO mls_legacy_leaf_evidence(conversation_id, device_id)
  SELECT NEW.conversation_id, NEW.recipient_device_id
  WHERE NEW.kind = 'welcome' AND NEW.recipient_device_id IS NOT NULL
    AND EXISTS (SELECT 1 FROM mls_legacy_leaf_evidence e
                WHERE e.conversation_id = NEW.conversation_id AND e.device_id = NEW.sender_device_id);
END;
