# Local demo

Run Veritra on your own machine: one local server, and apps that talk to it.
The demo uses the real OpenMLS encryption, which has **not** been
independently reviewed yet. The "Demo build · unreviewed encryption" notice
appears before the workspace opens and in Settings → About. Do not use it for
real secrets.

## 1. Start the server

You need Go (the version in `.go-version`). Rust (`rust-toolchain.toml`) is
needed for the apps.

| System | Command |
|---|---|
| Linux, macOS | `scripts/demo.sh` |
| Windows | `powershell -File scripts\demo.ps1` |

It prints the server URL (`http://localhost:8080`) and a setup token.

- `--reset` (`-Reset` on Windows) wipes the demo data.
- `--port 9000` (`-Port 9000`) uses another port.
- Data is kept in `data/demo`, so accounts and chats survive a restart.

The server only listens on `127.0.0.1`. Nothing outside this machine can
reach it.

**After the post-quantum change (D145, 2026-12-06), reset once.** Groups now
use only the post-quantum MLS suite (ML-KEM-1024 and ML-DSA-87), and device
keys made before it cannot be carried over. Start the server once with
`--reset` (`-Reset`): on old data the server refuses to start (migration
0098 stops at any classical device key, signature or device list, and
changes nothing). Each app must also start fresh: uninstall the phone apps,
or sign out and remove the desktop profile's data, then create the
accounts again. Chats from before the reset are not kept.

## 2. Start an app

Every app runs from `mobile/` with the demo entry point:

```sh
flutter run -t lib/main_demo.dart --dart-define=VERITRA_DEMO=true
```

Without `--dart-define=VERITRA_DEMO=true` the demo entry point refuses to
start.

On Android, also pass `--flavor fdroid` for UnifiedPush, or `--flavor play`
for the build that supports FCM.

| App | Before `flutter run` | Server URL in the app |
|---|---|---|
| Android emulator | `scripts/build-mobile-crypto.sh android`, start the emulator, then `adb reverse tcp:8080 tcp:8080` (the demo script does this if the emulator is already running) | `http://localhost:8080` |
| iOS simulator (macOS) | `scripts/build-mobile-crypto.sh ios` | `http://localhost:8080` |
| Linux desktop | `scripts/build-desktop-crypto.sh linux`; needs GTK 3 and libsecret dev packages and a running keyring (see below) | `http://localhost:8080` |
| Windows desktop | `scripts\build-desktop-crypto.ps1`; needs Visual Studio (Build Tools is enough) with "Desktop development with C++" plus the "C++ ATL" component, Rust, Python 3, and Windows Developer Mode (Settings → System → For developers) so Flutter can link plugins | `http://localhost:8080` |
| macOS desktop | `scripts/build-desktop-crypto.sh macos`; needs Xcode and the `aarch64-apple-darwin` and `x86_64-apple-darwin` Rust targets | `http://localhost:8080` |

Run a desktop app with `flutter run -d linux`, `flutter run -d windows` or
`flutter run -d macos` plus the demo arguments above. CI also builds unsigned
demo bundles for all three (`desktop-linux`, `desktop-windows` and
`desktop-macos` artifacts).

### macOS notes

- Run locally: `scripts/build-desktop-crypto.sh macos`, then from `mobile/`
  `flutter run -d macos -t lib/main_demo.dart --dart-define=VERITRA_DEMO=true`.
- The CI build is unsigned (ad-hoc). Unzip it, then open it the first time
  with right-click → **Open**, or run
  `xattr -dr com.apple.quarantine Veritra.app`.
- The app is sandboxed. It may talk to servers and open files you pick,
  nothing else.
- Unsigned builds cannot use the data protection keychain, so the app keeps
  its database key in the login keychain. macOS may ask for your login
  password after each rebuild.

### Ready-made builds from CI

Every CI run keeps demo builds for 14 days (Actions → the run → Artifacts),
so a phone or tablet needs no toolchain:

| Artifact | Install |
|---|---|
| `veritra-demo-android-…` | `app-play-debug.apk` for arm64 phones and x86_64 emulators: `adb install app-play-debug.apk`, or open it on the phone after allowing installs from that source. Then `adb reverse tcp:8080 tcp:8080` so the app reaches the demo server. |
| `veritra-demo-ios-simulator-…` | Unzip, boot a simulator, then `xcrun simctl install booted Runner.app`. The simulator reaches the demo server on `localhost` directly. A real iPhone needs a signed build from Xcode (your own Apple ID is enough for a development build). |
| `veritra-demo-linux-x64-…`, `veritra-demo-windows-x64-…`, `veritra-demo-macos-…` | Unzip and run the app in the folder (macOS: see the notes above for the first open). |

The connect screen fills in the URL for you.

### Linux notes

- Packages (Debian/Ubuntu): `clang cmake ninja-build pkg-config libgtk-3-dev
  libsecret-1-dev liblzma-dev libnotify-dev
  libayatana-appindicator3-dev libgstreamer1.0-dev
  libgstreamer-plugins-base1.0-dev` (the last two play voice notes).
- The app keeps its database key in the Secret Service keyring (GNOME
  Keyring or KWallet). A normal desktop session has one. Without it the app
  opens its recovery screen instead of starting.
- On Windows you can run the Linux app in WSL2 (WSLg). It reaches a server
  started on Windows at `http://localhost:8080`.

### Two accounts on one computer

Each desktop window needs its own profile, with its own data and keys:

```sh
flutter run -d linux -t lib/main_demo.dart --dart-define=VERITRA_DEMO=true \
  --dart-entrypoint-args=--profile=alice
```

A built app takes `--profile alice` directly. Names are 1-20 lowercase
letters or digits. Opening the same profile twice shows a message instead
of a second copy.

On desktop, Enter sends and Shift+Enter starts a new line. Messages keep
syncing while the window is in the background.

## 3. Demo script

1. First app: the app sees a fresh server. Paste the setup token, pick an
   owner name and password, and tap **Create owner**.
2. Owner: **Settings → Invites → Create invite**. Copy the code.
3. Second app: choose **Join with an invite**, paste the code, pick a name,
   and tap **Join with invite**.
4. Owner: start a direct message with the second account and send a message.
5. Long-press a message (right-click on desktop) to react, reply, copy, or,
   for your own messages, edit or delete.
6. Add a third account the same way and create a group with all three.

## Offline

Stop the server (Ctrl+C) and the apps keep working from what is on the
device: the chat list, every message this device has read or sent, and
reactions and edits. New messages queue with a "Sending" bubble. Start the
server again and they go out on their own, and each app catches up on what
it missed.

## Limits of the demo

- Members can be added to and removed from groups, and devices linked, since
  Stage 5 (D28). A device sees messages from the moment it joined, not
  earlier ones. Groups created before Stage 5 cannot change members; start a
  new group.
- Calls are in the demo (B5 one-to-one, B6 group rooms) but need two extra
  services you run yourself: a coturn-compatible TURN service for one-to-one
  calls (`PRIVATE_MESSENGER_TURN_URLS` and the shared secret, see
  `docs/operations.md`; the demo script does not start one, and without it a
  call fails with "none is configured") and a LiveKit server for group rooms
  (`deploy/livekit/livekit.example.yaml`). Camera and screen share are built
  for every platform but not yet run on a device or a desktop session (S1):
  the camera is meant to work everywhere; a screen share is meant to work on
  desktops (you pick a screen or window; Linux is X11, Wayland is unconfirmed)
  and on Android debug builds (system consent screen, then a notification
  while it runs); iPhones and iPads can watch a share but not send one. A
  phone that goes to the background leaves the room. Attachments work: phones
  open images only; desktops also save other files.
- Cross-machine demos need HTTPS and are not covered yet.
- A demo server database that already ran the first draft of the timed-mute
  migration (`0035_mute_until`) needs a fresh database: that migration is now
  `0036_mute_until`, after the receipts migration `0035`.
- A demo server database started from this branch before the receipts
  migration was finalised (commit `d4059ef`) ran an earlier `0035` and also
  needs a fresh database.

## Automated check

`scripts/test-demo-e2e.sh` starts a throwaway server and runs three real
clients through the same flow: direct message, reply, edit, reaction,
delete, a group of three, adding a member to that group and removing
another, and an app restart. It then stops the server,
restarts an app offline, checks its history, queues a message, starts the
server again and checks the message arrives. CI runs it on every push.

`scripts/test-demo-e2e.ps1` is the Windows twin: the same test with the real
Windows crypto DLL and a server on loopback. The `desktop-windows` CI job runs
it (owner setup, invite, direct message, reply, edit, reaction, delete) before
building the Windows demo app.

## Passkeys and accounts (B7)

Settings, Accounts adds up to five local accounts. Only the open account
syncs or receives notices; each account keeps its own keys, drafts and files.
Two accounts on one server are allowed, with the D93 linkability warning.
The release entry point keeps unavailable messaging for every slot.

Passkeys require operator opt-in and an already enrolled device. They replace
the password only at sign-in. Sensitive settings still require the password.
Linux stays password-only. Apple builds also need their server hostname in
the signed associated-domains entitlement. Before a team-signed build, run
`python3 scripts/passkey-entitlements.py 'chat.example.org' mobile/ios/Runner/Runner.entitlements`
and build with the matching `--dart-define=VERITRA_PASSKEY_DOMAINS=chat.example.org`.
For macOS, apply the script to `mobile/macos/Runner/DebugProfile.entitlements`
or `Release.entitlements`, according to the build configuration. Use an empty
first argument to remove the passkey entitlement again. Default builds have
no associated-domains entitlement. Keep the hostname list identical in the
entitlement and Dart define. Android needs the operator's app association
and signing fingerprint; the app does not enable the passkey plugin's doctor.
