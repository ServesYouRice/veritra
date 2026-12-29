package httpapi

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net/http"
	"strings"
	"time"

	"private-messenger/server/internal/domain"
	"private-messenger/server/internal/realtime"
	"private-messenger/server/internal/storage"
)

const openMLSCiphersuite = "MLS_256_MLKEM1024_AES256GCM_SHA512_MLDSA87"

func (a *API) publishDeviceKeyPackages(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	var request struct {
		KeyPackages []struct {
			KeyPackage  []byte    `json:"key_package"`
			Ciphersuite string    `json:"ciphersuite"`
			ExpiresAt   time.Time `json:"expires_at"`
		} `json:"key_packages"`
	}
	if !decodeJSON(w, r, &request) {
		return
	}
	if len(request.KeyPackages) == 0 || len(request.KeyPackages) > 10 {
		writeError(w, http.StatusBadRequest, "invalid_key_packages")
		return
	}
	now := time.Now().UTC()
	inputs := make([]storage.NewDeviceKeyPackage, 0, len(request.KeyPackages))
	for _, item := range request.KeyPackages {
		if !validDeviceKeyPackage(item.KeyPackage) ||
			strings.TrimSpace(item.Ciphersuite) != openMLSCiphersuite ||
			item.ExpiresAt.Before(now.Add(time.Hour)) || item.ExpiresAt.After(now.Add(30*24*time.Hour)) {
			writeError(w, http.StatusBadRequest, "invalid_key_packages")
			return
		}
		inputs = append(inputs, storage.NewDeviceKeyPackage{KeyPackage: item.KeyPackage, Ciphersuite: openMLSCiphersuite, ExpiresAt: item.ExpiresAt.UTC()})
	}
	created, err := a.Store.PublishDeviceKeyPackages(r.Context(), principal.DeviceID, inputs)
	if errors.Is(err, storage.ErrStorageQuota) {
		writeError(w, http.StatusConflict, "key_package_quota_exceeded")
		return
	}
	if err != nil {
		handleStorageError(w, err)
		return
	}
	writeJSON(w, http.StatusCreated, map[string]any{"key_packages": created})
}

func (a *API) claimConversationKeyPackages(w http.ResponseWriter, r *http.Request, principal domain.Principal) {
	if principal.DeviceID == "" {
		writeError(w, http.StatusBadRequest, "device_session_required")
		return
	}
	conversationID := strings.TrimSpace(r.PathValue("id"))
	if conversationID == "" {
		writeError(w, http.StatusBadRequest, "invalid_conversation_id")
		return
	}
	// Only the listed devices are claimed (L1 signed-list discovery at
	// creation or later reconciliation). A claim that names none is refused:
	// the route no longer claims every other member device (D134).
	var request struct {
		DeviceIDs []string `json:"device_ids"`
	}
	if r.ContentLength != 0 {
		raw, err := io.ReadAll(http.MaxBytesReader(w, r.Body, 64<<10))
		if err != nil {
			writeError(w, http.StatusBadRequest, "invalid_body")
			return
		}
		if len(bytes.TrimSpace(raw)) > 0 && !decodeRawJSON(w, raw, &request) {
			return
		}
	}
	if len(request.DeviceIDs) == 0 {
		writeError(w, http.StatusBadRequest, "invalid_input")
		return
	}
	packages, err := a.Store.ClaimDeviceKeyPackages(r.Context(), conversationID, principal.AccountID, principal.DeviceID, request.DeviceIDs)
	if err != nil {
		handleStorageError(w, err)
		return
	}
	a.wakeLowKeyPackageSupply(r.Context(), packages)
	writeJSON(w, http.StatusOK, map[string]any{"key_packages": packages})
}

// wakeLowKeyPackageSupply sends the bare sync.available frame to the devices
// a claim left with few key packages, so one that is online publishes more
// now and not at its next catch-up for some other reason: every catch-up
// reads key_packages_low. The claim made no sync event, so a device that is
// offline, or misses the frame, reads the same flag when it connects.
func (a *API) wakeLowKeyPackageSupply(ctx context.Context, claimed []domain.DeviceKeyPackage) {
	devices := make([]string, 0, len(claimed))
	for _, item := range claimed {
		devices = append(devices, item.DeviceID)
	}
	accounts, err := a.Store.AccountsWithLowKeyPackages(ctx, devices)
	if err != nil {
		a.warn("key_package_supply_check_failed", "err", err)
		return
	}
	if len(accounts) == 0 {
		return
	}
	countRecipients(ctx, len(accounts))
	a.Hub.Publish(accounts, realtime.Event{Version: "v1", Type: realtimeSyncAvailable, CreatedAt: time.Now().UTC()})
}
