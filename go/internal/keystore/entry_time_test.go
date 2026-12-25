package keystore

import (
	"encoding/json"
	"errors"
	"testing"
	"time"
)

// Three devices share the bundle. The first one's clock runs an hour ahead, the second
// one changes or deletes its value, and the third one still has the first one's copy and
// merges it in. The later change must win, also over the fast clock.
func TestAChangeWinsOverAFastClock(t *testing.T) {
	const id = "item-1"
	settings := settingsFixture()
	settings.Connection = ""
	for name, c := range map[string]struct {
		list   func(*Keys) Entries
		change func(*Store) error
	}{
		"access key replaced": {func(k *Keys) Entries { return k.BackupKeys }, func(s *Store) error { return s.PutPassword(id, "new") }},
		"access key removed":  {func(k *Keys) Entries { return k.BackupKeys }, func(s *Store) error { return s.Remove(id) }},
		"login replaced": {func(k *Keys) Entries { return k.StorageLogins }, func(s *Store) error {
			return s.PutLogin(id, map[string]string{"type": "webdav", "pass": "new"})
		}},
		"login changed": {func(k *Keys) Entries { return k.StorageLogins }, func(s *Store) error {
			return s.UpdateLogin(id, map[string]string{"pass": "new"})
		}},
		"login removed":    {func(k *Keys) Entries { return k.StorageLogins }, func(s *Store) error { return s.ForgetLogin(id) }},
		"settings changed": {func(k *Keys) Entries { return k.BackupSettings }, func(s *Store) error { return s.PutSettings(id, settings) }},
		"backup forgotten": {func(k *Keys) Entries { return k.BackupSettings }, func(s *Store) error { return s.ForgetDeletedBackup(id) }},
	} {
		t.Run(name, func(t *testing.T) {
			src := newFakeSource("device-b")
			fast := time.Now().Add(time.Hour).UnixMilli()
			first := src.scopes[""]
			first.BackupKeys.Put(id, val("old"), fast)
			first.StorageLogins.Put(id, json.RawMessage(`{"type":"webdav","pass":"old"}`), fast)
			raw, err := json.Marshal(settings)
			if err != nil {
				t.Fatal(err)
			}
			first.BackupSettings.Put(id, raw, fast)
			third := copyEntries(c.list(first))

			if err := c.change(newSourceStore(src)); err != nil {
				t.Fatal(err)
			}
			changed := c.list(src.scopes[""])[id]
			merged := Merge(third, c.list(src.scopes[""]))[id]
			if changed.At <= fast || merged.At != changed.At || merged.Deleted != changed.Deleted {
				t.Fatalf("the change has the time %d, the fast clock wrote %d; after the merge: %+v", changed.At, fast, merged)
			}
		})
	}
}

// Without a fast clock the change time is the clock's.
func TestNextIsTheClockForANewEntry(t *testing.T) {
	now := time.Now()
	e := Entries{}
	e.Put("a", val("x"), now.Add(-time.Hour).UnixMilli())
	if e.Next("a", now) != now.UnixMilli() || e.Next("b", now) != now.UnixMilli() {
		t.Fatalf("change times %d and %d, want %d", e.Next("a", now), e.Next("b", now), now.UnixMilli())
	}
}

// A key that may be in a workspace this device cannot read now is not "no key": that
// answer makes callers drop what they still have to do for the backup.
func TestUnreadableWorkspaceIsNotAMissingKey(t *testing.T) {
	closed := &ClosedError{BackupIDs: []string{"team"}, Err: errors.New("closed")}
	for name, c := range map[string]struct {
		cause error
		id    string
		noKey bool
	}{
		"offline":                          {ErrOffline, "team", false},
		"closed, its own backup":           {closed, "team", false},
		"team key changed":                 {errors.New("bundle_tampered"), "team", false},
		"closed, a backup it never had":    {closed, "other", true},
		"readable, and nobody has the key": {nil, "team", true},
	} {
		src := &closedSource{fakeSource: newFakeSource("device-a", "ws-1"), closed: "ws-1", err: c.cause}
		if c.cause == nil {
			src.closed = "none"
		}
		_, err := newSourceStore(src).Password(c.id)
		if err == nil || errors.Is(err, ErrNoKey) != c.noKey {
			t.Errorf("%s: %v, want ErrNoKey = %v", name, err, c.noKey)
		}
	}
}
