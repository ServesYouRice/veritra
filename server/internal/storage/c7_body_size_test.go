package storage

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"private-messenger/server/internal/devicesig"
)

// The C7 body size rule against the step-2 vector's history_sync lengths and
// the channel-body bounds (docs/designs/C7-channel-history.md, "Server").
func TestC7BodySizeRule(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "..", "..", "testing", "vectors", "c7-primitives-v2.json"))
	if err != nil {
		t.Fatal(err)
	}
	var vector struct {
		Inputs struct {
			BodyPlaintext string `json:"body_plaintext_hex"`
		} `json:"inputs"`
		Outputs struct {
			SealedBody string `json:"sealed_body_hex"`
			Lengths    []struct {
				Channels        int `json:"channels"`
				HistorySyncBody int `json:"history_sync_body"`
			} `json:"lengths"`
		} `json:"outputs"`
	}
	if err := json.Unmarshal(raw, &vector); err != nil {
		t.Fatal(err)
	}
	if len(vector.Outputs.Lengths) == 0 {
		t.Fatal("vector has no lengths")
	}
	// The crypto library seals up to 508 channels; the server caps N at the
	// channel limit of D146 (c7MaxSyncChannels, as the receivers do),
	// so vector entries above it must be refused by both rules.
	sawOverCap := false
	for _, l := range vector.Outputs.Lengths {
		if l.Channels > c7MaxSyncChannels {
			sawOverCap = true
			if C7BodySizeValid(l.HistorySyncBody, true) || c7SyncBodySize(l.HistorySyncBody) {
				t.Fatalf("history_sync body for %d channels (over the %d cap) accepted", l.Channels, c7MaxSyncChannels)
			}
			continue
		}
		if !C7BodySizeValid(l.HistorySyncBody, true) {
			t.Fatalf("history_sync body for %d channels refused at group level", l.Channels)
		}
		if !c7SyncBodySize(l.HistorySyncBody) || c7SyncBodySize(l.HistorySyncBody+1) {
			t.Fatalf("history_sync size rule wrong for %d channels", l.Channels)
		}
	}
	if !sawOverCap {
		t.Fatalf("vector has no entry above the %d-channel cap", c7MaxSyncChannels)
	}
	// The vector seals a short plaintext: the seal adds 60 bytes, and a real
	// body's plaintext carries the sender's ML-DSA-87 signature beside the
	// VAP1 padded to 256-byte blocks, so the framing is 60 + 4,627 (D145).
	plain := len(vector.Inputs.BodyPlaintext) / 2
	if body := len(vector.Outputs.SealedBody) / 2; plain == 0 || body-plain != 60 || c7BodyFraming != 60+devicesig.SignatureSize {
		t.Fatalf("vector sealed body of %d bytes over %d: framing is not %d", body, plain, c7BodyFraming)
	}
	for _, n := range []int{c7BodyFraming + 256, c7BodyFraming + 512, c7BodyFraming + 65536} {
		if !C7BodySizeValid(n, false) {
			t.Fatalf("channel body %d refused", n)
		}
	}
	for _, n := range []int{0, c7BodyFraming, c7BodyFraming + 255, c7BodyFraming + 257, c7BodyFraming + 65536 + 256, 124 + 256} {
		if C7BodySizeValid(n, false) {
			t.Fatalf("channel body %d accepted", n)
		}
	}
	// A private group's history_sync (one channel) is exempt from the posting
	// checks; a channel-sized body never is.
	// One channel: P(1) + 4,687 + 5,308 = 10,763 (the vector's first length).
	if !c7SyncOnlyBodySize(10763) || c7SyncOnlyBodySize(c7BodyFraming+512) || c7SyncOnlyBodySize(1592) {
		t.Fatal("sync-only size rule")
	}
	// P(128) + 4,687 + 5,308*128: the largest history_sync body, 701,007. Rust
	// and the app refuse more channels, so the next size up, 129 channels, is
	// refused here too although it would fit the 1 MiB request.
	if c7MaxSyncChannels != 128 {
		t.Fatalf("history_sync channel cap is %d, want 128 (D146)", c7MaxSyncChannels)
	}
	const largest, tooMany = 16896 + 4687 + 5308*128, 17152 + 4687 + 5308*129
	if largest != 701007 || !C7BodySizeValid(largest, true) || C7BodySizeValid(largest, false) || c7SyncChannels(largest) != 128 {
		t.Fatal("largest history_sync body")
	}
	if C7BodySizeValid(tooMany, true) || c7SyncBodySize(tooMany) || c7SyncChannels(tooMany) != 0 {
		t.Fatal("history_sync body for 129 channels accepted")
	}
}
