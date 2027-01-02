# Production operations

Veritra supports one server process and one local data directory. The server
rejects a second writer with an OS lock on `.veritra-server.lock`. The kernel
releases it if the process dies (SIGKILL, OOM, node loss), so a leftover file
never blocks a restart; do not delete it by hand. Keep the data directory on
local disk or a block volume (flock is unreliable on NFS/SMB). Backup
verification stages its restore drill under `.veritra-restore-drill/` in the
data directory, so no `/tmp` is needed; leave room for one extra restored
copy and keep that folder out of external backups.

## First setup and secret rotation

`PRIVATE_MESSENGER_ENV` is `production` or `development`. Unset or empty
means `production`, so a deployment that omits it keeps every production
check: a strong setup token (placeholders refused), a token on a fresh
database, a trusted proxy for a non-loopback listener, and a loopback or
private metrics address. Any other value refuses to start. Local development
and demo scripts set `development` explicitly. Set
`PRIVATE_MESSENGER_ENV=production` anyway, and generate a 32-byte base64url
`PRIVATE_MESSENGER_SETUP_TOKEN` with `messenger-server generate-setup-token`.
Place it in the root-readable environment file before the first start. Complete owner setup, remove the token, and restart. A fresh
production database fails closed without the token; an initialized database no
longer needs or retains this one-time capability.

Rotate the owner password through the authenticated client. For offline owner
recovery, stop the server and use `reset-owner-password --account ...
--password-file ...` with a mode-0600 password file (a regular file; on
Windows the file's ACL is not checked, so keep it in a folder only the
operator can read). Rotating VAPID keys
requires clients to register new push subscriptions; never place private keys
in command arguments or logs.

New password hashes are Argon2id (64 MiB, 2 passes, 1 lane), stored as
self-describing PHC strings. Existing bcrypt hashes keep working, and each one
is replaced by an Argon2id hash after that account's next fully successful
sign-in or reauthentication; plaintext is never stored or logged. At most three
hashes run at once (one reserved for signed-in users), so a sign-in burst holds
about 192 MiB of hash buffers; set `GOMEMLIMIT` (for example 768MiB in a 1 GiB
container) so the Go runtime reclaims them promptly.
`PRIVATE_MESSENGER_BCRYPT_COST` (10 through 15) now only sets the cost of the
timing-equalising bcrypt comparison while bcrypt hashes remain; match it to
the cost your existing hashes use. Measurements:
`testing/evidence/T37C-password-sessions.md`.

Sessions end after `PRIVATE_MESSENGER_SESSION_IDLE_DAYS` (default 14) without
use, or `PRIVATE_MESSENGER_SESSION_ABSOLUTE_DAYS` (default 30) after the last
password or passkey sign-in (each with the device secret), whichever comes
first. Reauthenticating
rotates the session token; the old token works for two more minutes so
requests in flight finish, without recent-auth rights. Sign-out, password
change, sign-out of other devices and device removal revoke both tokens.

**Registration invites.** An invite code is a bearer credential: whoever
holds it can create an account until the invite is used up, expires or is
turned off. The server keeps only SHA-256 of each code (`invites.code_hash`,
the same hash as session tokens), returns the code once in the answer to
`POST /api/v1/invites`, and never lists, logs, exports or audits it;
`GET /api/v1/invites` returns the id, uses, maximum uses and expiry. The app
that created an invite keeps its code in its encrypted local database, by
invite id, so that device can share it again; on any other device the invite
reads "Can't be shared again" and can only be turned off. Migration 0094
hashed the codes stored before it, so invites handed out earlier keep
working. Two copies of those older codes outlive the upgrade: backups taken
before it, which hold them in plaintext and still register until each
invite is used up, expires or is turned off, and free pages of the live
database file and its write-ahead log, until SQLite reuses them (the server
does not set `secure_delete`). Treat pre-upgrade backups as credentials, or
turn off the outstanding invites after upgrading and hand out new ones.

The 15-minute recovery-token route (`GET /api/v1/recovery`) and the VBK2 backup
upload (a `POST /api/v1/backups` whose metadata has no `kind`) are retired
(K1-6, D91). Both answer `410` with the typed codes `recovery_route_retired`
and `backup_format_retired`, read no token and store nothing; migration 0081
cleared every stored capability. Old VBK2 copies stay listed until their owner
deletes them and are never restorable. Backups are K1 copies, downloaded with
a session through `GET /api/v1/backups/{id}`. A backup holds the
account's history and settings, never its session token, device secret or
MLS state (D71, D73). Someone holding a backup and its recovery code can
read that history but cannot sign in. A restored device joins the account
as a new device.

**K1 automatic backups** (D91, `docs/designs/K1-automatic-backups.md`) are
sealed on the device to the account's recovery key, which the server never
holds; they carry no recovery token and never expire. They stay off until
`PRIVATE_MESSENGER_PUBLIC_ORIGIN` is set (an upload answers 503
`recovery_not_configured`). The server keeps:

- one current copy per device; an upload marks the device's copy before it
  superseded, and that copy stays downloadable for 24 hours so a restore in
  progress finishes, or until the device's next upload (at most two copies
  per device);
- a revoked device's newest copy for 90 days after the revocation, at most 3
  such copies per account (a user who lost a phone restores from it);
- nothing sealed to an old recovery key: changing the key deletes those
  copies in the same transaction, except revoked devices' copies.

An upload refuses another recovery key (409 `recovery_key_changed`) and a
counter not above the device's last (409 `backup_counter_stale`); the last
counter is kept even after the copies are deleted. The
retention sweep and each upload prune expired copies; their files go
through the blob deletion queue. A device deletes its own copy with its
session; deleting another device's copy needs recent authentication.

### Account recovery (all devices lost)

Someone who lost every device gets the account back on a new device with the
password and the recovery key (D49; design
[`designs/K0-recovery-enrollment.md`](designs/K0-recovery-enrollment.md)).
It brings back the account, not history: history comes back only from a
backup restored within its window.

- **`PRIVATE_MESSENGER_PUBLIC_ORIGIN`** is the canonical origin clients use,
  `https://host[:port]` (lower-case host, no path, no default port; plain
  `http` only for a loopback host). The recovery proof names this origin and
  the server checks it against this setting only, never `Host` or forwarded
  headers, so a look-alike origin relaying to the server is refused. Use the
  one permanent hostname. Compose refuses to start until the variable is set;
  an empty value turns recovery and history backups off on purpose. `doctor`,
  `init`, the `security_posture` log line and `account_recovery` in
  `GET /api/v1/setup/status` say whether they are on, and the app warns the
  person creating the owner account when they are off. While it is unset,
  every `/api/v1/account-recovery/`
  route and `PUT /api/v1/account/recovery-key` answer 503
  `recovery_not_configured`, and `GET /api/v1/account/recovery-key` reports
  `available: false`. When set, that `GET` also returns it as
  `public_origin`, so signed-in clients show it next to the recovery key and
  warn when they reach the server under another address (clients never sign
  over it). Changing it later invalidates proofs made for the old origin.
- **Wait.** When any device of the account was active (not revoked, a live
  session, seen) within `PRIVATE_MESSENGER_RECOVERY_ACTIVE_WINDOW_DAYS`
  (default 7), the new device joins only after
  `PRIVATE_MESSENGER_RECOVERY_WAIT_DAYS` (default 7). Active devices can
  cancel with recent authentication; a password change, an offline owner
  password reset or a new recovery key cancels it too. Completion revokes
  every old device and ends the account's device-less (restore) sessions.
- **Routes.** `PUT`/`GET /api/v1/account/recovery-key`;
  `POST /api/v1/account-recovery/enrollment` (5/min, takes a username and
  answers a real or stable decoy account id), and `.../claim`,
  `GET .../{id}/status` (claim token in `X-Veritra-Claim-Token`) and
  `POST .../{id}/cancel` (10/min credential budget, any spelling).
- **Failures.** Every failed claim answers the same 401. A per-address,
  per-account backoff applies as for login, and the account scope counts
  only callers whose recovery proof verified. After 50 right-password,
  wrong-recovery-key claims in a UTC day (D79) the account refuses every
  claim until the next day, and its devices are told once that the password
  appears leaked. The server stores only the recovery key's verification key
  and id, never the key, and refuses a small-order or invalid one.

### Approved-device lists (L1-2, D94)

Each account has a signed list of the devices that may hold its MLS leaves
(design [`designs/L1-approved-device-list.md`](designs/L1-approved-device-list.md)).
The server stores and serves it. It holds no signing key, so it cannot create
a version or put a device on a list; it can still refuse, withhold or delay
versions, which clients treat as denial of service. Migration 0051 adds
`device_list_versions` (the signed statements, at most 4 KiB each) and
`device_list_devices` (derived from them in the same transaction, for the
gates below). No setting, no new dependency.

- **Routes.** `GET /api/v1/accounts/{id}/device-list?after=N` (at most 64
  statements, with `head_version` and `more`), `POST /api/v1/device-lists/query`
  (up to 100 `{account_id, after}` items, at most 256 statements in the
  answer, `more` and `found` per item) and `POST /api/v1/account/device-list`
  (migration genesis with recent auth, repair removal of already revoked
  devices, recovery version). `POST /api/v1/account/device-list/history`
  takes versions a restored server lost from the account's own devices (at
  most 64; see [Restore safety](#restore-safety)). Readers are the account itself and accounts that
  share a conversation with it; any other request, and an unknown account,
  get the same 404 (`found: false` in a batch).
- **New field.** Setup, register, both device-link approvals, device revoke
  and `PUT /account/recovery-key` take an optional `device_list` (a signed
  version). It is checked and stored in the same transaction as the change.
  An account with no list stays as before. Once an account has a list, a link
  approval and a recovery-key change must carry one (400
  `device_list_required`); a revocation without one is still taken and a
  listed device removes the revoked sibling later (repair).
- **Errors.** A wrong version or `prev_hash` is 409 `device_list_conflict`
  with `head_version` (refresh, re-sign, retry); a statement that is
  malformed, breaks a chain rule, fails its signature or does not match the
  request is 400 `invalid_device_list`. Only the account, the version and the
  change kind reach the audit trail (`account.device_list_updated`); a
  statement is never logged. Own devices get a `device_list.updated {version}`
  sync event; peers refresh before each decision instead.
- **Gates.** For an account with a list, pending changes, key-package claims
  and commit bundles name only devices on its head. Clients do not rely on
  this. An account with no list is unchanged.
- **Recovery.** A recovery claim against an account whose list names no
  recovery key (a key set before L1, not yet confirmed on a device) gets the
  same 401 as no key at all. The user's own correct key is not counted toward
  the D79 cap and takes no account backoff; a wrong key counts as before.
- **Key-package gate (L1-3, bug-hunt Q-1, owner 2026-11-08).** For an account
  with a list, `POST /api/v1/devices/me/key-packages` refuses a package whose
  leaf signature key is not the key the head names for that device (400
  `key_package_not_listed`), and claims hand out only packages that carry it;
  a stored one that does not (published before the list) is deleted at claim.
  Accounts without a list are unchanged. Clients do not rely on it.

Native FCM and APNs use the matching `PRIVATE_MESSENGER_FCM_*` and
`PRIVATE_MESSENGER_APNS_*` environment secrets. Push payloads are fixed generic
wake events. Calls require a self-hosted coturn-compatible shared secret via
`PRIVATE_MESSENGER_TURN_URLS` and `PRIVATE_MESSENGER_TURN_SHARED_SECRET`; TURN
relays see DTLS-SRTP ciphertext, not call media plaintext.

## Group calls and voice rooms (optional, B6)

Group calls need a selective forwarding unit (SFU). The default stack has
none and group calls answer `503 rooms_unavailable`. To turn them on, run an
SFU yourself (LiveKit server, Apache-2.0, as its own container; an example
configuration is `deploy/livekit/livekit.example.yaml`) and set:

- `PRIVATE_MESSENGER_SFU_URL`: where apps connect (`wss://` in production;
  `ws://` only for a loopback demo);
- `PRIVATE_MESSENGER_SFU_API_KEY` and `PRIVATE_MESSENGER_SFU_API_SECRET` (or
  `_FILE`): the SFU's API key and a secret of at least 32 characters. All
  three are set together or not at all; the server refuses to start otherwise.

The server only signs short-lived join tokens (5 minutes, a random room name
and a random per-join identity, never an account or conversation id) and
checks the SFU's signed webhooks at `POST /api/v1/rooms/webhook` (point the
SFU's webhook there). It never connects to the SFU's media ports and never
sees media or keys: the apps encrypt every frame with keys derived from a
short-lived MLS group per call. The SFU does see client network addresses,
who is in a room, packet sizes and timing, as TURN does for one-to-one calls.
Rooms hold at most 50 devices (the apps limit video to 25); one live room per
conversation. A seat the SFU never reports gone is ended after 12 hours, and
ended rooms are deleted after an hour. Group calls are off in release builds
with the rest of messaging.

## Mobile first-run connection

The mobile connect flow starts with an empty server origin and accepts HTTPS
only. It probes `GET /api/v1/setup/status` before showing the next action:
fresh instances offer owner setup, initialized instances offer sign-in when
the local device identity matches that origin, and otherwise offer invite
registration with device linking available under “Other ways to connect”.
DNS, timeout, TLS, wrong-server and unreachable results are shown as separate
recoverable states. The client never accepts a cleartext exception or trusts a
QR/deep-link origin without explicit confirmation and a successful probe.

For a public server, use the Compose+Caddy profile or another reverse proxy
with a trusted certificate. For a private LAN server, Caddy's `tls internal`
mode is the supported direction; install the corresponding CA certificate on
the device. iOS also declares local-network usage so the OS can present its
LAN permission prompt.

### Reverse proxy and client addresses

The server takes the client address from forwarding headers only when the
direct peer is in `PRIVATE_MESSENGER_TRUSTED_PROXIES`. It reads
`X-Forwarded-For` first, right to left, and `X-Real-IP` only when
`X-Forwarded-For` is absent. That address keys the login and registration
throttles, setup authorization and the realtime connection limits.

The shipped profiles are safe: Caddy overwrites both headers with the peer
it saw (`deploy/caddy/Caddyfile`), and Traefik on k3s drops
`X-Forwarded-For` from untrusted clients (see Kubernetes (k3s) below). **Any
other reverse proxy must overwrite `X-Forwarded-For`** (or append the peer
it saw to a chain it has validated), not just set `X-Real-IP`. A proxy that
passes the client's own `X-Forwarded-For` through lets every client pick
its own address and escape the throttles. For nginx, set both:

```nginx
proxy_set_header X-Forwarded-For $remote_addr;
proxy_set_header X-Real-IP       $remote_addr;
```

**Demo builds only (D11, D12).** `mobile/lib/main_demo.dart`, built with
`--dart-define=VERITRA_DEMO=true`, also accepts plain `http://` for loopback
hosts (`localhost`, `127.0.0.0/8`, `::1`) so it can reach
`scripts/demo.sh`. Every other host still needs HTTPS, QR origins stay
HTTPS-only, and release builds (`main.dart`) never accept cleartext. See
[demo.md](demo.md).

## Credential abuse controls

The per-source limiter allows 240 general requests/minute (requests
without a valid session; see below for signed-in ones), 10 credential
requests/minute (including login and reauthentication), and 5 enrollment
requests/minute. IPv6 sources are grouped by /64.

People behind one router (a household, an office, a carrier NAT) share
one source address. A request with a session token is admitted on that
address's signed-in budget only. Once the token has been looked up, a valid
session is charged to that account's own budget at the address, so people
there do not use up each other's requests. A token that does not resolve
(guessed, expired, revoked) is charged to the address's 240 instead, which
it shares with anonymous requests and credential attempts, as before; past
the 240 such a token is answered 429 rather than 401. The public routes,
which never look a token up (`/livez`, `/healthz`, `/readyz`,
`/api/v1/health`, `/api/v1/setup/status`, and the pages for a browser `/`,
`/setup`, `/invite` and `/join`), always use the 240,
with or without a token: a junk token there buys nothing. A token on a
path with no route is charged to the 240 after its 404, which costs no
more than a 429 would. Credential and enrollment routes
(setup, login, reauthentication, registration, recovery, every
`/api/v1/account-recovery/` path, device-link claim and claim status, service
registration, challenge and token, and the setup, registration, device-link,
account-recovery and service enrollment reservations) always use the address
budgets, with or without a token.

| `PRIVATE_MESSENGER_RATE_LIMIT_...` | Default | Range | Counts per minute |
|---|---|---|---|
| `ADDRESS_PER_MINUTE` | 240 | 60-100,000 | requests from one address without a session that resolves, including credential and enrollment routes |
| `ACCOUNT_PER_MINUTE` | 240 | 60-100,000 | requests with a valid session, per account at one address (an account on several networks gets this at each, as before) |
| `SIGNED_IN_ADDRESS_PER_MINUTE` | 1,200 | 60-1,000,000, at least `ACCOUNT_PER_MINUTE` | all requests carrying a session token from one address, valid or not, every account together |
| `SERVICE_DEVICE_PER_MINUTE` | 120 | 6-100,000 | average rate of one service account device's token (a bot), whatever its address, on top of the budgets above ([Service accounts](#service-accounts-bots-m6)) |
| `SERVICE_DEVICE_BURST` | 30 | 1-10,000 | the burst that device may send before `SERVICE_DEVICE_PER_MINUTE` applies |

The credential (10) and enrollment (5) budgets are fixed. The trade-offs:

- One address with valid sessions of five or more accounts can send up to
  1,200 signed-in requests a minute instead of 240 in all; a single account
  still gets 240 at an address.
- Anonymous requests and stale tokens cannot refuse the signed-in people
  at an address. A device stuck retrying with an expired session uses up
  the address's 240 (so signed-out neighbours there wait, as with any
  anonymous flood), but neighbours with a valid session keep their own
  budgets. Only the shared signed-in ceiling is common to all of them, and
  tokens that do not resolve count against it too, so a retry loop has to
  send 1,200 requests a minute to refuse its neighbours.
- In return, the number of token lookups from one address is bounded by
  `SIGNED_IN_ADDRESS_PER_MINUTE` (1,200 by default) rather than by the 240:
  past the 240 a bad token is still refused, but after its lookup (one
  indexed read of a token hash). Session tokens are 256-bit random values,
  so this rate does not make guessing feasible; it is a load bound.
  Raising `SIGNED_IN_ADDRESS_PER_MINUTE` for a large office raises it.

Set `SIGNED_IN_ADDRESS_PER_MINUTE` equal to `ACCOUNT_PER_MINUTE` to give a
whole address no more than one account's budget; raise it for a large
office. A refusal is 429 with `Retry-After`;
`veritra_rate_limit_rejections_total` counts it by scope (`general`,
`auth`, `enrollment`, `account`, `signed_in`). Realtime sockets have their
own limits: 10 per account and 3 per device, 20 per IPv6 address, a cap per
IPv4 address (default 20, `PRIVATE_MESSENGER_LIMIT_SOCKETS_PER_IPV4_ADDRESS`,
3-10,000), and for IPv6 a separate cap on all addresses of one /64 (default
200, `PRIVATE_MESSENGER_LIMIT_SOCKETS_PER_IPV6_PREFIX`, 20-10,000; an office or
home network hands out many addresses, so the /64 cap is higher than the
address cap). IPv4 clients behind one NAT share their address's cap: raise
`SOCKETS_PER_IPV4_ADDRESS` for a carrier-grade or office NAT that puts many
users behind one address, since the refusal (429 `realtime_connection_limit`)
leaves those users without live updates until they reconnect. An IPv4-mapped
IPv6 address counts as the IPv4 address. The server logs the resolved values
at start (`rate_limits`, `admission_limits`).

Login and reauthentication also use bounded backoff scopes: the first two
failures are unauthorized responses, the third starts a 1-second delay that
progresses to 60 seconds, and entries expire after 15 minutes. A login
counts every failure against its source scope (client address, device and
username). A second scope, username plus device from any address, is counted
and enforced only for a request that presented that device's valid secret,
so someone who only knows a username cannot lock its owner out by failing
logins from elsewhere; for such requests a right and a wrong password look
the same and change nothing else. Whoever holds the device secret is limited
across addresses as before. When the backoff table is full it evicts the
entry with the fewest failures first, so filler identities do not push out
an account that is being guessed. The controls sweep expired state; they do
not expose usernames, addresses, device IDs or tokens in metrics.

Address budgets and per-account budgets are kept in two tables of 65,536
entries each (IPv6 sources count per /64). When a table is full, a new key
first replaces an expired bucket, then the least used live bucket that has
used no credential and no enrollment budget; those two budgets are never
reset before their minute ends. Only if every sampled bucket has used one
does the new key share the table's one overflow bucket, which has the same
limits as any other. Every key in it shares that budget, so while a flood
keeps the table full of credential-using buckets and spends the overflow,
other new addresses are refused until its minute ends; clients already in
the table are not affected. One account seen from many
addresses evicts only other account budgets, never an address's credential
budget. `veritra_rate_limit_buckets` counts both tables.
`veritra_rate_limit_evictions_total` counts each time a new key found its
table full of live buckets, whether it evicted a credential-free bucket or
went to the overflow bucket; it does not count reset credential budgets. A
steady rise means a table is under pressure (an address flood or very many
networks). Monitor `veritra_rate_limit_buckets`,
`veritra_rate_limit_evictions_total`, `veritra_login_backoff_entries` and
`veritra_login_backoff_evictions_total` as aggregate pressure signals.
Session lifetimes and token rotation are described under "First setup and
secret rotation".

## Service accounts (bots, M6)

A service account is an account of kind `service` that a person owns: it has
one ordinary MLS device (same key packages, rosters and revocation as any
device), no password and no device secret. It signs in by signing a server
challenge with its MLS credential key and gets a token that lasts 15 minutes
and opens only the routes of the scopes it asked for. The server stores no
plaintext for it and adds no plaintext path (docs/sdk.md §5, D139). Only the
instance owner or an admin creates one; it is never in a DM, a community or
a channel, is only ever a plain `member` of a group, and only a group's owner
or admin adds it (D106). Members see `"kind":"service"` on it in
`GET /api/v1/conversations/{id}/members` (and admins in
`GET /api/v1/admin/accounts`); people carry no `kind`. That label is set by
the server, not proven by cryptography. A service device is never elected to
stage a commit (revocation or pending-change coordinator) but must still
confirm revocations. Its tokens die at once when its device is revoked, when
it or its owner is suspended or deleted, and at 15 minutes regardless of use.
When its owner is suspended, its open sockets close too; it works again once
the owner is active. When its owner deletes their account, the deletion
ends the bot in the same transaction: every live device of it is revoked
exactly as `DELETE /api/v1/devices/{id}` revokes one (`device.revoked`
event, MLS removals queued for its groups and announced live, sockets
closed), the bot is suspended, the owner's unused enrollment codes are
dropped, and audit rows `device.revoked`, `service_account.revoked` (ids
only) are written under the deleted owner. Its revoked devices never sign
in again, even if an admin reactivates the account.

Owners and admins create, see and revoke bots in the app under Settings ›
Administration › Bots, after confirming their password. The same screen lists
the enrollment codes nobody has used yet and cancels one, for example when it
went to the wrong place. A cancelled code is refused at once, also for a
program that has already reserved its enrollment, and its name is free again.
The list names the bot, its creator and the times, never the code or its hash.

Requests are JSON with unknown fields refused; errors are `{"error":"code"}`;
byte fields are standard base64; times are RFC 3339.

| Route | Auth | Request | Answer |
|---|---|---|---|
| `POST /api/v1/service-accounts` | person, owner or admin role, recent auth | `{"username", "expires_in_seconds"?}` (60-604,800, default 86,400) | 201 `{"enrollment_code","expires_at"}`, shown once, `Cache-Control: no-store`; 400 `invalid_username`/`invalid_expiry`, 403, 409 `username_taken` |
| `POST /api/v1/service/enrollment` | none (enrollment budget) | `{"enrollment_code"}` | 201 `{"id","account_id","device_id","challenge","expires_at"}`, as `/register/enrollment`; 400 `invalid_enrollment_code` |
| `POST /api/v1/service/register` | none (credential budget) | `{"enrollment_code","enrollment_reservation_id","device_name","device_key_package","signing_key","challenge_signature","device_list"?}`; the proof and genesis list are those of `/register` | 201 `{"account":{"id","username","role":"member","status","created_at","kind":"service","owner_account_id"},"device":{"id","account_id","name","key_package","signing_key","created_at"}}`, no token or secret; 400 `invalid_enrollment`/`invalid_enrollment_code`/`invalid_device_list`/..., 409 `username_taken` |
| `POST /api/v1/service/auth/challenge` | none (credential budget) | `{"device_id"}` | 201 `{"challenge_id","challenge"(32 bytes),"expires_at"}` (60 s, one use); an id that is not a live service device, or a device past 30 challenges in the last minute, gets the same answer with a challenge that is never stored and never redeems; `Cache-Control: no-store` |
| `POST /api/v1/service/auth/token` | none (credential budget) | `{"challenge_id","device_id","signature","scopes":[...]}` | 201 `{"token","expires_at","scopes"}`, `Cache-Control: no-store`; 400 `invalid_scope`; every credential failure 401 `invalid_credentials` |
| `GET /api/v1/service-accounts` | person | none | 200 `{"service_accounts":[{"id","username","owner_account_id","status","created_at","devices":[{"id","created_at","revoked_at"?}],"owner_suspended"?}],"enrollment_codes":[{"id","username","owner_account_id","created_at","expires_at"}],"truncated"}`: the caller's own, every one for an owner or admin. `status` is the bot's own; `owner_suspended` is true while it cannot sign in because its owner is suspended. `enrollment_codes` are those that can still be used. At most 500 of each, bots with a live device first; `truncated` is true when there are more |
| `DELETE /api/v1/service-accounts/enrollment-codes/{id}` | the code's creator, or an instance owner or admin; recent auth | none | 204; 404 `not_found` to any other person and for an id that is no unused code |
| `PATCH /api/v1/service-accounts/{id}/status` | its owner, or an instance owner or admin; recent auth | `{"status":"suspended"\|"active"}` | 200 `{"account_id","status"}`; suspending ends its tokens; 404 `not_found` to any other person, the same as for an id that is no service account |
| `DELETE /api/v1/service-accounts/{id}/devices/{device_id}` | its owner, or an instance owner or admin; recent auth | none | 204; revoked exactly as `DELETE /api/v1/devices/{id}` (event, MLS removals queued, sockets closed); a device that is already revoked is 204 with no new event or audit row; 404 `not_found` to any other person, as above |
| `POST /api/v1/service-accounts/{id}/retire` | its owner, or an instance owner or admin; recent auth | `{"device_list"}`: the change-8 version the bot's owner key signed (`veritra-notify retire`) | 204; ends the bot for good: its live devices are revoked as above and its signed list names none any more; the same version again is 204 with no change; 400 `invalid_device_list`, 409 `device_list_conflict` (read the list and sign again), 404 as above |

The signed message is `"veritra-service-auth-v2"`, then the challenge, the
account id and the device id, each after its length as a big-endian u16
(docs/crypto.md, "M6 service sign-in signer"; vector
`testing/vectors/service-auth-v2.json`), signed with the ML-DSA-87 key the
device enrolled as `signing_key` (D145: a 4627-byte signature; a v1 or
Ed25519 answer is refused). A failed try spends the challenge.

A device is issued at most 30 challenges a minute; past that, the route
answers with the decoy shape and stores nothing, so asking for challenges
in a bot's name never takes away one it already holds (a cap of 64 stored
challenges per device, oldest first, is only a backstop the rate keeps out
of reach). Two residuals remain. Anyone who knows a bot's device id can
spend its 30 a minute and so delay its next sign-in (not end a token it
holds); the credential budget per address bounds how cheaply. And the
answer for a live device and for a decoy runs the same transaction (same
reads, same deletes, same write lock, a commit), but only a real challenge
writes a row, so its commit appends a page to the SQLite WAL and a decoy's
does not; with many timed requests that difference may tell a live service
device id from another. A device id alone opens nothing: the token still
needs the device's signature.

Scopes, and the only routes a service token reaches (anything else is 403
`scope_forbidden`, before any other check):

| Scope | Routes |
|---|---|
| `sync` | `GET /api/v1/sync/events`, `GET /api/v1/sync/ws`, `GET /api/v1/mls/messages`, `GET /api/v1/mls/messages/{id}`, `GET /api/v1/mls/pending-changes`, `GET /api/v1/mls/revocations`, `GET /api/v1/conversations`, `GET /api/v1/conversations/{id}/members`, `GET /api/v1/accounts/{id}/device-list`, `POST /api/v1/device-lists/query`, `GET /api/v1/devices/me` |
| `messages:send` | `POST /api/v1/messages/envelopes`, `POST /api/v1/conversations/{id}/mls/revocations/{device_id}/confirm` |
| `conversations:join` | `POST /api/v1/devices/me/key-packages` |
| any | `POST /api/v1/auth/logout` |

A service token never counts as recent authentication, so invites, device
revocation, exports, account deletion and every admin route stay closed even
if the list grows. Commits and key-package claims are not open to bots. Each
service device also has its own token bucket (`SERVICE_DEVICE_PER_MINUTE`,
`SERVICE_DEVICE_BURST` in the table above); past it a request is 429
`rate_limited` with `Retry-After`. Audit events (ids and scope names only):
`service_account.enrollment_created`, `.enrollment_cancelled`, `.created`,
`.token_issued`, `.status_updated`, `.revoked`. A bot that mints a token every
15 minutes writes about 100 `.token_issued` rows a day.

## Passkeys

A passkey replaces the password at sign-in, and only there, on a device that
is already enrolled: the device ID and secret are checked at both steps. It
never adds a device, never counts as recent authentication (logout-all,
password change, invites, device removal and link, export, account delete,
adding or removing a passkey and K0 cancel stay password-only) and is never
accepted in a K0 claim. K0 recovery completion deletes the account's
passkeys. The design is
[`designs/B7-passkeys.md`](designs/B7-passkeys.md).

Passkeys are **off** until the operator opts in:

- `PRIVATE_MESSENGER_PASSKEYS=on`. Startup fails unless
  `PRIVATE_MESSENGER_PUBLIC_ORIGIN` is set, uses `https`, has no port and
  names a DNS host with a dot (no IP address, no `localhost`).
- `PRIVATE_MESSENGER_PASSKEY_ANDROID_APPS`: comma list of
  `package:SHA256-fingerprint` as `keytool` prints it. It builds
  `/.well-known/assetlinks.json` and the accepted Android origins. Debug,
  emulator and release builds have different fingerprints.
- `PRIVATE_MESSENGER_PASSKEY_APPLE_APP_IDS`: comma list of
  `TEAMID.bundle.id`. It builds `/.well-known/apple-app-site-association`.
  The Apple app must also list the host in its associated domains at build
  time.

Both well-known files are served by the Go server with no redirect; the
shipped Caddy and Traefik setups already pass every path through. They answer
404 while passkeys are off or their list is empty.

**The hostname is permanent.** The passkey's relying party ID is the host of
`PRIVATE_MESSENGER_PUBLIC_ORIGIN`. If you change the hostname, every passkey
stops working (together with K0 proofs and device identity) and users fall
back to their password. **Privacy:** on Android, Google's Digital Asset Links
service verifies the host, and on Apple platforms Apple's CDN fetches the
association file, so Google or Apple learns the instance host name. The user's
credential manager stores the host name and username. Each user opts in by
adding a passkey. Linux builds stay password-only.

Sign-in failures share the device's password sign-in budget when the device
secret was valid (3 failures start a delay), and take a separate per-address
passkey budget otherwise. Logs, audit rows and sync events carry the passkey
row ID only, never the credential ID, key, challenge or ceremony ID.

## Account export

`GET /api/v1/account/export` requires a password-authenticated session within
the previous five minutes. It returns manifest `v2` pages containing account
and device metadata, protocol/public key material, operational metadata, and
message envelopes. Message bodies are exported as their stored ciphertext and
are never decrypted by the server; JSON byte fields use standard base64 (and
the reaction/key-package fields use their documented hex representation).
Attachment and backup entries contain ciphertext hashes, sizes and crypto
metadata, not server blob bytes. Push subscription exports retain endpoint
metadata needed for portability but omit the reusable `auth_secret`; bearer,
session and recovery capabilities are never export fields. Server audit history
is intentionally excluded; the export audit record contains only fixed schema
and scope metadata. Only messages are paged (`limit`, then `before` with the
previous page's `next_before`): the `categories` object comes with the first
page, and later pages carry an empty `categories`, so a full export holds
every category row once. The mobile client writes the bounded pages to a local
`veritra-account-export-v2-*.json` file without logging its contents.

## Upgrade and rollback

**Upgrading a Compose install from a release before these changes.** Nothing
changes for existing data, but check three settings. Put them in a `.env` file
next to `docker-compose.yml`, so that the scheduled backup gets them too.

- **Public origin.** Compose now refuses every command, the backup job
  included, until `PRIVATE_MESSENGER_PUBLIC_ORIGIN` is set (an empty value
  runs without account recovery and history backups).
- **Off-host copy.** The backup job no longer copies to `./offsite-backups`
  by itself. If storage is mounted there, set
  `PRIVATE_MESSENGER_BACKUP_OFFSITE_PATH=./offsite-backups`. Without it the
  job makes local backups only, and no alert says so.
- **Marker file.** Create the empty `veritra-off-host` file on the off-host
  storage before the next backup run, or the run fails at the off-host step
  (its local backup is kept). An rclone mount is no longer supported there:
  see [Scheduled backups](#scheduled-backups).

**Before upgrading to a release with migration 0100: make a backup, and keep
it.** Starting the new server changes the database for good. The server you
run today then refuses to start on it, so putting the old version back does
not work by itself. The only way back is the backup you made before the
upgrade, together with the old version, and everything sent or changed after
that backup is lost. If you have no such backup, the only way is forward, to a
fixed release. Do step 1 below, and check that the backup finished, before you
start the new version.

Then, as for every upgrade:

1. Run a completed backup and copy its whole directory off-host.
2. Stop the service and verify the server process exited.
3. Install the pinned release artifact or container, then start one replica.
4. Require `/readyz` to return 200 before sending traffic.
5. If rollback crosses an incompatible migration, stop the server, restore the
   matching pre-upgrade backup, and reinstall its matching binary.

**The rollback rule.** Never roll back by putting the older binary back
alone (in the owner's cluster: reverting the release commit in infra) unless
every migration between the two releases only added tables, columns or
indexes. Across a non-additive migration there are two ways back, and only
two: roll forward with a fixed release, or stop the server, restore the
backup taken before the upgrade, and start the binary that wrote it, together.
Migrations 0092 (device list table rebuilt), 0094 (invite codes hashed,
column renamed), 0097 (service accounts: enrollment reservations
rebuilt; an older binary would also read a live service token as an
unscoped session), and 0098 and 0099 (D145: device-key, device-list,
invite, recovery, device-link and MLS message tables rebuilt for
post-quantum sizes; 0098 refuses a database with classical device keys)
and 0100 (device list table rebuilt for retired bots; an older binary cannot
read a list that names an owner key) are such contract steps. When 0098 refuses (the server does not start and
names the migration), the database still holds pre-D145 accounts: their
classical keys cannot be converted, so there is no in-place upgrade. Stop,
keep the backup, and either restore it with the previous release or start
over with an empty database; every app must then start fresh too
(`docs/demo.md`, section 1, describes the same reset for the demo). The
refusal changes nothing, so retrying it with the same data fails the same
way. Going back from a release that
has any of them to one that does not is roll forward or restore, never a
revert. The server enforces this list: each applied contract step is
recorded in the database (`schema_contract_steps`), and a server that does
not carry a recorded step refuses to start and names it (below). Data written
after the upgrade is lost with the restore, which is why rolling forward
comes first.

An older binary on a newer database whose newer migrations are all additive
starts: it applies nothing, leaves the newer migrations alone, and logs
`database_schema_newer_than_binary` with the number and names of the
migrations it does not know. That is the supported revert. If the database
records a contract step the binary does not carry, the binary does not start:
`serve`, `init`, `migrate` and `reset-owner-password` fail with `database
schema is incompatible with this binary`, naming the migration, and `serve` logs
`database_schema_incompatible` at error level. In the cluster a revert across
a contract step therefore crash-loops on the startup probe instead of
answering 500; that is intended. Roll forward, or restore the pre-upgrade
backup with its binary (`restore` does not migrate, so the older binary can
restore its own backup over the newer database). `verify-backup` refuses a
backup written by a newer release past a contract step for the same reason.
The refusal changes nothing in the database.

Only binaries that carry the check can refuse. Releases built before it
ignore the record, start on any newer database and fail on the routes whose
tables changed (rehearsed: community creation answered 500 after a rollback
across migration 0082); for a revert to one of them, read the warning (if it
has one) and apply the rule above by hand. To see what a release can be
rolled back to, run `messenger-server schema-range` on its binary: it prints
one JSON line, for example
`{"format":"veritra-schema-range/1","latest_migration":"...","oldest_compatible_migration":"...","contract_migrations":[...]}`,
without opening a database. Reverting from release N to release M by the
binary alone is safe only when every name in N's `contract_migrations` is
also in M's (`oldest_compatible_migration` is the newest of them, as a
summary); a release without a recorded range counts as unsafe. New migrations
declare `-- rollback: additive` or `-- rollback: contract` in their header
(`server/migrations/contract.go`; a test refuses one without it). To
rehearse a rollback locally: `scripts/rehearse-schema-rollback.sh OLD_REV`
(results: `testing/evidence/server-schema-rollback-2026-11-21.md`).

Rolling back past the Argon2id change (migration 0032) is special: the older
binary starts and accepts current sessions, but it cannot verify Argon2id
hashes, so anyone who signed in, registered or changed their password after
the upgrade cannot sign in on it. Prefer rolling forward. Otherwise restore the
pre-upgrade backup (later data is lost), or keep the old binary and recover
only the owner with `reset-owner-password`.

Rolling back past migration 0094 (hashed invite codes) is not supported:
an older binary looks invites up by a `code` column that no longer exists, so
registration and the invite list fail. Restore the pre-upgrade backup with its
binary instead; invites created after the upgrade are lost with it.

Rolling back past migration 0095 (C5 timeouts that survive a rejoin) starts
the older binary, which ignores the table and trigger the migration added.
The trigger keeps copying the remembered timeout onto a member who joins
again, but the older binary does not update or clear what it remembers: a
timeout lifted or changed while it runs comes back as it was when that member
leaves and rejoins. To undo the migration cleanly, stop the server and run,
in one transaction, `DROP TRIGGER IF EXISTS memberships_keep_timeout; DROP
TABLE IF EXISTS member_timeouts; DELETE FROM schema_migrations WHERE version
= '0095_c5_timeouts_survive_rejoin.sql';`. Rolling forward later applies it
again from the timeouts current members hold then. Do not drop the trigger or
the table without deleting that `schema_migrations` row: the newer binary
would not recreate them, so setting a timeout fails without the table and a
rejoin ends one again without the trigger.

Shutdown fits a 25-second budget, below the 30-second stop grace of the
supported Compose service (`stop_grace_period`) and systemd unit
(`TimeoutStopSec`); keep both above 25 seconds if you change them. It marks
`/readyz` unavailable, closes realtime connections, and gives in-flight HTTP
requests, uploads included, 18 seconds to finish. Connections still busy are
then closed, their handlers get the rest of the budget to clean up partial
blobs, and only then is storage closed. Transfers keep their 15-minute route
deadline while the server runs; one cut off by shutdown is retried by the
client after restart. Clients recover missed realtime events through durable
sync.

## Supported deployment profile

**Artifact.** `deploy/docker-compose.yml` runs only the released image, by
digest. Download the release's `container-image-digest.txt`, verify it with
`gh attestation verify container-image-digest.txt --repo <owner>/<repo>`, and
set `VERITRA_IMAGE` to its line (`ghcr.io/<owner>/<repo>:<tag>@sha256:<digest>`).
Compose refuses to start without it. A tag without `@sha256:` is mutable and
unsupported. `deploy/docker-compose.build.yml` builds from a checkout for
development and CI only. For systemd, install the release binary checked
against `SHA256SUMS` and its attestation.

**Hardening.** The Compose services run as uid 65532 with a read-only root
filesystem, all capabilities dropped, `no-new-privileges` and a small
in-memory `/tmp`. The data volume is the only writable application path. The
backup service keeps its restore-drill scratch on that volume and has no
network; its `/offsite` mount must be
writable by uid 65532. Caddy keeps only `NET_BIND_SERVICE`; its access and
error logs drop the request URI and every credential header, and it sends
each security header once. The systemd units
use `ProtectSystem=strict` with the state directory as the only
`ReadWritePaths`, an empty capability set, private `/tmp` and devices, and a
`@system-service` syscall filter. Add a `ReadWritePaths=` line for an
off-host backup mount or an overridden database or blob directory.

**Memory.** Every server process has a memory limit and `GOMEMLIMIT` at about
75% of it: 1 GiB and `768MiB` for the server (Compose `mem_limit`, systemd
`MemoryMax`), 512 MiB and `384MiB` for the backup,
drill and restore jobs. The owner's k3s cluster measured 26 MB steady and
308 MB with eight sign-ups at once, and runs 512 MiB with `384MiB`. Each Argon2id login hash takes 64 MiB and up to three
run at once, so without `GOMEMLIMIT` a login burst can reach the limit before
the Go runtime collects. Change the two together;
`TestDeployMemoryLimitsCarryGOMEMLIMIT` checks the pairs.

**TURN URLs.** `PRIVATE_MESSENGER_TURN_URLS` takes RFC 7065 URIs, the form
WebRTC clients parse: `turn:turn.example.com:3478?transport=udp`,
`turns:turn.example.com:5349?transport=tcp`, IPv6 in brackets. A
`turn://host:port` entry is rewritten without the slashes; anything else
stops startup. Point coturn (`use-auth-secret`) at the same shared secret: the
server issues 10-minute credentials (`<expiry>:<account>`, HMAC-SHA1) and
never connects to TURN itself.

**Smoke test.** `scripts/smoke-deploy.sh [--image REF]` runs this hardened
Compose stack (with Caddy on a local `tls internal` copy of the Caddyfile and
a coturn container) and checks owner setup, attachments, a 96 MiB encrypted
backup and its recovery download, WebSocket Host/Origin handling, a Web Push
test wake, TURN credentials on a real relay, the backup job with an off-host
directory, a graceful stop, and a restore into a fresh volume. It fails if a
secret, token, ID or payload prefix appears in the logs, `docker compose
config` or `docker inspect`. Run it before each release; it needs Docker
(Compose 2.24+) and Go, and takes about three minutes. Real push delivery
needs a device and provider keys (G24).

**Secrets.** `PRIVATE_MESSENGER_SETUP_TOKEN`, `_VAPID_PRIVATE_KEY`,
`_FCM_PRIVATE_KEY`, `_APNS_PRIVATE_KEY` and `_TURN_SHARED_SECRET` each accept
a `_FILE` variant naming a file that holds the value (at most 64 KiB; one
trailing newline is ignored). Setting both forms is an error. Errors name the
setting and path, never the value, and the server's config output redacts
secrets. Compose forwards only the `_FILE` variables (plus the one-time setup
token): put each secret in its own file in `VERITRA_SECRETS_DIR` (default
`deploy/secrets`, mounted read-only at `/run/secrets`), owned by uid 65532
with mode 0400, and set for example
`PRIVATE_MESSENGER_TURN_SHARED_SECRET_FILE=/run/secrets/turn_shared_secret`.
Under systemd, prefer `LoadCredential=` with `..._FILE=%d/<name>`, as shown in
the unit.

**Storage ownership.** Storage commands resolve the data directory,
`PRIVATE_MESSENGER_DB_PATH` and `PRIVATE_MESSENGER_STORAGE_PATH` to absolute
paths with symlinks resolved. They refuse layouts where the blob directory is,
or contains, the data directory or the database, or where either overlaps the
data directory's `backups/`. Besides `.veritra-server.lock` in the data
directory, `serve` holds OS locks on `<database>.veritra-server.lock` and
`<blob dir>/.veritra-server.lock`, so two data directories cannot share one
database or blob directory. These two locks are released by the OS when the
process exits and never go stale.

## Release image

`scripts/release-image.sh` is the release command; merges to `main` also run
it on GitHub (see below). `release.yml` builds
the image on a version tag with GitHub's provenance attestation (allowed by
the owner on 2026-11-21, handbook OWN-19), but it cannot publish until
`scripts/release-readiness.sh` passes, which needs the signed-device evidence
and the independent review. Which of the two images production pins is the owner's call.
`scripts/release-image.sh` refuses a dirty tree and any commit that is not on `origin/main` (fetched
fresh); runs `scripts/check-go-toolchain.sh` with
`VERITRA_VERIFY_GO_IMAGE_DIGEST=1`, which asks Docker Hub for the image
config behind the `golang` digest pinned in `server/Dockerfile` and stops
unless every platform image has the `GOLANG_VERSION` in `.go-version` (this
needs buildx and network, and anonymous Docker Hub rate limits can make it
fail; `docker login` first or retry later); runs gofmt, go vet, the server
tests, govulncheck and `scripts/audit-rust.sh`; builds `server/Dockerfile`
from `git archive` of that captured commit (only committed files reach the
build, and it stops if HEAD moved meanwhile); scans the image with Trivy and
stops on any HIGH or CRITICAL finding or embedded secret; runs
`scripts/smoke-deploy.sh` on that exact image (`--skip-smoke` skips it, and
the release record should say so); pushes
`ghcr.io/servesyourice/veritra:<commit>`; and prints the revision (the full
commit) and the digest. It never writes into the infra repository (handbook
decision OWN-03): put the digest into the environment's release file there,
commit and push to deploy. Log in first with `docker login ghcr.io`. It needs bash, git, Go,
cargo-audit, Docker with buildx and Trivy; on Windows run it from WSL (or Git
Bash with Docker Desktop). `--no-push` builds and scans only.

Merges to `main` are also built on GitHub's hosted runners
(`.github/workflows/release-build.yml`, owner decision 2026-12-21). It runs
only for changes to what the image is made from or what builds it. A build
job runs `scripts/release-image.sh --no-push` (all the checks, scans and the
hardened smoke above). A separate upload job, which runs no repository code,
pushes the image as `ghcr.io/servesyourice/veritra:main-<commit time,
UTC, YYYYMMDDHHMMSS>-<full commit>`, once `main` contains the commit (a
later merge does not stop it: tags sort by commit time, so a late upload is
normally not the newest). It stores no secret and reaches no server. When
every other job of `ci.yml` has passed for that commit, `ci.yml` tags the
same digest `checked-<full commit>`. Only an image that carries both tags is
fit for production. If CI finished before the image was uploaded, run the
workflow by hand with "full" ticked: it checks the CI evidence and adds the
tag, and builds nothing. The local command stays the fallback, and the only
way to release a commit the workflow did not build.

Limits of the workflow:

- Every commit builds on its own; nothing cancels another build, so
  repeating an old run never stops the newest one. The built image stays
  attached to its run for seven days: if only the upload failed, run the
  failed jobs again within that time.
- A run started from another branch than `main` builds nothing and fails.
- "full" works on `main`'s newest commit only. If that commit has no image
  (for example after a documents-only merge), it fails and says so: run the
  workflow once without "full", then again with "full".
- GitHub's path filter looks at no more than 300 changed files. After a very
  large merge the build may not start by itself: press "Run workflow".
- A commit's image is uploaded once and never replaced: a second run on the
  same commit uploads nothing. To rebuild the same code, a new commit is
  needed.
- An existing `checked-` tag is never moved. If it names another digest, the
  run fails, and the owner removes the tag on the package's page first.
- The build job can still spoil the one image it builds (for example a
  dependency that turns bad during the build); it cannot reach the token
  that writes packages.


## Kubernetes (k3s)

This repository no longer ships Kubernetes manifests (handbook ALL-02,
owner decision 2026-11-21). The owner's cluster defines Veritra in its own
infra repository (`apps/veritra`, applied by Flux), which is the only copy
that is maintained. A kustomize base that other k3s self-hosters can start
from is in this repository's history at commit `39cd096`
(`deploy/kubernetes`); it is not kept up to date. What any k3s deployment
needs, whatever its files look like:

- **One copy, stop then start.** One Deployment replica with
  `strategy: Recreate`: the server refuses a second writer on its data
  directory, so the old pod must stop before the new one starts (expect a
  short outage per deploy; clients reconnect). Grace period 40 s; startup
  probe on `/livez` allowing 300 s for migrations; readiness on `/readyz`.
- **No migration Job.** The server applies its migrations at startup under
  the single-writer lock (each migration and its record in one
  transaction), so a Job using the new image would find the old pod still
  holding the lock and never finish. On rollback, the older binary checks
  the checksums of the migrations it knows and leaves newer ones alone
  (`TestOlderBinaryMigrateIsANoOpOnANewerSchema`), so it starts when those
  newer migrations were additive. Across a contract step it refuses to
  start (from the release that carries the check; "The rollback rule"), so
  the pod crash-loops; restore the matching backup instead (see Restore
  safety) or roll forward. The
  k3s rehearsal's upgrade and rollback used images with the same schema;
  schema skew was rehearsed separately with local binaries
  (`scripts/rehearse-schema-rollback.sh`, evidence in
  `testing/evidence/server-schema-rollback-2026-11-21.md`).
- **Data.** One ReadWriteOnce, node-local volume (SQLite must not sit on
  NFS) sized for the data plus seven backups. Keep Flux from ever pruning
  the namespace or the claim (`kustomize.toolkit.fluxcd.io/prune:
  disabled`): local-path deletes the data with the claim. local-path
  volumes report the node's disk, so set
  `PRIVATE_MESSENGER_LIMIT_INSTANCE_STORAGE_MIB` from the volume size (see
  Admission limits).
- **Pod hardening.** Pod Security `restricted`, no service-account token,
  non-root (uid 65532), read-only root, all capabilities dropped, seccomp
  `RuntimeDefault`, requests and limits on every container with
  `GOMEMLIMIT` at about 75% of the limit (see Memory above).
- **Network policies.** Default deny; only Traefik reaches port 8080; DNS;
  HTTPS to public addresses for the push providers; HTTPS to R2 for the
  backup and drill pods; only the metrics collector reaches port 9090.
- **Ingress.** The hostname is DNS-only (uploads exceed Cloudflare's proxy
  limit, and TLS should end on the server). Traefik's websecure
  `readTimeout` and `writeTimeout` (`respondingTimeouts`) must both be
  longer than the server's 15-minute transfer deadline (for example 20
  minutes, as the owner's cluster sets for the whole entrypoint): the read
  side bounds uploads, the write side attachment and backup downloads.
  Traefik v3's read timeout defaults to 60 s (its write timeout has no
  default limit, but one set explicitly, as infra first had at 60 s, cuts
  downloads the same way); in the 2026-10-23 and 2026-11-12 rehearsals every
  upload was cut at 60 s (in the 2026-10-23 one, a 90-second upload ended
  with HTTP 502). Redirect
  HTTP to HTTPS in Traefik; with the Traefik chart k3s bundles, the redirect
  must sit under `ports.web.http`, and a top-level `ports.web.redirections`
  is silently ignored. No Buffering middleware (Traefik streams bodies
  without a size limit and the server enforces its own caps: 48 MiB
  attachments, 100 MiB backups); keep the `Host` header, which the WebSocket origin check
  compares; keep Traefik's access log off (see Fewer address and time
  logs). A cert-manager `Certificate` through Cloudflare DNS-01 works for
  the DNS-only host. A route `TLSOption` offers post-quantum key exchange
  first (see Post-quantum TLS).
- **Client addresses.** `PRIVATE_MESSENGER_TRUSTED_PROXIES` is
  `10.42.0.0/16`, k3s's default pod network (change it if the cluster uses
  another `--cluster-cidr`), and only Traefik may reach the pod; set
  `externalTrafficPolicy: Local` on Traefik's Service so it sees real
  client addresses. If either is wrong, all users share one rate
  limit. After the first deploy, check that two clients on different
  networks are limited separately.
- **Backups.** A daily CronJob (`scheduled-backup`, then rclone to R2) and a
  monthly restore drill from R2 (see Off-host backups in R2).
- **Flux.** Give the Kustomization a timeout that covers the Recreate stop
  (up to 40 s) and the startup probe (up to 300 s), for example 10 minutes.
  While a restore runs, keep Flux from scaling the server back up: scale it
  to 0 through Git, or suspend the Kustomization and resume it afterwards.
- **Settings and secrets.** `PRIVATE_MESSENGER_PUBLIC_ORIGIN` set to the one
  permanent host; secrets as files through the `*_FILE` variables,
  encrypted in Git (SOPS with age) and decrypted by Flux.

[`DEPLOYMENT.md`](../DEPLOYMENT.md) lists the facts the owner's infra needs
from this repository: ports, health paths, settings, the release command,
staging checks and admin commands.


## TLS on a LAN install

The app has no custom trust, no trust-on-first-use and no way to skip TLS checks, so a LAN server needs a certificate the phone already trusts.

1. **Recommended: a real certificate through DNS-01.** Use a hostname in a domain you own (for example `chat.home.example.com`), point it at the server's LAN address in local DNS (or a public record to the private IP), and get a public CA certificate with a DNS-01 challenge: Caddy with a DNS provider plugin, or a cert-manager `ClusterIssuer` with a DNS-01 solver. The server does not need to be reachable from the internet. Raw IP addresses and `.local` names are not supported.
2. **Your own CA in the OS trust store.** Issue the server certificate from a private CA (`step-ca`, `mkcert`); the device owner installs the CA. iOS: install the profile, then enable full trust in Certificate Trust Settings. Android 7+ does not trust user-added CAs for apps, so use option 1 on Android unless the CA is installed as a system CA by device management.

Never use self-signed leaf certificates, or plain HTTP outside loopback demo builds.

### Connecting a second PC (Windows LAN client)

The app accepts only HTTPS and has no "skip certificate check". For a second PC on the local network to connect to the Veritra server, choose one of the following two paths:

#### Path A: A real certificate (easiest for the client)

1. **Domain name:** Use a hostname in a domain you control, e.g. `chat.example.com`.
2. **DNS:** Point the record at the server PC's local LAN address (or public DNS record resolving to the private IP).
3. **Caddy setup:** In `deploy/caddy/Caddyfile`, set your hostname (replace `messenger.example.com` and email), set `VERITRA_IMAGE` in `deploy/docker-compose.yml`, set `PRIVATE_MESSENGER_PUBLIC_ORIGIN=https://chat.example.com` (Compose refuses to start without it; an empty value runs without account recovery and history backups), and start Caddy with:
   ```sh
   docker compose --profile caddy up -d
   ```
   Caddy obtains and renews the ACME certificate automatically. For LAN-only servers not reachable from the public internet, configure the DNS-01 challenge with your provider's Caddy plugin (Option 1 above).
4. **Connect:** On the second PC, launch Veritra and enter `https://chat.example.com`. No certificate installation is required on the second PC.

#### Path B: Internal CA (local network only, no public domain)

1. **Server PC configuration:** Edit `deploy/caddy/Caddyfile` in place. Change the site block domain to a local DNS name (for example, `veritra.home.arpa`) and add `tls internal` inside that site block. Keep the security headers and log filters intact (they prevent token leakage in Caddy logs). Set `PRIVATE_MESSENGER_PUBLIC_ORIGIN=https://veritra.home.arpa` (Compose refuses to start without it). Start Caddy:
   ```sh
   docker compose --profile caddy up -d
   ```
   Caddy generates its own internal root CA and issues the server certificate. Note: Veritra requires a valid hostname; raw IP addresses and `.local` mDNS names are not supported.
2. **Host resolution on second PC:** Map the hostname to the server PC's LAN IP address. On the second PC, edit `C:\Windows\System32\drivers\etc\hosts` (as Administrator):
   ```text
   192.168.1.20  veritra.home.arpa
   ```
   (Replace `192.168.1.20` with the actual LAN address of the server PC).
3. **Export Caddy root CA:** Copy Caddy's root certificate from the server's data volume to the second PC:
   ```sh
   docker compose cp caddy:/data/caddy/pki/authorities/local/root.crt .
   ```
   **Security:** Copy only `root.crt`, **never** copy `root.key`.
4. **Trust the root certificate on the second PC:**
   Verify the SHA-256 fingerprint on both machines to prevent tampering:
   ```cmd
   certutil -hashfile root.crt SHA256
   ```
   Once confirmed identical, install it into the Windows user root store (as the Windows user who runs Veritra):
   ```cmd
   certutil -addstore -user Root root.crt
   ```
   Confirm the Windows prompt to trust the CA.
5. **Verify in browser:** Open `https://veritra.home.arpa` in Microsoft Edge or Google Chrome. If the secure lock icon displays without certificate warnings, the Windows trust store is correctly configured.
6. **Connect from Veritra:** In the Veritra app on the second PC, enter `https://veritra.home.arpa`.

#### Safety and firewall rules

- **CA security:** Install the internal CA only on workstations you own and control. Anyone holding `root.key` can impersonate any host on machines that trust that CA. Keep `root.key` restricted to the server host.
- **Mobile caveats:** Android 7+ does not trust user-added root CAs for user applications; use Path A for Android mobile clients.
- **Firewall:** Open inbound ports 80 and 443 on the server PC's firewall for the LAN subnet only.
- **No cleartext:** Plain `http://` is strictly prohibited outside loopback demo builds (`mobile/lib/main_demo.dart`) for any server connection. (The app's own in-process `http://127.0.0.1` voice player feed is not a server connection; see `docs/security-review.md`.)


## Post-quantum TLS

Both edges offer the hybrid key exchange X25519MLKEM768 first, so a recorded
session cannot be decrypted later with a quantum computer ("harvest now,
decrypt later"). Clients without it still connect with classical groups.
Status as read from the code on 2026-10-31:

| Piece | Post-quantum? | Where |
|---|---|---|
| Veritra server (Go 1.27) | Does not terminate TLS. `Serve` in `server/internal/app/app.go` runs plain `ListenAndServe` behind the proxy; HSTS is set only for a TLS request, which no shipped profile sends to it | n/a |
| Server's outbound calls (Web Push, FCM, APNs) | Yes: no `CurvePreferences` set, so Go's defaults (1.26 and 1.27) offer X25519MLKEM768 first | `server/internal/push` |
| Compose: Caddy `2.11.4` | Yes, by default: X25519MLKEM768, X25519, P-256 when the Caddyfile sets no `curves` (from Caddy v2.10.0, `modules/caddytls/values.go`). The Caddyfile sets none | `deploy/caddy/Caddyfile` |
| k3s: Traefik (v3.7.13 in k3s v1.34.12) | Yes, set explicitly: TLSOption `veritra` with X25519MLKEM768, X25519, CurveP256 and a TLS 1.2 floor, used by the IngressRoute | The owner's infra repository (`apps/veritra`) |
| The app (Flutter 3.44 `dart:io`) | Not yet: its BoringSSL offers X25519, P-256, P-384 only (research note, not re-checked here), so app connections negotiate X25519 until a Flutter release with the newer BoringSSL | `mobile` |

The owner's infra checks the TLSOption's curve names against Traefik's
table (`bootstrap/check-rules.py`), because Traefik refuses every TLS
connection to a route whose option names a curve it does not know.
`server/cmd/messenger-server/edge_tls_test.go` checks that the Caddyfile
keeps Caddy's default.

**Traefik version floor.** The curve names exist from Traefik v3.5.0. An
older Traefik does not know `X25519MLKEM768`. It logs `invalid CurveID in
curvePreferences` and then refuses every TLS connection to the Veritra host
instead of falling back. On another k3s release, check the bundled Traefik
first: `kubectl -n kube-system get deploy traefik -o
jsonpath='{..image}'`. After applying, look for TLS option errors in
`kubectl -n kube-system logs deploy/traefik`.

**Confirming it on a live server.** Either of these, from any machine:

- **OpenSSL 3.5 or later:**
  `openssl s_client -connect chat.example.org:443 -servername chat.example.org -groups X25519MLKEM768 </dev/null`
  prints `Negotiated TLS1.3 group: X25519MLKEM768`. Run it again with
  `-groups X25519` and it should connect too (the classical fallback).
  OpenSSL 3.0-3.4 do not know the group name.
- **Go 1.25 or later** (`ConnectionState().CurveID`): put this in a
  `main.go`, then `go run main.go chat.example.org`. It prints
  `X25519MLKEM768`, or the error if the server does not offer it.

  ```go
  package main

  import (
  	"crypto/tls"
  	"fmt"
  	"os"
  )

  func main() {
  	c, err := tls.Dial("tcp", os.Args[1]+":443", &tls.Config{CurvePreferences: []tls.CurveID{tls.X25519MLKEM768}})
  	if err != nil {
  		fmt.Println("no post-quantum handshake:", err)
  		os.Exit(1)
  	}
  	fmt.Println(c.ConnectionState().CurveID)
  }
  ```

## Off-host backups in R2

On k3s the backup is a CronJob that runs daily at 03:15 UTC on the server's
node. Its first container runs `scheduled-backup` (backup, restore drill,
keep 7) next to the live server; that is safe because the copy uses
SQLite's `VACUUM INTO` and takes no server lock. A second container, rclone
pinned by digest, then copies completed `veritra-*` backups to R2 with
`--checksum` (MD5 verified on upload) and `--immutable`. Veritra itself has
no S3 code or R2 credentials; only rclone reads the R2 secret, and it
mounts the data volume read-only. rclone copies and never deletes, so the
bucket's own rules do the expiry and the protection:

- **Bucket:** one bucket for Veritra only (the `offsite` remote points at
  `<bucket>/veritra`, objects land under `veritra/backups/veritra-*`).
- **Lifecycle rule:** delete objects older than 35 days.
- **Bucket lock:** a retention rule of 30 days on the whole bucket, shorter
  than the lifecycle rule so expiry still works. A compromised server can
  then neither delete nor overwrite the last 30 days of backups.
- **Token:** an R2 API token with *Object Read & Write* on this bucket only.
  It cannot change the lock or lifecycle rules (that needs an admin token,
  which never enters the cluster).

Expect about 30 daily copies in R2 against 7 on the volume; size the bucket
for that (R2 is free up to 10 GB, then $0.015 per GB a month).

A second CronJob runs the restore drill monthly: it downloads the newest R2
backup into scratch space and runs `verify-backup` on it. A failed drill
Job is a failed drill; alert on it, and on a failed backup Job. Run the
drill once before the server holds real conversations. A real restore
stops the server, then runs `restore` on a named backup into the volume
with the server's image, then starts the server again.

In the owner's cluster none of this is run by hand: the CronJobs, a
backup, a drill and a restore on demand are defined in infra
(`apps/veritra`, as admin runs through Git), and its `docs/recovery.md`
holds the rebuild and restore steps. The steps below are the same
procedure for any k3s install.

**On a rebuilt cluster** (server lost, R2 intact), rehearsed on 2026-10-23
with an S3 stand-in for R2 (`testing/evidence/T46-deploy-smoke.md`):

1. Bootstrap k3s and Flux with the age key; Flux creates the namespace,
   Secrets, an empty volume and the server. With no setup token configured
   (see below) it refuses to start on the empty volume and restarts until
   the restore; that is expected.
2. Scale the server to zero (through Git, or suspend Flux first so it does
   not scale it back up) and wait for the pod to go.
3. Run the restore with the image the server runs and the newest backup
   name from `rclone lsf offsite:backups`. The empty database is kept aside
   under a `.pre-restore-*` name.
4. Scale back to one, then check `/readyz`, owner sign-in and an attachment
   download.

The restored instance keeps the owner, devices, sessions and push
registrations. Once the owner is set up, remove the setup-token key from
the secret and its `PRIVATE_MESSENGER_SETUP_TOKEN_FILE` variable together
(one without the other stops startup). A rebuilt server then refuses to
start empty instead of offering owner setup before the restore.

## Fewer address and time logs (L2-2)

The shipped Caddy profile no longer writes client addresses (`remote_ip`,
`client_ip`, `remote_port`, `X-Forwarded-For`, `X-Real-IP`) or the user agent
to its access and error logs. Keep Traefik's access log off on k3s; if you
turn it on, drop the same fields. This is the shipped default only: an
operator can turn proxy logs back on, for abuse handling for example, and that
is their choice. The live connection still shows the address in memory, and a
network path or VPS provider may keep its own flow logs.

`devices.last_seen_at` is stored as the UTC day (migration 0078) and written
at most once per device per day. Account recovery widens its activity window
by one day to match, so an active device is never counted as idle.

## Sealed sender (L2-3, off by default)

`PRIVATE_MESSENGER_SEALED_SENDER=1` turns on sealed sender (D123;
`docs/crypto.md`, "Sealed sender with VOPRF tokens"). Off, the four routes
(`GET /api/v1/sealed/key`, `GET /api/v1/sealed/conversations/{id}`,
`POST /api/v1/sealed/conversations/{id}/tokens`,
`POST /api/v1/sealed/messages`) answer 404 and nothing changes. On, members
of plain DMs and groups get anonymous tokens (RFC 9497 POPRF) and an app that
supports it posts ordinary messages with a token instead of its session, so
the server stores those envelopes with no sender (migration 0091).
`PRIVATE_MESSENGER_SEALED_TOKENS_PER_DAY` (1 to 10000, default 200) caps the
tokens one account gets per conversation and UTC day.

- The POPRF private key is made on first use and kept in the database
  (`sealed_sender_keys`, migration 0090). It is in every backup. Whoever holds
  it can post junk into conversations whose ids they know; it reads nothing.
  Changing it is not supported yet: apps pin the first key they see.
- The sealed post route takes no session and is on the per-address public
  budget (`PRIVATE_MESSENGER_RATE_LIMIT_ADDRESS_PER_MINUTE`, default 240,
  shared by every request without a session from that address); the token
  is its rate limit. Many people behind one NAT share that budget for their
  sealed posts; a refused post retries (429), so it is late, not lost. A
  request with an `Authorization` header or a cookie is refused.
- The server still sees the client address and the time of every sealed
  post, so a proxy that logs addresses (see L2-2) undoes much of it.
- Sealed envelopes cannot be edited or deleted through the server, and
  `GET /conversations/{id}/messages` does not list them: devices get them by
  sync and `GET /messages/{id}`. They expire and are pruned like other
  envelopes; spent token nonces and issuance counts are pruned once their day
  can no longer be used.
- Turning the switch off again stops new sealed posts; stored ones stay
  readable until they expire.
- Older apps are safe: sync sends `message.sealed.created` only to reads
  that ask for it (`?sealed=1`), and tokens are issued for a conversation
  only while every live device of every member has made such a read
  (`sealed_capable_devices`). One member device on an older app keeps that
  conversation identified; a device linked after tokens were issued misses
  the sealed posts of those token days (today and tomorrow at most).
- **Do not turn it on before the independent crypto review (G25) and an app
  release that supports it.**

**Development databases and libraries from before the review fixes.**
Migrations 0090 and 0091 and crypto ABI 26 were changed in place on the
unmerged L2-3 branch (reviews M1 and H1, and the DV franking entries), so
nothing upgrades what an earlier build made:

- A server database that ran a build of that branch up to e296528 has the
  old 0090/0091 tables and keeps them, since a migration that ran is never
  run again. Wipe it (`scripts/demo.sh --reset` for the demo, or delete the
  dev `PRIVATE_MESSENGER_DB_PATH` file) before running a later build. No real
  deployment ran these migrations; nothing to do there.
- An app crypto library built before the DV franking entries still reports
  ABI 26, so the app's version check passes and the missing
  `pm_crypto_l2_frank_*` entries fail only at first use.
  `scripts/verify-mobile-crypto.sh` checks every exported symbol and catches
  it; rebuild the library (`scripts/build-desktop-crypto.sh`, or the mobile
  build scripts) after pulling.

## Verify a server build (L2-4)

`scripts/verify-server-build.sh <tag>` checks out the tag, rebuilds the
Dockerfile `build` stage for each platform with the pinned Go image, and
compares the server binary's SHA-256 with the binary in the published image
`REPO:<tag>`. It prints "binary matches release <tag>" or "binary does NOT
match". It does not compare the multi-arch index digest, because the
provenance and SBOM attestations inside it differ on every build. A match shows
the published image holds the code of that tag; it does not show what any
operator runs. Cosign signing is not used (owner default, D106).

## Server attestation hook (L3-1, off by default)

`GET /api/v1/attestation?nonce=<64 hex chars>` answers 404 unless
`PRIVATE_MESSENGER_ATTESTATION=configfs-tsm` and
`PRIVATE_MESSENGER_ATTESTATION_TLS_CERT` (a PEM certificate) are set. The
report comes from the Linux 6.7+ `configfs-tsm` interface, so no vendor SDK is
used. Its 64-byte user data is `SHA-512("veritra-attest-v1" || nonce ||
SHA-256(DER public key of the TLS certificate))`, so a report relayed from
another machine fails the check against the certificate a verifier connected
to. That only holds when TLS terminates inside the same VM. The response also
lists `claimed_build` (version, commit and optional
`PRIVATE_MESSENGER_IMAGE_DIGEST`): the server's own claim, not evidence. The
route logs nothing about the nonce or the report. The app never reads this
route and no client trust decision depends on it.

What this does: it lets a person compare a hardware-signed measurement with an
expected one. What it does not do: it is not operator-proof. The operator
still chooses the image, the network, the proxy and the disk, can switch the
mode off, and sees metadata the server handles. Hardware vendors and their
firmware stay trusted.

### Confidential VM (optional)

**Not run on real hardware yet.** It needs a provider that sells AMD SEV-SNP
VMs (the OVH VPS does not; owner default: keep OVH for production, pick a
provider later). Intel TDX works with the server hook, but
`scripts/verify-attestation.sh` refuses TDX reports for now (exit 3). What is
tested here is the verifier, against synthetic evidence
(`scripts/verify-attestation_test.py`: good report, changed measurement,
relayed report, changed report, debug policy, other root, other chip, TDX,
recorded response). The first real run, and its evidence, are the owner's.

Recipe (SEV-SNP):

1. **Image.** Boot a published unified kernel image whose measured initrd
   holds the reproducible server binary (L2-4), so the launch measurement
   covers the server. A container pulled after boot is not measured. Publish
   the expected measurement with the release; recompute it from the image
   with a launch-digest calculator for the provider's firmware and vCPU
   type (for example `sev-snp-measure`, a third-party tool: owner first
   before any script here depends on it).
2. **Disk.** Put the data volume on an encrypted disk whose key is released
   only to the measured VM.
3. **TLS.** Terminate TLS inside the VM, with no TLS-terminating proxy in
   front, and set `PRIVATE_MESSENGER_ATTESTATION=configfs-tsm` and
   `PRIVATE_MESSENGER_ATTESTATION_TLS_CERT` to that certificate. The server
   reads the certificate's key once at start: renew with the same key (for
   example `certbot --reuse-key`) or restart the server after a renewal,
   or every check fails the TLS binding.
4. **AMD certificates.** Fetch the ASK and ARK for the CPU product
   (`https://kdsintf.amd.com/vcek/v1/<Milan|Genoa>/cert_chain`) and the VCEK
   for the chip and reported TCB (`https://kdsintf.amd.com/vcek/v1/<product>/<chip id>`
   with the TCB parameters). Take the ARK's SHA-256 (DER) from AMD's own
   published value, not from the same download, and record it once with the
   evidence below. The script never fetches from AMD itself.
5. **Check.**

   ```
   scripts/verify-attestation.sh --release vX.Y.Z --measurement <96 hex> \
     --ark ark.pem --ark-sha256 <64 hex> --ask ask.pem --vcek vcek.der \
     https://chat.example.com
   ```

   It connects once to read the TLS key, fetches a report for a fresh nonce
   over a second connection pinned to that key, and checks: the report kind
   and size, ECDSA P-384, that the guest policy does not allow debugging,
   the ARK fingerprint and the ARK, ASK, VCEK chain, the VCEK's chip id
   against the report, the report signature, the user data
   (`SHA-512("veritra-attest-v1" || nonce || SHA-256(TLS public key))`) and
   the measurement. It prints `matches release vX.Y.Z` (exit 0) or
   `does not match: <reason>` (exit 1); 2 is a usage or local error. It
   prints the reported TCB but does not enforce a minimum firmware version:
   compare it with AMD's security bulletins. `claimed_build` in the response
   is not checked: it is the server's own claim. A recorded response can be
   checked again later with `--response FILE --nonce HEX --tls-cert CERT`.
6. **Evidence (owner, real host).** Record under `testing/evidence/` the
   response, the nonce, the TLS certificate, the AMD certificates, the
   expected measurement and how it was computed, and the script output. Also
   record two failures: a deliberately changed image gives `does not match`,
   and the same report served through a relay with another TLS key fails the
   TLS binding.

A match says the hardware measured that image and the report came from the
machine holding that TLS key. It is not operator-proof: see the paragraph
above.

## Pre-launch checklist

Before the server holds real conversations. Items marked *owner* need
accounts or decisions only the owner has.

- [ ] *owner* Hostname chosen once (clients bind device identity to it),
  one level under the domain; DNS-only A/AAAA record to the VPS (not
  proxied: uploads exceed the proxy's 100 MB cap, and TLS ends on the VPS).
- [ ] *owner* Cloudflare API token for cert-manager: DNS edit on that one zone.
- [ ] *owner* R2 bucket with the lifecycle rule, the bucket lock and the
  bucket-scoped token above; `veritra-r2` encrypted in infra.
- [ ] *owner* age key in the password manager plus one offline copy;
  `veritra-secrets` (setup token, VAPID/FCM/APNs keys, TURN secret)
  encrypted with SOPS in infra.
- [ ] *owner* GHCR token to push images; a read-only pull secret if the
  package is private.
- [ ] Host: firewall open only for 80, 443 (and TURN, if coturn runs on the
  same VPS); 6443 and 10250 closed, `kubectl` over an SSH tunnel or
  WireGuard; k3s started with `--secrets-encryption`.
- [ ] `scripts/smoke-deploy.sh` passed on the release commit, and the digest
  `scripts/release-image.sh` printed is committed in infra.
- [ ] Traefik's websecure `readTimeout` and `writeTimeout` are both above
  15 minutes (the Traefik pod's arguments show them), and HTTP redirects to
  HTTPS.
- [ ] Traefik is v3.5 or later, and a handshake with only X25519MLKEM768
  succeeds (see Post-quantum TLS).
- [ ] `PRIVATE_MESSENGER_TRUSTED_PROXIES` matches the cluster CIDR; two
  clients on different networks are rate-limited separately.
- [ ] Owner set up, then the setup-token key and its `_FILE` patch removed.
- [ ] One backup Job and one restore drill from R2 succeeded (in the
  owner's cluster: the `backup-now` and `restore-drill-now` admin runs);
  the full restore above tried once.
- [ ] External uptime check on `https://<host>/healthz`; the alerts from
  [Monitoring and alerts](#monitoring-and-alerts) loaded.
- [ ] *owner* TURN: where coturn runs (host network on the VPS, like
  nextra, or a separate box), its ports and its shared secret.

## Monitoring and alerts

Metrics are off by default. `PRIVATE_MESSENGER_ENABLE_METRICS=1` serves
`/metrics` on `PRIVATE_MESSENGER_MANAGEMENT_ADDR` (default `127.0.0.1:9090`;
production accepts only a loopback or private IP). They hold aggregate counts
and ages only, never users, accounts, conversations, devices, tokens or
endpoints.

**Alert rules.** `deploy/monitoring/veritra-alerts.rules.yml` holds the
alerts as a plain Prometheus rule file (for Grafana Cloud or Mimir:
`mimirtool rules load veritra-alerts.rules.yml`), sized for the 1 GiB limit
of the shipped Compose and systemd files. The owner's cluster loads
`deploy/monitoring/veritra-alerts.cluster.rules.yml` as it is: the same
rules with the memory alert at 80% of its 512 MiB limit and without
`VeritraLatencyHigh`, whose series its collector does not forward (see
Hosted metrics). `server/internal/app/alert_rules_test.go` fails if the two
files differ in anything else. They read only the
server's own series and `up`, so they fire wherever `/metrics` is scraped
with `job="veritra-metrics"`; they need no kube-state-metrics,
node-exporter or kubelet volume stats. What only the platform can see (a
failed copy to R2 or off-host drill, the host's disk, certificates, OOM
kills) needs the platform's own alerts; the owner's cluster defines them,
with the scrape job, in its infra repository (`docs/alerts.md`). On k3s,
bind the listener to the pod IP
(`PRIVATE_MESSENGER_MANAGEMENT_ADDR=$(POD_IP):9090`, `POD_IP` from the
downward API) and let only the collector's namespace reach port 9090.

| Alert | Means | First thing to do |
|---|---|---|
| `VeritraBackupStale` (critical) | No verified backup for 26 h | Read the newest backup run's `scheduled-backup` log; check that the backup job is scheduled at all |
| `VeritraBackupNeverSucceeded` (critical) | No verified backup since install | Run a backup now (`scheduled-backup`; in the owner's cluster the `backup-now` admin run) |
| `VeritraBackupFailing` (warning) | The last backup run(s) failed | `last_failure_step` in `<data dir>/backup-status.json` names the step (backup, verify, ...); check disk space first |
| `VeritraOffHostBackupStale` (critical) | The backup job has (or once had) an off-host directory, but no copy there was verified for 26 h (or ever) | Check that the storage is mounted and holds `veritra-off-host` and that the job still has `PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR`, then run a backup; the local backup may still be fine. Only `PRIVATE_MESSENGER_BACKUP_OFFSITE=off` stops it on purpose |
| `VeritraServerDown` (critical) | Metrics not scraped for 5 min, or no target at all | Check the server pod or process, then the network policy and the collector |

**External uptime check.** Monitor `https://<host>/healthz` from outside
(UptimeRobot free tier, HTTP(S) monitor, 5-minute interval, alert on any
non-200). It covers DNS, Traefik and TLS, which in-cluster checks cannot.

**Compose and systemd.** Without Prometheus, a cron job is enough; cron
mails any output. Under systemd, set `PRIVATE_MESSENGER_ENABLE_METRICS=1` in
the env file:

```sh
#!/bin/sh
# */10 * * * * /usr/local/bin/veritra-check
curl -fsS -o /dev/null https://chat.example.org/healthz || echo "veritra: healthz failed"
age=$(curl -fsS http://127.0.0.1:9090/metrics | awk '$1=="veritra_backup_last_success_age_seconds"{print $2}')
[ "${age:--1}" -ge 0 ] && [ "$age" -le 93600 ] || echo "veritra: backup age ${age:-unknown}"
```

Under Compose the metrics listener stays inside the container; check
`docker compose ps` health (it runs `messenger-server healthcheck`) and the
backup's exit status: `docker compose --profile backup run --rm backup ||
echo "veritra: backup failed"`.

## Retention capacity

The retention sweeper drains expired messages, calls, operational rows and
blob-deletion work in batches of 500, yielding between batches and stopping
after 64 batches or 10 seconds per class. Monitor
`veritra_retention_backlog_rows` and
`veritra_retention_oldest_age_seconds`; investigate a backlog that remains
above 1,200 rows or an oldest age above one sweep interval after two sweeps.
The metrics contain aggregate counts and ages only. The same sweep deletes
sealed abuse reports (C6, ciphertext the server cannot read) 90 days after they
were filed, if the owner or moderator has not dismissed them first (D95); they
are not part of the backlog metrics.

Sync events keep a copy of each message envelope version. An expired message
and a message deleted through the server's delete route lose those copies:
the event rows stay for cursors, cut down to the message id and sender, and
sync no longer serves them (a deleted message keeps only its delete marker
event). Each sweep also redacts, in a bounded window of event ids, copies left
by expiries and deletes from before an upgrade. The mobile app deletes a
message with an encrypted action message instead, which the server cannot
tell apart from any other message; that message's original ciphertext stays
until it expires or sync-event retention removes it.

**Scoped sync (C1, on by default).** The server serves
`GET /sync/account-events` and `GET /conversations/{id}/sync-events`. They
serve the same events as `/sync/events`, split into an account stream and one
stream per conversation. `PRIVATE_MESSENGER_SCOPED_SYNC=0` (or `false`) turns
them off; they then answer 404 and the app falls back to stopping the device
when one conversation fails. The app reads the conversation route only to
pause one failing conversation (C1-P1). When a conversation stream falls
behind retention it answers 409 `conversation_recovery_required` and only that
conversation pauses; `pruned_through` in that answer is the last pruned event
the cursor had not reached, from where the stream is served again. The routes are read-only, member-checked, and expose
nothing the legacy stream does not.

**Community shared-group layout (C0, on by default).**
`PRIVATE_MESSENGER_COMMUNITY_LAYOUT` (on unless set to `0` or `false`; any
other value but `1` or `true` is refused at start) makes each community
created from then on use one shared MLS conversation for its open and announcement channels and
one conversation per private channel (migration 0049). Existing communities
stay in the legacy one-conversation-per-channel layout; nothing is converted.
A post in the shared conversation must name an open or announcement channel of
that community in its clear envelope metadata (`channel_id`,
`community_layout_generation`), so the server can refuse posts in an
announcement channel from members and keep a post in its channel; the same
channel id is inside the encrypted payload, which the receiving app checks.
The server therefore sees which channel a post is in and who is in each
private channel. The owner turned it on by default (2026-11-11): C3 keeps
community and channel names only in encrypted records whose key lives in the
shared group, so with the switch off a new community shows placeholder names
only. An older app cannot open a community in the new layout; set
`PRIVATE_MESSENGER_COMMUNITY_LAYOUT=0` while such apps must still be served.

**Sync cursors after retention.** `PRIVATE_MESSENGER_SYNC_EVENT_RETENTION_DAYS`
(30 by default) also limits how long a device can be away. Pruning records
the highest pruned event id for each account and device and for each
conversation (migration 0044, triggers on `sync_events`). A device asking
for events after its cursor gets 409 `device_recovery_required` only when
an event it could have been sent was pruned after that cursor. Events of
other accounts, other devices' Welcomes, conversations the account left and
expired messages do not count. A device that missed one can recover only by
being linked again from another device; the app does not yet offer its
backup restore here (`STATE.md`, open work). The answer errs only towards
409:

- a pruned event from someone the account blocked counts;
- so does a late MLS message from before the device's first epoch;
- so do plain conversation events (membership changes, reactions, read
  receipts) from before the account was added to that conversation.

Hidden events do not move a device's cursor, so a device can fall a
retention period behind while online. A blocked sender who keeps writing
into a DM can then get the blocker 409 once the blocker has had no visible
event anywhere for a retention period.

The marks hold one event id per conversation and per account and device,
and no sender. They are never removed, and an event id is a rough time, so
a dormant conversation's mark tells roughly when it was last active. Cursors
into ids that were pruned before the upgrade to 0044 keep the old, stricter
test, which also refused cursors that had missed nothing: every device whose
last received event is older than the oldest event kept at the upgrade gets
409 at its next event, even one that stayed online. An older server binary ignores the
marks and uses the old test; the triggers keep the marks current under it,
so rolling back past 0044 needs no restore.

## Push providers

Configure only the providers you can operate. Clients register with what
`/api/v1/push/config` offers: Android prefers FCM when both the server and the
app build carry FCM settings and falls back to UnifiedPush (Web Push, the only
provider that needs VAPID keys); iOS uses APNs. APNs accepts Apple's `.p8`
(PKCS #8) key. A device registered with one provider is retired from the
others. In the app, Settings → Notifications → "Send a test notification"
sends the ordinary generic wake to that device only (at most once a minute);
use it for the G24 wake matrix. Notifications show one fixed sentence, never
message text, sender or conversation.

## Push wake capacity

Message acceptance queues only generic wake routing work; it never queues
ciphertext, message text or push secrets. Each provider has one bounded worker
that claims at most 64 jobs and sends at most 8 concurrently. Each provider
send has a 10-second deadline, a 30-second lease, jittered retry backoff and a
24-hour maximum job age. Leases are reclaimed after restart. Monitor
`veritra_push_deliveries_total{provider,result}` and
`veritra_push_backlog_jobs{provider}`; provider labels are limited to the
supported provider names and contain no account, device, endpoint or event
identifiers. `delivered` means the provider accepted the wake; `abandoned`
means the job was dropped for good (its subscription is gone or retired);
`failed` means the job stays queued and is tried again. A job whose removal
fails after delivery is sent again after its lease, which only makes the
device sync once more.

How a provider's refusal is treated:

- Retired (subscription disabled, jobs removed): HTTP 410 from FCM or APNs,
  an FCM error whose `error.details` carry `errorCode` `UNREGISTERED`, an APNs
  reason `Unregistered`. Only the exact fields count, not words found
  anywhere in a body.
- Dropped, subscription kept: APNs `BadDeviceToken` and `DeviceTokenNotForTopic`,
  and an FCM 404 without `UNREGISTERED`. Apple also answers `BadDeviceToken`
  for a valid token sent to the wrong (sandbox or production) environment,
  and a 404 can come from the FCM project, so neither proves the target dead,
  and retrying would be refused again. These jobs count as `abandoned`. A
  subscription refused this way 10 times over more than 24 hours with no
  successful send in between is then retired. That count is in memory: a
  restart only delays retiring a dead target. A persistent `abandoned` rate
  for one provider means a configuration problem (the `Sandbox` environment,
  the bundle ID or the FCM project), not dead devices.
- Retried with backoff until the 24-hour job age: any other failure
  (timeouts, 5xx, 429, authentication).
- An APNs key that is not P-256 is refused at startup; an APNs key and
  `Sandbox` setting apply to every subscription.
- A Web Push endpoint must resolve to a globally routable address: private,
  loopback, link-local, shared address space (100.64.0.0/10), benchmarking,
  documentation and reserved ranges, NAT64 and 6to4 are refused.

## Scheduled backups

`messenger-server scheduled-backup` is the supported backup job. One run:

1. writes a backup to `<data dir>/backups/veritra-<UTC time>`;
2. proves it with a disposable restore drill (restore into a scratch
   directory, migrate, check); a backup is not a success until this passes;
3. if `PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR` is set, checks that off-host
   storage is mounted there, copies the backup to it, verifies every file
   there against the manifest, and only then publishes it under its name;
4. keeps the newest `PRIVATE_MESSENGER_BACKUP_KEEP` (default 7) scheduled
   backups in each place. Nothing else in those directories is removed. A
   backup dated in the future comes from a wrong clock: it is neither counted
   nor removed, and every run fails at the prune step and names it, with its
   own backup kept, until you move or delete it. With a wrong keep count (not
   1 to 365) the run still makes its backup and the off-host copy, removes
   nothing in either place and fails at the prune step; correct it soon,
   because backups pile up on the data volume until then.

The off-host directory is a mount from separately controlled storage: NFS or
SMB, never an rclone or restic mount (see below). Its credentials live in that
mount's own configuration, so none pass through the server's environment or logs. Create
an empty file named `veritra-off-host` on that storage once. Before it copies
or prunes anything there, the job refuses a directory that is absent, lacks
that file (the storage is not mounted) or is on the same file system as the
live data (not compared on Windows). It cannot tell a second disk in the same
host from remote storage; that part is yours. Without the variable the run
makes a local backup only and prints `off-host copy: NONE`; use that when
something else copies `<data dir>/backups`, as rclone does on k3s. Once a
run has had the variable, a run without it fails at the off-host step and the
off-host alert stays on, so a cron entry or manual run that lost the setting
is not mistaken for a choice. To stop copying off-host on purpose, unset the
variable and set `PRIVATE_MESSENGER_BACKUP_OFFSITE=off`; the run then prints
`off-host copy: OFF`. `off` with the directory still set, or any other value,
fails the run at the off-host step, after its local backup. Compose sets the variable when
`PRIVATE_MESSENGER_BACKUP_OFFSITE_PATH` names the host directory, and passes
`PRIVATE_MESSENGER_BACKUP_OFFSITE` on. Run the
job daily with `deploy/systemd/private-messenger-backup.timer`, or with
`docker compose --profile backup run --rm backup` from the host scheduler.

**Object storage (S3, R2 and the like) gets a second step, not a mount.** The
job proves the off-host copy by reading it back. An rclone mount can answer
from a write cache on this host, so a copy the storage refused counts as
verified, and pruning then removes the older good ones; a restic mount is
read-only. Leave `PRIVATE_MESSENGER_BACKUP_OFFSITE_DIR` unset (a job that once
had it also needs `PRIVATE_MESSENGER_BACKUP_OFFSITE=off`) and run this after
every backup job, from its own service, because the backup service has no
network:

```sh
rclone copy --checksum --immutable --include '/veritra-*/**' <data dir>/backups offsite:backups &&
  rclone check --one-way --include '/veritra-*/**' <data dir>/backups offsite:backups
```

`rclone check` compares the size and checksum of every file with what the
storage reports (`rclone cryptcheck` for an encrypted remote). The server's
off-host metrics and alert do not see this copy, so alert on a failure of this
step, and once a month download a copy and run `verify-backup` on it. rclone
deletes nothing there; let the bucket's rules expire old copies, as in
[Off-host backups in R2](#off-host-backups-in-r2), but later than the job
prunes the local ones, or the check fails on copies that expired. Under
Compose the backups are in `/data/backups` on the `messenger-data` volume: run
rclone in a container of its own with that volume mounted read-only.

Recovery objectives: with the daily timer the recovery point is at most 24
hours (plus the timer's 15-minute jitter); the recovery time is the restore
below plus a server start, usually minutes for a single node. Alert when
`veritra_backup_last_success_age_seconds` is above 93,600 (26 hours) or `-1`
(no verified backup yet), or when `veritra_backup_consecutive_failures` is
above zero (see [Monitoring and alerts](#monitoring-and-alerts)). The metrics and `<data dir>/backup-status.json` hold times, a
failure step and a count only.

The last verified local backup, the last verified off-host copy and the last
restore test of an off-host copy are recorded apart
(`veritra_backup_local_*` and `veritra_backup_offhost_*`; `doctor` prints all
three). When no off-host copy is set up, `doctor` adds one warning; the backup
still counts as done, and neither command's exit status changes. The warning
also shows where something else copies the backups, as rclone does on k3s: the
server does not see that copy. A failed off-host copy leaves the local result
green and the off-host one at its old time. For the restore test, run `verify-backup` on a copy in
the off-host directory, monthly and after any change to the storage:
`docker compose --profile backup run --rm backup verify-backup
/offsite/veritra-<UTC time>`.

`messenger-server verify-backup <path>` runs the same restore drill on any
backup, for example on the off-host copy from a clean host. It passes only
when the database is sound and every encrypted file it refers to is in the
backup, so a copy of the database alone fails the drill once the instance
holds an attachment or a history backup.

Downloads verify each 64 KiB chunk of an encrypted blob before sending it,
so damage in a part nobody requests is not noticed by downloads. The backup
job hashes every blob in full and fails on a mismatch: a passing daily backup
is also the full blob check. A damaged blob logs `blob_integrity_failed`.
When the damage is past the first chunk served, the response has already
started and the server breaks the transfer: its `http_request` log line then
carries `outcome=aborted` with the status it had sent, and
`veritra_http_aborted_requests_total` counts it (the request also counts in
the usual totals; a request aborted before its status line has status 0 and
no status class).

## Restore safety

`restore` copies and verifies the backup into a private staging directory
before it touches anything live, checks free space first, and refuses to run
while the server holds the database. It then writes
`.veritra-restore-journal.json` next to the database and moves the live
database (with its `-wal`/`-shm` files) and blob directory aside under
`.pre-restore-<time>-<random>` names. If the process dies part-way, the next
`serve`, `migrate`, `backup`, `restore` or `doctor` settles it: an unfinished
restore is rolled back to the previous instance, a finished one is kept. A
damaged journal, or one naming other paths, stops startup until an operator
resolves it. Staging directories are removed only when they carry the
`.veritra-staging` marker that this tool writes, so no other path is ever
cleaned. Restore and recovery hold `<database>.restore.lock` and a
`.veritra-restore.lock` in the database's directory; these small files stay
in place and must not be deleted while a command runs. Two instances whose
databases share a directory cannot restore at the same time, and a crashed
restore of one blocks recovery of the other until it is settled.

A bare database file can still be restored, as older tools wrote it. The
output then starts with `PARTIAL RESTORE` and how many encrypted files are
missing, and `doctor` fails until they are back in the blob directory.

A migration applies its SQL and its `schema_migrations` record in one
transaction; a failing migration leaves the database as it was. Rolling back
across an incompatible migration means restoring the matching backup, never a
hand-written down migration.

**Device lists after a restore.** The restored server holds the approved-device
lists of the backup. Accounts whose list changed since are closed to new chats
until the server has their newest list again. Their apps send it by
themselves at the next start or sync; you do nothing. Two cases need a person:

| Changed after the backup | What happens |
|---|---|
| A device was removed | It is signed in again. The removal comes back once the person signs in or types the password on another device. Ask people to check their device list after a restore |
| A device was linked, or the recovery key was set | The server cannot take the newer list. The account stays closed to new chats and cannot change its devices; there is no repair for this yet. Its existing chats go on. To keep a lost device out, change the password and remove the passkeys it could use |

`device_list_history_refused` (409) in an app's answer is the second case.

## Off-host restore drill

Run `messenger-server backup /secure-staging/veritra-YYYYMMDD`, then copy the
completed directory to separately controlled off-host storage. Never copy its
temporary sibling. On a clean drill host with an empty data directory:

```sh
messenger-server restore /mnt/off-host/veritra-YYYYMMDD
messenger-server doctor
messenger-server serve
```

Verify `/readyz`, owner login, conversation metadata, and encrypted attachment
download authorization. Do not inspect or log ciphertext bodies during the
drill. Destroy the isolated drill data according to the operator's retention
policy after recording the date and result.

## Capacity alerts and runbooks

Card I47. Measurements and method: `testing/evidence/T47-capacity.md`.

**Supported host tiers.** One server process, SQLite WAL and blobs on a
local SSD.

| Tier | Container | Volume | Synthetic dataset | Rated busy hour |
|---|---|---|---|---|
| S | 1 vCPU, 1 GiB | 40 GiB (the shipped PVC) | 50 accounts, 25 DMs and 15 groups of 5, 20k messages, 200 attachments | 50 accounts (75 clients) at 4 messages per device per minute, about 3 messages/s |
| M | 2 vCPU, 2 GiB | 100 GiB | 250 accounts, 125 DMs and 75 groups of 5, 100k messages, 1,000 attachments | 250 accounts (375 clients) at 4 messages per device per minute, about 13 messages/s, with a fifth of the devices catching up from deep history |

On tier M, a device that catches up from the middle of a 100k-event history
spends about 10-15 ms per sync page (p99 under 100 ms up to 8 messages per
device per minute); before the T49 cursor follow-up it was 0.1-0.5 s and
missed every step.

"Rated" is half the highest load at which every target below held. The
workload model: every device keeps its sync socket open; sends follow a
Poisson process; one message in 20 carries a 256 KiB attachment (one
attachment in 25 is 25 MiB) that every online recipient downloads; every
realtime event triggers the app's catch-up (`GET /sync/events` until empty);
each device reads its conversation list and one history page every two
minutes; half the accounts have a second client; a fifth of the devices
catch up once from the middle of history, as after a night offline.

**Targets.** Interactive requests (send, sync page, conversation list,
history): p95 ≤ 150 ms and p99 ≤ 500 ms; realtime delivery p99 ≤ 2 s
(since 2026-11-12 measured to the sync page the bare `sync.available`
frame leads to, one fetch more than the T47 runs measured); a
cold catch-up page p99 ≤ 1 s; errors < 0.1% and no 5xx; writer wait p99
≤ 100 ms; Go memory ≤ 50% of the container limit. A stalled push provider
loses no wake job and its backlog drains within 5 minutes of recovery. A
restart is ready within 30 s, loses no acknowledged message, and leased wake
jobs resume after their 30 s lease. The retention backlog stays below 1,200
rows after two sweeps.

**Disk budget.** Each scheduled backup copies every blob, and its restore
drill restores one more copy, so a backup run peaks at about
`(PRIVATE_MESSENGER_BACKUP_KEEP + 3) × live data`. With the default of 7
that is ten times the live data: the 40 GiB volume holds about 3.6 GiB of
live data with 10% free. Lower the keep count or grow the volume before
raising storage quotas.

**Request limits.** Signed-in requests are limited to 240 a minute per
account at one client address, and 1,200 for all accounts at one address
(see [Credential abuse controls](#credential-abuse-controls)). At the S
rating a device and its companion use about 40 together; at four times
that rate one very active account reaches its 240 before the server slows
(`veritra_rate_limit_rejections_total`), but other people behind the same
router keep their own budgets.

**Measure your own host.** `scripts/capacity.sh s load -rate 1,4,8,16`
(also `m`, and the `backup` and `restart` scenarios) runs the server in a
container with the tier's limits, seeds it through the public API with
`server/cmd/veritra-load` and prints the report; add `-duration 2h` for a
soak. `scripts/capacity.sh c8 load -rate 0.1,0.25,0.5` is the big-group
run (C8): one group of 500 accounts, with the member limit at 500 and
`DELIVERIES_PER_MINUTE` at 1,002 set for the container; `-group-size`
resizes it, and `VERITRA_CAPACITY_SERVER_ENV` passes other server settings.
Where Docker cannot run, `VERITRA_CAPACITY_HOST=1` runs the server as a host
process (load and backup scenarios only, no CPU or memory limit; label those numbers as
host-process numbers). `go test -run Scenario ./internal/app` replays a provider stall and a
restart with wake work in flight. Run `promtool test rules
veritra-alerts.test.yml veritra-alerts.cluster.test.yml` in `deploy/monitoring` after changing a rule.

**Metrics added for this contract.** SQLite pool waits and writer wait
(`veritra_sqlite_pool_*`, `veritra_sqlite_writer_acquire_duration_seconds`),
file-system free and size and database, WAL and blob bytes
(`veritra_storage_*`, rounded down to 64 MiB so a size never matches one
upload), the last backup attempt and restore drill, push send duration,
timeouts and oldest queued job, realtime events dropped for a full socket
buffer and refused sockets, rate-limit rejections by scope, retention sweep
time, process start time and Go memory. All are instance-wide; labels come
from fixed sets.

**Hosted metrics.** Below about 20 users, per-route counts, the socket count
and goroutines read as an activity timeline of those people. When metrics
leave the host (Grafana Cloud), send only the series the alerts need. With
Prometheus `remote_write`, keep them with a `write_relabel_configs` entry on
`__name__`; the owner's cluster does the same in its collector's scrape job.
This regex covers every rule in `veritra-alerts.cluster.rules.yml`, the
profile to load where metrics leave the host; `VeritraLatencyHigh` needs a
local Prometheus, because the per-route latency histogram stays on the host.
The cluster's collector keeps the same series (its scrape job adds `up`
itself), and the test above checks both against what the cluster profile
reads:

```
up|veritra_(admission_.*|backup_.*|process_start_time_seconds|go_memory_bytes|storage_.*|sqlite_pool_wait_seconds_total|sqlite_writer_acquire_duration_seconds_(bucket|count)|push_deliveries_total|push_backlog_oldest_job_timestamp_seconds|retention_.*|rate_limit_rejections_total|http_requests_total|http_responses_total)
```

| Alert | Means | First thing to do |
|---|---|---|
| `VeritraLocalRestoreDrillFailed` (critical) | The last backup's restore drill failed | Read the `scheduled-backup` log; run `messenger-server verify-backup` on the newest backup; treat it as unusable |
| `VeritraServerRestarting` (warning) | More than 3 starts in an hour | Look for OOM kills (the container hit its memory limit), probe failures, a crash at startup. For OOM kills raise the memory limit or set `GOMEMLIMIT` to about 70% of it; check `veritra_realtime_connections` and large downloads |
| `VeritraMemoryHigh` (warning) | Go holds over 80% of its memory limit (1 GiB; 512 MiB in the cluster profile) | As above; the rule's threshold must follow the limit |
| `VeritraHTTPErrorsHigh` (warning) | Over 2% of requests return 5xx | Server log `level=ERROR`/`WARN`; `/readyz`; disk free; then `VeritraWriterSaturated` |
| `VeritraLatencyHigh` (warning) | Interactive p99 over 500 ms | Check CPU throttling and writer wait; compare with the tier rating; a long backup run overlapping the busy hour shows here |
| `VeritraWriterSaturated` (warning) | Requests queue for the single SQLite writer | Look for a long transaction (retention sweep, account export, restore); move the backup schedule off the busy hour; then a bigger tier |
| `VeritraRateLimitStorm` (warning) | Over 5% of requests get 429 | Usually `PRIVATE_MESSENGER_TRUSTED_PROXIES` is wrong and every client shares one address; check two clients on different networks |
| `VeritraPushFailing` (warning) | Most wakes to one provider fail | Provider status page; credentials (`_PRIVATE_KEY_FILE`), clock skew, egress network policy |
| `VeritraPushBacklogStalled` (warning) | Wakes queue for 15 min with none delivered | As above; jobs expire after 24 h, messages are still delivered on the next sync |
| `VeritraRetentionBacklogHigh` (warning) | Over 1,200 expired rows after two sweeps | Server log `retention_prune_failed`; disk errors; run with more sweep time only after finding the cause |
| `VeritraRetentionStalled` (warning) | No finished sweep in 7 h, or rows older than 13 h | The sweeper runs in `serve`; check for a stuck pod or a database lock (`VeritraWriterSaturated`) |
| `VeritraDataDiskLow` (critical) | Under 10% free where the database or blobs live | Free space now: lower `PRIVATE_MESSENGER_BACKUP_KEEP`, delete old local backups, grow the volume; writes fail when it is full |
| `VeritraDataDiskFillsSoon` (warning) | Free space runs out within 3 days at the 24 h trend | Same as above, before it is urgent; check for an upload burst against the quota |
| `VeritraWALLarge` (warning) | The SQLite WAL is over 256 MiB | A long read blocks checkpoints: look for a running export or backup copy; it shrinks after the next checkpoint |

## Admission limits

Card I49 (T49D). Per-account limits bound what one account can make the
instance store or fan out. Each is an environment variable; a value out of
range stops startup, and the server logs the resolved values at start
(`admission_limits`). Defaults come from the tier S measurements in
`testing/evidence/T47-capacity.md`. Stored limits are checked inside the
write transaction, so concurrent requests cannot both take the last slot.

| `PRIVATE_MESSENGER_LIMIT_...` | Default | Range | Counts | Refusal |
|---|---|---|---|---|
| `INSTANCE_STORAGE_MIB` | volume × 0.9 / (backup keep + 3), at most 10,240; 3,686 on the 40 GiB PVC | 64-16,777,216 | encrypted attachments and backups on the instance | 507 `storage_quota_exceeded` |
| `ACCOUNT_STORAGE_MIB` | 512, never above the instance limit | 16-1,048,576 | the same, per account, including the account's K1 automatic backup copies (migration 0079, owner decision 2026-11-11: backup space is shared per account). A replacement upload counts the copy it replaces for up to 24 hours, so keep room for two copies per device in use | 507 `storage_quota_exceeded` |
| `ACCOUNT_BLOBS` | 10,000 | 100-1,000,000 | attachments and legacy backups per account (K1 copies are bounded by their two-per-device rule, not counted here) (each takes at least 4 KiB on disk) | 507 `storage_quota_exceeded` |
| `DEVICES_PER_ACCOUNT` | 4 (D146; was 10, the realtime hub's 10 sockets per account) | 1-10, and `CONVERSATION_MEMBERS` × `DEVICES_PER_ACCOUNT` at most 1,000 (the server refuses to start otherwise): each device is one MLS leaf, and 1,000 leaves is the largest group measured inside the 16 MiB commit and Welcome cap at the post-quantum suite | active devices; also at most 3 open device links. A group's 1,000 leaves include devices whose removal is still pending: a commit that would pass them waits for the removals | 409 `device_limit_reached`, `device_link_limit_reached`, `mls_group_full` |
| `CONVERSATION_MEMBERS` | 250 (was 100; step 1 of C8) | 2-1,000 | members of a group, a community and each of its channels | 409 `conversation_member_limit_reached` |
| Channels per community (fixed, not a setting) | 128 (D146) | none | channels in one community, so one C7 `history_sync` naming every channel fits the 1 MiB envelope request | 409 `channel_limit_reached` |
| `CONVERSATIONS_PER_ACCOUNT` | 1,000 | 10-10,000 | conversations an account belongs to | 409 `conversation_limit_reached` to that account; adding an account that is full answers 403 `forbidden`, as a block does |
| `KEY_PACKAGE_CLAIMS_PER_TARGET` | 25 | 1-50, at most `KEY_PACKAGE_CLAIMS_TOTAL` | key packages one account claims from one device of another account in 24 hours; claiming from its own devices is not limited | none: a claim skips a device over its limit, as it skips one with no package left (it stays listed, so a later claim or another member adds it); the skip is counted in `veritra_admission_rejections_total` |
| `KEY_PACKAGE_CLAIMS_TOTAL` | 40, or `KEY_PACKAGE_CLAIMS_PER_TARGET` if that is set higher | 1-1,000 | key packages all other accounts together claim from one device in 24 hours (D100), apart from the share below. Raise it if people here are added to more groups than that in a day | as above |
| `KEY_PACKAGE_CLAIMS_SHARE` | 1 | 1-50, at most `KEY_PACKAGE_CLAIMS_PER_TARGET` | key packages each other account may claim from one device in 24 hours even when the total is used up or the device's supply is low, as long as the device has one | as above |
| `KEY_PACKAGE_SUPPLY_LOW` | 5 (a new device holds 11: the app publishes 10 next to the one it enrolled with) | 1-40 | unclaimed key packages at which a device's supply is low: another account then gets no more than its share, and `GET /api/v1/mls/revocations` tells the device (`key_packages_low`), whose app then publishes 10 more, at most 5 times in 24 hours. A claim that leaves a supply low wakes the device if it is connected; otherwise it reads the flag when it next catches up. A device can hold 50 | as above |
| `MLS_SELF_UPDATE_MINUTES` | 60 | 1-10,080 | update-only MLS commits (a device's periodic key refresh, adding and removing no one) per device and conversation; each moves the group to a new epoch | 429 `mls_self_update_limit` with `Retry-After`; the app drops that update and waits for the `Retry-After` (at least an hour). One update after a C4 leave notice the same device sent in the last hour passes once (it voids a cancelled leave, `docs/crypto.md`) |
| `DELIVERIES_PER_MINUTE` | 1,000 | 60-1,000,000, and at least 2 × (1 + members) | per account, each fan-out write counts 1 plus every account it is published to | 429 `write_rate_limited` with `Retry-After` |
| `WRITE_MIB_PER_HOUR` | 64 | 16-65,536 | request bodies of those writes | 429 `write_rate_limited` |
| `ATTACHMENT_MIB` | 48 | 1-48 | the largest file one attachment may hold (plaintext with its padding; the upload route allows the chunk framing on top) | 413 `upload_too_large` |
| `SOCKETS_PER_IPV6_PREFIX` | 200 | 20-10,000 | realtime sockets of all addresses in one IPv6 /64 (one IPv6 address always gets at most 20) | 429 `realtime_connection_limit` |
| `SOCKETS_PER_IPV4_ADDRESS` | 20 | 3-10,000 | realtime sockets of one IPv4 address, shared by every client behind one NAT (the 10 per account and 3 per device caps still apply) | 429 `realtime_connection_limit` |

Why these defaults: a realtime delivery costs the server 4-10 ms of CPU;
one account at 1,000 a minute (17/s) is about a third of the 47/s tier S
served within its latency targets. A message counts 1 plus every member
account it reaches (the sender's own included, for its other devices), so
that is about 330 DMs a minute but 4 messages a minute into a full
250-member group, after a burst of the same size; raise it for large busy
groups. At 1,000 memberships a sync page
costs 14-18 ms against 28-30 ms at 2,000. One 1 KiB message becomes 3.8 KiB
of database, so 64 MiB an hour caps one account's database growth at about
240 MiB an hour, while heavy text use writes about 1 MiB a day. The write
budget is in memory: a restart refills it, and a bulk import through the
API proceeds at its pace.

**MLS self-updates.** Apps refresh their own MLS key in each conversation
after 100 sent messages, after 7 days with activity, and once shortly
after joining (`docs/crypto.md`, periodic self-update). Each refresh is a
commit that every group device receives, so the server allows one per
device and conversation per `PRIVATE_MESSENGER_LIMIT_MLS_SELF_UPDATE_MINUTES`,
counted in `veritra_admission_rejections_total{limit="mls_self_updates"}`
when refused. It also refuses one (409 `mls_change_pending`) while the
group still has to remove a revoked or departed device, so removals land
first. These commits also count in the request and delivery budgets
above. The last refresh time is a column added by migration 0043; an
older server binary ignores it, so rolling back past it needs no restore,
but that binary refuses update-only commits (400), and apps then wait a
day before trying again.

**Attachment size cap.** `PRIVATE_MESSENGER_LIMIT_ATTACHMENT_MIB` is the
per-file cap. The server reports it to apps as `max_attachment_bytes` in
`GET /api/v1/setup/status`, and the app refuses a larger file before it
encrypts or uploads anything. 48 is the most the app can encrypt, so the
setting can only lower it.

**Attachment padding.** Apps pad each file with zeros inside the encryption
to a size bucket about 5% apart (Signal's buckets, at least 541 bytes), so
the server sees the bucket, not the exact size (`docs/crypto.md`,
attachment manifest v2). Stored sizes, the account and instance storage
quotas and the hourly write budget therefore count padded bytes: up to 5%
more per file, and at least 541 bytes for a tiny one. Padding never passes
the cap above: a file just under it is padded only up to the cap, so the
cap still means the largest file a user can send. The app reads the cap from
`setup/status` at send time; if that call fails it pads up to 48 MiB, and on
a server with a lower cap a file within 5% of it may then be refused with
413 until the call works again.

**Write guard.** With less free space than the smaller of 5% and 2 GiB on
the database or blob file system, the server answers new messages, MLS
messages and uploads with 507 `server_storage_low`; reads continue.
`VeritraDataDiskNearWriteGuard` warns at 4 GiB free and `VeritraDataDiskLow`
pages at 10%. On a disk shared with other apps (k3s `local-path`), the
other apps fill the same space, so alert on the host's disk as well.

**Upgrading.** The instance storage limit used to be a fixed 10 GiB. On a
small volume an instance already above the derived value keeps its data
but refuses uploads; `messenger-server doctor` prints usage against the
limit. Set `PRIVATE_MESSENGER_LIMIT_INSTANCE_STORAGE_MIB` when the blob
directory shares its file system with other data: k3s `local-path` volumes
live on the node's root disk, so set it from the PVC size (3,686 for 40 GiB
with seven backups). The derivation reads `PRIVATE_MESSENGER_BACKUP_KEEP`;
set the same value on the server if you change it for the backup job.

| Alert | Means | First thing to do |
|---|---|---|
| `VeritraDataDiskNearWriteGuard` (warning) | Under 4 GiB free, twice the write guard | Free space before writes stop: lower `PRIVATE_MESSENGER_BACKUP_KEEP`, delete old local backups, find what else fills a shared disk |
| `VeritraWritesRefusedLowDisk` (critical) | Under 5% (or 2 GiB) free; new messages and uploads get 507 | Free space now (see `VeritraDataDiskLow`); writes resume within 30 s of the next sample above the threshold |
| `VeritraWriteBudgetRefusals` (warning) | An account keeps exceeding its fan-out or byte budget | Usually a misbehaving client or abuse; the account's other requests still work. Raise the limit only for a known heavy use such as a large busy group |
| `VeritraStorageQuotaRefusals` (warning) | Uploads are refused by a storage quota | `doctor` shows instance usage; raise the account or instance limit only after sizing the volume with the disk budget above |
