//go:build !js

package engine

import (
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

// A login saved without a remote name is registered under a name derived from
// its token. The connection keeps the token the app holds, and the app sends no
// secret to use it.
func TestLegacyLoginConnectionResolvesFromTokenAlone(t *testing.T) {
	keyTestAppDB(t)
	dir := t.TempDir()
	VaultCreateLocal(`{"vaultPath":"` + filepath.Join(dir, "vault.json") + `","vaultKeyB64":"` + keyTestKey() + `"}`)

	davRoot := t.TempDir()
	dav := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(davRoot), LockSystem: webdav.NewMemLS()})
	t.Cleanup(dav.Close)
	const legacy = "legacy-login-test"
	t.Cleanup(func() { fsconfig.DeleteRemote("syncter-" + locations.ConnectionToken(legacy)) })

	// The login as an earlier build stored it: no remote name inside.
	token := locations.ConnectionToken(legacy)
	if err := keyStore().PutLogin(token, map[string]string{"type": "webdav", "url": dav.URL, "vendor": "other"}); err != nil {
		t.Fatal(err)
	}
	connID := locations.ID{Kind: locations.KindConn, Head: token}.Format()

	resolved := keyTestDataString(t, LocationsResolve(mustJSON(map[string]string{"id": connID})), "id")
	if resolved != connID {
		t.Fatalf("resolved ID = %q, want the token the app holds %q", resolved, connID)
	}
	listing := LocationsListStart(mustJSON(map[string]any{"id": connID}))
	if !envelopeOK(listing) {
		t.Fatalf("list by token alone: %s", listing)
	}
	if !envelopeOK(FilesNewFolder(mustJSON(map[string]string{"parent": connID, "name": "by-token"}))) {
		t.Fatal("create folder by token alone failed")
	}
	if _, err := os.Stat(filepath.Join(davRoot, "by-token")); err != nil {
		t.Fatalf("folder not on the storage: %v", err)
	}
}

// KeyStoreOpenBackup refuses a backup on another device's disk only when it has
// no connection and a local or empty storage type. A cloud type with no
// connection has lost its login.
func TestOpenBackupRulesForLocalAndLostLogin(t *testing.T) {
	keyTestAppDB(t)
	dir := t.TempDir()
	VaultCreateLocal(`{"vaultPath":"` + filepath.Join(dir, "vault.json") + `","vaultKeyB64":"` + keyTestKey() + `"}`)
	set := func(id string, s keystore.BackupSettings) {
		t.Helper()
		s.OwnerDeviceID = "other-device"
		if err := keyStore().PutSettings(id, s); err != nil {
			t.Fatal(err)
		}
	}
	set("local-other", keystore.BackupSettings{Name: "Local", Path: filepath.Join(dir, "r"), StorageType: "local"})
	set("local-empty-type", keystore.BackupSettings{Name: "Empty", Path: filepath.Join(dir, "r2")})
	set("cloud-lost", keystore.BackupSettings{Name: "Cloud", Path: "p", StorageType: "s3"})

	cases := map[string]string{
		"local-other":      "BACKUP_ON_OTHER_DEVICE",
		"local-empty-type": "BACKUP_ON_OTHER_DEVICE",
		"cloud-lost":       "LOGIN_NOT_FOUND",
	}
	for id, want := range cases {
		var env struct {
			Success bool   `json:"success"`
			Code    string `json:"code"`
		}
		out := KeyStoreOpenBackup(mustJSON(map[string]string{"backupId": id}))
		if err := json.Unmarshal([]byte(out), &env); err != nil {
			t.Fatal(err)
		}
		if env.Success || env.Code != want {
			t.Fatalf("open %s: %s, want %s", id, out, want)
		}
	}
}
