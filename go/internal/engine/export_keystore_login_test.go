//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// A login given once is used by register, backup, browse and restore by its
// remote name and backup ID alone. No output carries the login's secret.
func TestLoginByTokenBacksUpAndRestoresWithoutSecret(t *testing.T) {
	keyTestAppDB(t)
	dir := t.TempDir()
	vaultPath := filepath.Join(dir, "vault.json")
	VaultCreateLocal(`{"vaultPath":"` + filepath.ToSlash(vaultPath) + `","vaultKeyB64":"` + keyTestKey() + `"}`)

	const remote = "login-by-token-test"
	const secret = "STORAGE-SECRET-VALUE-7c"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	reg := KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "local", "access_key_id": "ID-VALUE-7c", "secret_access_key": secret},
	}))
	token := keyTestDataString(t, reg, "token")
	outputs := []string{reg}

	byLogin := RcloneRegisterRemoteByLogin(mustJSON(map[string]string{"remoteName": remote}))
	outputs = append(outputs, byLogin)
	if !envelopeOK(byLogin) {
		t.Fatalf("register by login: %s", byLogin)
	}

	repoPath := filepath.Join(dir, "repo")
	src := filepath.Join(dir, "src")
	if err := os.MkdirAll(src, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "file.txt"), []byte("login content"), 0o600); err != nil {
		t.Fatal(err)
	}
	outputs = append(outputs, RcloneInitForBackup(remote, repoPath, "backup-login"))
	outputs = append(outputs, RcloneBackupAdvancedByBackup(mustJSON(map[string]any{
		"backupId": "backup-login", "sources": []string{src}, "remote": remote, "path": repoPath,
	})))
	if !envelopeOK(outputs[len(outputs)-2]) || !envelopeOK(outputs[len(outputs)-1]) {
		t.Fatalf("init or backup: %v", outputs[len(outputs)-2:])
	}

	pw, err := keyStore().Password("backup-login")
	if err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	be, err := backend.NewRcloneBackend(ctx, remote, repoPath)
	if err != nil {
		t.Fatal(err)
	}
	repo, err := resticops.OpenRepository(ctx, be, pw, resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	ids := snapshotIDs(t, repo)
	if len(ids) != 1 {
		t.Fatalf("snapshots = %v, want 1", ids)
	}
	file := inSnapshot(filepath.Join(src, "file.txt"))

	browse := RcloneExtractFileWithProgressByBackup(mustJSON(map[string]any{
		"backupId": "backup-login", "remote": remote, "path": repoPath,
		"snapshot_id": ids[0], "file_path": file,
	}))
	outputs = append(outputs, browse)
	if !envelopeOK(browse) {
		t.Fatalf("browse/extract by login: %s", browse)
	}

	restoreDir := filepath.Join(dir, "restored")
	restore := RcloneRestoreAdvancedByBackup(mustJSON(map[string]any{
		"backupId": "backup-login", "remote": remote, "path": repoPath,
		"snapshot_id": ids[0], "destination": restoreDir, "overwrite": "always",
	}))
	outputs = append(outputs, restore)
	if !envelopeOK(restore) {
		t.Fatalf("restore by login: %s", restore)
	}
	if got, err := os.ReadFile(filepath.Join(restoreDir, file)); err != nil || string(got) != "login content" {
		t.Fatalf("restored file = %q, %v", got, err)
	}

	display := KeyStoreLoginDisplay(mustJSON(map[string]string{"token": token}))
	outputs = append(outputs, display)
	if !strings.Contains(display, `"type":"local"`) {
		t.Fatalf("display lost the type: %s", display)
	}

	// Editing sends only the changed field; the stored secret stays.
	update := KeyStoreLoginUpdate(mustJSON(map[string]any{
		"token":  token,
		"config": map[string]string{"endpoint": "https://edited.example.invalid"},
	}))
	outputs = append(outputs, update)
	if !envelopeOK(update) {
		t.Fatalf("update by token: %s", update)
	}
	cfg, err := keyStore().Login(token)
	if err != nil {
		t.Fatal(err)
	}
	if cfg["secret_access_key"] != secret || cfg["endpoint"] != "https://edited.example.invalid" {
		t.Fatalf("after update = %v", cfg)
	}

	for _, out := range outputs {
		if strings.Contains(out, secret) || strings.Contains(out, "ID-VALUE-7c") {
			t.Fatalf("output leaks the storage secret: %s", out)
		}
	}
}

// An OAuth token refreshed by the engine is written back into the login, and a
// token rclone refreshed on its own is written back after the next operation.
func TestRefreshedLoginTokenIsWrittenBackToStore(t *testing.T) {
	dir := t.TempDir()
	VaultCreateLocal(`{"vaultPath":"` + filepath.ToSlash(filepath.Join(dir, "vault.json")) + `","vaultKeyB64":"` + keyTestKey() + `"}`)

	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
		if r.URL.Path != "/api/v1/oauth/refresh" {
			http.NotFound(w, r)
			return
		}
		fmt.Fprintf(w, `{"accessToken":"NEW-ACCESS-7c","refreshToken":"NEW-REFRESH-7c","expiresAt":%d}`, time.Now().Add(time.Hour).Unix())
	}))
	defer srv.Close()
	t.Setenv("SYNCTER_SERVER_URL", srv.URL)

	const remote = "drive-refresh-test"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	expired, _ := json.Marshal(map[string]string{
		"access_token": "OLD-ACCESS", "refresh_token": "OLD-REFRESH",
		"token_type": "Bearer", "expiry": "2000-01-01T00:00:00.000Z",
	})
	reg := KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "drive", "token": string(expired)},
	}))
	token := keyTestDataString(t, reg, "token")

	if out := RcloneRegisterRemoteByLogin(mustJSON(map[string]string{"remoteName": remote})); !envelopeOK(out) {
		t.Fatalf("register by login: %s", out)
	}
	if calls.Load() != 1 {
		t.Fatalf("refresh calls = %d, want 1", calls.Load())
	}
	cfg, err := keyStore().Login(token)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(cfg["token"], "NEW-ACCESS-7c") {
		t.Fatalf("refreshed token not in the store: %s", cfg["token"])
	}

	// rclone refreshes the token in memory; the next operation saves it.
	rcloneToken := `{"access_token":"RCLONE-ACCESS-7c","refresh_token":"NEW-REFRESH-7c","token_type":"Bearer","expiry":"` +
		time.Now().Add(2*time.Hour).UTC().Format("2006-01-02T15:04:05.000Z") + `"}`
	fsconfig.FileSetValue(remote, "token", rcloneToken)
	persistLoginTokens()
	cfg, err = keyStore().Login(token)
	if err != nil {
		t.Fatal(err)
	}
	if cfg["token"] != rcloneToken {
		t.Fatalf("rclone's refreshed token not saved: %s", cfg["token"])
	}
	if calls.Load() != 1 {
		t.Fatalf("a fresh token was refreshed again: calls = %d", calls.Load())
	}
}

// Storage sign-in needs no account. The server is then the one saved on this device.
func TestCloudSignInServerWithoutAnAccount(t *testing.T) {
	t.Setenv("SYNCTER_SERVER_URL", "")
	keyTestAppDB(t)
	if got, token := OAuthServer(); got != store.DefaultServerURL || token != "" {
		t.Errorf("a new device uses %q, want %q", got, store.DefaultServerURL)
	}
	path := filepath.Join(t.TempDir(), "own.sqlite")
	if err := store.Create(path, "https://my-own-server.example"); err != nil {
		t.Fatal(err)
	}
	driveMu.Lock()
	driveDBPath = path // keyTestAppDB puts the old one back
	driveMu.Unlock()
	if got, _ := OAuthServer(); got != "https://my-own-server.example" {
		t.Errorf("a device with a saved server uses %q", got)
	}
	t.Setenv("SYNCTER_SERVER_URL", "http://127.0.0.1:9")
	if got, _ := OAuthServer(); got != "http://127.0.0.1:9" {
		t.Errorf("SYNCTER_SERVER_URL is not used: %q", got)
	}
}

// The token of a login is made from its name. A login that names another connection must
// not take its place.
func TestLoginUnderAnotherNameIsNotUsed(t *testing.T) {
	keyTestAppDB(t)
	VaultCreateLocal(`{"vaultPath":"` + filepath.ToSlash(filepath.Join(t.TempDir(), "vault.json")) + `","vaultKeyB64":"` + keyTestKey() + `"}`)
	const own = "own-storage-test"
	t.Cleanup(func() { fsconfig.DeleteRemote(own) })
	token := locations.ConnectionToken("another-name")
	if err := keyStore().PutLogin(token, map[string]string{"type": "webdav", "url": "http://127.0.0.1:1/", keystore.LoginRemoteName: own}); err != nil {
		t.Fatal(err)
	}
	if _, err := connectLoginRemote(token); !errors.Is(err, keystore.ErrNoLogin) {
		t.Errorf("connect = %v, want no login", err)
	}
	if _, err := StoredLoginRemote(nil, "", token, false); err == nil {
		t.Error("the login was used")
	}
	if registered(own) {
		t.Error("the login took the name of another connection")
	}
}
