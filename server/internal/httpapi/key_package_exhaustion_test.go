package httpapi_test

import (
	"encoding/json"
	"net/http"
	"testing"
	"time"

	"private-messenger/server/internal/auth"
	"private-messenger/server/internal/config"
	"private-messenger/server/internal/mlswire/mlswiretest"
)

// uploadKeyPackages uploads count additional key packages for the calling device.
func uploadKeyPackages(t *testing.T, handler http.Handler, token string, count int) {
	t.Helper()
	packages := make([]map[string]interface{}, count)
	for i := 0; i < count; i++ {
		packages[i] = map[string]interface{}{
			"key_package": mlswiretest.KeyPackage(),
			"ciphersuite": "MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87",
			"expires_at":  time.Now().UTC().Add(7 * 24 * time.Hour),
		}
	}
	status, response := doJSON(t, handler, http.MethodPost, "/api/v1/devices/me/key-packages", token, map[string]interface{}{
		"key_packages": packages,
	})
	if status != http.StatusCreated && status != http.StatusOK {
		t.Fatalf("upload key packages status=%d body=%s", status, response)
	}
}

// claimedPackages claims one package of each named device and returns how
// many came back; a device over its allowance or out of packages is skipped.
func claimedPackages(t *testing.T, handler http.Handler, token, conversationID string, deviceIDs ...string) int {
	t.Helper()
	recorder := claimKeyPackages(t, handler, token, conversationID, deviceIDs...)
	if recorder.Code != http.StatusOK {
		t.Fatalf("claim status=%d body=%s", recorder.Code, recorder.Body.String())
	}
	var claimed struct {
		KeyPackages []json.RawMessage `json:"key_packages"`
	}
	if err := json.Unmarshal(recorder.Body.Bytes(), &claimed); err != nil {
		t.Fatalf("decode claim: %v %s", err, recorder.Body.String())
	}
	return len(claimed.KeyPackages)
}

// VAL-217 (audit plan Q-005 option (b), TASK-216): an attacker repeatedly creating
// conversations and claiming key packages for a target device is capped by
// KeyPackageClaimsPerTarget (the device is skipped, as for one with no package
// left) and cannot exhaust the target's pool. A legitimate third-party account
// can still add the target to a new conversation and successfully claim a key
// package.
func TestTargetedKeyPackageExhaustionPreventedByClaimCap(t *testing.T) {
	// Cap per claimer-target pair is set to 2. Target has 11 key packages.
	handler, ownerToken := newLimitedHandler(t, config.Limits{
		KeyPackageClaimsPerTarget: 2,
	})

	targetToken, targetID := registerMemberWithID(t, handler, ownerToken, "target")
	targetDevice := firstDeviceID(t, handler, targetToken)
	// One key package from the registration and what the app publishes with it.
	uploadKeyPackages(t, handler, targetToken, 10)

	attackerToken, _ := registerMemberWithID(t, handler, ownerToken, "attacker")
	legitimateToken, _ := registerMemberWithID(t, handler, ownerToken, "legitimate")

	// Attacker creates conversations with target and claims key packages.
	// First claim: ok.
	conv1 := createGroupWithMember(t, handler, attackerToken, targetID)
	if got := claimedPackages(t, handler, attackerToken, conv1, targetDevice); got != 1 {
		t.Fatalf("attacker claim 1 returned %d packages, want 1", got)
	}

	// Second claim: ok (reached limit of 2).
	conv2 := createGroupWithMember(t, handler, attackerToken, targetID)
	if got := claimedPackages(t, handler, attackerToken, conv2, targetDevice); got != 1 {
		t.Fatalf("attacker claim 2 returned %d packages, want 1", got)
	}

	// Third claim: the target is skipped and nothing is taken.
	conv3 := createGroupWithMember(t, handler, attackerToken, targetID)
	if got := claimedPackages(t, handler, attackerToken, conv3, targetDevice); got != 0 {
		t.Fatalf("attacker claim 3 returned %d packages, want none past the cap", got)
	}

	// Legitimate account now adds target to a new conversation and claims a key package.
	// Since the legitimate account has claimed 0 from target, and target still has 9 packages left,
	// the claim succeeds.
	legitConv := createGroupWithMember(t, handler, legitimateToken, targetID)
	if got := claimedPackages(t, handler, legitimateToken, legitConv, targetDevice); got != 1 {
		t.Fatalf("legitimate user claim returned %d packages, want 1", got)
	}
}

// A supply below the per-account limit is shared out as well: the account that
// already claimed is skipped, another one still adds the device, and the
// device learns that it should publish more.
func TestTargetedKeyPackageLowSupplyIsKeptForOthers(t *testing.T) {
	handler, ownerToken := newLimitedHandler(t, config.Limits{
		KeyPackageClaimsPerTarget: 10,
	})
	targetToken, targetID := registerMemberWithID(t, handler, ownerToken, "targetlow")
	targetDevice := firstDeviceID(t, handler, targetToken)
	supplyLow := func() bool {
		t.Helper()
		status, response := doJSON(t, handler, http.MethodGet, "/api/v1/mls/revocations", targetToken, nil)
		var body struct {
			Low *bool `json:"key_packages_low"`
		}
		if err := json.Unmarshal(response, &body); err != nil || status != http.StatusOK || body.Low == nil {
			t.Fatalf("revocations status=%d body=%s err=%v", status, response, err)
		}
		return *body.Low
	}
	// One from the registration and five more.
	uploadKeyPackages(t, handler, targetToken, 5)
	if supplyLow() {
		t.Fatal("6 packages were called low")
	}
	firstToken, _ := registerMemberWithID(t, handler, ownerToken, "firstlow")
	secondToken, _ := registerMemberWithID(t, handler, ownerToken, "secondlow")
	for claim, want := range []int{1, 0, 0} {
		conversation := createGroupWithMember(t, handler, firstToken, targetID)
		if got := claimedPackages(t, handler, firstToken, conversation, targetDevice); got != want {
			t.Fatalf("claim %d returned %d packages, want %d", claim+1, got, want)
		}
	}
	if !supplyLow() {
		t.Fatal("5 packages were not called low")
	}
	conversation := createGroupWithMember(t, handler, secondToken, targetID)
	if got := claimedPackages(t, handler, secondToken, conversation, targetDevice); got != 1 {
		t.Fatalf("another account's claim returned %d packages, want 1", got)
	}
	uploadKeyPackages(t, handler, targetToken, 5)
	if supplyLow() {
		t.Fatal("the supply is still low after publishing 5 more")
	}
	conversation = createGroupWithMember(t, handler, firstToken, targetID)
	if got := claimedPackages(t, handler, firstToken, conversation, targetDevice); got != 1 {
		t.Fatalf("claim after the refill returned %d packages, want 1", got)
	}
}

// A claim that leaves a connected device with few packages wakes it, so it
// publishes more at once: the claims of several accounts then leave enough
// for the device's own account and for one more account.
func TestAClaimWakesADeviceWithALowSupply(t *testing.T) {
	application, handler, ownerToken, _ := newTestAppWithOwner(t)
	targetToken, targetID := registerMemberWithID(t, handler, ownerToken, "targetwake")
	targetDevice := firstDeviceID(t, handler, targetToken)
	uploadKeyPackages(t, handler, targetToken, 10)
	socket, err := application.Hub.Register(targetID, targetDevice, "10.0.0.7")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(socket.Close)
	takerToken, _ := registerMemberWithID(t, handler, ownerToken, "takerwake")
	takers := []string{ownerToken, takerToken}
	honestToken, _ := registerMemberWithID(t, handler, ownerToken, "honestwake")

	// claim makes a group, then claims, and returns what it got and how many
	// frames the claim itself sent the device.
	claim := func(token string) (int, int) {
		t.Helper()
		conversation := createGroupWithMember(t, handler, token, targetID)
		drainSyncAvailableFrames(t, socket)
		got := claimedPackages(t, handler, token, conversation, targetDevice)
		return got, len(drainSyncAvailableFrames(t, socket))
	}
	taken, refills := 0, 0
	for _, token := range takers {
		for i := 0; i < 20; i++ {
			got, frames := claim(token)
			taken += got
			if got == 0 && frames != 0 {
				t.Fatal("a claim that took nothing woke the device")
			}
			if taken < 6 && frames != 0 {
				t.Fatalf("woken after %d claims, with more than half of its packages left", taken)
			}
			// What the app does on a frame: read the flag, publish a batch,
			// at most five times a day.
			if frames > 0 && refills < 5 {
				uploadKeyPackages(t, handler, targetToken, 10)
				refills++
			}
		}
	}
	if refills == 0 {
		t.Fatalf("%d claims never woke the device", taken)
	}
	if got, _ := claim(honestToken); got != 1 {
		t.Fatalf("one more account got %d packages, want 1", got)
	}
	// The device's own account adds it to a group of its new tablet.
	linkLegacyDevice(t, handler, targetToken, "7")
	devices, err := application.Store.ListDevices(t.Context(), targetID)
	if err != nil {
		t.Fatal(err)
	}
	var tablet string
	for _, device := range devices {
		if device.ID != targetDevice {
			tablet = device.ID
		}
	}
	const tabletToken = "own-tablet-session-token"
	if err := application.Store.CreateSession(t.Context(), auth.HashToken(tabletToken), targetID, tablet, time.Time{}); err != nil {
		t.Fatal(err)
	}
	conversation := createGroupWithMember(t, handler, tabletToken, targetID)
	if got := claimedPackages(t, handler, tabletToken, conversation, targetDevice); got != 1 {
		t.Fatalf("the device's own account got %d packages, want 1", got)
	}
}

func createGroupWithMember(t *testing.T, handler http.Handler, creatorToken, memberID string) string {
	t.Helper()
	status, response := doJSON(t, handler, http.MethodPost, "/api/v1/conversations", creatorToken,
		map[string]interface{}{"kind": "group", "member_account_ids": []string{memberID}})
	if status != http.StatusCreated {
		t.Fatalf("create conversation status=%d body=%s", status, response)
	}
	var conv struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(response, &conv); err != nil {
		t.Fatal(err)
	}
	return conv.ID
}
