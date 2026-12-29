-- rollback: contract
--
-- L1 device lists: change 8, the retirement of a bot's list by its owner key
-- (docs/designs/L1-bot-retirement.md, crypto ABI 30). SQLite cannot change a
-- column CHECK in place, so the table is rebuilt as 0092 and 0098 rebuilt it;
-- its rows are copied unchanged. A contract step: an older binary cannot
-- parse a statement that names an owner key.
CREATE TABLE device_list_versions_0100 (
  account_id TEXT NOT NULL REFERENCES accounts(id) ON DELETE CASCADE,
  version INTEGER NOT NULL CHECK (version >= 1),
  list_hash BLOB NOT NULL CHECK (length(list_hash) = 32),
  statement BLOB NOT NULL CHECK (length(statement) <= 57344),
  change INTEGER NOT NULL CHECK (change BETWEEN 1 AND 8),
  signer_device_id TEXT,
  created_at TEXT NOT NULL,
  PRIMARY KEY (account_id, version)
) WITHOUT ROWID;
INSERT INTO device_list_versions_0100(account_id, version, list_hash, statement, change, signer_device_id, created_at)
  SELECT account_id, version, list_hash, statement, change, signer_device_id, created_at FROM device_list_versions;
DROP TABLE device_list_versions;
ALTER TABLE device_list_versions_0100 RENAME TO device_list_versions;
