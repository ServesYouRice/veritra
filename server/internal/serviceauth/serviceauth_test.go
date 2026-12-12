package serviceauth

import (
	"bytes"
	"crypto/ed25519"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

type vector struct {
	AccountID    string `json:"account_id"`
	DeviceID     string `json:"device_id"`
	ChallengeHex string `json:"challenge_hex"`
	MessageHex   string `json:"message_hex"`
	PublicKeyHex string `json:"public_key_hex"`
	SeedHex      string `json:"seed_hex"`
	SignatureHex string `json:"signature_hex"`
}

func loadVector(t *testing.T) (vector, []byte, []byte, []byte, []byte) {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "testing", "vectors", "service-auth-v1.json"))
	if err != nil {
		t.Fatalf("read shared vector: %v", err)
	}
	var v vector
	if err := json.Unmarshal(raw, &v); err != nil {
		t.Fatal(err)
	}
	unhex := func(s string) []byte {
		b, err := hex.DecodeString(s)
		if err != nil {
			t.Fatal(err)
		}
		return b
	}
	return v, unhex(v.ChallengeHex), unhex(v.MessageHex), unhex(v.PublicKeyHex), unhex(v.SignatureHex)
}

// The Go verifier builds the Rust signer's exact bytes and accepts its
// signature (testing/vectors/service-auth-v1.json).
func TestSharedVector(t *testing.T) {
	v, challenge, message, publicKey, signature := loadVector(t)
	got, err := Message(challenge, v.AccountID, v.DeviceID)
	if err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got, message) {
		t.Fatalf("message = %x, want %x", got, message)
	}
	seed, _ := hex.DecodeString(v.SeedHex)
	key := ed25519.NewKeyFromSeed(seed)
	if !bytes.Equal(key.Public().(ed25519.PublicKey), publicKey) {
		t.Fatal("seed does not give the vector's public key")
	}
	if !bytes.Equal(ed25519.Sign(key, got), signature) {
		t.Fatal("signature differs from the vector's")
	}
	if err := Verify(publicKey, challenge, v.AccountID, v.DeviceID, signature); err != nil {
		t.Fatalf("vector signature refused: %v", err)
	}
}

func TestVerifyRefusesEverythingElse(t *testing.T) {
	v, challenge, _, publicKey, signature := loadVector(t)
	flip := func(b []byte, i int) []byte {
		out := append([]byte(nil), b...)
		out[i] ^= 1
		return out
	}
	cases := map[string]func() error{
		"other device":      func() error { return Verify(publicKey, challenge, v.AccountID, v.DeviceID+"x", signature) },
		"other account":     func() error { return Verify(publicKey, challenge, "acct_other", v.DeviceID, signature) },
		"other challenge":   func() error { return Verify(publicKey, flip(challenge, 0), v.AccountID, v.DeviceID, signature) },
		"flipped signature": func() error { return Verify(publicKey, challenge, v.AccountID, v.DeviceID, flip(signature, 10)) },
		"other key":         func() error { return Verify(flip(publicKey, 3), challenge, v.AccountID, v.DeviceID, signature) },
		"short key":         func() error { return Verify(publicKey[:31], challenge, v.AccountID, v.DeviceID, signature) },
		"long key":          func() error { return Verify(append(publicKey, 0), challenge, v.AccountID, v.DeviceID, signature) },
		"short signature":   func() error { return Verify(publicKey, challenge, v.AccountID, v.DeviceID, signature[:63]) },
		"long signature":    func() error { return Verify(publicKey, challenge, v.AccountID, v.DeviceID, append(signature, 0)) },
		"empty signature":   func() error { return Verify(publicKey, challenge, v.AccountID, v.DeviceID, nil) },
	}
	for name, check := range cases {
		if err := check(); err == nil {
			t.Errorf("%s: accepted", name)
		}
	}
}

func TestMessageBounds(t *testing.T) {
	long := string(bytes.Repeat([]byte("a"), MaxIDBytes+1))
	for name, args := range map[string]struct {
		challenge         []byte
		account, deviceID string
	}{
		"short challenge": {make([]byte, MinChallengeBytes-1), "a", "d"},
		"long challenge":  {make([]byte, MaxChallengeBytes+1), "a", "d"},
		"empty account":   {make([]byte, 32), "", "d"},
		"empty device":    {make([]byte, 32), "a", ""},
		"long account":    {make([]byte, 32), long, "d"},
		"long device":     {make([]byte, 32), "a", long},
	} {
		if _, err := Message(args.challenge, args.account, args.deviceID); !errors.Is(err, ErrInvalidInput) {
			t.Errorf("%s: err = %v, want ErrInvalidInput", name, err)
		}
	}
	for _, size := range []int{MinChallengeBytes, MaxChallengeBytes} {
		if _, err := Message(make([]byte, size), "a", "d"); err != nil {
			t.Errorf("challenge of %d bytes refused: %v", size, err)
		}
	}
}
