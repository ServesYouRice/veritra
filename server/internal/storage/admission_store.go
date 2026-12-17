package storage

import (
	"context"
	"database/sql"
	"errors"

	"private-messenger/server/internal/admission"
	"private-messenger/server/internal/config"
)

// Admission limits (card I49, T49D). Every check runs inside the write
// transaction that adds the row, on the single writer connection, so two
// concurrent requests cannot both pass a limit with one free slot.
//
// A refusal names only the caller's own state, or that of a conversation or
// community the caller already belongs to. When a limit of another account
// stops a write (an account added to more conversations than its limit), the
// error is ErrForbidden, the same one a block between the two gives, so it
// reveals nothing new about that account. One exception, by owner decision
// D134: a legacy-layout channel leaves out a community member at the
// conversation limit instead of refusing, and tells its creator how many it
// left out, so the creator (and any channel member reading the roster) can
// tell that those members are at the limit. The community owner is never left
// out: an owner at the limit still refuses the channel, so every legacy
// channel keeps its owner. A member left out is not a refusal and is not
// counted in the refusal metrics.
var (
	ErrDeviceLimit             = errors.New("account has the maximum number of devices")
	ErrDeviceLinkLimit         = errors.New("account has the maximum number of pending device links")
	ErrConversationLimit       = errors.New("account belongs to the maximum number of conversations")
	ErrConversationMemberLimit = errors.New("conversation has the maximum number of members")
	ErrChannelLimit            = errors.New("community has the maximum number of channels")
)

// MaxChannelsPerCommunity bounds a community's channels so one C7
// history_sync, which names every channel, fits the 1 MiB envelope request
// (owner decision D146; the crypto core's c7::MAX_HISTORY_SYNC_CHANNELS).
// At 128 channels the body is P(128) + 4687 + 5308 × 128 = 701,007 bytes,
// 934,676 as base64.
const MaxChannelsPerCommunity = 128

// checkCommunityChannels refuses one more channel in a community that has
// MaxChannelsPerCommunity.
func checkCommunityChannels(ctx context.Context, q interface {
	QueryRowContext(context.Context, string, ...any) *sql.Row
}, communityID string) error {
	var count int
	if err := q.QueryRowContext(ctx, `SELECT COUNT(*) FROM channels WHERE community_id = ?`, communityID).Scan(&count); err != nil {
		return err
	}
	if count >= MaxChannelsPerCommunity {
		return ErrChannelLimit
	}
	return nil
}

func resolveLimits(limits config.Limits) config.Limits {
	limits = limits.WithDefaults()
	if limits.InstanceStorageBytes == 0 {
		limits.InstanceStorageBytes = config.LegacyInstanceStorageMiB << 20
	}
	limits.AccountStorageBytes = min(limits.AccountStorageBytes, limits.InstanceStorageBytes)
	return limits
}

// Limits returns the limits this store enforces, defaults applied.
func (s *Store) Limits() config.Limits { return s.limits }

// AdmissionCounters counts refusals by limit, for metrics.
func (s *Store) AdmissionCounters() *admission.Counters { return s.admission }

func (s *Store) refuse(limit string, err error) error {
	s.admission.Reject(limit)
	return err
}

type queryRower interface {
	QueryRowContext(context.Context, string, ...interface{}) *sql.Row
}

func countRows(ctx context.Context, q queryRower, query string, args ...interface{}) (int, error) {
	var n int
	err := q.QueryRowContext(ctx, query, args...).Scan(&n)
	return n, err
}

// checkOwnConversations refuses a write that would put accountID, the
// acting account, in more than the conversation limit.
func (s *Store) checkOwnConversations(ctx context.Context, tx *sql.Tx, accountID string, adding int) error {
	n, err := countRows(ctx, tx, `SELECT COUNT(conversation_id) FROM memberships WHERE account_id = ?`, accountID)
	if err != nil {
		return err
	}
	if n+adding > s.limits.ConversationsPerAccount {
		return s.refuse(admission.Conversations, ErrConversationLimit)
	}
	return nil
}

// checkOtherConversations is the same limit for an account someone else is
// adding; its refusal is indistinguishable from a block.
func (s *Store) checkOtherConversations(ctx context.Context, tx *sql.Tx, accountID string, adding int) error {
	room, err := s.hasConversationRoom(ctx, tx, accountID, adding)
	if err != nil {
		return err
	}
	if !room {
		return s.refuse(admission.Conversations, ErrForbidden)
	}
	return nil
}

// hasConversationRoom reports whether accountID can join adding more
// conversations within the limit. It refuses nothing and counts nothing: a
// legacy channel that leaves out a member at the limit (D134) is not a
// refused write, so it must not show in the refusal metrics.
func (s *Store) hasConversationRoom(ctx context.Context, tx *sql.Tx, accountID string, adding int) (bool, error) {
	n, err := countRows(ctx, tx, `SELECT COUNT(conversation_id) FROM memberships WHERE account_id = ?`, accountID)
	if err != nil {
		return false, err
	}
	return n+adding <= s.limits.ConversationsPerAccount, nil
}

// checkMembers refuses a conversation or community that would exceed the
// member limit once adding more members join.
func (s *Store) checkMembers(current, adding int) error {
	if current+adding > s.limits.ConversationMembers {
		return s.refuse(admission.Members, ErrConversationMemberLimit)
	}
	return nil
}

func conversationMemberCount(ctx context.Context, tx *sql.Tx, conversationID string) (int, error) {
	return countRows(ctx, tx, `SELECT COUNT(*) FROM memberships WHERE conversation_id = ?`, conversationID)
}

func communityMemberCount(ctx context.Context, tx *sql.Tx, communityID string) (int, error) {
	return countRows(ctx, tx, `SELECT COUNT(*) FROM memberships WHERE community_id = ?`, communityID)
}

// largestChannel is the member count of the community's largest channel.
func largestChannel(ctx context.Context, tx *sql.Tx, communityID string) (int, error) {
	return countRows(ctx, tx, `
		SELECT COALESCE(MAX(members), 0) FROM (
			SELECT COUNT(*) AS members FROM memberships m
			JOIN conversations c ON c.id = m.conversation_id
			WHERE c.community_id = ? AND c.kind = 'community_channel'
			GROUP BY m.conversation_id
		)`, communityID)
}

// checkNewConversationMember applies the member limit to the conversation
// and the conversation limit to the account joining it.
func (s *Store) checkNewConversationMember(ctx context.Context, tx *sql.Tx, conversationID, accountID string) error {
	// M6 (D106): a service account joins only a plain group.
	if err := serviceMembershipAllowedTx(ctx, tx, conversationID, accountID); err != nil {
		return err
	}
	// C5: a banned account is not added to any conversation of the community.
	if banned, err := conversationCommunityBannedTx(ctx, tx, conversationID, accountID); err != nil {
		return err
	} else if banned {
		return ErrForbidden
	}
	members, err := conversationMemberCount(ctx, tx, conversationID)
	if err != nil {
		return err
	}
	if err := s.checkMembers(members, 1); err != nil {
		return err
	}
	return s.checkOtherConversations(ctx, tx, accountID, 1)
}

// checkNewCommunityMember: a new community member also joins every channel,
// so both the community and its largest channel must have room, and the
// account must have room for every channel.
func (s *Store) checkNewCommunityMember(ctx context.Context, tx *sql.Tx, communityID, accountID string) error {
	// M6: service accounts are not added to communities.
	if service, err := isServiceAccountTx(ctx, tx, accountID); err != nil {
		return err
	} else if service {
		return ErrServiceAccountNotAllowed
	}
	// C5: a banned account is not added to the community.
	if banned, err := communityBannedTx(ctx, tx, communityID, accountID); err != nil {
		return err
	} else if banned {
		return ErrForbidden
	}
	layout, err := communityLayoutOf(ctx, tx, communityID)
	if err != nil {
		return err
	}
	if layout.active {
		return s.checkNewActiveCommunityMember(ctx, tx, communityID, accountID)
	}
	members, err := communityMemberCount(ctx, tx, communityID)
	if err != nil {
		return err
	}
	if err := s.checkMembers(members, 1); err != nil {
		return err
	}
	largest, err := largestChannel(ctx, tx, communityID)
	if err != nil {
		return err
	}
	if err := s.checkMembers(largest, 1); err != nil {
		return err
	}
	channels, err := countRows(ctx, tx, `SELECT COUNT(*) FROM conversations WHERE community_id = ? AND kind = 'community_channel'`, communityID)
	if err != nil {
		return err
	}
	return s.checkOtherConversations(ctx, tx, accountID, channels)
}

func (s *Store) checkDevices(ctx context.Context, q queryRower, accountID string) error {
	n, err := countRows(ctx, q, `SELECT COUNT(*) FROM devices WHERE account_id = ? AND revoked_at IS NULL`, accountID)
	if err != nil {
		return err
	}
	if n >= s.limits.DevicesPerAccount {
		return s.refuse(admission.Devices, ErrDeviceLimit)
	}
	return nil
}
