package storage

import (
	"bytes"

	"private-messenger/server/internal/devicesig"
)

// testDeviceKey stands in for a device's ML-DSA-87 signing key (D145): the
// store checks only its length, never the key itself.
func testDeviceKey(fill byte) []byte {
	return bytes.Repeat([]byte{fill}, devicesig.PublicKeySize)
}
