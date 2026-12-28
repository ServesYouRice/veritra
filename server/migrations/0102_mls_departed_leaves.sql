-- rollback: additive
-- A device whose account left the conversation keeps its leaf until a commit
-- removes it. The server read "the account is no member" as "the leaf is to
-- go", so an account added back before that commit had an old leaf that
-- nothing removed, while its app had dropped the group. The leaf now
-- remembers the leave: departed_join_event_id names the join
-- (joined_after_event_id) the leave ended. The device is departed while the
-- two are equal, whether or not its account is a member again, and adding it
-- again moves joined_after_event_id and so clears the mark by itself
-- (docs/crypto.md, "Rejoining a conversation").
--
-- A trigger sets it, so no path that ends a membership can forget it, an
-- older server on this schema included: that one ignores the column. Leaves
-- from before this migration are unmarked; leaving once more marks them. A
-- later rebuild of memberships drops the trigger and must create it again.
ALTER TABLE conversation_mls_devices ADD COLUMN departed_join_event_id INTEGER;

CREATE TRIGGER memberships_mark_departed_leaves AFTER DELETE ON memberships
WHEN OLD.conversation_id IS NOT NULL
BEGIN
  UPDATE conversation_mls_devices SET departed_join_event_id = joined_after_event_id
  WHERE conversation_id = OLD.conversation_id AND account_id = OLD.account_id
    AND removed_after_event_id IS NULL;
END;
