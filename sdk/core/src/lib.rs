//! Veritra client SDK core (`docs/sdk.md`, Option B).
//!
//! **Unreviewed.** This crate has not had the independent review the release
//! gate requires (D05/D20). [`Sdk::open`] refuses with
//! [`SdkError::Unavailable`] unless the crate is built with the
//! `unreviewed-demo` feature (D139, sdk.md §6), and a build with that feature
//! labels itself unreviewed through [`UNREVIEWED_NOTICE`]. Nothing here
//! changes the app's gate: `pm_crypto_available()` keeps returning
//! `PM_CRYPTO_UNAVAILABLE`.
//!
//! Milestones built so far: M1, the codecs shared with the Flutter app
//! ([`payload`], [`bundle`], [`membership`]), checked against the vectors in
//! `sdk/vectors/`.

pub mod bundle;
pub mod error;
pub mod http;
pub mod membership;
pub mod owner;
pub mod payload;
pub mod session;
pub mod store;

pub use error::SdkError;

/// Shown by every host before it does anything with a gated SDK build, like
/// the app's unreviewed encryption notice (D11).
pub const UNREVIEWED_NOTICE: &str =
    "UNREVIEWED BUILD: Veritra's encryption has not had its independent \
     security review. Do not rely on it to protect anything.";

/// The wire protocol this SDK speaks, the same as the crypto core's.
pub const PROTOCOL: &str = "mls10-openmls-v1";

/// Whether this build of the SDK may run at all (sdk.md §6). True only in a
/// build with the `unreviewed-demo` feature.
pub const fn gate_open() -> bool {
    cfg!(feature = "unreviewed-demo")
}

/// The entry point. Opening checks the gate first, before any other work.
#[derive(Debug)]
pub struct Sdk {
    _private: (),
}

impl Sdk {
    /// Opens the SDK, or refuses with [`SdkError::Unavailable`] when the gate
    /// is closed.
    pub fn open() -> Result<Self, SdkError> {
        if !gate_open() {
            return Err(SdkError::Unavailable);
        }
        Ok(Self { _private: () })
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn gate_follows_the_feature() {
        assert_eq!(gate_open(), cfg!(feature = "unreviewed-demo"));
        let opened = match Sdk::open() {
            Ok(_) => true,
            Err(SdkError::Unavailable) => false,
            Err(other) => panic!("unexpected error {other:?}"),
        };
        assert_eq!(opened, cfg!(feature = "unreviewed-demo"));
    }

    #[test]
    fn the_core_gate_stays_closed() {
        // D05/D20: linking the core as a library never opens its C gate.
        assert_eq!(
            private_messenger_crypto::pm_crypto_available(),
            private_messenger_crypto::PM_CRYPTO_UNAVAILABLE
        );
    }
}
