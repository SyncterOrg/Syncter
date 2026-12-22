package keystore

import (
	"bytes"
	"encoding/json"
	"errors"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// fakeSource is an account bundle in memory. Scopes are "" (personal) or a
// workspace ID. Offline makes every read and change fail with ErrOffline.
type fakeSource struct {
	device  string
	scopes  map[string]*Keys
	order   []string
	offline bool
	unavail bool
	// changing is set while Change runs. The account's bundle is locked then, so a
	// call from inside would wait for ever; here it panics.
	changing bool
}

func (f *fakeSource) unlocked() {
	if f.changing {
		panic("the source is used inside its own Change")
	}
}

func newFakeSource(device string, workspaces ...string) *fakeSource {
	f := &fakeSource{device: device, scopes: map[string]*Keys{}}
	f.scopes[""] = &Keys{BackupKeys: Entries{}, StorageLogins: Entries{}, BackupSettings: Entries{}}
	for _, ws := range workspaces {
		f.scopes[ws] = &Keys{BackupKeys: Entries{}, StorageLogins: Entries{}, BackupSettings: Entries{}}
		f.order = append(f.order, ws)
	}
	return f
}

func (f *fakeSource) Available() bool  { f.unlocked(); return !f.unavail }
func (f *fakeSource) DeviceID() string { f.unlocked(); return f.device }
func (f *fakeSource) Workspaces() []string {
	f.unlocked()
	return append([]string(nil), f.order...)
}

func copyEntries(e Entries) Entries {
	out := make(Entries, len(e))
	for id, entry := range e {
		out[id] = entry
	}
	return out
}

func (f *fakeSource) Read(scope string, fresh bool) (Keys, error) {
	f.unlocked()
	k, ok := f.scopes[scope]
	if !ok {
		return Keys{}, errors.New("no such bundle")
	}
	if f.offline {
		return Keys{}, ErrOffline
	}
	return Keys{
		BackupKeys:     copyEntries(k.BackupKeys),
		StorageLogins:  copyEntries(k.StorageLogins),
		BackupSettings: copyEntries(k.BackupSettings),
	}, nil
}

func (f *fakeSource) Change(scope string, mutate func(*Keys) error) error {
	f.unlocked()
	f.changing = true
	defer func() { f.changing = false }()
	if f.offline {
		return ErrOffline
	}
	k, ok := f.scopes[scope]
	if !ok {
		return errors.New("no such bundle")
	}
	next := Keys{
		BackupKeys:     copyEntries(k.BackupKeys),
		StorageLogins:  copyEntries(k.StorageLogins),
		BackupSettings: copyEntries(k.BackupSettings),
	}
	if err := mutate(&next); err != nil {
		return err
	}
	f.scopes[scope] = &next
	return nil
}

// newSourceStore makes a store that uses only src: the vault is closed, so
// every call must go to the bundle.
func newSourceStore(src Source) *Store {
	return NewWithSource(func() *vault.Vault { return nil }, src)
}

func TestBundleKeyCreateReadRemoveWithDeleteMarker(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)

	if s.Has("repo-1") {
		t.Fatal("key present before it was stored")
	}
	if err := s.CreatePassword("repo-1"); err != nil {
		t.Fatal(err)
	}
	pw, err := s.Password("repo-1")
	if err != nil || len(pw) < 32 {
		t.Fatalf("password = %q, %v", pw, err)
	}
	if !s.Has("repo-1") {
		t.Fatal("key missing after create")
	}
	if err := s.Remove("repo-1"); err != nil {
		t.Fatal(err)
	}
	if s.Has("repo-1") {
		t.Fatal("key still present after remove")
	}
	if _, err := s.Password("repo-1"); !errors.Is(err, ErrNoKey) {
		t.Fatalf("password after remove: %v, want ErrNoKey", err)
	}
	entry, ok := src.scopes[""].BackupKeys["repo-1"]
	if !ok || !entry.Deleted {
		t.Fatalf("personal bundle should keep a deletion marker, got %+v", entry)
	}
	if entry.At == 0 {
		t.Fatal("deletion marker has no change time")
	}
}

func TestBundleLoginsAndSettingsInPersonalBundle(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)

	if err := s.PutLogin("conn-1", map[string]string{"access_key": "AKIA-TEST", "secret": "s3cret"}); err != nil {
		t.Fatal(err)
	}
	cfg, err := s.Login("conn-1")
	if err != nil || cfg["secret"] != "s3cret" {
		t.Fatalf("login = %v, %v", cfg, err)
	}
	if _, err := s.Login("missing"); !errors.Is(err, ErrNoLogin) {
		t.Fatalf("missing login: %v, want ErrNoLogin", err)
	}

	settings := BackupSettings{
		Name:          "Photos",
		Connection:    "conn-1",
		SourceFolders: []string{"/home/me/Pictures"},
		ExcludeRules:  json.RawMessage(`["*.tmp"]`),
		Schedule:      json.RawMessage(`{"every":"1h"}`),
	}
	if err := s.PutSettings("repo-1", settings); err != nil {
		t.Fatal(err)
	}
	got, found, err := s.Settings("repo-1")
	if err != nil || !found {
		t.Fatalf("settings = %+v, found %v, err %v", got, found, err)
	}
	if got.Name != "Photos" || got.OwnerDeviceID != "device-a" {
		t.Fatalf("settings = %+v, want name Photos owned by device-a", got)
	}
	if _, ok := src.scopes[""].BackupSettings["repo-1"]; !ok {
		t.Fatal("settings not written to the personal bundle")
	}
}

func TestWorkspaceBackupStoredInWorkspaceBundle(t *testing.T) {
	src := newFakeSource("device-a", "ws-1")
	s := newSourceStore(src)

	// The settings name the workspace; the key is placed with them.
	if err := s.PutSettings("team-repo", BackupSettings{Name: "Team", WorkspaceID: "ws-1"}); err != nil {
		t.Fatal(err)
	}
	if err := s.CreatePassword("team-repo"); err != nil {
		t.Fatal(err)
	}
	if _, ok := src.scopes["ws-1"].BackupKeys["team-repo"]; !ok {
		t.Fatal("workspace key not stored in the workspace bundle")
	}
	if _, ok := src.scopes[""].BackupKeys["team-repo"]; ok {
		t.Fatal("workspace key leaked into the personal bundle")
	}
	if _, err := s.Password("team-repo"); err != nil {
		t.Fatalf("workspace key not found by ID: %v", err)
	}
}

func TestNewBackupInPersonalBundleWithoutWorkspace(t *testing.T) {
	src := newFakeSource("device-a", "ws-1")
	s := newSourceStore(src)
	if err := s.CreatePassword("own-repo"); err != nil {
		t.Fatal(err)
	}
	if _, ok := src.scopes[""].BackupKeys["own-repo"]; !ok {
		t.Fatal("new backup without a workspace not in the personal bundle")
	}
}

func TestBackupSettingsOwnerRefusesOtherDevice(t *testing.T) {
	src := newFakeSource("device-b")
	s := newSourceStore(src)
	// Device A wrote the entry first, under its own ID.
	raw, _ := json.Marshal(BackupSettings{Name: "Docs", OwnerDeviceID: "device-a"})
	src.scopes[""].BackupSettings.Put("repo-1", raw, 1)

	err := s.PutSettings("repo-1", BackupSettings{Name: "Changed"})
	if !errors.Is(err, ErrNotOwner) {
		t.Fatalf("put by another device: %v, want ErrNotOwner", err)
	}
	got, found, err := s.Settings("repo-1")
	if err != nil || !found || got.Name != "Docs" {
		t.Fatalf("other device read = %+v, %v, %v; want the owner's entry", got, found, err)
	}
}

func TestOfflineWithoutCopyIsOfflineError(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)
	src.offline = true
	if _, err := s.Password("repo-1"); !errors.Is(err, ErrOffline) {
		t.Fatalf("offline read: %v, want ErrOffline", err)
	}
	if err := s.CreatePassword("repo-1"); !errors.Is(err, ErrOffline) {
		t.Fatalf("offline create: %v, want ErrOffline", err)
	}
}

func TestBundleErrorsCarryNoSecret(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)
	const secret = "restic-secret-value-123"
	if err := s.PutPassword("repo-1", secret); err != nil {
		t.Fatal(err)
	}
	src.offline = true
	_, err := s.Password("repo-2")
	if err == nil || strings.Contains(err.Error(), secret) {
		t.Fatalf("error %v should be set and carry no secret", err)
	}
}

func TestNoAccountUsesVaultForSettings(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	v, err := vault.CreateWithKey(path, bytes.Repeat([]byte{7}, 32), bytes.Repeat([]byte{8}, 32), nil)
	if err != nil {
		t.Fatal(err)
	}
	src := newFakeSource("device-a")
	src.unavail = true
	s := NewWithSource(func() *vault.Vault { return v }, src)

	if err := s.PutSettings("repo-1", BackupSettings{Name: "Local"}); err != nil {
		t.Fatal(err)
	}
	got, found, err := s.Settings("repo-1")
	if err != nil || !found || got.Name != "Local" {
		t.Fatalf("vault settings = %+v, %v, %v", got, found, err)
	}
	if len(src.scopes[""].BackupSettings) != 0 {
		t.Fatal("settings reached the bundle while no account is signed in")
	}
	if err := s.CreatePassword("repo-1"); err != nil {
		t.Fatal(err)
	}
	if _, ok := v.BackupKey("repo-1"); !ok {
		t.Fatal("without an account the key belongs in the vault")
	}
}
