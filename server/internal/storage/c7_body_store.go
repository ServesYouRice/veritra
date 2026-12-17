package storage

import (
	"bytes"
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"strings"

	"private-messenger/server/internal/devicesig"
	"private-messenger/server/internal/domain"
)

// C7 step 3 (docs/designs/C7-channel-history.md, "Server: wire, storage,
// routes"): every envelope in a community conversation carries a sealed body
// beside its MLS reference. The server stores the body opaquely in
// envelope_bodies (migration 0083) for exactly as long as its envelope, and
// serves it with the envelope. It never learns the channel's history setting:
// every mode sends the same sizes and requests.
//
// The whole step is behind PRIVATE_MESSENGER_C7_HISTORY (off by default)
// until the app sends bodies (build step 4). Off: a body is refused and the
// legacy routes behave as before. On: a body is required in community
// conversations, refused elsewhere, and the legacy edit, delete and paging
// routes answer 409 there.

const (
	// c7BodyFraming is the fixed part of every sealed body: the 60 bytes of
	// key commitment, nonce, tag and framing, and the sender's ML-DSA-87
	// signature (D145), around the padded VAP1: 4,687 bytes.
	c7BodyFraming = 60 + devicesig.SignatureSize
	// c7BodyBlock is the padding block of a channel body.
	c7BodyBlock = 256
	// c7MaxChannelBody is the 65,536-byte VAP1 cap plus framing.
	c7MaxChannelBody = c7BodyFraming + 65536
	// c7SyncSlotBytes is the per-channel slot of a history_sync body: 32 and
	// 12 bytes of framing and nonce, the 5,120-byte record (C7 record v2,
	// D145) with its 128-byte entry, and the tag.
	c7SyncSlotBytes = 32 + 12 + 5120 + 128 + 16
	// c7MaxSyncChannels bounds N in a history_sync body (D146), as Rust's
	// c7::MAX_HISTORY_SYNC_CHANNELS and the app's c7MaxHistorySyncChannels:
	// a longer body would be stored as delivered and then refused by every
	// receiver.
	c7MaxSyncChannels = MaxChannelsPerCommunity
)

// ErrHistoryRouteOnly answers a legacy edit, delete or page in a community
// conversation once C7 is on: there history lives in sealed bodies.
var ErrHistoryRouteOnly = errors.New("history route only")

// ErrInvalidSealedBody answers a body that is missing where required, present
// where refused, or of a size outside the C7 rule.
var ErrInvalidSealedBody = errors.New("invalid sealed body")

// c7ChannelBodySize reports whether n is a channel body size: 4,687 + 256*k
// for k >= 1, at most 70,223 bytes.
func c7ChannelBodySize(n int) bool {
	return n > c7BodyFraming && n <= c7MaxChannelBody && (n-c7BodyFraming)%c7BodyBlock == 0
}

// c7SyncBodySize reports whether n is exactly P(N) + 4,687 + 5,308*N for some
// 1 <= N <= 128, with P(N) = 256 * ceil((512 + 128*N) / 256).
func c7SyncBodySize(n int) bool {
	return c7SyncChannels(n) > 0
}

// c7SyncChannels is the N of a history_sync body of n bytes, or 0 when n is
// no such size.
func c7SyncChannels(n int) int {
	for channels := 1; channels <= c7MaxSyncChannels; channels++ {
		padded := 256 * ((512 + 128*channels + 255) / 256)
		size := padded + c7BodyFraming + c7SyncSlotBytes*channels
		if size == n {
			return channels
		}
		if size > n {
			return 0
		}
	}
	return 0
}

// c7SyncBodyShaped reports whether sealed has a history_sync size and none
// of its parts, the sealed body0 and each 5,308-byte slot after it, is all
// zero bytes. Every part is AEAD output (a nonce or tag in each), which an
// honest sender never makes all zero; an all-zero part is junk sent to make
// a newcomer's join look handed over. A slot sealed honestly over a zero
// head and entry is ciphertext like any other: the server cannot tell it
// apart, and the newcomer's own checks are what stop it (C7 design,
// "Newcomer keeps asking").
func c7SyncBodyShaped(sealed []byte) bool {
	channels := c7SyncChannels(len(sealed))
	if channels == 0 {
		return false
	}
	start := len(sealed) - c7SyncSlotBytes*channels
	if allZero(sealed[:start]) {
		return false
	}
	for at := start; at < len(sealed); at += c7SyncSlotBytes {
		if allZero(sealed[at : at+c7SyncSlotBytes]) {
			return false
		}
	}
	return true
}

func allZero(b []byte) bool {
	var acc byte
	for _, v := range b {
		acc |= v
	}
	return acc == 0
}

// c7SyncOnlyBodySize reports a history_sync size that is not also a channel
// body size: the only bodies exempt from the posting checks.
func c7SyncOnlyBodySize(n int) bool {
	return c7SyncBodySize(n) && !c7ChannelBodySize(n)
}

// C7BodySizeValid is the size rule for a sealed body: a channel post's body,
// or (group-level only, no channel_id) also a history_sync body.
func C7BodySizeValid(n int, groupLevel bool) bool {
	return c7ChannelBodySize(n) || (groupLevel && c7SyncBodySize(n))
}

// conversationIsCommunity reports whether a conversation belongs to a
// community (its shared group or a channel's own group).
func conversationIsCommunity(ctx context.Context, q queryRower, conversationID string) (bool, error) {
	var community bool
	err := q.QueryRowContext(ctx, `SELECT c.kind = 'community_channel' OR c.community_id IS NOT NULL
		OR EXISTS (SELECT 1 FROM community_conversation_layouts l WHERE l.conversation_id = c.id)
		FROM conversations c WHERE c.id = ?`, conversationID).Scan(&community)
	if errors.Is(err, sql.ErrNoRows) {
		return false, ErrNotFound
	}
	return community, err
}

// checkSealedBody applies the body rule for one new envelope.
func (s *Store) checkSealedBody(ctx context.Context, q queryRower, envelope domain.MessageEnvelope, channelID string) error {
	if !s.c7History {
		if len(envelope.SealedBody) != 0 {
			return ErrInvalidSealedBody
		}
		return nil
	}
	community, err := conversationIsCommunity(ctx, q, envelope.ConversationID)
	if err != nil {
		return err
	}
	if !community {
		if len(envelope.SealedBody) != 0 {
			return ErrInvalidSealedBody
		}
		return nil
	}
	if !C7BodySizeValid(len(envelope.SealedBody), strings.TrimSpace(channelID) == "") {
		return ErrInvalidSealedBody
	}
	return nil
}

// insertSealedBody stores the body in the send transaction, with the
// envelope's lifetime, the sync event that carries it (0: none) and the MLS
// epoch the envelope names.
func insertSealedBody(ctx context.Context, tx *sql.Tx, envelope domain.MessageEnvelope, channelID string, eventID int64) error {
	if len(envelope.SealedBody) == 0 {
		return nil
	}
	var expires interface{}
	if envelope.ExpiresAt != nil {
		expires = formatTime(*envelope.ExpiresAt)
	}
	var channel interface{}
	if strings.TrimSpace(channelID) != "" {
		channel = channelID
	}
	var event interface{}
	if eventID > 0 {
		event = eventID
	}
	var epoch interface{}
	if value := metadataEpoch(envelope.CryptoMetadata); value != nil {
		epoch = *value
	}
	_, err := tx.ExecContext(ctx, `INSERT INTO envelope_bodies(message_id, conversation_id, channel_id, created_at, expires_at, body, sync_event_id, mls_epoch) VALUES(?, ?, ?, ?, ?, ?, ?, ?)`,
		envelope.ID, envelope.ConversationID, channel, formatTime(envelope.CreatedAt), expires, envelope.SealedBody, event, epoch)
	return err
}

// sealedBodyOf is a stored envelope's body, or nil.
func sealedBodyOf(ctx context.Context, q queryRower, messageID string) ([]byte, error) {
	var body []byte
	err := q.QueryRowContext(ctx, `SELECT body FROM envelope_bodies WHERE message_id = ?`, messageID).Scan(&body)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	return body, err
}

// withSealedBody fills in a stored envelope's body (the replay comparison).
func withSealedBody(ctx context.Context, q queryRower, msg domain.MessageEnvelope, err error) (domain.MessageEnvelope, error) {
	if err != nil {
		return msg, err
	}
	body, err := sealedBodyOf(ctx, q, msg.ID)
	if err != nil {
		return domain.MessageEnvelope{}, err
	}
	msg.SealedBody = body
	return msg, nil
}

// refuseLegacyCommunityRoute answers ErrHistoryRouteOnly for a legacy edit,
// delete or page in a community conversation while C7 is on.
func (s *Store) refuseLegacyCommunityRoute(ctx context.Context, q queryRower, conversationID string) error {
	if !s.c7History {
		return nil
	}
	community, err := conversationIsCommunity(ctx, q, conversationID)
	if err != nil {
		if errors.Is(err, ErrNotFound) {
			return nil
		}
		return err
	}
	if community {
		return ErrHistoryRouteOnly
	}
	return nil
}

// refuseLegacyCommunityMessage is refuseLegacyCommunityRoute for the
// conversation of a stored envelope. A missing envelope passes; the caller
// reports it.
func (s *Store) refuseLegacyCommunityMessage(ctx context.Context, q queryRower, messageID string) error {
	if !s.c7History {
		return nil
	}
	var conversationID string
	err := q.QueryRowContext(ctx, `SELECT conversation_id FROM message_envelopes WHERE id = ?`, messageID).Scan(&conversationID)
	if errors.Is(err, sql.ErrNoRows) {
		return nil
	}
	if err != nil {
		return err
	}
	return s.refuseLegacyCommunityRoute(ctx, q, conversationID)
}

// sameSealedBody is the replay comparison of two bodies.
func sameSealedBody(existing, requested []byte) bool {
	return bytes.Equal(existing, requested)
}

// attachSyncBodies serves each created envelope's sealed body with its sync
// event, read from envelope_bodies: the stored event never holds it, so a
// pruned envelope's body is gone with it. Events without a body (every
// event outside community conversations) are left byte for byte as stored,
// and with C7 off nothing is read: the default sync path is unchanged.
func (s *Store) attachSyncBodies(ctx context.Context, q queryRower, events []domain.SyncEvent) error {
	if !s.c7History {
		return nil
	}
	for i := range events {
		if events[i].Type != "message.envelope.created" || events[i].ConversationID == "" || len(events[i].Payload) == 0 {
			continue
		}
		var payload map[string]json.RawMessage
		if err := json.Unmarshal(events[i].Payload, &payload); err != nil {
			continue
		}
		var messageID string
		if err := json.Unmarshal(payload["message_id"], &messageID); err != nil || messageID == "" {
			continue
		}
		body, err := sealedBodyOf(ctx, q, messageID)
		if err != nil {
			return err
		}
		if body == nil {
			continue
		}
		var envelope map[string]json.RawMessage
		if err := json.Unmarshal(payload["envelope"], &envelope); err != nil || envelope == nil {
			continue
		}
		encoded, err := json.Marshal(body)
		if err != nil {
			return err
		}
		envelope["sealed_body"] = encoded
		if payload["envelope"], err = json.Marshal(envelope); err != nil {
			return err
		}
		if events[i].Payload, err = json.Marshal(payload); err != nil {
			return err
		}
	}
	return nil
}
