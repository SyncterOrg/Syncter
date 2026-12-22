package keystore

import (
	"encoding/json"
	"testing"
	"time"
)

// staleCopySource answers ordinary reads from an old copy kept on the device and
// fresh reads from the server, as the account source does.
type staleCopySource struct {
	*fakeSource
	old Entries
}

func (c staleCopySource) Read(scope string, fresh bool) (Keys, error) {
	k, err := c.fakeSource.Read(scope, true)
	if err != nil || fresh {
		return k, err
	}
	k.BackupKeys = c.old
	k.Cached = true
	return k, nil
}

// TestPasswordFreshReadsTheKeyTheAccountNowHolds checks that a key another device
// replaced is read from the server when a run asks for it fresh.
func TestPasswordFreshReadsTheKeyTheAccountNowHolds(t *testing.T) {
	src := newFakeSource("dev-1")
	now := time.Now().UnixMilli()
	put := func(e Entries, pw string) {
		raw, _ := json.Marshal(pw)
		e.Put("backup-1", raw, now)
	}
	put(src.scopes[""].BackupKeys, "replaced-key")
	old := Entries{}
	put(old, "old-key")
	s := newSourceStore(staleCopySource{fakeSource: src, old: old})

	got, err := s.Password("backup-1")
	if err != nil || got != "old-key" {
		t.Fatalf("Password did not answer from the copy: %v", err)
	}
	fresh, err := s.PasswordFresh("backup-1")
	if err != nil || fresh != "replaced-key" {
		t.Fatalf("PasswordFresh did not answer from the account: %v", err)
	}
}
