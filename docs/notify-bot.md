# veritra-notify: deploy contract

`veritra-notify` is a one-way bot that sends the owner end-to-end encrypted
server notices in Veritra. It covers alerts, "a backup didn't run" warnings
and short health notices. This page is the contract the Infra repository
implements.

> **Status: unreviewed (D139).** The bot runs only from a build with the SDK's
> `unreviewed-demo` gate and only with `VERITRA_NOTIFY_ACCEPT_UNREVIEWED=1`.
> Every other start is refused. It is not released, and its image is not
> published, until the independent review (G25) and release evidence exist
> (D05/D20). Until then it is built and proven against the demo stack only.
> Email stays the fallback for "the server is down", because Veritra runs on
> the same server.

## What it does

- **Outbound polling only.** It opens no port to the internet. Every source
  is optional and read-only:
  - **Grafana Cloud alerts:** firing and resolved.
  - **GitHub, Infra repository:**
    - issues labelled `alert`;
    - new comments on the "Daily health" issue;
    - pull requests opened by the on-call workflow.
  - **Healthchecks.io:** checks that are down.
- **One way.** It never acts on incoming messages. It reads only what sync
  needs (commits and Welcomes), and it drops decrypted text unread.
- **Message format:** plain text, at most 1,000 characters:
  - severity first, then the service, then one line of what happened;
  - then an `https://` link, if there is one.

  Alert text is treated as hostile. Control and bidirectional-override
  characters are removed, and whitespace is collapsed. Messages are sent as
  `VAP1` v1 `text`, which has no formatting entities, mentions or link
  preview.
- **Storm guard:**
  - Alerts are deduplicated by fingerprint.
  - A lasting alert (Grafana, an `alert` issue, a down check) is sent once
    when it fires and once as `[RESOLVED]` when it clears.
  - At most `VERITRA_NOTIFY_MAX_PER_WINDOW` messages go out per 10 minutes,
    critical ones first. The rest are collapsed into one `[SUMMARY]` message.
  - The guard's memory is sealed together with each queued message, so
    a restart never repeats or drops a notice.
- **Liveness:**
  - After each cycle that read every configured source and delivered
    everything, it pings a Healthchecks.io dead-man URL. If the bot stops,
    or a source or delivery keeps failing, Healthchecks emails the owner.
    Set the check's grace period to more than one poll interval, so one
    failed read does not raise it.
  - `GET /healthz` returns 200 while cycles succeed, and 503 once none has
    succeeded for three poll intervals plus 60 seconds.

## Image

- Built by `scripts/notify-image.sh` from `git archive` of a commit on
  `origin/main`, after the SDK checks and the Rust audit. The image is
  scanned by Trivy (HIGH and CRITICAL fail the build).
- The script never pushes. CI builds the image without pushing
  (`notify-image` job). Publishing with provenance through `release.yml`, like
  the server image (OWN-19), is a later change, once G25 has passed.
- Image contents: one static musl binary, `/usr/local/bin/veritra-notify`,
  on `scratch`. TLS roots are bundled in the binary. There is no shell.
- Label `org.veritra.unreviewed=true`.
- Runs as user `65532:65532`. Entrypoint `veritra-notify`, default command
  `run`.

## Deployment shape

| Item | Value |
|---|---|
| Kind | `Deployment`, `replicas: 1`, `strategy: {type: Recreate}` |
| One instance | Required. The state directory is locked (`state.lock`). A second pod on the same volume exits with code 4, and the server's one-device model would fork otherwise. `Recreate` stops the old pod before the new one starts. |
| Volume | A `ReadWriteOnce` PVC mounted at `/state`. 1 GiB is ample: the sealed state is under 1 MiB for one group. It must persist across restarts: losing it means re-enrolment. |
| Security context | `runAsNonRoot`, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, all capabilities dropped |
| Resources | requests `cpu: 10m`, `memory: 32Mi`; limits `memory: 128Mi` |
| Probe | `livenessProbe` and `readinessProbe`: `httpGet` on `/healthz`, the port from `VERITRA_NOTIFY_HEALTH_ADDR` (e.g. 8080), `periodSeconds: 30`, `failureThreshold: 3` |
| Service | None. The probe port is reached by the kubelet only; no `Service` or `Ingress` exposes it. |
| Egress (NetworkPolicy) | TCP 443 to the Veritra server's host, the Grafana Cloud stack host, `api.github.com` and `healthchecks.io`; DNS. Nothing else. |

### Environment

| Variable | Required | Meaning |
|---|---|---|
| `VERITRA_NOTIFY_ACCEPT_UNREVIEWED` | yes | Must be `1`. Any other value refuses to start. |
| `VERITRA_NOTIFY_SERVER` | yes | The Veritra server, `https://…` (the one permanent hostname) |
| `VERITRA_NOTIFY_STATE_DIR` | set in the image | `/state` |
| `VERITRA_NOTIFY_STATE_KEY_FILE` | yes | Path of the state key (see Secrets) |
| `VERITRA_NOTIFY_HEALTH_ADDR` | yes in k3s | `$(POD_IP):8080` from the downward API. `0.0.0.0` and `::` are refused, so it never listens on every interface. |
| `VERITRA_NOTIFY_POLL_SECONDS` | no | Cycle length, default 60 (5 to 3600) |
| `VERITRA_NOTIFY_MAX_PER_WINDOW` | no | Messages per 10 minutes, default 10 (2 to 100) |
| `VERITRA_NOTIFY_CONVERSATION` | no | The conversation to post in. Default: the only conversation the bot is in. With none, or more than one, it waits and sends nothing. |
| `VERITRA_NOTIFY_DEADMAN_URL_FILE` | no | File holding the Healthchecks ping URL. The URL is a secret. |
| `VERITRA_NOTIFY_GRAFANA_ALERTS_URL` | with Grafana | The Alertmanager-compatible alerts endpoint, e.g. `https://<stack>.grafana.net/api/alertmanager/grafana/api/v2/alerts` |
| `VERITRA_NOTIFY_GRAFANA_TOKEN_FILE` | with Grafana | Read-only (Viewer) service-account token |
| `VERITRA_NOTIFY_GITHUB_REPO` | with GitHub | `owner/name` of the Infra repository |
| `VERITRA_NOTIFY_GITHUB_TOKEN_FILE` | with GitHub | Fine-grained token for that one repository: Issues read-only, Pull requests read-only, Metadata read-only |
| `VERITRA_NOTIFY_GITHUB_ALERT_LABEL` | no | Default `alert`. Labels `severity:<level>` and `service:<name>` on the issue fill those fields. |
| `VERITRA_NOTIFY_GITHUB_HEALTH_ISSUE` | no | Number of the pinned "Daily health" issue. The first read only records existing comments; later comments are sent. Up to 3,000 comments are read; past that the source fails (and the dead-man ping stops) until the issue is rotated. |
| `VERITRA_NOTIFY_GITHUB_ONCALL_AUTHOR` | no | Login of the on-call workflow's pull requests, default `github-actions[bot]` |
| `VERITRA_NOTIFY_HEALTHCHECKS_KEY_FILE` | with Healthchecks | Read-only API key |
| `VERITRA_NOTIFY_ENROLLMENT_CODE_FILE` | `enrol` only | The one-time enrolment code |
| `VERITRA_NOTIFY_OWNER_KEY` | `enrol` only | The owner **public** key, 64 hex characters (see Enrol) |
| `VERITRA_NOTIFY_OWNER_SECRET_FILE` | `retire` only, on the owner's machine | The owner secret. Never put it on the bot's host. |

Source and dead-man URLs must be `https://`. Plain `http://` is accepted only
for loopback, which is used by local tests.

### Secrets

Every secret is a file mounted from a Kubernetes `Secret`, read-only, mode
`0400`. None is ever an argument, and none comes from the environment.

| File | Content |
|---|---|
| state key | 32 random bytes, or 64 hex characters, e.g. `head -c 32 /dev/urandom`. It seals the MLS state and the bot's state. Keep a copy in the owner's password manager. Without it the state cannot be opened, and that means re-enrolment. |
| Grafana token, GitHub token, Healthchecks key, dead-man URL | One value each |
| enrolment code | Only for the one-time `enrol` job; delete it afterwards |

### Logs

- JSON lines on stderr: an event name, IDs (account, device, conversation,
  action) and counts.
- Never message text, alert text, tokens, URLs, request bodies or
  addresses.
- Exit codes:
  - 2: configuration
  - 3: refused (gate, revoked, or the server said no)
  - 4: state (locked, rolled back, unreadable)
  - 5: sync stopped (I33) or the server asks for recovery

## Enrol (once)

0. On their own machine, the owner runs `veritra-notify owner-key`. It prints
   an `owner_secret` and an `owner_public` key and contacts nobody. The secret
   goes into the owner's password manager: it is the only thing that can end
   this bot for good. The bot gets the public key, and it cannot be changed
   later.
1. An owner or admin creates the service account and gets a one-time
   enrolment code. In the app: Settings › Administration › Bots, confirm the
   password, enter a name such as `alerts`, Create bot. The app calls it the
   setup code. It shows the code once and does not store it, and lists the
   bot only after step 2. The app clears a code copied with Copy from the
   clipboard about 90 seconds later if it is in front then, otherwise when it
   is next in front, and not at all if it is closed before that. The same by hand:
   - `POST /api/v1/service-accounts` with `{"username": "alerts"}`;
   - the owner signs in within the last 5 minutes first;
   - the code is returned once, lasts 24 hours by default (`expires_in_seconds`
     sets 60 seconds to 7 days), and is stored only as a hash;
   - a code that went to the wrong place is cancelled on the same screen, or
     with `DELETE /api/v1/service-accounts/enrollment-codes/{id}`; the `id` is
     in `GET /api/v1/service-accounts`.

   The service account is owned by the owner's account. It has no password
   and can never sign in with one.
2. Put the code in a Secret. Run the image once as a `Job` with the same
   volume and state key, `VERITRA_NOTIFY_OWNER_KEY`, and the args `enrol`.
   - It creates the MLS device and signs its L1 genesis device list.
   - It registers, signs in by challenge, and publishes key packages.
   - It prints the account and device IDs.
3. Delete the code Secret, then start the Deployment.
4. In the app, the owner creates a two-member group, "Server alerts", and
   adds the bot's account. Only a conversation admin can add a service
   account, and a service account can never be in a DM (D106, D142).
   - The app adds the bot's device once its signed list is approved.
   - Members see the server-authored **service** label next to the bot.
     It is a label only, not a verification.
5. The owner verifies the bot like any contact:
   - `veritra-notify status` (a one-off `Job`) prints each conversation's
     60-digit safety number;
   - the owner compares it with the number the app shows for "Server
     alerts".

## Revoke and re-enrol

- **Revoke:** in the app, Settings › Administration › Bots, confirm the
  password, then Revoke next to the bot. By hand, the owner calls
  `DELETE /api/v1/service-accounts/{account}/devices/{device}`. A recent
  sign-in is required, and the call answers 204. `GET /api/v1/service-accounts`
  lists the owner's bots and their devices.
  - The device's sessions die, and its sign-in challenge is refused.
  - Group members remove its leaf through the normal revocation commit.
  - The next cycle gets 401 and exits with code 3. No further notice is
    delivered.
  - Revoke is not Retire: the app has no Retire. The Bots screen says so.
- **Retire (final):** revoking works on the server only. The bot's own signed
  device list still names the device, so after a compromise, or whenever the
  bot is not coming back, the owner also signs its end:
  1. Save the answer of
     `GET /api/v1/accounts/{account}/device-list?after=0` in a file.
  2. On the owner's machine:
     `veritra-notify retire {account} < list.json > retire.json`, with
     `VERITRA_NOTIFY_OWNER_SECRET_FILE` set.
  3. `POST /api/v1/service-accounts/{account}/retire` with `retire.json`, after
     a recent sign-in. It answers 204 and revokes the device too, so it can
     replace the `DELETE` above. If the answer is lost, send it again.

  An app or bot that has seen this never approves the device again, whatever
  the server says. Keep `retire.json`: after a server restore from an older
  backup, send it once more.
- **Lost or rolled-back state is refused.**
  - A missing `state.root` next to `state.counter`, a root older than the
    counter, or a file in `records/` that is missing or not the one the root
    names, exits with code 4. Back up and restore the volume as a whole.
  - A rollback of the whole volume cannot be seen locally. It shows instead
    as the server refusing the cursor (exit 5) or as MLS epochs the device
    no longer has (the conversation pauses).
  - The bot never re-creates an identity in a directory that held one.
- **Re-enrolment**, after lost state, a lost key or a compromise:
  1. Retire the old bot (above).
  2. Wipe the volume.
  3. Create a new enrolment code. A code always creates a new service
     account, with a new username, so the old and new bot never share an
     identity. Optionally suspend the old account:
     `PATCH /api/v1/service-accounts/{id}/status` with
     `{"status":"suspended"}`.
  4. Run `enrol` again.
  5. In "Server alerts", the owner removes the old bot and adds the new one,
     then compares the new safety number.

- **State from an older bot.** A volume that still holds `state.sealed` (one
  file for everything) is moved to `state.root` and `records/` at the first
  start, once. A bot version from before 2026-12-31 then refuses the volume
  (exit 4), so take a copy first if you may want to go back; do not run the
  copy once the new version has sent anything.

## Known limits (for the independent review)

- **Very large groups.** Each group is stored on its own, up to about 2,000
  devices. An invitation or change past that pauses that conversation
  (`paused` in the log) and leaves the others working. After an invitation,
  adding the bot again once the group is smaller clears the pause. After a
  change to a group the bot was already in, it does not: the bot never lets an
  invitation replace a group it still holds (`docs/crypto.md`, "Rejoining a
  conversation"). Enrol a new bot for that conversation.
- **Queue limits.** At most 1,000 messages or 8 MiB wait for delivery. Past
  that a cycle fails with `OutboxFull`, nothing new is queued, `/healthz` and
  the dead-man ping stop, and the bot carries on once the server takes
  messages again.
- **Retiring needs the owner key.** A bot enrolled without one, or whose
  owner secret is lost, can only be revoked on the server, and its own signed
  list keeps naming the device. Enrol a new bot and remove the old one from the
  group. A client the server never shows the retirement to does not know of it
  (`docs/designs/L1-bot-retirement.md`).
- **Role changes are not judged.** The bot does not judge C4 role changes
  in the commits it applies (D141). It acts on no roles.

## What the bot never does

- It never commits to the group. A service device is never elected
  coordinator (D141).
- It never acts on message text, and never asks for more than the `sync`,
  `messages:send` and `conversations:join` scopes. Its tokens last 15
  minutes and never satisfy recent-auth routes.
- It never reads a token from an argument, and never logs one.
