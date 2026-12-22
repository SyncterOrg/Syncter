package keystore

import (
	"encoding/json"
	"fmt"
	"strings"
	"sync"
	"testing"
	"time"
)

// sharedBundle is one account bundle that several devices read and write. Each
// change runs on the current copy under a lock, as the account's compare-and-set does.
type sharedBundle struct {
	mu   sync.Mutex
	keys Keys
}

type deviceBundle struct {
	shared *sharedBundle
	device string
}

func (d deviceBundle) Available() bool      { return true }
func (d deviceBundle) DeviceID() string     { return d.device }
func (d deviceBundle) Workspaces() []string { return nil }
func (d deviceBundle) Read(string, bool) (Keys, error) {
	d.shared.mu.Lock()
	defer d.shared.mu.Unlock()
	return Keys{BackupKeys: copyEntries(d.shared.keys.BackupKeys), StorageLogins: copyEntries(d.shared.keys.StorageLogins), BackupSettings: copyEntries(d.shared.keys.BackupSettings)}, nil
}
func (d deviceBundle) Change(scope string, mutate func(*Keys) error) error {
	d.shared.mu.Lock()
	defer d.shared.mu.Unlock()
	next := Keys{BackupKeys: copyEntries(d.shared.keys.BackupKeys), StorageLogins: copyEntries(d.shared.keys.StorageLogins), BackupSettings: copyEntries(d.shared.keys.BackupSettings)}
	if err := mutate(&next); err != nil {
		return err
	}
	d.shared.keys = next
	return nil
}

func tokenAt(access string, expires time.Time) string {
	raw, _ := json.Marshal(map[string]string{
		"access_token":  access,
		"refresh_token": "R",
		"expiry":        expires.UTC().Format(time.RFC3339Nano),
	})
	return string(raw)
}

func TestRefreshedTokenKeepsNewerAcrossDevices(t *testing.T) {
	shared := &sharedBundle{keys: Keys{BackupKeys: Entries{}, StorageLogins: Entries{}, BackupSettings: Entries{}}}
	a := NewWithSource(nil, deviceBundle{shared, "device-a"})
	b := NewWithSource(nil, deviceBundle{shared, "device-b"})
	base := time.Now().Add(time.Hour).Truncate(time.Second)
	if err := a.PutLogin("conn", map[string]string{"type": "drive", "token": tokenAt("old", base), "client_id": "x"}); err != nil {
		t.Fatal(err)
	}

	// Device B refreshes first and gets the later expiry; device A's older
	// refresh arrives after it and must not replace it.
	if _, err := b.RefreshLoginToken("conn", tokenAt("b-new", base.Add(time.Hour))); err != nil {
		t.Fatal(err)
	}
	stored, err := a.RefreshLoginToken("conn", tokenAt("a-older", base.Add(30*time.Minute)))
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := a.Login("conn")
	if err != nil {
		t.Fatal(err)
	}
	if cfg["token"] == "" || stored != cfg["token"] || !strings.Contains(cfg["token"], "b-new") {
		t.Fatalf("newer token lost: stored=%s", cfg["token"])
	}
	if cfg["client_id"] != "x" {
		t.Fatal("refresh dropped another login field")
	}
}

func TestConcurrentRefreshesKeepLatestExpiry(t *testing.T) {
	shared := &sharedBundle{keys: Keys{BackupKeys: Entries{}, StorageLogins: Entries{}, BackupSettings: Entries{}}}
	seed := NewWithSource(nil, deviceBundle{shared, "device-a"})
	base := time.Now().Add(time.Hour).Truncate(time.Second)
	if err := seed.PutLogin("conn", map[string]string{"type": "drive", "token": tokenAt("seed", base)}); err != nil {
		t.Fatal(err)
	}
	var wg sync.WaitGroup
	for i := 0; i < 20; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			s := NewWithSource(nil, deviceBundle{shared, fmt.Sprintf("device-%d", i)})
			if _, err := s.RefreshLoginToken("conn", tokenAt(fmt.Sprintf("t%d", i), base.Add(time.Duration(i)*time.Minute))); err != nil {
				t.Error(err)
			}
		}(i)
	}
	wg.Wait()
	cfg, err := seed.Login("conn")
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(cfg["token"], "t19") {
		t.Fatalf("latest expiry lost: %s", cfg["token"])
	}
}
