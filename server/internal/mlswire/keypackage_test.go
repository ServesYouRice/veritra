package mlswire_test

import (
	"bytes"
	"encoding/binary"
	"testing"

	"private-messenger/server/internal/mlswire"
	"private-messenger/server/internal/mlswire/mlswiretest"
)

func TestValidateKeyPackageAcceptsClientAndSyntheticPackages(t *testing.T) {
	if err := mlswire.ValidateKeyPackage(mlswiretest.OpenMLSKeyPackage()); err != nil {
		t.Fatalf("client-made OpenMLS key package rejected: %v", err)
	}
	for i := 0; i < 100; i++ {
		if err := mlswire.ValidateKeyPackage(mlswiretest.KeyPackage()); err != nil {
			t.Fatalf("synthetic key package rejected: %v", err)
		}
	}
	if err := mlswire.ValidateKeyPackage(build(nil)); err != nil {
		t.Fatalf("test builder's default package rejected: %v", err)
	}
}

// D145: the one suite is MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87.
// Genuine key packages of the classical suite 0x0001 that clients made
// before it, and any other suite, are refused.
func TestValidateKeyPackageRefusesEveryOtherSuite(t *testing.T) {
	for name, kp := range map[string][]byte{
		"classical client package":        mlswiretest.ClassicalKeyPackage(),
		"classical ABI 20 client package": mlswiretest.ClassicalKeyPackageABI20(),
	} {
		if err := mlswire.ValidateKeyPackage(kp); err == nil {
			t.Errorf("%s accepted", name)
		}
		if _, err := mlswire.LeafSignatureKey(kp); err == nil {
			t.Errorf("%s: leaf key read", name)
		}
	}
	// Every other suite code, with this suite's sizes, is refused; so is
	// the classical suite with its own sizes.
	for _, suite := range []uint16{0x0000, 0x0001, 0x0002, 0x0003, 0x0004, 0x0005, 0x0006, 0x0007, 0x0904, 0x0905, 0x0907, 0x0a0a, 0xffff} {
		if mlswire.ValidateKeyPackage(build(func(k *keyPackage) { k.suite = suite })) == nil {
			t.Errorf("suite %#04x accepted", suite)
		}
	}
	classical := build(func(k *keyPackage) {
		k.suite = 1
		k.initKey, k.encryptionKey, k.signatureKey = make([]byte, 32), make([]byte, 32), make([]byte, 32)
		k.leafSignature, k.signature = make([]byte, 64), make([]byte, 64)
	})
	if mlswire.ValidateKeyPackage(classical) == nil {
		t.Error("classical-suite layout accepted")
	}
}

// C4 (ABI 20): every client key package advertises the role-record
// GroupContext extension 0xF0C4 in its leaf capabilities, and the server
// must keep accepting it (and reading its leaf key) exactly as before.
func TestValidateKeyPackageAcceptsTheRoleRecordCapability(t *testing.T) {
	abi20 := mlswiretest.OpenMLSKeyPackage()
	if err := mlswire.ValidateKeyPackage(abi20); err != nil {
		t.Fatalf("client key package rejected: %v", err)
	}
	// The capability is really there: extensions list {0xF0C4, 0xF0A2,
	// 0xF0B6}, between the cipher suites {0x0906} and the empty proposals
	// list.
	capabilities := []byte{0x02, 0x09, 0x06, 0x06, 0xf0, 0xc4, 0xf0, 0xa2, 0xf0, 0xb6, 0x00}
	if !bytes.Contains(abi20, capabilities) {
		t.Fatal("client fixture does not list extension 0xF0C4")
	}
	key, err := mlswire.LeafSignatureKey(abi20)
	if err != nil || len(key) != mlswire.SignaturePublicKeyBytes {
		t.Fatalf("LeafSignatureKey = %x, %v", key, err)
	}
	for n := 0; n < len(abi20); n++ {
		if mlswire.ValidateKeyPackage(abi20[:n]) == nil {
			t.Fatalf("client package truncated to %d bytes accepted", n)
		}
	}
	// Any extension capability list of whole uint16 values passes, the role
	// record's among others; an odd-length one does not.
	for name, list := range map[string][]byte{
		"role record only":     {0xf0, 0xc4},
		"role record and more": {0xf0, 0xc4, 0xf0, 0xc5, 0x0a, 0x0a},
	} {
		if err := mlswire.ValidateKeyPackage(build(func(k *keyPackage) { k.capabilities[2] = list })); err != nil {
			t.Errorf("%s rejected: %v", name, err)
		}
	}
	if mlswire.ValidateKeyPackage(build(func(k *keyPackage) { k.capabilities[2] = []byte{0xf0, 0xc4, 0x00} })) == nil {
		t.Error("odd-length extension capability list accepted")
	}
}

func TestValidateKeyPackageRejectsNonPackages(t *testing.T) {
	fixture := mlswiretest.OpenMLSKeyPackage()
	cases := map[string][]byte{
		"empty":            nil,
		"64 zero bytes":    make([]byte, 64),
		"4096 zero bytes":  make([]byte, 4096),
		"placeholder text": bytes.Repeat([]byte("owner-key-package"), 8),
		"trailing byte":    append(append([]byte(nil), fixture...), 0),
		"doubled":          append(append([]byte(nil), fixture...), fixture...),
		"over 48 KiB":      append(append([]byte(nil), fixture...), make([]byte, 48<<10)...),
	}
	for name, value := range cases {
		if err := mlswire.ValidateKeyPackage(value); err == nil {
			t.Errorf("%s accepted", name)
		}
	}
	for n := 0; n < len(fixture); n++ {
		if err := mlswire.ValidateKeyPackage(fixture[:n]); err == nil {
			t.Fatalf("package truncated to %d of %d bytes accepted", n, len(fixture))
		}
	}
}

func TestValidateKeyPackageRejectsMalformedFields(t *testing.T) {
	fixture := mlswiretest.OpenMLSKeyPackage()
	// fixture[4:6] is the two-byte length (1568) of init_key.
	if fixture[4] != 0x46 || fixture[5] != 0x20 {
		t.Fatalf("fixture layout changed: init_key length bytes %#x %#x", fixture[4], fixture[5])
	}
	splice := func(length []byte) []byte {
		out := append([]byte(nil), fixture[:4]...)
		out = append(out, length...)
		return append(out, fixture[6:]...)
	}
	cases := map[string][]byte{
		"version 2":                   build(func(k *keyPackage) { k.version = 2 }),
		"cipher suite 3":              build(func(k *keyPackage) { k.suite = 3 }),
		"classical cipher suite 1":    build(func(k *keyPackage) { k.suite = 1 }),
		"short init key":              build(func(k *keyPackage) { k.initKey = make([]byte, 1567) }),
		"X25519-size init key":        build(func(k *keyPackage) { k.initKey = make([]byte, 32) }),
		"long encryption key":         build(func(k *keyPackage) { k.encryptionKey = make([]byte, 1569) }),
		"short signature key":         build(func(k *keyPackage) { k.signatureKey = make([]byte, 2591) }),
		"Ed25519-size signature key":  build(func(k *keyPackage) { k.signatureKey = make([]byte, 32) }),
		"x509 credential":             build(func(k *keyPackage) { k.credentialType = 2 }),
		"empty identity":              build(func(k *keyPackage) { k.identity = nil }),
		"odd capability list":         build(func(k *keyPackage) { k.capabilities[1] = []byte{0, 1, 0} }),
		"update leaf source":          build(func(k *keyPackage) { k.leafSource = 2 }),
		"short leaf signature":        build(func(k *keyPackage) { k.leafSignature = make([]byte, 4626) }),
		"Ed25519-size leaf signature": build(func(k *keyPackage) { k.leafSignature = make([]byte, 64) }),
		"long package signature":      build(func(k *keyPackage) { k.signature = make([]byte, 4628) }),
		"truncated extension":         build(func(k *keyPackage) { k.extensions = []byte{0x00} }),
		"duplicate extension":         build(func(k *keyPackage) { k.extensions = []byte{0, 10, 0, 0, 10, 0} }),
		"duplicate leaf extension":    build(func(k *keyPackage) { k.leafExtensions = []byte{0, 3, 1, 9, 0, 3, 0} }),
		"four-byte length for 1568":   splice([]byte{0x80, 0, 0x06, 0x20}),
		"length prefix 0b11":          splice([]byte{0xc0, 0, 0, 0, 0, 0, 0x06, 0x20}),
		"two-byte length for 2": bytes.Replace(fixture, []byte{0x02, 0x00, 0x01, 0x02, 0x09, 0x06},
			[]byte{0x40, 0x02, 0x00, 0x01, 0x02, 0x09, 0x06}, 1),
		"length past end of package": splice([]byte{0x7f, 0xff}),
	}
	for name, value := range cases {
		if err := mlswire.ValidateKeyPackage(value); err == nil {
			t.Errorf("%s accepted", name)
		}
	}
	// Unknown and GREASE values in extensions and capabilities still pass.
	grease := build(func(k *keyPackage) {
		k.capabilities[2] = []byte{0x0a, 0x0a, 0xfa, 0xfa}
		k.extensions = []byte{0x0a, 0x0a, 0x00, 0xfa, 0xfa, 0x02, 0x01, 0x02}
		k.leafExtensions = []byte{0x00, 0x0a, 0x01, 0xff}
	})
	if err := mlswire.ValidateKeyPackage(grease); err != nil {
		t.Fatalf("package with unknown extension and capability values rejected: %v", err)
	}
}

// FuzzValidateKeyPackage checks that no input panics the parser and that
// whatever it accepts stops being accepted once a byte is added or removed.
func FuzzValidateKeyPackage(f *testing.F) {
	f.Add(mlswiretest.OpenMLSKeyPackage())
	f.Add(mlswiretest.ClassicalKeyPackage())
	f.Add(mlswiretest.KeyPackage())
	f.Add(build(nil))
	f.Add(make([]byte, 64))
	f.Fuzz(func(t *testing.T, b []byte) {
		if mlswire.ValidateKeyPackage(b) != nil {
			return
		}
		if mlswire.ValidateKeyPackage(append(append([]byte(nil), b...), 0)) == nil {
			t.Fatal("accepted package still accepted with a trailing byte")
		}
		if mlswire.ValidateKeyPackage(b[:len(b)-1]) == nil {
			t.Fatal("accepted package still accepted with its last byte removed")
		}
	})
}

type keyPackage struct {
	version, suite, credentialType uint16
	initKey, encryptionKey         []byte
	signatureKey, identity         []byte
	capabilities                   [5][]byte
	leafSource                     byte
	leafExtensions, leafSignature  []byte
	extensions, signature          []byte
}

// build encodes a key package field by field; edit changes the defaults,
// which form a valid package. Extension fields hold the already-encoded
// contents of the extensions vector.
func build(edit func(*keyPackage)) []byte {
	k := keyPackage{
		version: 1, suite: 0x0906, credentialType: 1,
		initKey: make([]byte, 1568), encryptionKey: make([]byte, 1568), signatureKey: make([]byte, 2592),
		identity:      []byte("identity"),
		capabilities:  [5][]byte{{0, 1}, {0x09, 0x06}, nil, nil, {0, 1}},
		leafSource:    1,
		leafSignature: make([]byte, 4627), signature: make([]byte, 4627),
	}
	if edit != nil {
		edit(&k)
	}
	var b []byte
	b = binary.BigEndian.AppendUint16(b, k.version)
	b = binary.BigEndian.AppendUint16(b, k.suite)
	b = vector(b, k.initKey)
	b = vector(b, k.encryptionKey)
	b = vector(b, k.signatureKey)
	b = binary.BigEndian.AppendUint16(b, k.credentialType)
	b = vector(b, k.identity)
	for _, list := range k.capabilities {
		b = vector(b, list)
	}
	b = append(b, k.leafSource)
	b = append(b, make([]byte, 16)...)
	b = vector(b, k.leafExtensions)
	b = vector(b, k.leafSignature)
	b = vector(b, k.extensions)
	return vector(b, k.signature)
}

func vector(b, value []byte) []byte {
	if len(value) >= 1<<6 {
		return append(append(b, 0x40|byte(len(value)>>8), byte(len(value))), value...)
	}
	return append(append(b, byte(len(value))), value...)
}

func TestLeafSignatureKeyReadsTheLeafKey(t *testing.T) {
	key := make([]byte, mlswiretest.SignatureKeyBytes)
	for i := range key {
		key[i] = byte(i + 1)
	}
	got, err := mlswire.LeafSignatureKey(mlswiretest.KeyPackageWithSignatureKey(key))
	if err != nil || string(got) != string(key) {
		t.Fatalf("LeafSignatureKey = %x, %v; want %x", got, err, key)
	}
	if _, err := mlswire.LeafSignatureKey(mlswiretest.OpenMLSKeyPackage()); err != nil {
		t.Fatalf("client key package: %v", err)
	}
	if _, err := mlswire.LeafSignatureKey([]byte("not a key package")); err == nil {
		t.Fatal("garbage accepted")
	}
}
