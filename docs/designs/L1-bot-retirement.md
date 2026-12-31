# L1: ending a bot's device list (owner key, crypto ABI 30)

Status: built 2026-12-28, waiting for the independent review with the rest of
L1 and the bot slice (G25).

## The gap

An account's approved-device list (L1) can only be changed by a device on it
or by its recovery key. A bot has one device and no recovery key. Revoking a
bot on the server therefore left its device on the signed list. If the
device's key was stolen, a dishonest server could add a leaf with that key to
a group again, and every client's check would still accept it.

## What was built

- A bot's genesis may name an **owner key**: an Ed25519 public key. The
  owner keeps the secret and the bot never sees it. `veritra-notify owner-key`
  makes one, and `enrol` refuses to run without it.
- **Change 8, retire.** Signer kind 3 (the owner key), no entries, no
  franking keys, the same owner key. It says "no device of this bot is
  approved from here on".
- **The owner key never changes.** No later version may set, replace or drop
  it, so the holder of the bot's key cannot get rid of it. A list with an
  owner key never has a recovery key.
- **Nothing follows a retirement.** Every other change needs a signer that is
  listed (there is none) or a recovery key (there is none), and a second
  retirement is refused.

Bytes, in format 3 (docs/crypto.md): the byte that was `has_recovery` is a key
kind (0 none, 1 recovery key, 3 owner key), `count` is 0 in change 8 and only
there, and signer kind 3 carries a 64-byte Ed25519 signature over the usual
signed message. Every statement that uses none of this is byte for byte what it
was. Vector: `testing/vectors/l1-owner-key-v1.json` (Rust, Go, Dart, SDK).

## Which version wins

Clients pin the newest version they verified and treat another validly signed
version at the same place as a conflict. A retirement is different, because
only the owner can sign one and the genesis fixes the owner key:

| A client has pinned | The server shows | Result |
|---|---|---|
| any version | a retirement on top of it | pinned: retired |
| a version the bot's key signed | a retirement on an earlier version of the same list | pinned: retired, not a conflict |
| a longer list | a shorter one that ends in a retirement | pinned: retired |
| a list in conflict | a list that ends in a retirement | still refused; the person's conflict reset accepts it |
| a retirement | anything | stays retired, no request is made |
| any version | a retirement of a list with another genesis | nothing changes |

So a thief who signs versions of their own first gains nothing, and an answer
that was already on its way when the retirement was stored cannot undo it: the
stores refuse to move a retired pin, whatever version the write expects.

After a retirement no client adds the device or approves its leaf, and the
bot kit refuses to send into a group that still holds it.

## Server

`POST /api/v1/service-accounts/{id}/retire` takes the signed version. In one
transaction it revokes every live device of the bot and stores the version.
The same version again answers 204 and changes nothing, so a lost answer can be
retried. A bot that was only revoked can be retired later. Whoever may
retire the bot (its owner, or an active instance owner or admin) may read the
bot's list without sharing a chat with it, since the tool needs the list to
sign. That reading is for bots only: a role opens no person's list. Migration 0100 widens the stored `change` value and is a contract step.

## Limits

- A client that was never shown the retirement does not know of it. As with
  every device-list change, a dishonest server can hold it back. It cannot
  take it back once a client has seen it.
- Only the bot's own account is told of a new list version. The apps of the
  other members read the bot's list when the revocation of its device
  arrives, before they apply the commit that removes it. An app that shares
  no chat with the bot reads it the next time it needs the list. A read that
  fails is repeated before the next decision that needs the list.
- A bot enrolled without an owner key (before this change, or by another
  tool) cannot be retired. Enrol a new one.
- Whoever holds the owner secret can end the bot, and nothing else: the key
  can add no device and reads no message.
- A lost owner secret means the bot can only be revoked on the server, as
  before.
