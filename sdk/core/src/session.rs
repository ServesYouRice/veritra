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
//! one atomic commit ([`crate::store`]). A conversation whose group is too
//! large to store is paused like one whose Welcome or commit failed; every
//! other conversation carries on. Nothing here logs; the session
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
use crate::store::{SaveError, Store};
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
/// Byte budgets of the two queues, as stored. With the host data (4 MiB,
/// 5.6 MiB as base64) the SDK's own state stays under 24 MiB, so it always
/// fits its file ([`crate::store`]).
const MAX_OUTBOX_BYTES: usize = 8 * 1024 * 1024;
const MAX_INBOX_BYTES: usize = 8 * 1024 * 1024;
/// Upper bound of what MLS adds to an application message (the ML-DSA-87
/// signature is 4,627 bytes; the rest is framing).
const MAX_MESSAGE_OVERHEAD: usize = 8 * 1024;
const MAX_APPLIED_COMMITS: usize = 1024;
const STATE_VERSION: u32 = 1;

/// The code of a send that made its group too large to store: nothing was
/// sent and the conversation is now paused.
pub const CONVERSATION_PAUSED: &str = "conversation_paused";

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

impl Received {
    /// Its size in the sealed state, where a control character takes six
    /// bytes: what a sender chose must not grow the state past its budget.
    fn stored_bytes(&self) -> usize {
        serde_json::to_vec(self).map_or(0, |bytes| bytes.len() + 1)
    }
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
    /// The stored size of `inbox`, kept while it changes.
    #[serde(skip)]
    inbox_bytes: usize,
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
        let (mut device, fields) = Self::enrolment_fields(&reservation, None)?;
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
                save_first(&mut store, &mut device, &state)?;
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
        let (mut device, fields) = Self::enrolment_fields(&reservation, owner_key)?;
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
        save_first(&mut store, &mut device, &state)?;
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
        let (device, state) = load_state(&mut store)?;
        let mut session = Self {
            client,
            store,
            device,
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

    /// Conversations stopped under I33: a Welcome or commit failed, or the
    /// group is too large to store. After a failed Welcome the remedy is to
    /// add this device again. After a failed commit it still holds the group,
    /// which no Welcome replaces, so only a new device helps.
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
        self.save_or_oversized()?
            .map_or(Ok(()), |_| Err(self.poison()))
    }

    /// [`Session::save`], except that a group too large to store is not a
    /// failure of the session: its conversation is returned, nothing was
    /// written, and the caller goes back to the saved state with
    /// [`Session::pause_oversized`].
    fn save_or_oversized(&mut self) -> Result<Option<String>, SdkError> {
        self.usable()?;
        let result = serde_json::to_vec(&self.state)
            .map_err(|_| SaveError::Failed(SdkError::Storage))
            .and_then(|bytes| self.store.save(&mut self.device, &bytes));
        match result {
            Ok(()) => Ok(None),
            Err(SaveError::GroupTooLarge(id)) => match String::from_utf8(id) {
                Ok(conversation_id) => Ok(Some(conversation_id)),
                Err(_) => Err(self.poison()),
            },
            Err(SaveError::Failed(error)) => {
                self.poison();
                Err(error)
            }
        }
    }

    fn poison(&mut self) -> SdkError {
        self.poisoned = true;
        self.client.set_token(None);
        SdkError::Storage
    }

    /// Takes back the step that made a group too large to store and pauses
    /// that conversation (I33) at `cursor`. The others are as they were.
    fn pause_oversized(&mut self, conversation_id: &str, cursor: i64) -> Result<(), SdkError> {
        self.reload()?;
        self.pause(conversation_id, cursor);
        self.state.cursor = cursor;
        self.save()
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
                let before = report.clone();
                match self.apply(id, event, report) {
                    Ok(()) => {}
                    Err(SdkError::SyncStopped) => {
                        self.stop()?;
                        return Err(SdkError::SyncStopped);
                    }
                    Err(other) => return Err(other),
                }
                self.state.cursor = id;
                if let Some(conversation_id) = self.save_or_oversized()? {
                    *report = before;
                    self.pause_oversized(&conversation_id, id)?;
                }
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

    /// Pauses a conversation whose Welcome or commit the core refused, from
    /// the last saved state: what the refused message left in memory (a used
    /// ratchet step, half a join) is never sealed.
    fn pause_failed(&mut self, conversation_id: &str, event_id: i64) -> Result<(), SdkError> {
        self.reload()?;
        self.pause(conversation_id, event_id);
        Ok(())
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
                    Err(_) => self.pause_failed(&conv, id)?,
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
                    Err(_) => self.pause_failed(&conv, id)?,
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
                        self.state.keep(Received {
                            conversation_id: conv,
                            sender_account_id: sender_account,
                            sender_device_id: sender_device,
                            action_id,
                            text: text.to_owned(),
                        });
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
        let host_data = host_data.map(|data| encode_host_data(&data)).transpose()?;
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
        // Before anything is encrypted, so a refusal costs no ratchet step.
        if !self
            .state
            .outbox_has_room(padded_all.iter().map(|padded| padded.len()))
        {
            return Err(SdkError::OutboxFull);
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
            self.state.host_data = data;
        }
        // Sealed before anything leaves: a ratchet step is never used twice.
        if let Some(oversized) = self.save_or_oversized()? {
            let cursor = self.state.cursor;
            self.pause_oversized(&oversized, cursor)?;
            return Err(SdkError::Rejected {
                status: 0,
                code: CONVERSATION_PAUSED.into(),
            });
        }
        let mut report = SyncReport::default();
        self.flush(&mut report)?;
        Ok(ids)
    }

    /// Reloads the last sealed state, dropping unsaved changes in memory.
    /// Should that fail, the memory is not to be trusted either.
    fn reload(&mut self) -> Result<(), SdkError> {
        match load_state(&mut self.store) {
            Ok((device, state)) => {
                self.device = device;
                self.state = state;
                Ok(())
            }
            Err(error) => {
                self.poison();
                Err(error)
            }
        }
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
                let chain = match self.device_list(&account) {
                    Ok(chain) => chain,
                    Err(error) => {
                        // What the lists before this one said stays, as below.
                        if !heads.is_empty() {
                            self.save()?;
                        }
                        return Err(error);
                    }
                };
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
            inbox_bytes: 0,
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

    /// The stored state. An inbox from before the byte budget is cut to it.
    fn parse(bytes: &[u8]) -> Result<Self, SdkError> {
        let mut state: Self = serde_json::from_slice(bytes).map_err(|_| SdkError::Storage)?;
        if state.version != STATE_VERSION {
            return Err(SdkError::Storage);
        }
        state.inbox_bytes = state.inbox.iter().map(Received::stored_bytes).sum();
        state.trim_inbox();
        Ok(state)
    }

    /// Keeps a text for the host; the oldest go when the inbox is over its
    /// count or its bytes.
    fn keep(&mut self, received: Received) {
        self.inbox_bytes += received.stored_bytes();
        self.inbox.push_back(received);
        self.trim_inbox();
    }

    fn trim_inbox(&mut self) {
        while self.inbox.len() > MAX_INBOX || self.inbox_bytes > MAX_INBOX_BYTES {
            let Some(oldest) = self.inbox.pop_front() else {
                self.inbox_bytes = 0;
                return;
            };
            self.inbox_bytes = self.inbox_bytes.saturating_sub(oldest.stored_bytes());
        }
    }

    /// Whether the ciphertexts of these plaintext sizes fit the outbox.
    fn outbox_has_room(&self, plaintexts: impl Iterator<Item = usize>) -> bool {
        let held: usize = self.outbox.iter().map(|o| o.ciphertext.len()).sum();
        let new: usize = plaintexts
            .map(|size| (size + MAX_MESSAGE_OVERHEAD).div_ceil(3) * 4)
            .sum();
        held + new <= MAX_OUTBOX_BYTES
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

/// The first sealed write of a new device. It holds no group yet.
fn save_first(store: &mut Store, device: &mut MlsDevice, state: &State) -> Result<(), SdkError> {
    let bytes = serde_json::to_vec(state).map_err(|_| SdkError::Storage)?;
    store.save(device, &bytes).map_err(|error| match error {
        SaveError::Failed(error) => error,
        SaveError::GroupTooLarge(_) => SdkError::Storage,
    })
}

fn load_state(store: &mut Store) -> Result<(MlsDevice, State), SdkError> {
    let loaded = store.load(|bytes| {
        let state = State::parse(bytes)?;
        Ok((state.account_id, state.device_id))
    })?;
    Ok((loaded.device, State::parse(&loaded.state)?))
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

    fn state() -> State {
        State::new(
            "acct_1".into(),
            "dev_1".into(),
            Credential::Service { scopes: vec![] },
            true,
        )
    }

    fn received(text: String) -> Received {
        Received {
            conversation_id: "conv_1".into(),
            sender_account_id: "acct_2".into(),
            sender_device_id: "dev_2".into(),
            action_id: "a".repeat(48),
            text,
        }
    }

    #[test]
    fn the_inbox_drops_the_oldest_beyond_its_byte_budget() {
        let mut state = state();
        // Control characters take six bytes each once stored.
        let size = received("\u{1}".repeat(16_384)).stored_bytes();
        assert!(size > 6 * 16_384);
        let fits = MAX_INBOX_BYTES / size;
        for i in 0..fits + 3 {
            let mut text = "\u{1}".repeat(16_384);
            text.replace_range(..1, &(i % 10).to_string());
            state.keep(received(text));
        }
        assert!(state.inbox_bytes <= MAX_INBOX_BYTES);
        assert!(state.inbox.len() >= fits && state.inbox.len() < fits + 3);
        assert_eq!(
            state.inbox.back().unwrap().text.chars().next(),
            char::from_digit(((fits + 2) % 10) as u32, 10)
        );
        assert!(serde_json::to_vec(&state.inbox).unwrap().len() <= MAX_INBOX_BYTES + 2);
        // The count survives a restart, and an older, larger inbox is cut.
        let kept = state.inbox.len();
        state.inbox.extend(vec![received("x".repeat(16_384)); 500]);
        let parsed = State::parse(&serde_json::to_vec(&state).unwrap()).unwrap();
        assert!(parsed.inbox.len() < kept + 500);
        assert!(parsed.inbox_bytes <= MAX_INBOX_BYTES);
        // Short texts are still bounded by their number.
        let mut state = self::state();
        for _ in 0..MAX_INBOX + 5 {
            state.keep(received("hi".into()));
        }
        assert_eq!(state.inbox.len(), MAX_INBOX);
    }

    #[test]
    fn the_outbox_has_a_byte_budget() {
        let mut state = state();
        let full = 64 * 1024;
        let stored = (full + MAX_MESSAGE_OVERHEAD).div_ceil(3) * 4;
        let fits = MAX_OUTBOX_BYTES / stored;
        assert!(fits < MAX_OUTBOX);
        assert!(state.outbox_has_room(std::iter::repeat_n(full, fits)));
        assert!(!state.outbox_has_room(std::iter::repeat_n(full, fits + 1)));
        for _ in 0..fits {
            state.outbox.push_back(Outgoing {
                conversation_id: "conv_1".into(),
                action_id: "a".into(),
                ciphertext: "A".repeat(stored),
                epoch: 1,
            });
        }
        assert!(!state.outbox_has_room([full].into_iter()));
        // The bound on what MLS adds holds for a real message.
        let device = MlsDevice::new(b"acct_1", b"dev_1").unwrap();
        let mut group = device.create_group(b"conv_1").unwrap();
        for size in [1, 1024, full] {
            let ciphertext = device.encrypt(&mut group, &vec![7u8; size]).unwrap();
            assert!(ciphertext.len() <= size + MAX_MESSAGE_OVERHEAD);
        }
    }

    // ---- against a scripted server ----------------------------------------

    /// Answers each `GET` with the stored JSON of its path (404 without one)
    /// and each `POST` with `{}`, for as long as the test runs.
    struct ScriptedServer {
        url: String,
        answers: std::sync::Arc<std::sync::Mutex<BTreeMap<String, Value>>>,
    }

    impl ScriptedServer {
        fn start() -> Self {
            use std::io::{BufRead as _, BufReader, Read as _, Write as _};
            let listener = std::net::TcpListener::bind("127.0.0.1:0").unwrap();
            let url = format!("http://{}", listener.local_addr().unwrap());
            let answers = std::sync::Arc::new(std::sync::Mutex::new(BTreeMap::new()));
            let shared = answers.clone();
            std::thread::spawn(move || {
                for stream in listener.incoming() {
                    let mut stream = stream.unwrap();
                    let mut reader = BufReader::new(stream.try_clone().unwrap());
                    let mut request = String::new();
                    reader.read_line(&mut request).unwrap();
                    let mut length = 0;
                    loop {
                        let mut line = String::new();
                        reader.read_line(&mut line).unwrap();
                        if line.trim().is_empty() {
                            break;
                        }
                        if let Some(value) =
                            line.to_ascii_lowercase().strip_prefix("content-length:")
                        {
                            length = value.trim().parse().unwrap();
                        }
                    }
                    reader.read_exact(&mut vec![0u8; length]).unwrap();
                    let mut words = request.split(' ');
                    let answer = match (words.next(), words.next()) {
                        (Some("POST"), _) => Some(json!({})),
                        (_, Some(path)) => shared.lock().unwrap().get(path).cloned(),
                        _ => None,
                    };
                    let status = if answer.is_some() {
                        "200 OK"
                    } else {
                        "404 Not Found"
                    };
                    let body = answer
                        .unwrap_or(json!({ "error": "not_found" }))
                        .to_string();
                    let _ = write!(
                        stream,
                        "HTTP/1.1 {status}\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{body}",
                        body.len()
                    );
                }
            });
            Self { url, answers }
        }

        fn answer(&self, path: &str, value: Value) {
            self.answers.lock().unwrap().insert(path.to_owned(), value);
        }

        /// The one page of sync events after `cursor`, and the message each
        /// of them names: `(event, kind, conversation, sender, bytes)`.
        fn events(&self, cursor: i64, events: &[(i64, &str, &str, &str, &[u8])]) {
            let page: Vec<Value> = events
                .iter()
                .map(|(id, kind, conv, sender, bytes)| {
                    if *kind == "application" {
                        return json!({
                            "id": id,
                            "type": "message.envelope.created",
                            "conversation_id": conv,
                            "payload": { "envelope": {
                                "conversation_id": conv,
                                "sender_account_id": format!("acct_{sender}"),
                                "sender_device_id": format!("dev_{sender}"),
                                "idempotency_key": "a".repeat(48),
                                "ciphertext": STANDARD.encode(bytes),
                            }},
                        });
                    }
                    let message = format!("mls_{id}");
                    self.answer(
                        &format!("/api/v1/mls/messages/{message}"),
                        json!({ "mls_message": {
                            "id": message,
                            "conversation_id": conv,
                            "kind": kind,
                            "sync_event_id": id,
                            "sender_device_id": format!("dev_{sender}"),
                            "recipient_device_id": "dev_1",
                            "payload": STANDARD.encode(bytes),
                        }}),
                    );
                    json!({
                        "id": id,
                        "type": "mls.message.created",
                        "conversation_id": conv,
                        "payload": { "mls_message_id": message },
                    })
                })
                .collect();
            self.answer(
                &format!("/api/v1/sync/events?after={cursor}&limit={PAGE}&scan=bounded"),
                json!({ "events": page }),
            );
        }
    }

    struct Peer {
        account: String,
        device_id: String,
        device: MlsDevice,
    }

    impl Peer {
        fn new(label: &str) -> Self {
            let (account, device_id) = (format!("acct_{label}"), format!("dev_{label}"));
            let device = MlsDevice::new(account.as_bytes(), device_id.as_bytes()).unwrap();
            Self {
                account,
                device_id,
                device,
            }
        }

        /// Adds `extra` new devices and then the session's to `conv`.
        /// Returns the commit and the Welcome.
        fn invite(&self, conv: &str, extra: usize, bot: Option<&MlsDevice>) -> (Vec<u8>, Vec<u8>) {
            use private_messenger_crypto::mls::MemberAdd;
            let round = random_hex(4);
            let others: Vec<Peer> = (0..extra)
                .map(|i| Peer::new(&format!("{round}_{i}")))
                .collect();
            let mut packages: Vec<(Vec<u8>, &[u8], &[u8])> = others
                .iter()
                .map(|p| {
                    let package = p.device.create_key_package().unwrap();
                    (package, p.account.as_bytes(), p.device_id.as_bytes())
                })
                .collect();
            if let Some(bot) = bot {
                packages.push((bot.create_key_package().unwrap(), b"acct_1", b"dev_1"));
            }
            let adds: Vec<MemberAdd<'_>> = packages
                .iter()
                .map(|(key_package, account_id, device_id)| MemberAdd {
                    key_package,
                    account_id,
                    device_id,
                })
                .collect();
            let mut group = self
                .device
                .load_group(conv.as_bytes())
                .or_else(|_| self.device.create_group(conv.as_bytes()))
                .unwrap();
            let staged = self
                .device
                .stage_membership_commit(&mut group, &adds, &[])
                .unwrap();
            self.device.merge_pending_commit(&mut group).unwrap();
            (staged.commit, staged.welcome)
        }

        fn text(&self, conv: &str, text: &str) -> Vec<u8> {
            let context = Context {
                conversation_id: conv,
                sender_device_id: &self.device_id,
                action_id: &"a".repeat(48),
            };
            let body = TextBody {
                text,
                ..Default::default()
            };
            let padded = payload::encode(TextType::Text, context, &body, None).unwrap();
            let mut group = self.device.load_group(conv.as_bytes()).unwrap();
            self.device.encrypt(&mut group, &padded).unwrap()
        }
    }

    fn scripted_session(name: &str, server: &ScriptedServer) -> (Session, std::path::PathBuf) {
        let dir =
            std::env::temp_dir().join(format!("veritra-sdk-session-{name}-{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&dir);
        let mut session = open_session(&dir, server, None);
        session.state.key_packages_published_at = now_unix();
        session.save().unwrap();
        server.answer("/api/v1/mls/revocations", json!({ "mls_revocations": [] }));
        (session, dir)
    }

    /// A session on `dir`: a new one, or the one its state holds.
    fn open_session(
        dir: &std::path::Path,
        server: &ScriptedServer,
        max_group_bytes: Option<usize>,
    ) -> Session {
        let key = crate::store::StateKey::from_bytes(&[5u8; 32]).unwrap();
        let mut store = Store::open(dir, key).unwrap();
        let (device, state) = if store.is_empty() {
            (MlsDevice::new(b"acct_1", b"dev_1").unwrap(), state())
        } else {
            load_state(&mut store).unwrap()
        };
        if let Some(bytes) = max_group_bytes {
            store.max_group_bytes = bytes;
        }
        Session {
            client: Client::new(crate::http::ServerUrl::parse(&server.url).unwrap()),
            store,
            device,
            state,
            password: None,
            poisoned: false,
        }
    }

    /// The whole promise: one conversation the bot cannot store is paused,
    /// and everything else goes on, now and after a restart.
    #[test]
    fn a_group_too_large_to_store_pauses_only_its_conversation() {
        let server = ScriptedServer::start();
        let (mut session, dir) = scripted_session("oversized", &server);
        let peer = Peer::new("2");
        let (_, welcome_a) = peer.invite("conv_a", 0, Some(&session.device));
        let (_, welcome_big) = peer.invite("conv_big", 138, Some(&session.device));
        let (_, welcome_b) = peer.invite("conv_b", 0, Some(&session.device));
        session.save().unwrap();
        // Between a group of 2 (0.2 MB) and one of 14 (about 0.9 MB); the big
        // one has 140 devices (about 9 MB).
        session.store.max_group_bytes = 400_000;
        server.events(
            0,
            &[
                (1, "welcome", "conv_a", "2", &welcome_a),
                (2, "welcome", "conv_big", "2", &welcome_big),
                (3, "welcome", "conv_b", "2", &welcome_b),
                (4, "application", "conv_a", "2", &peer.text("conv_a", "one")),
                (
                    5,
                    "application",
                    "conv_big",
                    "2",
                    &peer.text("conv_big", "no"),
                ),
            ],
        );
        server.events(5, &[]);
        let report = session.sync().unwrap();
        assert_eq!(report.events, 5);
        assert_eq!(report.welcomes, 2);
        assert_eq!(report.texts_received, 1);
        assert_eq!(report.paused_conversations, 1);
        assert_eq!(session.joined_conversations(), ["conv_a", "conv_b"]);
        assert_eq!(session.paused_conversations(), ["conv_big"]);

        // A commit that makes a stored group too large does the same.
        let (commit, _) = peer.invite("conv_b", 12, None);
        server.events(
            5,
            &[
                (6, "commit", "conv_b", "2", &commit),
                (7, "application", "conv_a", "2", &peer.text("conv_a", "two")),
            ],
        );
        server.events(7, &[]);
        let report = session.sync().unwrap();
        assert_eq!((report.events, report.commits), (2, 0));
        assert_eq!(report.texts_received, 1);
        assert_eq!(session.paused_conversations(), ["conv_b", "conv_big"]);
        assert!(session.state.applied_commits.is_empty());

        // After a restart nothing is tried again and the rest still works.
        drop(session);
        let mut session = open_session(&dir, &server, Some(400_000));
        assert_eq!(session.cursor(), 7);
        assert_eq!(session.paused_conversations(), ["conv_b", "conv_big"]);
        server.events(
            7,
            &[(
                8,
                "application",
                "conv_a",
                "2",
                &peer.text("conv_a", "three"),
            )],
        );
        server.events(8, &[]);
        assert_eq!(session.sync().unwrap().texts_received, 1);
        let texts: Vec<_> = session.inbox().map(|r| r.text.as_str()).collect();
        assert_eq!(texts, ["one", "two", "three"]);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// The size that stopped the whole bot before: one value of a group of
    /// about 130 devices was over the old format's 4 MiB.
    #[test]
    fn a_group_of_140_devices_is_stored() {
        let server = ScriptedServer::start();
        let (mut session, dir) = scripted_session("large", &server);
        let peer = Peer::new("2");
        let (_, welcome) = peer.invite("conv_big", 138, Some(&session.device));
        session.save().unwrap();
        let any_key: [u8; 32] = std::array::from_fn(|i| i as u8 + 1);
        assert!(session.device.seal_state(&any_key, 9).is_ok());
        server.events(
            0,
            &[
                (1, "welcome", "conv_big", "2", &welcome),
                (
                    2,
                    "application",
                    "conv_big",
                    "2",
                    &peer.text("conv_big", "hi"),
                ),
            ],
        );
        server.events(2, &[]);
        let report = session.sync().unwrap();
        assert_eq!((report.welcomes, report.texts_received), (1, 1));
        assert_eq!(report.paused_conversations, 0);
        // The old format refuses this group, so this test covers its case.
        assert!(session.device.seal_state(&any_key, 9).is_err());
        drop(session);
        let session = open_session(&dir, &server, None);
        assert_eq!(session.joined_conversations(), ["conv_big"]);
        assert_eq!(session.inbox().count(), 1);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    /// A Welcome or commit the core refuses pauses its conversation from the
    /// saved state, so the next save has nothing half done to seal.
    #[test]
    fn a_refused_commit_pauses_and_the_session_still_saves() {
        let server = ScriptedServer::start();
        let (mut session, dir) = scripted_session("refused", &server);
        let peer = Peer::new("2");
        let (_, welcome) = peer.invite("conv_a", 0, Some(&session.device));
        let (_, welcome_b) = peer.invite("conv_b", 0, Some(&session.device));
        session.save().unwrap();
        // The commit after the next one: its epoch is not this device's.
        peer.invite("conv_a", 1, None);
        let (late, _) = peer.invite("conv_a", 1, None);
        server.events(
            0,
            &[
                (1, "welcome", "conv_a", "2", &welcome),
                (2, "commit", "conv_a", "2", &late),
                (3, "welcome", "conv_c", "2", &welcome_b),
                (4, "welcome", "conv_b", "2", b"not a welcome"),
                (5, "welcome", "conv_b", "2", &welcome_b),
            ],
        );
        server.events(5, &[]);
        let report = session.sync().unwrap();
        assert_eq!(report.events, 5);
        assert_eq!(session.paused_conversations(), ["conv_a", "conv_c"]);
        // The key package of a refused Welcome was not used up.
        assert_eq!(session.joined_conversations(), ["conv_b"]);

        // A Welcome does not replace the group a refused commit left behind:
        // whoever sent both could otherwise move this device to a fork.
        let other = Peer::new("3");
        let (_, fork) = other.invite("conv_a", 0, Some(&session.device));
        session.save().unwrap();
        server.events(5, &[(6, "welcome", "conv_a", "3", &fork)]);
        server.events(6, &[]);
        assert_eq!(session.sync().unwrap().welcomes, 0);
        assert_eq!(session.paused_conversations(), ["conv_a", "conv_c"]);
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn rfc3339_known_values() {
        assert_eq!(rfc3339(0), "1970-01-01T00:00:00Z");
        assert_eq!(rfc3339(951_782_400), "2000-02-29T00:00:00Z");
        assert_eq!(rfc3339(1_764_892_800 + 3_661), "2025-12-05T01:01:01Z");
        assert_eq!(rfc3339(4_102_444_799), "2099-12-31T23:59:59Z");
    }
}
