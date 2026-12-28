//! M3 (docs/sdk.md §7, D139, D141): one device's session against a Veritra
//! server — enrolment, resume, catch-up with the I33 stop rule, incoming D28
//! commits and Welcomes, an ordered outbox (I34) and text send and receive.
//!
//! Scope of this slice (D141):
//! - Text only. Every other payload type is classified and not acted on.
//! - The session applies commits and Welcomes; it never stages a commit.
//!   App-created groups carry a C4 role record and every commit there needs
//!   the C4 planner, which this crate does not have, so the server never
//!   elects a service device as coordinator (M6) and a person test client
//!   only joins groups the app made. Incoming commits are checked by the core
//!   (MLS validity, sender binding) but their C4 role changes are not judged:
//!   a session never acts on roles.
//! - Before every send, each leaf of the group must be a device its
//!   account's signed L1 device list approves (head of a valid chain whose
//!   identity is pinned on first use). Otherwise the send is refused, so a
//!   server cannot add a hidden reader.
//!
//! Every transition (an applied event and its cursor, an encrypted message
//! and its outbox entry) is sealed to disk before anything else happens, in
//! one atomic write ([`crate::store`]). Nothing here logs; the session
//! reports counts and IDs only ([`SyncReport`]).

use std::collections::{BTreeMap, BTreeSet, VecDeque};
use std::time::{SystemTime, UNIX_EPOCH};

use base64::engine::general_purpose::STANDARD;
use base64::Engine as _;
use private_messenger_crypto::l1;
use private_messenger_crypto::mls::{MlsDevice, MlsError};
use serde::{Deserialize, Serialize};
use serde_json::{json, Value};

use crate::http::Client;
use crate::payload::{self, Context, Outcome, TextBody, TextType};
use crate::store::Store;
use crate::{SdkError, PROTOCOL};

const PAGE: usize = 200;
/// The one MLS suite (D145); the server refuses key packages of any other.
const CIPHERSUITE: &str = "MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87";
const INITIAL_KEY_PACKAGES: u32 = KEY_PACKAGE_BATCH_MAX;
const KEY_PACKAGE_BATCH_MAX: u32 = 10;
const KEY_PACKAGE_LIFETIME_SECONDS: u64 = 14 * 24 * 3600;
/// A fresh batch is published when the last one is this old, so claimable
/// packages never run out by expiry (the app republishes only per Welcome).
const KEY_PACKAGE_REFRESH_SECONDS: u64 = 7 * 24 * 3600;
/// Most batches the server's low-supply hint gets in a day (as in the app),
/// so its answers never decide how many private keys this device stores.
const KEY_PACKAGE_REFILLS_PER_DAY: u32 = 5;
const MAX_OUTBOX: usize = 1000;
const MAX_INBOX: usize = 10_000;
const MAX_APPLIED_COMMITS: usize = 1024;
const STATE_VERSION: u32 = 1;

/// How a device proves itself to the server when its token ends.
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Credential {
    /// A person's device: username and password (held by the host, never
    /// stored) plus the device secret (sealed in the state).
    Password {
        username: String,
        device_secret: String,
    },
    /// A service device (M6): signs a server challenge with its MLS
    /// credential key and gets a short-lived scoped token.
    Service { scopes: Vec<String> },
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
struct Conversation {
    joined: bool,
    /// I33: the sync event at which this conversation stopped; later events
    /// of it are passed by the cursor and not applied.
    paused_at: Option<i64>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct Outgoing {
    conversation_id: String,
    action_id: String,
    ciphertext: String,
    epoch: u64,
}

/// A decrypted text message kept for the host (person clients only).
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct Received {
    pub conversation_id: String,
    pub sender_account_id: String,
    pub sender_device_id: String,
    pub action_id: String,
    pub text: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
struct State {
    version: u32,
    account_id: String,
    device_id: String,
    credential: Credential,
    cursor: i64,
    conversations: BTreeMap<String, Conversation>,
    outbox: VecDeque<Outgoing>,
    keep_inbox: bool,
    inbox: VecDeque<Received>,
    key_packages_owed: u32,
    key_packages_published_at: u64,
    /// L1 list identity (`list_id`, hex) pinned per account on first use.
    list_pins: BTreeMap<String, String>,
    /// Newest L1 head seen per account: `(version, list_hash hex)`. A later
    /// chain must reach at least this version and contain this exact
    /// statement, so the server cannot replay an older prefix (for example
    /// one from before a device was revoked), across restarts too.
    #[serde(default)]
    list_heads: BTreeMap<String, (u64, String)>,
    /// Refills after a low-supply hint since `key_package_refills_from`.
    #[serde(default)]
    key_package_refills: u32,
    #[serde(default)]
    key_package_refills_from: u64,
    /// Accounts whose owner retired their list (L1 change 8, a bot). Final:
    /// no device of theirs is approved again, whatever the server serves.
    #[serde(default)]
    retired: BTreeSet<String>,
    /// MLS commit message IDs applied, newest last (revocation confirms).
    applied_commits: VecDeque<String>,
    confirmed_revocations: BTreeSet<String>,
    stopped: bool,
    /// Opaque host data sealed with everything else (the bot's dedupe and
    /// storm-guard state), so it commits atomically with each send.
    #[serde(default)]
    host_data: String,
}

/// What one [`Session::sync`] pass did. Counts and IDs only.
#[derive(Debug, Default, Clone, PartialEq, Eq)]
pub struct SyncReport {
    pub events: usize,
    pub texts_received: usize,
    pub undecryptable: usize,
    pub welcomes: usize,
    pub commits: usize,
    pub sent: usize,
    pub send_failed: usize,
    pub revocations_confirmed: usize,
    pub paused_conversations: usize,
}

/// One device's session.
pub struct Session {
    client: Client,
    store: Store,
    device: MlsDevice,
    state: State,
    password: Option<String>,
    /// Set when a seal failed; see [`Session::save`].
    poisoned: bool,
}

impl std::fmt::Debug for Session {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("Session")
            .field("account_id", &self.state.account_id)
            .field("device_id", &self.state.device_id)
            .finish_non_exhaustive()
    }
}

/// An enrolment reservation from the server.
struct Reservation {
    id: String,
    account_id: String,
    device_id: String,
    challenge: Vec<u8>,
}

fn now_unix() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs())
        .unwrap_or(0)
}

fn now_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// RFC 3339 UTC for a Unix time, without a date crate.
pub fn rfc3339(unix: u64) -> String {
    let days = (unix / 86_400) as i64;
    let secs = unix % 86_400;
    // Howard Hinnant's civil_from_days.
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let y = yoe + era * 400;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let d = doy - (153 * mp + 2) / 5 + 1;
    let m = if mp < 10 { mp + 3 } else { mp - 9 };
    let y = if m <= 2 { y + 1 } else { y };
    format!(
        "{y:04}-{m:02}-{d:02}T{:02}:{:02}:{:02}Z",
        secs / 3600,
        (secs / 60) % 60,
        secs % 60
    )
}

fn random_hex(bytes: usize) -> String {
    let mut buf = vec![0u8; bytes];
    payload::random_fill(&mut buf);
    buf.iter().map(|b| format!("{b:02x}")).collect()
}

fn b64(value: &Value, key: &str) -> Result<Vec<u8>, SdkError> {
    let text = value
        .get(key)
        .and_then(Value::as_str)
        .ok_or(SdkError::Network { retryable: false })?;
    STANDARD
        .decode(text)
        .map_err(|_| SdkError::Network { retryable: false })
}

fn string(value: &Value, key: &str) -> Result<String, SdkError> {
    value
        .get(key)
        .and_then(Value::as_str)
        .map(str::to_owned)
        .ok_or(SdkError::Network { retryable: false })
}

fn crypto(_: MlsError) -> SdkError {
    SdkError::Crypto
}

impl Session {
    // ---- enrolment and resume ------------------------------------------

    /// Registers a person's device with an invite (the app's flow): reserve,
    /// make the enrolment credential, sign the L1 genesis list, register,
    /// publish key packages. The state directory must be empty.
    pub fn register_person(
        mut client: Client,
        mut store: Store,
        invite_code: &str,
        username: &str,
        password: &str,
        device_name: &str,
        keep_inbox: bool,
    ) -> Result<Self, SdkError> {
        crate::Sdk::open()?;
        if !store.is_empty() {
            return Err(SdkError::InvalidArgument(
                "the state directory already holds a device",
            ));
        }
        client.set_token(None);
        let reserved = client.post(
            "/api/v1/register/enrollment",
            &json!({ "invite_code": invite_code }),
        )?;
        let reservation = Self::reservation(&reserved)?;
        let (device, fields) = Self::enrolment_fields(&reservation, None)?;
        let mut body = json!({
            "invite_code": invite_code,
            "username": username,
            "password": password,
            "device_name": device_name,
            "enrollment_reservation_id": reservation.id,
        });
        merge(&mut body, fields);
        let registered = client.post("/api/v1/register", &body)?;
        let token = string(&registered, "token")?;
        let device_secret = string(&registered, "device_secret")?;
        client.set_token(Some(token));
        let state = State::new(
            reservation.account_id,
            reservation.device_id,
            Credential::Password {
                username: username.to_owned(),
                device_secret,
            },
            keep_inbox,
        );
        let mut session = Self {
            client,
            store: {
                store.save(
                    &device,
                    &serde_json::to_vec(&state).map_err(|_| SdkError::Storage)?,
                )?;
                store
            },
            device,
            state,
            password: Some(password.to_owned()),
            poisoned: false,
        };
        session.state.key_packages_owed = INITIAL_KEY_PACKAGES;
        session.save()?;
        session.maintain_key_packages()?;
        Ok(session)
    }

    /// Registers a service device (M6) with a one-time enrolment code the
    /// owner made. No password: the device signs in by challenge.
    ///
    /// `owner_key` is the public key the signed device list names as the one
    /// that may retire this bot for good ([`crate::owner`]). It can never be
    /// added or changed later: a bot enrolled without one can only be
    /// revoked by the server.
    pub fn register_service(
        mut client: Client,
        mut store: Store,
        enrollment_code: &str,
        device_name: &str,
        scopes: Vec<String>,
        owner_key: Option<[u8; 32]>,
    ) -> Result<Self, SdkError> {
        crate::Sdk::open()?;
        if !store.is_empty() {
            return Err(SdkError::InvalidArgument(
                "the state directory already holds a device",
            ));
        }
        client.set_token(None);
        let reserved = client.post(
            "/api/v1/service/enrollment",
            &json!({ "enrollment_code": enrollment_code }),
        )?;
        let reservation = Self::reservation(&reserved)?;
        let (device, fields) = Self::enrolment_fields(&reservation, owner_key)?;
        let mut body = json!({
            "enrollment_code": enrollment_code,
            "enrollment_reservation_id": reservation.id,
            "device_name": device_name,
        });
        merge(&mut body, fields);
        client.post("/api/v1/service/register", &body)?;
        let state = State::new(
            reservation.account_id,
            reservation.device_id,
            Credential::Service { scopes },
            false,
        );
        store.save(
            &device,
            &serde_json::to_vec(&state).map_err(|_| SdkError::Storage)?,
        )?;
        let mut session = Self {
            client,
            store,
            device,
            state,
            password: None,
            poisoned: false,
        };
        session.authenticate()?;
        session.state.key_packages_owed = INITIAL_KEY_PACKAGES;
        session.save()?;
        session.maintain_key_packages()?;
        Ok(session)
    }

    /// Resumes from the sealed state and signs in. `password` is needed for
    /// a person's device and ignored for a service device.
    pub fn resume(
        client: Client,
        mut store: Store,
        password: Option<&str>,
    ) -> Result<Self, SdkError> {
        crate::Sdk::open()?;
        let loaded = store.load(|bytes| {
            let state: State = serde_json::from_slice(bytes).map_err(|_| SdkError::Storage)?;
            Ok((state.account_id, state.device_id))
        })?;
        let state: State = serde_json::from_slice(&loaded.state).map_err(|_| SdkError::Storage)?;
        if state.version != STATE_VERSION {
            return Err(SdkError::Storage);
        }
        let mut session = Self {
            client,
            store,
            device: loaded.device,
            state,
            password: password.map(str::to_owned),
            poisoned: false,
        };
        if session.state.stopped {
            return Err(SdkError::SyncStopped);
        }
        session.authenticate()?;
        Ok(session)
    }

    fn reservation(value: &Value) -> Result<Reservation, SdkError> {
        Ok(Reservation {
            id: string(value, "id")?,
            account_id: string(value, "account_id")?,
            device_id: string(value, "device_id")?,
            challenge: b64(value, "challenge")?,
        })
    }

    /// A new device, its enrolment proof and its signed L1 genesis list.
    fn enrolment_fields(
        reservation: &Reservation,
        owner_key: Option<[u8; 32]>,
    ) -> Result<(MlsDevice, Value), SdkError> {
        let device = MlsDevice::new(
            reservation.account_id.as_bytes(),
            reservation.device_id.as_bytes(),
        )
        .map_err(crypto)?;
        let credential = device
            .create_enrollment_credential(&reservation.challenge)
            .map_err(crypto)?;
        let signing_key: [u8; l1::SIGNING_KEY_BYTES] = credential
            .signing_public_key
            .as_slice()
            .try_into()
            .map_err(|_| SdkError::Crypto)?;
        let body = l1::Body {
            account_id: reservation.account_id.as_bytes().to_vec(),
            version: 1,
            prev_hash: [0u8; 32],
            created_at_ms: now_ms(),
            change: l1::Change::Genesis,
            entries: vec![l1::Pair {
                device_id: reservation.device_id.as_bytes().to_vec(),
                signing_key,
            }],
            recovery_key: None,
            owner_key,
            frank_keys: Vec::new(),
        };
        let body_bytes = l1::encode_body(&body).map_err(|_| SdkError::Crypto)?;
        let signature = device.l1_sign_device_list(&body_bytes).map_err(crypto)?;
        if signature.len() != l1::DEVICE_SIGNATURE_BYTES {
            return Err(SdkError::Crypto);
        }
        let statement = l1::assemble_statement(
            &body_bytes,
            &l1::Signer::Device(reservation.device_id.as_bytes().to_vec()),
            &signature,
        )
        .map_err(|_| SdkError::Crypto)?;
        let fields = json!({
            "device_key_package": STANDARD.encode(&credential.key_package),
            "signing_key": STANDARD.encode(&credential.signing_public_key),
            "challenge_signature": STANDARD.encode(&credential.challenge_signature),
            "device_list": STANDARD.encode(statement),
        });
        Ok((device, fields))
    }

    /// Gets a fresh token: password login or a signed service challenge.
    pub fn authenticate(&mut self) -> Result<(), SdkError> {
        self.client.set_token(None);
        let token = match &self.state.credential {
            Credential::Password {
                username,
                device_secret,
            } => {
                let password = self.password.as_deref().ok_or(SdkError::InvalidArgument(
                    "a person's device needs its password",
                ))?;
                let response = self.client.post(
                    "/api/v1/auth/login",
                    &json!({
                        "username": username,
                        "password": password,
                        "device_id": self.state.device_id,
                        "device_secret": device_secret,
                    }),
                )?;
                string(&response, "token")?
            }
            Credential::Service { scopes } => {
                let scopes = scopes.clone();
                let mut attempt = 0;
                loop {
                    match self.service_token(&scopes) {
                        Err(SdkError::Unauthorized) if attempt < 2 => attempt += 1,
                        other => break other?,
                    }
                }
            }
        };
        self.client.set_token(Some(token));
        Ok(())
    }

    /// One challenge and token exchange for a service device.
    fn service_token(&self, scopes: &[String]) -> Result<String, SdkError> {
        {
            {
                let challenge = self.client.post(
                    "/api/v1/service/auth/challenge",
                    &json!({ "device_id": self.state.device_id }),
                )?;
                let challenge_id = string(&challenge, "challenge_id")?;
                let bytes = b64(&challenge, "challenge")?;
                let signature = self.device.sign_service_challenge(&bytes).map_err(crypto)?;
                let response = self.client.post(
                    "/api/v1/service/auth/token",
                    &json!({
                        "challenge_id": challenge_id,
                        "device_id": self.state.device_id,
                        "signature": STANDARD.encode(signature),
                        "scopes": scopes,
                    }),
                )?;
                string(&response, "token")
            }
        }
    }

    /// Runs `call`, signing in again once if the token has ended.
    fn authed<T>(
        &mut self,
        mut call: impl FnMut(&Client) -> Result<T, SdkError>,
    ) -> Result<T, SdkError> {
        match call(&self.client) {
            Err(SdkError::Unauthorized) => {
                self.authenticate()?;
                call(&self.client)
            }
            other => other,
        }
    }

    // ---- accessors -------------------------------------------------------

    pub fn account_id(&self) -> &str {
        &self.state.account_id
    }

    pub fn device_id(&self) -> &str {
        &self.state.device_id
    }

    pub fn cursor(&self) -> i64 {
        self.state.cursor
    }

    /// Conversations whose group this device has joined.
    pub fn joined_conversations(&self) -> Vec<String> {
        self.state
            .conversations
            .iter()
            .filter(|(_, c)| c.joined && c.paused_at.is_none())
            .map(|(id, _)| id.clone())
            .collect()
    }

    /// Conversations stopped under I33 (a Welcome or commit failed). The
    /// remedy is to remove and re-add this device.
    pub fn paused_conversations(&self) -> Vec<String> {
        self.state
            .conversations
            .iter()
            .filter(|(_, c)| c.paused_at.is_some())
            .map(|(id, _)| id.clone())
            .collect()
    }

    /// Decrypted texts kept for the host (empty unless `keep_inbox`).
    pub fn inbox(&self) -> impl Iterator<Item = &Received> {
        self.state.inbox.iter()
    }

    /// The host's opaque sealed data.
    pub fn host_data(&self) -> Vec<u8> {
        STANDARD.decode(&self.state.host_data).unwrap_or_default()
    }

    /// Replaces the host data and seals it at once.
    pub fn set_host_data(&mut self, data: Vec<u8>) -> Result<(), SdkError> {
        self.usable()?;
        self.state.host_data = encode_host_data(&data)?;
        self.save()
    }

    pub fn outbox_len(&self) -> usize {
        self.state.outbox.len()
    }

    /// The conversation safety number (60 digits), for comparing with the
    /// app like any contact (D139: the owner verifies the bot this way).
    pub fn safety_number(&self, conversation_id: &str) -> Result<String, SdkError> {
        let group = self
            .device
            .load_group(conversation_id.as_bytes())
            .map_err(crypto)?;
        let number = self
            .device
            .conversation_safety_number(&group)
            .map_err(crypto)?;
        Ok(number.sas)
    }

    /// Seals the state. If that fails, the session is poisoned: the memory
    /// may hold an MLS step or a ciphertext the disk does not, so nothing may
    /// be sent from it (a restart from disk would reuse that ratchet step).
    /// Every later call refuses with [`SdkError::Storage`]; the host restarts.
    fn save(&mut self) -> Result<(), SdkError> {
        if self.poisoned {
            return Err(SdkError::Storage);
        }
        let result = serde_json::to_vec(&self.state)
            .map_err(|_| SdkError::Storage)
            .and_then(|bytes| self.store.save(&self.device, &bytes));
        if result.is_err() {
            self.poisoned = true;
            self.client.set_token(None);
        }
        result
    }

    fn usable(&self) -> Result<(), SdkError> {
        if self.poisoned {
            Err(SdkError::Storage)
        } else {
            Ok(())
        }
    }

    // ---- sync ------------------------------------------------------------

    /// One pass: catch up, confirm revocations, flush the outbox and keep
    /// key packages published.
    pub fn sync(&mut self) -> Result<SyncReport, SdkError> {
        self.usable()?;
        if self.state.stopped {
            return Err(SdkError::SyncStopped);
        }
        let mut report = SyncReport::default();
        self.catch_up(&mut report)?;
        self.confirm_revocations(&mut report)?;
        self.flush(&mut report)?;
        self.maintain_key_packages()?;
        report.paused_conversations = self
            .state
            .conversations
            .values()
            .filter(|c| c.paused_at.is_some())
            .count();
        Ok(report)
    }

    fn catch_up(&mut self, report: &mut SyncReport) -> Result<(), SdkError> {
        loop {
            let path = format!(
                "/api/v1/sync/events?after={}&limit={PAGE}&scan=bounded",
                self.state.cursor
            );
            let page = match self.authed(|c| c.get(&path)) {
                Err(SdkError::RecoveryRequired) => {
                    self.stop()?;
                    return Err(SdkError::RecoveryRequired);
                }
                other => other?,
            };
            let events = page
                .get("events")
                .and_then(Value::as_array)
                .cloned()
                .unwrap_or_default();
            for event in &events {
                let id = event
                    .get("id")
                    .and_then(Value::as_i64)
                    .ok_or(SdkError::Network { retryable: false })?;
                if id <= self.state.cursor {
                    // Strictly increasing, or the page is not trusted.
                    self.stop()?;
                    return Err(SdkError::SyncStopped);
                }
                match self.apply(id, event, report) {
                    Ok(()) => {}
                    Err(SdkError::SyncStopped) => {
                        self.stop()?;
                        return Err(SdkError::SyncStopped);
                    }
                    Err(other) => return Err(other),
                }
                self.state.cursor = id;
                self.save()?;
                report.events += 1;
            }
            if let Some(scanned) = page.get("scanned_through").and_then(Value::as_i64) {
                if scanned > self.state.cursor {
                    self.state.cursor = scanned;
                    self.save()?;
                }
            }
            let truncated = page.get("scan_truncated").and_then(Value::as_bool) == Some(true);
            if events.len() < PAGE && !truncated {
                return Ok(());
            }
        }
    }

    fn stop(&mut self) -> Result<(), SdkError> {
        self.state.stopped = true;
        self.save()
    }

    /// Applies one event. `SyncStopped` stops the device (I33); a failure
    /// that concerns one conversation pauses only that conversation.
    fn apply(&mut self, id: i64, event: &Value, report: &mut SyncReport) -> Result<(), SdkError> {
        let kind = event
            .get("type")
            .and_then(Value::as_str)
            .unwrap_or_default();
        let conversation = event
            .get("conversation_id")
            .and_then(Value::as_str)
            .map(str::to_owned);
        let payload = event.get("payload").cloned().unwrap_or(Value::Null);
        if let Some(conv) = &conversation {
            if self
                .state
                .conversations
                .get(conv)
                .is_some_and(|c| c.paused_at.is_some())
                && skipped_while_paused(kind)
            {
                return Ok(());
            }
        }
        match kind {
            "mls.message.created" => self.apply_mls(id, conversation, &payload, report),
            "message.envelope.created" | "message.envelope.edited" => {
                self.apply_envelope(&payload, report);
                Ok(())
            }
            // Known and not handled by a text-only SDK (D139 scope).
            "message.envelope.deleted"
            | "message.sealed.created"
            | "call.signaling"
            | "call.state" => Ok(()),
            "mls.revocation.pending" | "mls.revocation.completed" => Ok(()),
            other
                if other.starts_with("mls.")
                    || other.starts_with("message.")
                    || other.starts_with("call.") =>
            {
                // I33: an unknown event in a protocol namespace is never skipped.
                Err(SdkError::SyncStopped)
            }
            _ => Ok(()),
        }
    }

    fn pause(&mut self, conversation_id: &str, event_id: i64) {
        self.state
            .conversations
            .entry(conversation_id.to_owned())
            .or_default()
            .paused_at = Some(event_id);
    }

    fn apply_mls(
        &mut self,
        id: i64,
        conversation: Option<String>,
        payload: &Value,
        report: &mut SyncReport,
    ) -> Result<(), SdkError> {
        let message_id = payload
            .get("mls_message_id")
            .and_then(Value::as_str)
            .ok_or(SdkError::SyncStopped)?
            .to_owned();
        let path = format!("/api/v1/mls/messages/{message_id}");
        let fetched = self.authed(|c| c.get(&path))?;
        let message = fetched.get("mls_message").ok_or(SdkError::SyncStopped)?;
        let conv = string(message, "conversation_id").map_err(|_| SdkError::SyncStopped)?;
        if string(message, "id").ok().as_deref() != Some(message_id.as_str())
            || message.get("sync_event_id").and_then(Value::as_i64) != Some(id)
            || conversation.as_deref().is_some_and(|c| c != conv)
        {
            // The server answered for another message: never skipped.
            return Err(SdkError::SyncStopped);
        }
        let kind = string(message, "kind").map_err(|_| SdkError::SyncStopped)?;
        let bytes = b64(message, "payload").map_err(|_| SdkError::SyncStopped)?;
        let sender_device = string(message, "sender_device_id").unwrap_or_default();
        match kind.as_str() {
            "welcome" => {
                if message.get("recipient_device_id").and_then(Value::as_str)
                    != Some(self.state.device_id.as_str())
                {
                    return Ok(());
                }
                match self.device.join_group(conv.as_bytes(), &bytes) {
                    Ok(_) => {
                        let entry = self.state.conversations.entry(conv).or_default();
                        entry.joined = true;
                        entry.paused_at = None;
                        self.state.key_packages_owed += 1;
                        report.welcomes += 1;
                    }
                    // Not consumed: this device is just not in the group
                    // until someone adds it again (D74).
                    Err(MlsError::KeyPackageUnavailable) => {}
                    Err(_) => self.pause(&conv, id),
                }
                Ok(())
            }
            "commit" => {
                let joined = self
                    .state
                    .conversations
                    .get(&conv)
                    .is_some_and(|c| c.joined && c.paused_at.is_none());
                if !joined {
                    return Ok(());
                }
                if sender_device == self.state.device_id {
                    // This session never stages commits (D141).
                    self.pause(&conv, id);
                    return Ok(());
                }
                match self.merge_commit(&conv, &bytes) {
                    Ok(removed_self) => {
                        if removed_self {
                            let entry = self.state.conversations.entry(conv.clone()).or_default();
                            entry.joined = false;
                            self.state.outbox.retain(|o| o.conversation_id != conv);
                        }
                        self.state.applied_commits.push_back(message_id);
                        while self.state.applied_commits.len() > MAX_APPLIED_COMMITS {
                            self.state.applied_commits.pop_front();
                        }
                        report.commits += 1;
                    }
                    Err(_) => self.pause(&conv, id),
                }
                Ok(())
            }
            _ => Err(SdkError::SyncStopped),
        }
    }

    fn merge_commit(&self, conv: &str, commit: &[u8]) -> Result<bool, MlsError> {
        let mut group = self.device.load_group(conv.as_bytes())?;
        if self.device.has_pending_commit(&group) {
            self.device.clear_pending_commit(&mut group)?;
        }
        if let Err(error) = self.device.stage_incoming_commit(&mut group, commit) {
            let _ = self.device.discard_incoming_commit(conv.as_bytes());
            return Err(error);
        }
        let outcome = self.device.merge_incoming_commit(&mut group, commit)?;
        Ok(outcome.removed_self)
    }

    fn apply_envelope(&mut self, payload: &Value, report: &mut SyncReport) {
        let Some(envelope) = payload.get("envelope") else {
            return;
        };
        let (Ok(conv), Ok(sender_account), Ok(sender_device), Ok(action_id)) = (
            string(envelope, "conversation_id"),
            string(envelope, "sender_account_id"),
            string(envelope, "sender_device_id"),
            string(envelope, "idempotency_key"),
        ) else {
            report.undecryptable += 1;
            return;
        };
        if sender_device == self.state.device_id {
            return; // MLS cannot decrypt its own messages.
        }
        if !self
            .state
            .conversations
            .get(&conv)
            .is_some_and(|c| c.joined && c.paused_at.is_none())
        {
            return;
        }
        let Ok(ciphertext) = b64(envelope, "ciphertext") else {
            report.undecryptable += 1;
            return;
        };
        let plaintext = match self
            .device
            .load_group(conv.as_bytes())
            .and_then(|mut group| {
                self.device.decrypt_with_epoch(
                    &mut group,
                    &ciphertext,
                    sender_account.as_bytes(),
                    sender_device.as_bytes(),
                )
            }) {
            Ok((plaintext, _epoch)) => plaintext,
            // D25/D54: a mismatched, removed or undecryptable sender is a
            // placeholder, never a reason to stop.
            Err(_) => {
                report.undecryptable += 1;
                return;
            }
        };
        let context = Context {
            conversation_id: &conv,
            sender_device_id: &sender_device,
            action_id: &action_id,
        };
        if let Outcome::Decoded(decoded) = payload::classify(&plaintext, context, None, false) {
            if decoded.kind == TextType::Text {
                report.texts_received += 1;
                if self.state.keep_inbox {
                    if let Some(text) = decoded.text() {
                        self.state.inbox.push_back(Received {
                            conversation_id: conv,
                            sender_account_id: sender_account,
                            sender_device_id: sender_device,
                            action_id,
                            text: text.to_owned(),
                        });
                        while self.state.inbox.len() > MAX_INBOX {
                            self.state.inbox.pop_front();
                        }
                    }
                }
            }
        }
    }

    // ---- revocations -----------------------------------------------------

    /// Confirms every revocation whose removal commit this device applied
    /// (every group device must confirm before the server completes it).
    fn confirm_revocations(&mut self, report: &mut SyncReport) -> Result<(), SdkError> {
        let listed = self.authed(|c| c.get("/api/v1/mls/revocations"))?;
        if listed.get("key_packages_low").and_then(Value::as_bool) == Some(true) {
            self.state.owe_refill(now_unix());
        }
        let items = listed
            .get("mls_revocations")
            .and_then(Value::as_array)
            .cloned()
            .unwrap_or_default();
        for item in items {
            if item.get("state").and_then(Value::as_str) != Some("commit_submitted") {
                continue;
            }
            let (Ok(conv), Ok(revoked), Ok(commit)) = (
                string(&item, "conversation_id"),
                string(&item, "revoked_device_id"),
                string(&item, "commit_message_id"),
            ) else {
                continue;
            };
            let key = format!("{conv}:{revoked}");
            if self.state.confirmed_revocations.contains(&key)
                || !self.state.applied_commits.contains(&commit)
            {
                continue;
            }
            let path = format!("/api/v1/conversations/{conv}/mls/revocations/{revoked}/confirm");
            match self.authed(|c| c.post(&path, &json!({}))) {
                Ok(_) => {
                    if self.state.confirmed_revocations.len() >= 4096 {
                        self.state.confirmed_revocations.clear();
                    }
                    self.state.confirmed_revocations.insert(key);
                    report.revocations_confirmed += 1;
                    self.save()?;
                }
                Err(SdkError::Rejected { .. }) => {}
                Err(other) => return Err(other),
            }
        }
        Ok(())
    }

    // ---- key packages ----------------------------------------------------

    fn maintain_key_packages(&mut self) -> Result<(), SdkError> {
        let now = now_unix();
        let due =
            now.saturating_sub(self.state.key_packages_published_at) >= KEY_PACKAGE_REFRESH_SECONDS;
        if self.state.key_packages_owed == 0 && !due {
            return Ok(());
        }
        let _ = self.device.prune_key_packages(now);
        let count = self.state.key_packages_owed.clamp(3, KEY_PACKAGE_BATCH_MAX);
        let expires = rfc3339(now + KEY_PACKAGE_LIFETIME_SECONDS);
        let mut packages = Vec::new();
        for _ in 0..count {
            match self.device.create_key_package() {
                Ok(kp) => packages.push(json!({
                    "key_package": STANDARD.encode(kp),
                    "ciphersuite": CIPHERSUITE,
                    "expires_at": expires,
                })),
                Err(_) => break, // the local pool is full
            }
        }
        // The new private keys are sealed before the server may hand the
        // public halves out.
        self.save()?;
        if !packages.is_empty() {
            let body = json!({ "key_packages": packages });
            match self.authed(|c| c.post("/api/v1/devices/me/key-packages", &body)) {
                Ok(_) => {}
                Err(SdkError::Rejected { status: 409, .. }) => {}
                Err(other) => return Err(other),
            }
        }
        self.state.key_packages_owed = 0;
        self.state.key_packages_published_at = now;
        self.save()
    }

    // ---- send ------------------------------------------------------------

    /// Encrypts `text` for `conversation_id`, seals it in the outbox and
    /// tries to deliver it. Returns the action ID. Refused when the
    /// conversation is not joined or paused, or when a leaf of the group is
    /// not approved by its account's signed device list.
    pub fn send_text(&mut self, conversation_id: &str, text: &str) -> Result<String, SdkError> {
        self.send_text_with(conversation_id, text, None)
    }

    /// [`Session::send_text`], replacing the host data in the same sealed
    /// write as the outbox entry, so the host's record of what it sent can
    /// never disagree with what was queued.
    pub fn send_text_with(
        &mut self,
        conversation_id: &str,
        text: &str,
        host_data: Option<Vec<u8>>,
    ) -> Result<String, SdkError> {
        let mut ids = self.send_texts_with(conversation_id, &[text], host_data)?;
        ids.pop().ok_or(SdkError::Storage)
    }

    /// Encrypts every text in order and queues them all, with the host data,
    /// in one sealed write: either all are queued or none. Then delivers.
    pub fn send_texts_with(
        &mut self,
        conversation_id: &str,
        texts: &[&str],
        host_data: Option<Vec<u8>>,
    ) -> Result<Vec<String>, SdkError> {
        self.usable()?;
        if self.state.stopped {
            return Err(SdkError::SyncStopped);
        }
        let conv =
            self.state
                .conversations
                .get(conversation_id)
                .ok_or(SdkError::InvalidArgument(
                    "not a member of this conversation",
                ))?;
        if !conv.joined {
            return Err(SdkError::InvalidArgument(
                "not a member of this conversation",
            ));
        }
        if conv.paused_at.is_some() {
            return Err(SdkError::SyncStopped);
        }
        if self.state.outbox.len() + texts.len() > MAX_OUTBOX {
            return Err(SdkError::OutboxFull);
        }
        self.check_leaves(conversation_id)?;
        let retention = self.retention_seconds(conversation_id)?;
        let mut padded_all = Vec::with_capacity(texts.len());
        let mut ids = Vec::with_capacity(texts.len());
        for text in texts {
            let action_id = random_hex(24);
            let context = Context {
                conversation_id,
                sender_device_id: &self.state.device_id,
                action_id: &action_id,
            };
            let expires_at_ms = retention
                .filter(|seconds| *seconds > 0)
                .map(|seconds| now_ms() as i64 + seconds * 1000);
            padded_all.push(payload::encode(
                TextType::Text,
                context,
                &TextBody {
                    text,
                    ..Default::default()
                },
                expires_at_ms,
            )?);
            ids.push(action_id);
        }
        let mut group = self
            .device
            .load_group(conversation_id.as_bytes())
            .map_err(crypto)?;
        let epoch = self.device.group_epoch(&group);
        let mut queued = Vec::with_capacity(texts.len());
        for (padded, action_id) in padded_all.iter().zip(&ids) {
            let ciphertext = match self.device.encrypt(&mut group, padded) {
                Ok(ciphertext) => ciphertext,
                Err(error) => {
                    // Nothing was sealed: restore the last sealed state so
                    // no ratchet step taken here is ever reused.
                    self.reload()?;
                    return Err(crypto(error));
                }
            };
            queued.push(Outgoing {
                conversation_id: conversation_id.to_owned(),
                action_id: action_id.clone(),
                ciphertext: STANDARD.encode(ciphertext),
                epoch,
            });
        }
        self.state.outbox.extend(queued);
        if let Some(data) = host_data {
            self.state.host_data = encode_host_data(&data)?;
        }
        // Sealed before anything leaves: a ratchet step is never used twice.
        self.save()?;
        let mut report = SyncReport::default();
        self.flush(&mut report)?;
        Ok(ids)
    }

    /// Reloads the last sealed state, dropping unsaved changes in memory.
    fn reload(&mut self) -> Result<(), SdkError> {
        let loaded = self.store.load(|bytes| {
            let state: State = serde_json::from_slice(bytes).map_err(|_| SdkError::Storage)?;
            Ok((state.account_id, state.device_id))
        })?;
        self.state = serde_json::from_slice(&loaded.state).map_err(|_| SdkError::Storage)?;
        self.device = loaded.device;
        Ok(())
    }

    fn retention_seconds(&mut self, conversation_id: &str) -> Result<Option<i64>, SdkError> {
        let listed = self.authed(|c| c.get("/api/v1/conversations"))?;
        let list = listed
            .get("conversations")
            .and_then(Value::as_array)
            .cloned()
            .or_else(|| listed.as_array().cloned())
            .unwrap_or_default();
        Ok(list
            .iter()
            .find(|c| c.get("id").and_then(Value::as_str) == Some(conversation_id))
            .and_then(|c| c.get("retention_seconds"))
            .and_then(Value::as_i64))
    }

    /// Delivers the outbox in order (I34). A refusal drops that entry as a
    /// terminal failure; a transport error leaves the rest for later.
    fn flush(&mut self, report: &mut SyncReport) -> Result<(), SdkError> {
        while let Some(next) = self.state.outbox.front().cloned() {
            let body = json!({
                "conversation_id": next.conversation_id,
                "idempotency_key": next.action_id,
                "ciphertext": next.ciphertext,
                "crypto_protocol": PROTOCOL,
                "crypto_metadata": {
                    "protocol_version": 1,
                    "group_id": next.conversation_id,
                    "content_type": "application",
                    "payload_version": 1,
                    "mls_epoch": next.epoch,
                },
                "attachment_refs": [],
            });
            match self.authed(|c| c.post("/api/v1/messages/envelopes", &body)) {
                Ok(_) => {
                    self.state.outbox.pop_front();
                    report.sent += 1;
                    self.save()?;
                }
                Err(SdkError::Rejected { .. }) => {
                    self.state.outbox.pop_front();
                    report.send_failed += 1;
                    self.save()?;
                }
                Err(SdkError::Network { .. } | SdkError::RateLimited { .. }) => return Ok(()),
                Err(other) => return Err(other),
            }
        }
        Ok(())
    }

    // ---- L1 ----------------------------------------------------------------

    /// Every leaf of the group must be listed on its account's current
    /// signed device list, whose identity is pinned on first use.
    fn check_leaves(&mut self, conversation_id: &str) -> Result<(), SdkError> {
        let group = self
            .device
            .load_group(conversation_id.as_bytes())
            .map_err(crypto)?;
        let leaves = self.device.group_leaf_pairs(&group).map_err(crypto)?;
        let mut heads: BTreeMap<Vec<u8>, l1::ChainResult> = BTreeMap::new();
        for leaf in leaves {
            if !heads.contains_key(&leaf.account_id) {
                let account =
                    String::from_utf8(leaf.account_id.clone()).map_err(|_| SdkError::Crypto)?;
                let chain = self.device_list(&account)?;
                heads.insert(leaf.account_id.clone(), chain);
            }
            let chain = &heads[&leaf.account_id];
            let listed = chain.pairs.iter().any(|p| {
                p.removed_version == 0
                    && p.pair.device_id == leaf.device_id
                    && p.pair.signing_key.as_slice() == leaf.signing_key
            });
            if !listed {
                // What the lists said stays, across a restart too: above all
                // a retirement, which is final.
                self.save()?;
                return Err(not_approved());
            }
        }
        self.save()
    }

    fn device_list(&mut self, account: &str) -> Result<l1::ChainResult, SdkError> {
        if self.state.retired.contains(account) {
            return Err(not_approved());
        }
        let mut statements = Vec::new();
        let mut after = 0i64;
        loop {
            let path = format!("/api/v1/accounts/{account}/device-list?after={after}");
            let page = self.authed(|c| c.get(&path))?;
            let items = page
                .get("statements")
                .and_then(Value::as_array)
                .cloned()
                .unwrap_or_default();
            for item in &items {
                let raw = b64(item, "statement")?;
                statements.push(l1::parse_statement(&raw).map_err(|_| SdkError::Crypto)?);
                after = item.get("version").and_then(Value::as_i64).unwrap_or(after);
            }
            if page.get("more").and_then(Value::as_bool) != Some(true)
                || items.is_empty()
                || statements.len() > 4096
            {
                break;
            }
        }
        if statements.is_empty() {
            return Err(SdkError::Rejected {
                status: 0,
                code: "device_list_missing".into(),
            });
        }
        let chain =
            l1::check_chain(account.as_bytes(), &statements).map_err(|_| SdkError::Crypto)?;
        self.state.pin_list(account, &statements, &chain)?;
        Ok(chain)
    }
}

impl State {
    fn new(
        account_id: String,
        device_id: String,
        credential: Credential,
        keep_inbox: bool,
    ) -> Self {
        Self {
            version: STATE_VERSION,
            account_id,
            device_id,
            credential,
            cursor: 0,
            conversations: BTreeMap::new(),
            outbox: VecDeque::new(),
            keep_inbox,
            inbox: VecDeque::new(),
            key_packages_owed: 0,
            key_packages_published_at: 0,
            list_pins: BTreeMap::new(),
            list_heads: BTreeMap::new(),
            key_package_refills: 0,
            key_package_refills_from: 0,
            retired: BTreeSet::new(),
            applied_commits: VecDeque::new(),
            confirmed_revocations: BTreeSet::new(),
            stopped: false,
            host_data: String::new(),
        }
    }

    /// The server holds few unclaimed key packages of this device: owes a
    /// full batch, up to the daily cap. Stored with the next save, before
    /// anything is published.
    fn owe_refill(&mut self, now: u64) {
        let same_day =
            self.key_package_refills_from <= now && now - self.key_package_refills_from < 24 * 3600;
        if !same_day {
            self.key_package_refills_from = now;
            self.key_package_refills = 0;
        }
        if self.key_packages_owed >= KEY_PACKAGE_BATCH_MAX
            || self.key_package_refills >= KEY_PACKAGE_REFILLS_PER_DAY
        {
            return;
        }
        self.key_packages_owed = KEY_PACKAGE_BATCH_MAX;
        self.key_package_refills += 1;
    }

    /// Holds a checked chain against what this device pinned for `account`
    /// and moves the pin. A retirement of the pinned list wins over every
    /// other version, newer ones included: the owner key is fixed by the
    /// genesis, and the holder of a stolen bot key can sign versions too.
    fn pin_list(
        &mut self,
        account: &str,
        statements: &[l1::Statement],
        chain: &l1::ChainResult,
    ) -> Result<(), SdkError> {
        let refused = |code: &str| {
            Err(SdkError::Rejected {
                status: 0,
                code: code.into(),
            })
        };
        let list_id = hex(&chain.list_id);
        match self.list_pins.get(account) {
            Some(pinned) if *pinned != list_id => return refused("device_list_changed"),
            Some(_) => {}
            None => {
                self.list_pins.insert(account.to_owned(), list_id);
            }
        }
        let head = (chain.head.body.version, hex(&chain.head.list_hash()));
        if l1::is_retirement(&chain.head) {
            self.retired.insert(account.to_owned());
        } else if self.retired.contains(account) {
            return refused("device_not_approved");
        } else if let Some((version, hash)) = self.list_heads.get(account) {
            if !extends_pinned_head(statements, head.0, *version, hash) {
                return refused("device_list_rolled_back");
            }
        }
        self.list_heads.insert(account.to_owned(), head);
        Ok(())
    }
}

fn not_approved() -> SdkError {
    SdkError::Rejected {
        status: 0,
        code: "device_not_approved".into(),
    }
}

/// Whether a checked chain with head `head_version` extends the pinned head
/// `(version, hash)`: it is at least as new and holds that exact statement.
fn extends_pinned_head(
    statements: &[l1::Statement],
    head_version: u64,
    version: u64,
    hash: &str,
) -> bool {
    head_version >= version
        && statements
            .iter()
            .any(|s| s.body.version == version && hex(&s.list_hash()) == hash)
}

fn hex(bytes: &[u8]) -> String {
    bytes.iter().map(|b| format!("{b:02x}")).collect()
}

/// Whether an event of a paused conversation is passed over. A Welcome to
/// this device clears a pause (the D74 remedy: remove and re-add), so MLS
/// messages still reach `apply_mls`, which skips everything but a Welcome
/// for a paused conversation.
fn skipped_while_paused(kind: &str) -> bool {
    kind != "mls.message.created" && (kind.starts_with("mls.") || kind.starts_with("message."))
}

/// Largest host data the session keeps (sealed with every write).
pub const MAX_HOST_DATA: usize = 4 * 1024 * 1024;

fn encode_host_data(data: &[u8]) -> Result<String, SdkError> {
    if data.len() > MAX_HOST_DATA {
        return Err(SdkError::InvalidArgument("host data is too large"));
    }
    Ok(STANDARD.encode(data))
}

fn merge(into: &mut Value, from: Value) {
    if let (Some(into), Value::Object(from)) = (into.as_object_mut(), from) {
        into.extend(from);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// A real ML-DSA-87 public key for test device `d` (D145), distinct per
    /// device as the L1 parser requires.
    fn device_key(d: u8) -> [u8; l1::SIGNING_KEY_BYTES] {
        let id = format!("dev_{d}");
        let device = MlsDevice::new(b"acct_1", id.as_bytes()).unwrap();
        let credential = device.create_enrollment_credential(&[7u8; 32]).unwrap();
        credential.signing_public_key.as_slice().try_into().unwrap()
    }

    fn statement(version: u64, prev_hash: [u8; 32], device: u8) -> l1::Statement {
        let body = l1::Body {
            account_id: b"acct_1".to_vec(),
            version,
            prev_hash,
            created_at_ms: 1,
            change: if version == 1 {
                l1::Change::Genesis
            } else {
                l1::Change::Add
            },
            entries: (1..=device)
                .map(|d| l1::Pair {
                    device_id: format!("dev_{d}").into_bytes(),
                    signing_key: device_key(d),
                })
                .collect(),
            recovery_key: None,
            owner_key: None,
            frank_keys: Vec::new(),
        };
        let bytes = l1::encode_body(&body).unwrap();
        let raw = l1::assemble_statement(
            &bytes,
            &l1::Signer::Device(b"dev_1".to_vec()),
            &[0u8; l1::DEVICE_SIGNATURE_BYTES],
        )
        .unwrap();
        l1::parse_statement(&raw).unwrap()
    }

    #[test]
    fn an_older_device_list_prefix_is_refused() {
        let v1 = statement(1, [0u8; 32], 1);
        let v2 = statement(2, v1.list_hash(), 2);
        let h1 = hex(&v1.list_hash());
        let h2 = hex(&v2.list_hash());
        let full = [v1.clone(), v2.clone()];
        // A chain that extends the pinned head, or is the pinned head.
        assert!(extends_pinned_head(&full, 2, 1, &h1));
        assert!(extends_pinned_head(&full, 2, 2, &h2));
        // Replaying the older prefix after version 2 was seen.
        assert!(!extends_pinned_head(std::slice::from_ref(&v1), 1, 2, &h2));
        // A different statement at the pinned version (a fork).
        let fork = statement(2, v1.list_hash(), 3);
        assert!(!extends_pinned_head(&[v1, fork], 2, 2, &h2));
    }

    #[test]
    fn a_low_supply_hint_owes_a_batch_up_to_the_daily_cap() {
        let mut state = State::new(
            "acct_1".into(),
            "dev_1".into(),
            Credential::Service { scopes: vec![] },
            false,
        );
        let day = 24 * 3600;
        let now = 1_800_000_000;
        state.key_packages_owed = 0;
        for refill in 1..=KEY_PACKAGE_REFILLS_PER_DAY {
            state.owe_refill(now);
            // Still owed: the hint again adds nothing.
            state.owe_refill(now + 1);
            assert_eq!(state.key_packages_owed, KEY_PACKAGE_BATCH_MAX);
            assert_eq!(state.key_package_refills, refill);
            state.key_packages_owed = 0;
        }
        // A server that always says low gets no more today, restart or not.
        let bytes = serde_json::to_vec(&state).unwrap();
        let mut state: State = serde_json::from_slice(&bytes).unwrap();
        state.owe_refill(now + day - 1);
        assert_eq!(state.key_packages_owed, 0);
        state.owe_refill(now + day);
        assert_eq!(state.key_packages_owed, KEY_PACKAGE_BATCH_MAX);
        assert_eq!(state.key_package_refills, 1);
    }

    #[test]
    fn a_retired_bot_stays_refused_whatever_the_server_serves_next() {
        let vector: Value = serde_json::from_str(include_str!(
            "../../../testing/vectors/l1-owner-key-v1.json"
        ))
        .unwrap();
        let account = vector["account_id"].as_str().unwrap();
        let chain = |names: &[&str]| {
            let statements: Vec<l1::Statement> = names
                .iter()
                .map(|name| {
                    let text = vector[*name].as_str().unwrap();
                    let raw: Vec<u8> = (0..text.len())
                        .step_by(2)
                        .map(|i| u8::from_str_radix(&text[i..i + 2], 16).unwrap())
                        .collect();
                    l1::parse_statement(&raw).unwrap()
                })
                .collect();
            let result = l1::check_chain(account.as_bytes(), &statements).unwrap();
            (statements, result)
        };
        let mut state = State::new(
            "acct_1".into(),
            "dev_1".into(),
            Credential::Service { scopes: vec![] },
            false,
        );
        let pin = |state: &mut State, names: &[&str]| {
            let (statements, result) = chain(names);
            state.pin_list(account, &statements, &result)
        };
        // The holder of the stolen key adds a second device first; the
        // owner's retirement sits on the version before it and still wins.
        pin(&mut state, &["genesis_hex", "add_hex"]).unwrap();
        pin(&mut state, &["genesis_hex", "retire_after_genesis_hex"]).unwrap();
        assert!(state.retired.contains(account));
        // Across a restart, neither branch is taken back.
        let bytes = serde_json::to_vec(&state).unwrap();
        let mut state: State = serde_json::from_slice(&bytes).unwrap();
        for replay in [&["genesis_hex", "add_hex"][..], &["genesis_hex"][..]] {
            assert_eq!(pin(&mut state, replay), Err(not_approved()));
        }
        // The same retirement again is no news.
        pin(&mut state, &["genesis_hex", "retire_after_genesis_hex"]).unwrap();
    }

    #[test]
    fn a_paused_conversation_still_sees_welcomes() {
        assert!(!skipped_while_paused("mls.message.created"));
        assert!(skipped_while_paused("message.envelope.created"));
        assert!(skipped_while_paused("mls.revocation.pending"));
        assert!(!skipped_while_paused("membership.updated"));
    }

    #[test]
    fn a_failed_seal_poisons_the_session() {
        let dir = std::env::temp_dir().join(format!("veritra-sdk-poison-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let store = Store::open(
            &dir,
            crate::store::StateKey::from_bytes(&[5u8; 32]).unwrap(),
        )
        .unwrap();
        let mut session = Session {
            // Nothing may reach this address: the test fails if it is used.
            client: Client::new(crate::http::ServerUrl::parse("http://127.0.0.1:9").unwrap()),
            store,
            device: MlsDevice::new(b"acct_1", b"dev_1").unwrap(),
            state: State::new(
                "acct_1".into(),
                "dev_1".into(),
                Credential::Service { scopes: vec![] },
                false,
            ),
            password: None,
            poisoned: false,
        };
        session.save().unwrap();
        // The directory disappears: the next seal fails.
        std::fs::remove_dir_all(&dir).unwrap();
        session.state.outbox.push_back(Outgoing {
            conversation_id: "c".into(),
            action_id: "a".into(),
            ciphertext: "AAAA".into(),
            epoch: 1,
        });
        assert_eq!(session.save(), Err(SdkError::Storage));
        // Nothing more happens from this memory: no sync, no send.
        assert_eq!(session.sync(), Err(SdkError::Storage));
        assert_eq!(session.send_text("c", "x"), Err(SdkError::Storage));
        assert_eq!(session.set_host_data(vec![1]), Err(SdkError::Storage));
        assert!(!session.client.has_token());
    }

    #[test]
    fn rfc3339_known_values() {
        assert_eq!(rfc3339(0), "1970-01-01T00:00:00Z");
        assert_eq!(rfc3339(951_782_400), "2000-02-29T00:00:00Z");
        assert_eq!(rfc3339(1_764_892_800 + 3_661), "2025-12-05T01:01:01Z");
        assert_eq!(rfc3339(4_102_444_799), "2099-12-31T23:59:59Z");
    }
}
