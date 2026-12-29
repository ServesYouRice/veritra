-- rollback: additive
-- The membership windows a device had in a group before its current one.
-- conversation_mls_devices keeps one row per device, and adding a device
-- again overwrites it. The old window is copied here first, so a device that
-- was offline while it was removed and added again still receives the commits
-- up to its removal before the new Welcome (docs/crypto.md, "Rejoining a
-- conversation"). An older server ignores the table. Windows overwritten
-- before this migration are not known and cannot be rebuilt.
CREATE TABLE conversation_mls_past_devices (
  conversation_id TEXT NOT NULL REFERENCES conversations(id) ON DELETE CASCADE,
  device_id TEXT NOT NULL,
  joined_after_event_id INTEGER NOT NULL CHECK (joined_after_event_id >= 0),
  removed_after_event_id INTEGER NOT NULL,
  PRIMARY KEY (conversation_id, device_id, joined_after_event_id)
) WITHOUT ROWID;
