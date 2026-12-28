package devicelist

import (
	"crypto/ed25519"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"testing"
)

// The production parse and check over testing/vectors/l1-owner-key-v1.json
// (made by the crypto core, crypto/rust/src/l1_owner_tests.rs): a bot's list
// with an owner key, its retirement and every refusal with its class.
func TestOwnerKeyVector(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "testing", "vectors", "l1-owner-key-v1.json"))
	if err != nil {
		t.Fatal(err)
	}
	var vector struct {
		AccountID             string `json:"account_id"`
		OwnerSeed             string `json:"owner_seed_hex"`
		OwnerPublic           string `json:"owner_public_hex"`
		Genesis               string `json:"genesis_hex"`
		Add                   string `json:"add_hex"`
		RetireAfterGenesis    string `json:"retire_after_genesis_hex"`
		RetireAfterGenesisSum string `json:"retire_after_genesis_hash_hex"`
		RetireAfterAdd        string `json:"retire_after_add_hex"`
		Refused               []struct {
			Name      string  `json:"name"`
			Prev      *string `json:"prev_hex"`
			Statement string  `json:"statement_hex"`
			Error     string  `json:"error"`
		} `json:"refused"`
	}
	if err := json.Unmarshal(raw, &vector); err != nil {
		t.Fatal(err)
	}
	unhex := func(value string) []byte {
		t.Helper()
		out, err := hex.DecodeString(value)
		if err != nil {
			t.Fatal(err)
		}
		return out
	}
	check := func(prev *Statement, statement []byte) (Statement, error) {
		next, err := Parse(statement)
		if err != nil {
			return next, err
		}
		history := History{
			Head:       prev,
			SeenDevice: func(id string) bool { _, ok := prev.Body.Find(id); return ok },
			SeenKey:    func([]byte) bool { return false },
		}
		return next, CheckStep(vector.AccountID, history, next)
	}
	step := func(prev *Statement, value string) *Statement {
		t.Helper()
		next, err := check(prev, unhex(value))
		if err != nil {
			t.Fatal(err)
		}
		return &next
	}

	genesis := step(nil, vector.Genesis)
	if hex.EncodeToString(genesis.Body.OwnerKey) != vector.OwnerPublic {
		t.Fatal("the genesis does not name the owner key")
	}
	retired := step(genesis, vector.RetireAfterGenesis)
	if len(retired.Body.Entries) != 0 || hex.EncodeToString(retired.Hash()) != vector.RetireAfterGenesisSum {
		t.Fatalf("retirement = %+v", retired.Body)
	}
	step(step(genesis, vector.Add), vector.RetireAfterAdd)

	// This package's own signer makes the same bytes.
	seed := ed25519.NewKeyFromSeed(unhex(vector.OwnerSeed))
	if got := hex.EncodeToString(SignOwner(retired.Body, seed)); got != vector.RetireAfterGenesis {
		t.Fatal("SignOwner does not reproduce the vector")
	}

	if len(vector.Refused) != 18 {
		t.Fatalf("%d refusals", len(vector.Refused))
	}
	for _, refused := range vector.Refused {
		var prev *Statement
		if refused.Prev != nil {
			parsed, err := Parse(unhex(*refused.Prev))
			if err != nil {
				t.Fatalf("%s: prev: %v", refused.Name, err)
			}
			prev = &parsed
		}
		_, err := check(prev, unhex(refused.Statement))
		class := "rule"
		switch {
		case err == nil:
			class = "accepted"
		case errors.Is(err, ErrMalformed):
			class = "malformed"
		case errors.Is(err, ErrBadSignature):
			class = "signature"
		}
		if class != refused.Error {
			t.Errorf("%s: got %s (%v), want %s", refused.Name, class, err, refused.Error)
		}
	}
}
