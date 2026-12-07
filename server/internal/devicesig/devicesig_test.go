package devicesig_test

import (
	"bytes"
	"encoding/hex"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/cloudflare/circl/sign/mldsa/mldsa87"

	"private-messenger/server/internal/devicesig"
)

func TestSignAndVerify(t *testing.T) {
	var seed [devicesig.SeedSize]byte
	for i := range seed {
		seed[i] = byte(i)
	}
	signer := devicesig.NewSigner(seed)
	key := signer.PublicKey()
	if len(key) != 2592 {
		t.Fatalf("public key is %d bytes", len(key))
	}
	message := []byte("veritra-test message")
	signature := signer.Sign(message)
	if len(signature) != 4627 {
		t.Fatalf("signature is %d bytes", len(signature))
	}
	if !bytes.Equal(signer.Sign(message), signature) {
		t.Fatal("signing is not deterministic")
	}
	if !devicesig.Verify(key, message, signature) {
		t.Fatal("valid signature refused")
	}
	flipped := append([]byte(nil), signature...)
	flipped[100] ^= 1
	other := devicesig.NewSigner([devicesig.SeedSize]byte{1})
	for name, ok := range map[string]bool{
		"other message":     devicesig.Verify(key, []byte("veritra-test messagf"), signature),
		"flipped signature": devicesig.Verify(key, message, flipped),
		"short key":         devicesig.Verify(key[1:], message, signature),
		"short signature":   devicesig.Verify(key, message, signature[1:]),
		"long signature":    devicesig.Verify(key, message, append(append([]byte(nil), signature...), 0)),
		"other key":         devicesig.Verify(other.PublicKey(), message, signature),
		"Ed25519 sizes":     devicesig.Verify(key[:32], message, signature[:64]),
	} {
		if ok {
			t.Errorf("%s accepted", name)
		}
	}
}

// The key FIPS 204 derives from a seed is the one the other
// implementations derive: the K0 recovery vector
// (testing/vectors/k0-recovery-v1.json, written by k0-recovery-v1.py with
// Python cryptography) pins the ML-DSA-87 public key of seed 0x21 * 32.
func TestKeyFromSeedMatchesTheK0Vector(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "testing", "vectors", "k0-recovery-v1.json"))
	if err != nil {
		t.Fatal(err)
	}
	var vector struct {
		Proof struct {
			SigningKeyHex string `json:"signing_key_hex"`
		} `json:"proof"`
	}
	if err := json.Unmarshal(raw, &vector); err != nil {
		t.Fatal(err)
	}
	var seed [devicesig.SeedSize]byte
	for i := range seed {
		seed[i] = 0x21
	}
	if got := hex.EncodeToString(devicesig.NewSigner(seed).PublicKey()); got != vector.Proof.SigningKeyHex {
		t.Fatalf("public key of seed 0x21*32 differs from the K0 vector")
	}
}

// The standard library and circl are independent ML-DSA-87
// implementations; they must derive the same key from a seed, make the same
// deterministic signature and accept each other's signatures.
func TestStandardLibraryAgreesWithCircl(t *testing.T) {
	var seed [devicesig.SeedSize]byte
	for i := range seed {
		seed[i] = byte(0xa0 + i)
	}
	signer := devicesig.NewSigner(seed)
	circlPublic, circlPrivate := mldsa87.NewKeyFromSeed(&seed)
	if !bytes.Equal(signer.PublicKey(), circlPublic.Bytes()) {
		t.Fatal("public keys differ")
	}
	message := []byte("veritra-test cross-check")
	circlSignature := make([]byte, mldsa87.SignatureSize)
	if err := mldsa87.SignTo(circlPrivate, message, nil, false, circlSignature); err != nil {
		t.Fatal(err)
	}
	signature := signer.Sign(message)
	if !bytes.Equal(signature, circlSignature) {
		t.Fatal("deterministic signatures differ")
	}
	if !devicesig.Verify(signer.PublicKey(), message, circlSignature) {
		t.Fatal("standard library refused circl's signature")
	}
	if !mldsa87.Verify(circlPublic, message, nil, signature) {
		t.Fatal("circl refused the standard library's signature")
	}
}
