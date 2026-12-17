// Package serviceauth checks a service device's answer to a sign-in
// challenge (M6, docs/sdk.md §5, docs/crypto.md "M6 service sign-in
// signer"). The device signs
//
//	"veritra-service-auth-v2" || u16be len(challenge) || challenge
//	  || u16be len(account_id) || account_id || u16be len(device_id) || device_id
//
// with the ML-DSA-87 key of its MLS credential (D145): the signing key the
// server stored for the device at enrollment. The rule is devicesig's, the
// one every other device signature outside MLS follows.
// crypto/rust/src/service_auth.rs builds the same bytes;
// testing/vectors/service-auth-v2.json pins both. Version 1 (the same layout
// under "veritra-service-auth-v1", signed with Ed25519) is never built or
// accepted.
package serviceauth

import (
	"encoding/binary"
	"errors"

	"private-messenger/server/internal/devicesig"
)

// Label is the domain label every signed message starts with.
const Label = "veritra-service-auth-v2"

const (
	// MinChallengeBytes and MaxChallengeBytes bound a challenge, as the
	// signer does.
	MinChallengeBytes = 16
	MaxChallengeBytes = 256
	// MaxIDBytes bounds an account or device id.
	MaxIDBytes = 128
)

var (
	// ErrInvalidInput is a challenge or id outside the signer's bounds.
	ErrInvalidInput = errors.New("serviceauth: invalid challenge or id")
	// ErrBadSignature is a key, signature or message that does not verify.
	ErrBadSignature = errors.New("serviceauth: signature does not verify")
)

// Message returns the exact bytes a device signs for challenge.
func Message(challenge []byte, accountID, deviceID string) ([]byte, error) {
	if len(challenge) < MinChallengeBytes || len(challenge) > MaxChallengeBytes {
		return nil, ErrInvalidInput
	}
	for _, id := range []string{accountID, deviceID} {
		if len(id) == 0 || len(id) > MaxIDBytes {
			return nil, ErrInvalidInput
		}
	}
	out := make([]byte, 0, len(Label)+6+len(challenge)+len(accountID)+len(deviceID))
	out = append(out, Label...)
	for _, part := range [][]byte{challenge, []byte(accountID), []byte(deviceID)} {
		out = binary.BigEndian.AppendUint16(out, uint16(len(part)))
		out = append(out, part...)
	}
	return out, nil
}

// Verify checks signature over Message(challenge, accountID, deviceID) with
// publicKey. A key that is not devicesig.PublicKeySize (2592) bytes or a
// signature that is not devicesig.SignatureSize (4627) bytes is refused
// before any verification, so an Ed25519-era key or signature never
// reaches it.
func Verify(publicKey, challenge []byte, accountID, deviceID string, signature []byte) error {
	if len(publicKey) != devicesig.PublicKeySize || len(signature) != devicesig.SignatureSize {
		return ErrBadSignature
	}
	message, err := Message(challenge, accountID, deviceID)
	if err != nil {
		return err
	}
	if !devicesig.Verify(publicKey, message, signature) {
		return ErrBadSignature
	}
	return nil
}
