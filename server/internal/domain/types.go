package domain

import (
	"crypto/rand"
	"encoding/base32"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"math/big"
	"strings"
	"time"
)

const (
	RoleOwner     = "owner"
	RoleAdmin     = "admin"
	RoleModerator = "moderator"
	RoleMember    = "member"
)

const (
	DeviceLinkPending  = "pending"
	DeviceLinkClaimed  = "claimed"
	DeviceLinkApproved = "approved"
	DeviceLinkConsumed = "consumed"
	DeviceLinkRevoked  = "revoked"
)

type Principal struct {
	AccountID    string     `json:"account_id"`
	DeviceID     string     `json:"device_id,omitempty"`
	Username     string     `json:"username"`
	Role         string     `json:"role"`
	ExpiresAt    time.Time  `json:"-"`
	RecentAuthAt *time.Time `json:"-"`
	// Kind is AccountKindPerson or AccountKindService (M6). Scopes is set
	// only for a service token; a person's session has none and is not
	// limited by them. AuthorizeRoute applies both.
	Kind   string   `json:"-"`
	Scopes []string `json:"-"`
}

type Account struct {
	ID        string     `json:"id"`
	Username  string     `json:"username"`
	Email     *string    `json:"email,omitempty"`
	Role      string     `json:"role"`
	Status    string     `json:"status"`
	CreatedAt time.Time  `json:"created_at"`
	DeletedAt *time.Time `json:"deleted_at,omitempty"`
	// Kind is "service" for a service account (M6) and omitted for a
	// person; OwnerAccountID is set only for a service account.
	Kind           string `json:"kind,omitempty"`
	OwnerAccountID string `json:"owner_account_id,omitempty"`
}

// NotificationMute is a member's push mute for one conversation. Until is
// nil for a mute without an end.
type NotificationMute struct {
	Muted bool       `json:"muted"`
	Until *time.Time `json:"muted_until,omitempty"`
}

type AccountBlock struct {
	AccountID string    `json:"account_id"`
	Username  string    `json:"username,omitempty"`
	CreatedAt time.Time `json:"created_at"`
}

type AdminAccount struct {
	ID              string    `json:"id"`
	Username        string    `json:"username"`
	Role            string    `json:"role"`
	Status          string    `json:"status"`
	CreatedAt       time.Time `json:"created_at"`
	Kind            string    `json:"kind,omitempty"`
	DeviceCount     int64     `json:"device_count"`
	AttachmentCount int64     `json:"attachment_count"`
	BackupCount     int64     `json:"backup_count"`
	StorageBytes    int64     `json:"storage_bytes"`
}

// ServiceAccount is a service account (a bot, M6) as its owner or an
// instance administrator sees it.
type ServiceAccount struct {
	ID             string                 `json:"id"`
	Username       string                 `json:"username"`
	OwnerAccountID string                 `json:"owner_account_id"`
	Status         string                 `json:"status"`
	CreatedAt      time.Time              `json:"created_at"`
	Devices        []ServiceAccountDevice `json:"devices"`
	// OwnerSuspended says the bot cannot sign in because its owner is not
	// active; Status is the bot's own and stays as it was.
	OwnerSuspended bool `json:"owner_suspended,omitempty"`
}

// ServiceEnrollmentCodeInfo is an open enrollment code as the managers see
// it: who made it, for which name and until when. The code itself is shown
// once, when it is made; only its hash is stored, and neither is ever here.
type ServiceEnrollmentCodeInfo struct {
	ID             string    `json:"id"`
	Username       string    `json:"username"`
	OwnerAccountID string    `json:"owner_account_id"`
	CreatedAt      time.Time `json:"created_at"`
	ExpiresAt      time.Time `json:"expires_at"`
}

// ServiceAccountList is one answer to "which bots are there": the service
// accounts and the open enrollment codes. Truncated says that more of
// either exist than are listed.
type ServiceAccountList struct {
	ServiceAccounts []ServiceAccount            `json:"service_accounts"`
	EnrollmentCodes []ServiceEnrollmentCodeInfo `json:"enrollment_codes"`
	Truncated       bool                        `json:"truncated"`
}

// ServiceAccountDevice is one device of a service account.
type ServiceAccountDevice struct {
	ID        string     `json:"id"`
	CreatedAt time.Time  `json:"created_at"`
	RevokedAt *time.Time `json:"revoked_at,omitempty"`
}

type AdminAuditEvent struct {
	ID             int64           `json:"id"`
	ActorAccountID *string         `json:"actor_account_id,omitempty"`
	EventType      string          `json:"event_type"`
	Metadata       json.RawMessage `json:"metadata"`
	CreatedAt      time.Time       `json:"created_at"`
}

type Device struct {
	ID         string     `json:"id"`
	AccountID  string     `json:"account_id"`
	Name       string     `json:"name"`
	KeyPackage []byte     `json:"key_package"`
	SigningKey []byte     `json:"signing_key,omitempty"`
	CreatedAt  time.Time  `json:"created_at"`
	LastSeenAt *time.Time `json:"last_seen_at,omitempty"`
	RevokedAt  *time.Time `json:"revoked_at,omitempty"`
}

type DeviceKeyPackage struct {
	ID          string    `json:"id"`
	DeviceID    string    `json:"device_id"`
	AccountID   string    `json:"account_id,omitempty"`
	KeyPackage  []byte    `json:"key_package"`
	Ciphersuite string    `json:"ciphersuite"`
	CreatedAt   time.Time `json:"created_at"`
	ExpiresAt   time.Time `json:"expires_at"`
}

type MLSMessage struct {
	ID                 string    `json:"id"`
	ConversationID     string    `json:"conversation_id"`
	SenderAccountID    string    `json:"sender_account_id"`
	SenderDeviceID     string    `json:"sender_device_id"`
	RecipientDeviceID  string    `json:"recipient_device_id,omitempty"`
	RevocationDeviceID string    `json:"revocation_device_id,omitempty"`
	Kind               string    `json:"kind"`
	Payload            []byte    `json:"payload"`
	IdempotencyKey     string    `json:"idempotency_key"`
	SyncEventID        int64     `json:"sync_event_id"`
	CreatedAt          time.Time `json:"created_at"`
	// RevocationCompletedEventID is the mls.revocation.completed event this
	// commit caused, for the HTTP layer to publish. It is zero otherwise and
	// never leaves the server.
	RevocationCompletedEventID int64 `json:"-"`
}

type MLSRevocation struct {
	ConversationID      string     `json:"conversation_id"`
	RevokedDeviceID     string     `json:"revoked_device_id"`
	RevokedAccountID    string     `json:"revoked_account_id"`
	CoordinatorDeviceID string     `json:"coordinator_device_id"`
	State               string     `json:"state"`
	CommitMessageID     *string    `json:"commit_message_id,omitempty"`
	RequestedAt         time.Time  `json:"requested_at"`
	CompletedAt         *time.Time `json:"completed_at,omitempty"`
}

type DeviceLink struct {
	ID                 string     `json:"id"`
	Code               string     `json:"code,omitempty"`
	AccountID          string     `json:"account_id,omitempty"`
	CreatedByDeviceID  string     `json:"created_by_device_id,omitempty"`
	State              string     `json:"state"`
	ProtocolVersion    string     `json:"protocol_version,omitempty"`
	LinkNonce          []byte     `json:"link_nonce,omitempty"`
	ExistingSigningKey []byte     `json:"existing_signing_key,omitempty"`
	ClaimedDeviceID    string     `json:"claimed_device_id,omitempty"`
	ClaimedSigningKey  []byte     `json:"claimed_signing_key,omitempty"`
	TranscriptHash     []byte     `json:"transcript_hash,omitempty"`
	ClaimTag           []byte     `json:"claim_tag,omitempty"`
	ApprovalTag        []byte     `json:"approval_tag,omitempty"`
	ClaimedDeviceName  *string    `json:"claimed_device_name,omitempty"`
	ApprovedDeviceID   *string    `json:"approved_device_id,omitempty"`
	CreatedAt          time.Time  `json:"created_at"`
	ExpiresAt          time.Time  `json:"expires_at"`
	ClaimedAt          *time.Time `json:"claimed_at,omitempty"`
	ApprovedAt         *time.Time `json:"approved_at,omitempty"`
	ConsumedAt         *time.Time `json:"consumed_at,omitempty"`
	RevokedAt          *time.Time `json:"revoked_at,omitempty"`
}

type Invite struct {
	ID string `json:"id"`
	// Code is set only in the answer to the request that created the invite.
	// The server keeps only its hash, so a listed invite has none.
	Code      string     `json:"code,omitempty"`
	CreatedBy string     `json:"created_by"`
	MaxUses   int        `json:"max_uses"`
	Uses      int        `json:"uses"`
	ExpiresAt *time.Time `json:"expires_at,omitempty"`
	CreatedAt time.Time  `json:"created_at"`
	RevokedAt *time.Time `json:"revoked_at,omitempty"`
}

// Community and Channel carry IDs only: names, topics and icons are the
// apps' encrypted info records (C3, migration 0082).
type Community struct {
	ID        string    `json:"id"`
	CreatedBy string    `json:"created_by"`
	CreatedAt time.Time `json:"created_at"`
	// LayoutVersion, LayoutGeneration and SharedConversationID describe the
	// C0 shared-group layout. They are omitted for a legacy community.
	LayoutVersion        int     `json:"layout_version,omitempty"`
	LayoutGeneration     int64   `json:"layout_generation,omitempty"`
	SharedConversationID *string `json:"shared_conversation_id,omitempty"`
}

type Channel struct {
	ID          string `json:"id"`
	CommunityID string `json:"community_id"`
	// Kind is private or announcement in a legacy community and open,
	// announcement or private in a community with the shared-group layout.
	Kind      string    `json:"kind"`
	CreatedAt time.Time `json:"created_at"`
	// ConversationID, LayoutVersion and LayoutGeneration are set only for a
	// routed channel: the shared conversation for open and announcement
	// channels, the channel's own conversation for a private one.
	ConversationID   *string `json:"conversation_id,omitempty"`
	LayoutVersion    int     `json:"layout_version,omitempty"`
	LayoutGeneration int64   `json:"layout_generation,omitempty"`
}

type Conversation struct {
	ID               string    `json:"id"`
	Kind             string    `json:"kind"`
	Title            *string   `json:"title,omitempty"`
	CommunityID      *string   `json:"community_id,omitempty"`
	ChannelID        *string   `json:"channel_id,omitempty"`
	CreatedBy        string    `json:"created_by"`
	RetentionSeconds *int64    `json:"retention_seconds,omitempty"`
	CreatedAt        time.Time `json:"created_at"`
	// PostingRestricted is true when only owners and admins may post (an
	// announcement channel or a group set to admins only, C2).
	PostingRestricted bool `json:"posting_restricted,omitempty"`
	// LastMessageAt and UnreadCount are populated by ListConversations so the
	// client can order by recent activity and show unread badges. They are
	// zero/omitted on single-conversation responses (create, retention).
	LastMessageAt *time.Time `json:"last_message_at,omitempty"`
	UnreadCount   int64      `json:"unread_count,omitempty"`
	CurrentRole   string     `json:"current_role,omitempty"`
	// PeerAccountID and PeerUsername identify the counterpart of a two-account
	// DM so clients can name the conversation without guessing. They are only
	// populated for kind "dm" in list responses, and only for a requester who
	// is already a member — the same authorization that lets them read the
	// conversation at all. Never set for groups or channels.
	PeerAccountID string `json:"peer_account_id,omitempty"`
	PeerUsername  string `json:"peer_username,omitempty"`
}

type Membership struct {
	AccountID string    `json:"account_id"`
	Role      string    `json:"role"`
	CreatedAt time.Time `json:"created_at"`
	// Username is the peer's display handle, returned only to co-members.
	Username string `json:"username,omitempty"`
	// Kind is "service" for a service account (a bot, M6) and omitted for a
	// person. It is server-authored: clients show it as a label, never as
	// cryptographic verification.
	Kind string `json:"kind,omitempty"`
}

type MessageEnvelope struct {
	ID              string          `json:"id"`
	ConversationID  string          `json:"conversation_id"`
	SenderAccountID string          `json:"sender_account_id"`
	SenderDeviceID  string          `json:"sender_device_id"`
	IdempotencyKey  string          `json:"idempotency_key"`
	Ciphertext      []byte          `json:"ciphertext"`
	CryptoProtocol  string          `json:"crypto_protocol"`
	CryptoMetadata  json.RawMessage `json:"crypto_metadata"`
	// FrankCommit is the C6 franking commitment (32 bytes) the sender
	// attached at send time. Opaque to the server, written once at insert,
	// never inside CryptoMetadata (C6 condition G3).
	FrankCommit []byte `json:"frank_commit,omitempty"`
	// SealedBody is the C7 sealed body (docs/designs/C7-channel-history.md):
	// opaque, stored in envelope_bodies, never in sync_events.
	SealedBody     []byte          `json:"sealed_body,omitempty"`
	AttachmentRefs json.RawMessage `json:"attachment_refs"`
	ReplyToID      *string         `json:"reply_to_id,omitempty"`
	ThreadRootID   *string         `json:"thread_root_id,omitempty"`
	CreatedAt      time.Time       `json:"created_at"`
	EditedAt       *time.Time      `json:"edited_at,omitempty"`
	DeletedAt      *time.Time      `json:"deleted_at,omitempty"`
	ExpiresAt      *time.Time      `json:"expires_at,omitempty"`
}

type AttachmentEnvelope struct {
	ID               string          `json:"id"`
	OwnerAccountID   string          `json:"owner_account_id"`
	ConversationID   *string         `json:"conversation_id,omitempty"`
	StorageKey       string          `json:"storage_key"`
	CiphertextSHA256 string          `json:"ciphertext_sha256"`
	SizeBytes        int64           `json:"size_bytes"`
	CryptoMetadata   json.RawMessage `json:"crypto_metadata"`
	CreatedAt        time.Time       `json:"created_at"`
	// ChunkDigests is the blob store's per-chunk integrity record. Server
	// side only; nil for blobs stored before migration 0034.
	ChunkDigests []byte `json:"-"`
}

type BackupBlob struct {
	ID                    string          `json:"id"`
	AccountID             string          `json:"account_id"`
	DeviceID              *string         `json:"device_id,omitempty"`
	StorageKey            string          `json:"-"`
	CiphertextSHA256      string          `json:"ciphertext_sha256"`
	SizeBytes             int64           `json:"size_bytes"`
	KeyDerivationMetadata json.RawMessage `json:"key_derivation_metadata"`
	CreatedAt             time.Time       `json:"created_at"`
	// ChunkDigests: see AttachmentEnvelope.ChunkDigests.
	ChunkDigests []byte `json:"-"`
	// K1 (docs/designs/K1-automatic-backups.md): kind 0 is a legacy
	// I45/VBK2 backup, kind 1 a copy sealed to the recovery key RKID with
	// the device's Counter. Superseded copies stay downloadable for a day.
	Kind          int    `json:"kind"`
	RKID          []byte `json:"rk_id,omitempty"`
	Counter       *int64 `json:"counter,omitempty"`
	Superseded    bool   `json:"superseded"`
	DeviceName    string `json:"device_name,omitempty"`
	DeviceRevoked bool   `json:"device_revoked"`
	// PrunedStorageKeys: blobs an upload queued for deletion (not stored).
	PrunedStorageKeys []string `json:"-"`
}

type Reaction struct {
	ID                 string    `json:"id"`
	MessageID          string    `json:"message_id"`
	AccountID          string    `json:"account_id"`
	ReactionCiphertext []byte    `json:"reaction_ciphertext"`
	CreatedAt          time.Time `json:"created_at"`
}

type CallSession struct {
	ID               string          `json:"id"`
	ConversationID   string          `json:"conversation_id"`
	CreatedBy        string          `json:"created_by"`
	InvitedAccountID string          `json:"invited_account_id"`
	State            string          `json:"state"`
	Version          int64           `json:"version"`
	Metadata         json.RawMessage `json:"metadata"`
	CreatedAt        time.Time       `json:"created_at"`
	EndedAt          *time.Time      `json:"ended_at,omitempty"`
	ExpiresAt        *time.Time      `json:"expires_at,omitempty"`
	CreateActionID   string          `json:"-"`
	CreateActionHash string          `json:"-"`
	LastActionID     string          `json:"-"`
	LastActionHash   string          `json:"-"`
}

type MetadataSearchResult struct {
	Type  string `json:"type"`
	ID    string `json:"id"`
	Label string `json:"label"`
}

type SyncEvent struct {
	ID             int64           `json:"id"`
	Type           string          `json:"type"`
	AccountID      *string         `json:"account_id,omitempty"`
	ConversationID string          `json:"conversation_id,omitempty"`
	Payload        json.RawMessage `json:"payload"`
	CreatedAt      time.Time       `json:"created_at"`
}

type AccountExport struct {
	ManifestVersion string                       `json:"manifest_version"`
	Account         Account                      `json:"account"`
	Devices         []Device                     `json:"devices"`
	Conversations   []Conversation               `json:"conversations"`
	Messages        []MessageEnvelope            `json:"messages"`
	Categories      map[string][]json.RawMessage `json:"categories"`
}

func CanManageInvites(role string) bool {
	return role == RoleOwner || role == RoleAdmin
}

// CanPostRestricted says whether a role may post where posting is limited to
// admins (C2). Moderators may not: they manage members, not announcements.
func CanPostRestricted(role string) bool {
	return role == RoleOwner || role == RoleAdmin
}

// CanCreateChannels reports whether a role may create community channels.
// Only admins (and owners) may create channels (owner decision; C2/C3 alignment).
func CanCreateChannels(role string) bool {
	return role == RoleOwner || role == RoleAdmin
}

func CanManageMembers(role string) bool {
	return role == RoleOwner || role == RoleAdmin || role == RoleModerator
}

func RoleRank(role string) int {
	switch role {
	case RoleOwner:
		return 4
	case RoleAdmin:
		return 3
	case RoleModerator:
		return 2
	case RoleMember:
		return 1
	default:
		return 0
	}
}

func ValidRole(role string) bool {
	return RoleRank(role) > 0
}

func NewID(prefix string) (string, error) {
	var b [16]byte
	if _, err := rand.Read(b[:]); err != nil {
		return "", err
	}
	return prefix + "_" + hex.EncodeToString(b[:]), nil
}

func ValidID(prefix, value string) bool {
	wantPrefix := prefix + "_"
	if !strings.HasPrefix(value, wantPrefix) || len(value) != len(wantPrefix)+32 {
		return false
	}
	_, err := hex.DecodeString(value[len(wantPrefix):])
	return err == nil && value == strings.ToLower(value)
}

func NewInviteCode() (string, error) {
	b := make([]byte, 16)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return strings.TrimRight(base32.StdEncoding.WithPadding(base32.NoPadding).EncodeToString(b), "="), nil
}

func NewVerificationCode() (string, error) {
	n, err := rand.Int(rand.Reader, big.NewInt(1000000))
	if err != nil {
		return "", err
	}
	return fmt.Sprintf("%06d", n.Int64()), nil
}

func NormalizeUsername(username string) string {
	return strings.ToLower(strings.TrimSpace(username))
}
