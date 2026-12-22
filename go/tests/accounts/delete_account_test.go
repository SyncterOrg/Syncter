package accounts

import (
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

// deleteSetup signs one device in on a real server with one personal backup
// at a WebDAV store in a temporary folder. It returns the backup's repository
// folder on the store, the store's root and the server's log.
type deleteSetup struct {
	root, email string
	logs        *syncBuffer
}

func setupDeleteAccount(t *testing.T, email string) deleteSetup {
	t.Helper()
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	dataDir := t.TempDir()
	useDevice(t, dataDir)
	must(t, store.Create(appdirs.DatabasePath(), ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dataDir, "vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	engineData(t, engine.AccountSignUp(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "Delete device",
		"platform": "linux", "serverUrl": root,
	})))
	engineData(t, engine.AccountConfirmEmail(mustJSON(map[string]any{"code": waitCode(t, logs, email, "signup_verify")})))
	return deleteSetup{root: root, email: email, logs: logs}
}

// webdavStore starts a WebDAV store in a temporary folder and registers a login for it.
// It returns the login token and the store folder.
func webdavStore(t *testing.T, remote, user string) (token, storeDir string) {
	t.Helper()
	storeDir = t.TempDir()
	dav := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(storeDir), LockSystem: webdav.NewMemLS()})
	t.Cleanup(dav.Close)
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	out := engineData(t, engine.KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "webdav", "url": dav.URL, "vendor": "other", "user": user, "pass": "DELETE-LOGIN-SECRET"},
	})))
	tok, _ := out["token"].(string)
	if tok == "" {
		t.Fatal("login registration returned no token")
	}
	return tok, storeDir
}

// backupAtStore makes a personal backup of source to the store under connection token.
func backupAtStore(t *testing.T, backupID, name, token, remote, repoPath, source string) {
	t.Helper()
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": backupID,
		"settings": map[string]any{
			"name": name, "connection": token, "storageType": "webdav", "storageName": "WebDAV",
			"path": repoPath, "sourceFolders": []string{source}, "excludeRules": []string{},
		},
	})))
	engineData(t, engine.RcloneInitForBackup(remote, repoPath, backupID))
	engineData(t, engine.RcloneBackupAdvancedByBackup(mustJSON(map[string]any{
		"backupId": backupID, "sources": []string{source}, "remote": remote, "path": repoPath,
	})))
}

// signUpAgain reports whether the email can sign up again, which needs the account gone.
func signUpAgain(t *testing.T, s deleteSetup) {
	t.Helper()
	dataDir := t.TempDir()
	useDevice(t, dataDir)
	must(t, store.Create(appdirs.DatabasePath(), ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dataDir, "vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	if code := envelopeCode(t, engine.AccountSignUp(mustJSON(map[string]any{
		"email": s.email, "accountPassword": accountPassword, "deviceName": "New device",
		"platform": "linux", "serverUrl": s.root,
	}))); code != "" {
		t.Fatalf("sign up again after delete: code %q", code)
	}
}

// TestDeleteAccountDeletesBackupsAtStorageAgainstRealServer: a personal backup
// at a WebDAV store is deleted with the account. The repository's files go; a
// file the user put in the same folder stays, and the folder stays with it.
// The email can sign up again afterwards.
func TestDeleteAccountDeletesBackupsAtStorageAgainstRealServer(t *testing.T) {
	const email = "delete-backups@example.test"
	const remote = "delete-backups-webdav"
	s := setupDeleteAccount(t, email)
	token, storeDir := webdavStore(t, remote, "delete")
	source := filepath.Join(t.TempDir(), "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("delete me"), 0o600))
	const repoPath = "backups/delete-a"
	backupAtStore(t, "backup-delete", "Delete", token, remote, repoPath, source)
	repo := filepath.Join(storeDir, repoPath)
	must(t, os.WriteFile(filepath.Join(repo, "notes.txt"), []byte("mine"), 0o600))
	must(t, os.WriteFile(filepath.Join(repo, "index", "my-index.txt"), []byte("mine"), 0o600))
	if _, err := os.Stat(filepath.Join(repo, "config")); err != nil {
		t.Fatalf("repository config not on the store before delete: %v", err)
	}

	check := engineData(t, engine.AccountDeleteCheck("{}"))
	if n, _ := check["backupsAtStorage"].(float64); n != 1 {
		t.Fatalf("review backupsAtStorage = %v, want 1", check["backupsAtStorage"])
	}

	engineData(t, engine.AccountDelete(mustJSON(map[string]any{"deleteBackups": true})))

	if _, err := os.Stat(filepath.Join(repo, "config")); !os.IsNotExist(err) {
		t.Fatalf("repository config still on the store after delete: %v", err)
	}
	for _, dir := range []string{"data", "snapshots", "locks", "keys"} {
		if _, err := os.Stat(filepath.Join(repo, dir)); !os.IsNotExist(err) {
			t.Fatalf("repository folder %s still on the store after delete: %v", dir, err)
		}
	}
	if left, _ := os.ReadDir(filepath.Join(repo, "index")); len(left) != 1 || left[0].Name() != "my-index.txt" {
		t.Fatalf("index folder after delete = %v, want only the person's own file", left)
	}
	content, err := os.ReadFile(filepath.Join(repo, "notes.txt"))
	must(t, err)
	if string(content) != "mine" {
		t.Fatalf("foreign file changed: %q", content)
	}
	signUpAgain(t, s)
}

// TestDeleteAccountKeepsBackupsWhenNotAskedAgainstRealServer: without
// deleteBackups the account goes and the backup's files stay at the store.
func TestDeleteAccountKeepsBackupsWhenNotAskedAgainstRealServer(t *testing.T) {
	const email = "delete-keep@example.test"
	const remote = "delete-keep-webdav"
	s := setupDeleteAccount(t, email)
	token, storeDir := webdavStore(t, remote, "keep")
	source := filepath.Join(t.TempDir(), "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("keep me"), 0o600))
	const repoPath = "backups/keep-a"
	backupAtStore(t, "backup-keep", "Keep", token, remote, repoPath, source)

	engineData(t, engine.AccountDelete(mustJSON(map[string]any{"deleteBackups": false})))

	if _, err := os.Stat(filepath.Join(storeDir, repoPath, "config")); err != nil {
		t.Fatalf("repository config gone though backups were kept: %v", err)
	}
	signUpAgain(t, s)
}

// TestDeleteAccountKeptWhenBackupFailsAgainstRealServer: one backup's storage
// cannot be reached. The deletion stops, the answer names that backup, and the
// account stays signed in.
func TestDeleteAccountKeptWhenBackupFailsAgainstRealServer(t *testing.T) {
	const email = "delete-fail@example.test"
	const remote = "delete-fail-webdav"
	const deadRemote = "delete-fail-dead"
	setupDeleteAccount(t, email)
	token, _ := webdavStore(t, remote, "fail")
	source := filepath.Join(t.TempDir(), "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("fail"), 0o600))
	backupAtStore(t, "backup-fail", "Unreachable", token, remote, "backups/fail-a", source)

	// A second login to a store that is already shut down.
	dead := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(t.TempDir()), LockSystem: webdav.NewMemLS()})
	deadURL := dead.URL
	dead.Close()
	t.Cleanup(func() { fsconfig.DeleteRemote(deadRemote) })
	deadOut := engineData(t, engine.KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": deadRemote,
		"config":     map[string]string{"type": "webdav", "url": deadURL, "vendor": "other", "user": "dead", "pass": "DEAD-LOGIN-SECRET"},
	})))
	deadToken, _ := deadOut["token"].(string)
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": "backup-dead",
		"settings": map[string]any{
			"name": "Dead", "connection": deadToken, "storageType": "webdav", "storageName": "Dead store",
			"path": "backups/dead", "sourceFolders": []string{source}, "excludeRules": []string{},
		},
	})))

	out := engine.AccountDelete(mustJSON(map[string]any{"deleteBackups": true}))
	var env struct {
		Success bool            `json:"success"`
		Code    string          `json:"code"`
		Data    json.RawMessage `json:"data"`
	}
	must(t, json.Unmarshal([]byte(out), &env))
	if env.Success || env.Code != "BACKUPS_NOT_DELETED" {
		t.Fatalf("delete with an unreachable backup: success=%v code=%q, want BACKUPS_NOT_DELETED", env.Success, env.Code)
	}
	noSecretIn(t, out, "DEAD-LOGIN-SECRET", "DELETE-LOGIN-SECRET", accountPassword)
	if !strings.Contains(string(env.Data), "Unreachable") && !strings.Contains(string(env.Data), "Dead") {
		t.Fatalf("answer names no backup still there: %s", env.Data)
	}

	// The account is still signed in on this device.
	st := engineData(t, engine.AccountStatus("{}"))
	if signedIn, _ := st["signedIn"].(bool); !signedIn {
		t.Fatalf("account status after refused delete = %v, want signedIn true", st)
	}
}

// TestDeleteAccountStopsAtMissingBackupAgainstRealServer: a backup on this
// device's own disk is deleted too and leaves the account's list. A backup whose
// folder is not there, as on a disk that is not mounted, keeps the account.
func TestDeleteAccountStopsAtMissingBackupAgainstRealServer(t *testing.T) {
	const email = "delete-missing@example.test"
	const remote = "delete-missing-webdav"
	setupDeleteAccount(t, email)
	token, storeDir := webdavStore(t, remote, "missing")
	source := filepath.Join(t.TempDir(), "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("local"), 0o600))

	diskPath := filepath.Join(t.TempDir(), "disk-backup")
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": "a-disk",
		"settings": map[string]any{"name": "On disk", "storageType": "local", "path": diskPath, "sourceFolders": []string{source}, "excludeRules": []string{}},
	})))
	engineData(t, engine.RcloneInitForBackup("local", diskPath, "a-disk"))
	backupAtStore(t, "b-missing", "Unmounted", token, remote, "backups/missing", source)
	away := filepath.Join(storeDir, "away")
	must(t, os.Rename(filepath.Join(storeDir, "backups", "missing"), away))

	check := engineData(t, engine.AccountDeleteCheck("{}"))
	if n, _ := check["backupsAtStorage"].(float64); n != 2 {
		t.Fatalf("review = %v, want 2 backups", check)
	}
	out := engine.AccountDelete(mustJSON(map[string]any{"deleteBackups": true}))
	if code := envelopeCode(t, out); code != "BACKUPS_NOT_DELETED" || !strings.Contains(out, "Unmounted") || strings.Contains(out, "On disk") || !strings.Contains(out, `"deletedIds":["a-disk"]`) {
		t.Fatalf("delete with a missing backup = %s", out)
	}
	if _, err := os.Stat(diskPath); !os.IsNotExist(err) {
		t.Fatalf("the backup on this disk is still there: %v", err)
	}
	if n, _ := engineData(t, engine.AccountDeleteCheck("{}"))["backupsAtStorage"].(float64); n != 1 {
		t.Fatalf("backups left in the account = %v, want 1", n)
	}

	// With its storage back, the same deletion goes through.
	must(t, os.Rename(away, filepath.Join(storeDir, "backups", "missing")))
	engineData(t, engine.AccountDelete(mustJSON(map[string]any{"deleteBackups": true})))
	if _, err := os.Stat(filepath.Join(storeDir, "backups", "missing")); !os.IsNotExist(err) {
		t.Fatalf("the returned backup is still there: %v", err)
	}
}
