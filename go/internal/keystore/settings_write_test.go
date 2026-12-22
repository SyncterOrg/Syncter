package keystore

import (
	"encoding/json"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// countingSource counts the bundle changes a store makes.
type countingSource struct {
	*fakeSource
	changes int
}

func (c *countingSource) Change(scope string, mutate func(*Keys) error) error {
	c.changes++
	return c.fakeSource.Change(scope, mutate)
}

// countingBackend counts the vault settings a store writes.
type countingBackend struct {
	*memoryBackend
	sets int
}

func (c *countingBackend) SetSetting(key string, value any) error {
	c.sets++
	return c.memoryBackend.SetSetting(key, value)
}

func settingsFixture() BackupSettings {
	return BackupSettings{
		Name:          "Docs",
		Connection:    "token-1",
		Path:          "backups/docs",
		StorageType:   "webdav",
		SourceFolders: []string{"/home/a"},
		ExcludeRules:  []string{"*.tmp"},
		LastStatus:    &LastStatus{At: 1000, Size: 42, Result: "ok"},
	}
}

func TestUnchangedSettingsWriteNothingInBundle(t *testing.T) {
	src := &countingSource{fakeSource: newFakeSource("device-a")}
	s := NewWithSource(func() *vault.Vault { return nil }, src)
	if err := s.PutSettings("repo-1", settingsFixture()); err != nil {
		t.Fatal(err)
	}
	before := src.changes
	at := src.scopes[""].BackupSettings["repo-1"].At

	if err := s.PutSettings("repo-1", settingsFixture()); err != nil {
		t.Fatal(err)
	}
	if src.changes != before {
		t.Fatalf("unchanged settings made %d bundle change(s), want none", src.changes-before)
	}
	if got := src.scopes[""].BackupSettings["repo-1"].At; got != at {
		t.Fatalf("change time moved from %d to %d on an unchanged write", at, got)
	}
}

func TestUnchangedSettingsWriteNothingInVault(t *testing.T) {
	b := &countingBackend{memoryBackend: newMemoryBackend()}
	s := &Store{get: func() Backend { return b }}
	if err := s.PutSettings("repo-1", settingsFixture()); err != nil {
		t.Fatal(err)
	}
	before := b.sets
	if err := s.PutSettings("repo-1", settingsFixture()); err != nil {
		t.Fatal(err)
	}
	if b.sets != before {
		t.Fatalf("unchanged settings wrote the vault %d time(s), want none", b.sets-before)
	}
}

func TestSettingsWriteKeepsLastStatusAndPath(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)
	if err := s.PutSettings("repo-1", settingsFixture()); err != nil {
		t.Fatal(err)
	}

	// The app's write leaves out lastStatus and path: the stored values stay.
	in := settingsFixture()
	in.LastStatus = nil
	in.Path = ""
	in.Name = "Renamed"
	if err := s.PutSettings("repo-1", in); err != nil {
		t.Fatal(err)
	}
	got, found, err := s.Settings("repo-1")
	if err != nil || !found {
		t.Fatalf("settings after write: found=%v err=%v", found, err)
	}
	if got.Name != "Renamed" {
		t.Fatalf("name = %q, want Renamed", got.Name)
	}
	if got.Path != "backups/docs" {
		t.Fatalf("path = %q, want the stored backups/docs", got.Path)
	}
	if got.LastStatus == nil || got.LastStatus.Result != "ok" || got.LastStatus.Size != 42 {
		t.Fatalf("last status = %+v, want the stored ok status", got.LastStatus)
	}
}

func TestSettingsListCarriesPathAndNoSecret(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)
	const key = "BACKUP-KEY-SECRET-VALUE"
	const login = "LOGIN-SECRET-VALUE"
	if err := s.PutPassword("repo-1", key); err != nil {
		t.Fatal(err)
	}
	if err := s.PutLogin("token-1", map[string]string{"type": "webdav", "pass": login}); err != nil {
		t.Fatal(err)
	}
	if err := s.PutSettings("repo-1", settingsFixture()); err != nil {
		t.Fatal(err)
	}
	list, err := s.ListBackups(nil)
	if err != nil || len(list) != 1 {
		t.Fatalf("list = %v, %v", list, err)
	}
	if list[0].Path != "backups/docs" {
		t.Fatalf("list path = %q, want backups/docs", list[0].Path)
	}
	raw, err := json.Marshal(list)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), key) || strings.Contains(string(raw), login) {
		t.Fatal("the backups list carries a key or a login")
	}
}
