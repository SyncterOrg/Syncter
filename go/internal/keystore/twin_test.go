package keystore

import (
	"encoding/json"
	"strings"
	"testing"
)

func TestFillBackupPasswordFromID(t *testing.T) {
	s := NewMemory()
	if err := s.PutPassword("backup-1", "stored-secret"); err != nil {
		t.Fatal(err)
	}
	out, err := s.FillBackupPassword(`{"backupId":"backup-1","path":"/r"}`, false)
	if err != nil {
		t.Fatal(err)
	}
	var fields map[string]string
	if err := json.Unmarshal([]byte(out), &fields); err != nil {
		t.Fatal(err)
	}
	if fields["password"] != "stored-secret" || fields["path"] != "/r" {
		t.Fatalf("filled payload %v", fields)
	}
	if fields["backupId"] != "backup-1" {
		t.Fatal("backupId should pass through")
	}
}

func TestFillBackupPasswordLeavesOtherPayloadsAlone(t *testing.T) {
	s := NewMemory()
	for _, payload := range []string{
		``,
		`not json`,
		`{"path":"/r"}`,
	} {
		out, err := s.FillBackupPassword(payload, false)
		if err != nil || out != payload {
			t.Fatalf("payload %q changed to %q (%v)", payload, out, err)
		}
	}
}

// A payload that carries its own password is refused, with or without a
// backupId, so no ID-based call accepts a JSON "password" key.
func TestFillBackupPasswordRefusesPasswordField(t *testing.T) {
	s := NewMemory()
	if err := s.PutPassword("backup-1", "stored-secret"); err != nil {
		t.Fatal(err)
	}
	for _, payload := range []string{
		`{"backupId":"backup-1","password":"typed"}`,
		`{"password":"typed","path":"/r"}`,
	} {
		out, err := s.FillBackupPassword(payload, false)
		if err != ErrPasswordField || out != "" {
			t.Fatalf("payload %q gave %q (%v), want ErrPasswordField", payload, out, err)
		}
	}
}

func TestFillBackupPasswordMissingKeyFails(t *testing.T) {
	s := NewMemory()
	if _, err := s.FillBackupPassword(`{"backupId":"missing"}`, false); err != ErrNoKey {
		t.Fatalf("want ErrNoKey, got %v", err)
	}
}

func TestFillBackupPasswordCreatesKeyForNewRepository(t *testing.T) {
	s := NewMemory()
	out, err := s.FillBackupPassword(`{"backupId":"new-1"}`, true)
	if err != nil {
		t.Fatal(err)
	}
	if !s.Has("new-1") {
		t.Fatal("no key made for the new repository")
	}
	pw, _ := s.Password("new-1")
	if !strings.Contains(out, pw) {
		t.Fatal("payload does not carry the made key")
	}
}

func TestMemoryStoreRecoveryRotation(t *testing.T) {
	s := NewMemory()
	if err := s.PutPassword("b1", "pw-1"); err != nil {
		t.Fatal(err)
	}
	if err := s.AddPendingRemovals(PendingRemoval{BackupID: "b1", KeyID: "k1", Remote: "", Path: "/r"}); err != nil {
		t.Fatal(err)
	}
	if got := s.PendingRemovals(); len(got) != 1 || got[0].KeyID != "k1" {
		t.Fatalf("pending = %+v", got)
	}
	if err := s.DropPendingRemoval("b1", "k1"); err != nil {
		t.Fatal(err)
	}
	if got := s.PendingRemovals(); len(got) != 0 {
		t.Fatalf("pending after drop = %+v", got)
	}
}
