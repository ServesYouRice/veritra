// Package devicesig verifies the signatures a device makes with its MLS
// credential key outside MLS: enrollment proofs, device-link and recovery
// enrollment, L1 device lists, invitation bindings, C4 leave statements, C7
// records and B6 join signatures.
//
// Since owner decision D145 every Veritra MLS group uses one suite,
// MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87 (0x0906), so that key is an
// ML-DSA-87 key (FIPS 204). The rule is the crypto core's
// (crypto/rust/src/device_sig.rs): "pure" ML-DSA-87 with an empty context
// string over the exact message bytes. A key is any 2592-byte encoding and a
// signature must be exactly 4627 bytes. Clients sign deterministically, so a
// signature is a function of the key and the message, which the vectors pin.
package devicesig

import "github.com/cloudflare/circl/sign/mldsa/mldsa87"

const (
	// PublicKeySize is the size of an ML-DSA-87 public key.
	PublicKeySize = mldsa87.PublicKeySize
	// SignatureSize is the size of an ML-DSA-87 signature.
	SignatureSize = mldsa87.SignatureSize
	// SeedSize is the size of the seed a key pair is derived from.
	SeedSize = mldsa87.SeedSize
)

// Verify reports whether signature is a valid ML-DSA-87 signature of message
// under publicKey. It returns false for every failure, a wrong length
// included.
func Verify(publicKey, message, signature []byte) bool {
	if len(publicKey) != PublicKeySize || len(signature) != SignatureSize {
		return false
	}
	var key mldsa87.PublicKey
	if err := key.UnmarshalBinary(publicKey); err != nil {
		return false
	}
	return mldsa87.Verify(&key, message, nil, signature)
}

// Signer is a device key pair from a fixed seed. Only tests, vectors and
// the load tool sign; the server itself never does.
type Signer struct {
	key    *mldsa87.PrivateKey
	public []byte
}

// NewSigner derives the key pair FIPS 204 derives from seed, the same pair
// the crypto core derives from it.
func NewSigner(seed [SeedSize]byte) Signer {
	public, private := mldsa87.NewKeyFromSeed(&seed)
	return Signer{key: private, public: public.Bytes()}
}

// PublicKey returns a copy of the public key.
func (s Signer) PublicKey() []byte {
	return append([]byte(nil), s.public...)
}

// Sign returns the deterministic signature of message, the one clients make.
func (s Signer) Sign(message []byte) []byte {
	signature := make([]byte, SignatureSize)
	if err := mldsa87.SignTo(s.key, message, nil, false, signature); err != nil {
		panic(err)
	}
	return signature
}
