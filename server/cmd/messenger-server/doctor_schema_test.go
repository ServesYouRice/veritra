package main

import (
	"bytes"
	"context"
	"database/sql"
	"path/filepath"
	"strings"
	"testing"
)

// doctor must not call a database healthy that serve refuses: one where a
// newer server recorded a contract migration this binary does not carry
// (second review A3). Otherwise it says "storage: ok" during a crash loop.
func TestDoctorRefusesADatabasePastAContractStepItDoesNotCarry(t *testing.T) {
	live := seedInstance(t, "live")
	if err := doctor(context.Background(), live, &bytes.Buffer{}); err != nil {
		t.Fatal(err)
	}
	db, err := sql.Open("sqlite", "file:"+filepath.ToSlash(live.DatabasePath)+"?mode=rw")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := db.Exec(`INSERT INTO schema_contract_steps(version, recorded_at) VALUES('9998_future_contract.sql', '2026-12-21T00:00:00Z')`); err != nil {
		t.Fatal(err)
	}
	if err := db.Close(); err != nil {
		t.Fatal(err)
	}
	var report bytes.Buffer
	err = doctor(context.Background(), live, &report)
	if err == nil || !strings.Contains(err.Error(), "9998_future_contract.sql") || strings.Contains(report.String(), "storage: ok") {
		t.Fatalf("doctor err=%v report=%q", err, report.String())
	}
}
