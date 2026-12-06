//! The one SDK error type (sdk.md §3, "Error model"). No variant carries
//! message text, keys, tokens or ciphertext, so an error is always safe to log.

use std::fmt;

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum SdkError {
    /// The SDK gate is closed (sdk.md §6); mirrors `PM_CRYPTO_UNAVAILABLE`.
    Unavailable,
    /// A malformed argument or a value a codec refused. The text is a fixed
    /// description, never input data.
    InvalidArgument(&'static str),
    /// The crypto core refused or failed; opaque.
    Crypto,
    /// HTTP 401.
    Unauthorized,
    /// HTTP 403 `recent_auth_required`.
    RecentAuthRequired,
    /// HTTP 403 for any other reason (a scope, a role); the code is the
    /// server's fixed error code.
    Forbidden(String),
    /// HTTP 429.
    RateLimited { retry_after_seconds: u64 },
    /// Transport failure or a server error.
    Network { retryable: bool },
    /// The local state store failed.
    Storage,
    /// The sealed state is older or newer than its counter says (rollback).
    StateRollback,
    /// The outbox is full.
    OutboxFull,
    /// Sync stopped (I33): an event could not be applied and must not be
    /// skipped. The host must offer recovery.
    SyncStopped,
    /// The server says the device must recover or re-enrol.
    RecoveryRequired,
    /// Any other refusal: the HTTP status and the server's fixed error code
    /// (`{"error": "<code>"}`), never a body.
    Rejected { status: u16, code: String },
    /// Another process holds this state directory (one instance only).
    Locked,
}

impl fmt::Display for SdkError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::Unavailable => f.write_str("unavailable: the SDK gate is closed"),
            Self::InvalidArgument(what) => write!(f, "invalid argument: {what}"),
            Self::Crypto => f.write_str("crypto error"),
            Self::Unauthorized => f.write_str("unauthorized"),
            Self::RecentAuthRequired => f.write_str("recent authentication required"),
            Self::Forbidden(code) => write!(f, "forbidden: {code}"),
            Self::RateLimited {
                retry_after_seconds,
            } => write!(f, "rate limited, retry after {retry_after_seconds}s"),
            Self::Network { retryable } => write!(f, "network error (retryable: {retryable})"),
            Self::Storage => f.write_str("storage error"),
            Self::StateRollback => f.write_str("state rollback detected"),
            Self::OutboxFull => f.write_str("outbox full"),
            Self::SyncStopped => f.write_str("sync stopped"),
            Self::RecoveryRequired => f.write_str("device recovery required"),
            Self::Rejected { status, code } => write!(f, "rejected: {status} {code}"),
            Self::Locked => f.write_str("state directory is locked by another instance"),
        }
    }
}

impl std::error::Error for SdkError {}
