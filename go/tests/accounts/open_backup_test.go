package accounts

import (
	"encoding/json"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

// TestOtherDeviceOpensBackupByIDAgainstRealServer: device A backs up to a WebDAV
// store both devices reach with a login, and keeps a second backup on its own
// disk. Device B, which holds only the login token, lists and opens A's backup
// by ID, browses it through the target and restores a file. B cannot open A's
// local backup. B lists a connection and creates a folder on it with the token
// alone.
func TestOtherDeviceOpensBackupByIDAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	const email = "open-backup@example.test"
	const remote = "open-backup-webdav"
	const loginSecret = "OPEN-BACKUP-LOGIN-SECRET"
	dirA, dirB := t.TempDir(), t.TempDir()
	dataDir := t.TempDir()
	source := filepath.Join(dataDir, "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("open by id"), 0o600))

	davRoot := t.TempDir()
	dav := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(davRoot), LockSystem: webdav.NewMemLS()})
	t.Cleanup(dav.Close)
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })

	// Device A: vault, sign-up, the login, and a backup to the WebDAV store.
	useDevice(t, dirA)
	must(t, store.Create(appdirs.DatabasePath(), ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dirA, "a-vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	engineData(t, engine.AccountSignUp(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "First device",
		"platform": "linux", "serverUrl": root,
	})))
	engineData(t, engine.AccountConfirmEmail(mustJSON(map[string]any{"code": waitCode(t, logs, email, "signup_verify")})))
	loginOut := engineData(t, engine.KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "webdav", "url": dav.URL, "vendor": "other", "user": "open", "pass": loginSecret},
	})))
	token, _ := loginOut["token"].(string)
	if token == "" {
		t.Fatal("login registration returned no token")
	}

	const repoRemotePath = "backups/open-a"
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": "backup-open",
		"settings": map[string]any{
			"name": "Open", "connection": token, "storageType": "webdav", "storageName": "WebDAV",
			"path": repoRemotePath, "sourceFolders": []string{source}, "excludeRules": []string{},
		},
	})))
	engineData(t, engine.RcloneInitForBackup(remote, repoRemotePath, "backup-open"))
	snap, _ := engineData(t, engine.RcloneBackupAdvancedByBackup(mustJSON(map[string]any{
		"backupId": "backup-open", "sources": []string{source}, "remote": remote, "path": repoRemotePath,
	})))["snapshot_id"].(string)
	if snap == "" {
		t.Fatal("device A's backup returned no snapshot ID")
	}

	localRepo := filepath.Join(dataDir, "repo-local")
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": "backup-local",
		"settings": map[string]any{"name": "Local", "path": localRepo, "sourceFolders": []string{source}, "excludeRules": []string{}},
	})))

	// Device B: a fresh process view of the remote (rclone forgets it), its own
	// data folder, then sign-in. B's app row keeps only the token.
	fsconfig.DeleteRemote(remote)
	useDevice(t, dirB)
	must(t, store.Create(appdirs.DatabasePath(), ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dirB, "b-vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	engineData(t, engine.AccountSignIn(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "Second device",
		"platform": "linux", "serverUrl": root,
	})))

	list := engineData(t, engine.KeyStoreBackupsList("{}"))
	noSecretIn(t, mustJSON(list), accountPassword, loginSecret)
	row := listedBackup(t, list, "backup-open")
	if row["path"] != repoRemotePath || row["thisDevice"] != false {
		t.Fatalf("backup on device B = %v, want path %q on another device", row, repoRemotePath)
	}

	// B opens A's backup by ID. The remote comes from the login; the current
	// connection is not touched.
	opened := engineData(t, engine.KeyStoreOpenBackup(mustJSON(map[string]any{"backupId": "backup-open"})))
	noSecretIn(t, mustJSON(opened), loginSecret)
	if opened["remote"] == "" || opened["path"] != repoRemotePath || opened["thisDevice"] != false {
		t.Fatalf("open backup A on device B = %v", opened)
	}
	target := map[string]any{"remote": opened["remote"], "path": opened["path"]}

	// B lists A's snapshots through the target, then restores one file.
	batch := engine.RcloneGetSnapshotSummariesBatchByBackup(mustJSON(map[string]any{
		"backupId": "backup-open", "remote": target["remote"], "path": target["path"],
		"snapshotIDs": []string{snap},
	}))
	if code := envelopeCode(t, batch); code != "" {
		t.Fatalf("snapshot summaries on device B: code %q", code)
	}
	noSecretIn(t, batch, loginSecret)
	got := engineData(t, engine.RcloneExtractFileWithProgressByBackup(mustJSON(map[string]any{
		"backupId": "backup-open", "remote": target["remote"], "path": target["path"],
		"snapshot_id": snap, "file_path": filepath.Join(source, "note.txt"),
	})))
	localPath, _ := got["local_path"].(string)
	content, err := os.ReadFile(localPath)
	must(t, err)
	if string(content) != "open by id" {
		t.Fatalf("restored file = %q, want %q", content, "open by id")
	}

	// A's backup on its own disk is not reachable from B.
	if code := envelopeCode(t, engine.KeyStoreOpenBackup(mustJSON(map[string]any{"backupId": "backup-local"}))); code != "BACKUP_ON_OTHER_DEVICE" {
		t.Fatalf("open local backup on device B: code %q, want BACKUP_ON_OTHER_DEVICE", code)
	}

	// B lists the connection and creates a folder on it from the token alone.
	connID := locations.ID{Kind: locations.KindConn, Head: token}.Format()
	listing := engineData(t, engine.LocationsListStart(mustJSON(map[string]any{"id": connID})))
	if _, ok := listing["listing_id"].(string); !ok {
		t.Fatalf("list connection on device B: %v", listing)
	}
	engineData(t, engine.FilesNewFolder(mustJSON(map[string]any{"parent": connID, "name": "made-by-b"})))
	if _, err := os.Stat(filepath.Join(davRoot, "made-by-b")); err != nil {
		t.Fatalf("folder not created on the storage: %v", err)
	}
}

// envelopeCode returns the error code of an engine envelope, or "" on success.
func envelopeCode(t *testing.T, out string) string {
	t.Helper()
	var env struct {
		Success bool   `json:"success"`
		Code    string `json:"code"`
	}
	must(t, json.Unmarshal([]byte(out), &env))
	if env.Success {
		return ""
	}
	return env.Code
}

// TestOtherDeviceColdExtractAndRestoreAgainstRealServer: device B's first engine
// call after sign-in is an extract of A's backup through its target, then a
// restore of one file, with no summaries or prepare call before them. A browse
// of the folder and the snapshot summary follow, through their target forms.
func TestOtherDeviceColdExtractAndRestoreAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	const email = "open-cold@example.test"
	const remote = "open-cold-webdav"
	const loginSecret = "OPEN-COLD-LOGIN-SECRET"
	dirA, dirB := t.TempDir(), t.TempDir()
	dataDir := t.TempDir()
	source := filepath.Join(dataDir, "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("cold open"), 0o600))

	davRoot := t.TempDir()
	dav := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(davRoot), LockSystem: webdav.NewMemLS()})
	t.Cleanup(dav.Close)
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })

	useDevice(t, dirA)
	must(t, store.Create(appdirs.DatabasePath(), ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dirA, "a-vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	engineData(t, engine.AccountSignUp(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "First device",
		"platform": "linux", "serverUrl": root,
	})))
	engineData(t, engine.AccountConfirmEmail(mustJSON(map[string]any{"code": waitCode(t, logs, email, "signup_verify")})))
	token, _ := engineData(t, engine.KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "webdav", "url": dav.URL, "vendor": "other", "user": "open", "pass": loginSecret},
	})))["token"].(string)

	const repoRemotePath = "backups/open-cold"
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": "backup-cold",
		"settings": map[string]any{
			"name": "Cold", "connection": token, "storageType": "webdav", "storageName": "WebDAV",
			"path": repoRemotePath, "sourceFolders": []string{source}, "excludeRules": []string{},
		},
	})))
	engineData(t, engine.RcloneInitForBackup(remote, repoRemotePath, "backup-cold"))
	snap, _ := engineData(t, engine.RcloneBackupAdvancedByBackup(mustJSON(map[string]any{
		"backupId": "backup-cold", "sources": []string{source}, "remote": remote, "path": repoRemotePath,
	})))["snapshot_id"].(string)
	if snap == "" {
		t.Fatal("device A's backup returned no snapshot ID")
	}

	// Device B: a new process view. rclone forgets the remote and no repository
	// is open or parked, as after a restart. Then sign-in.
	fsconfig.DeleteRemote(remote)
	engine.ForgetRepositories()
	useDevice(t, dirB)
	must(t, store.Create(appdirs.DatabasePath(), ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dirB, "b-vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	engineData(t, engine.AccountSignIn(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "Second device",
		"platform": "linux", "serverUrl": root,
	})))
	opened := engineData(t, engine.KeyStoreOpenBackup(mustJSON(map[string]any{"backupId": "backup-cold"})))
	noSecretIn(t, mustJSON(opened), loginSecret)
	target := map[string]any{"backupId": "backup-cold", "remote": opened["remote"], "path": opened["path"]}

	// First call on the target: extract. Preview and extract both use this form.
	withTarget := func(extra map[string]any) string {
		m := map[string]any{}
		for k, v := range target {
			m[k] = v
		}
		for k, v := range extra {
			m[k] = v
		}
		return mustJSON(m)
	}
	got := engineData(t, engine.RcloneExtractFileWithProgressByBackup(withTarget(map[string]any{
		"snapshot_id": snap, "file_path": filepath.Join(source, "note.txt"),
	})))
	localPath, _ := got["local_path"].(string)
	content, err := os.ReadFile(localPath)
	must(t, err)
	if string(content) != "cold open" {
		t.Fatalf("cold extract = %q, want %q", content, "cold open")
	}

	// Restore one file as the next call, into a folder on B's disk.
	dest := filepath.Join(dataDir, "restored")
	engineData(t, engine.RcloneRestoreAdvancedByBackup(withTarget(map[string]any{
		"snapshot_id": snap, "destination": dest, "overwrite": "always",
		"include_paths": []string{filepath.Join(source, "note.txt")},
	})))
	restored, err := os.ReadFile(filepath.Join(dest, filepath.Join(source, "note.txt")))
	if err != nil {
		t.Fatalf("restored file missing: %v", err)
	}
	if string(restored) != "cold open" {
		t.Fatalf("restored file = %q, want %q", restored, "cold open")
	}

	// Browse the folder and read the snapshot through the target forms.
	listed := engineData(t, engine.RcloneListDirAdvancedByBackup(withTarget(map[string]any{
		"snapshot_id": snap, "browse_dir": source,
	})))
	if listed == nil {
		t.Fatal("browse returned no data")
	}
	engineData(t, engine.RcloneGetSnapshotAdvancedByBackup(withTarget(map[string]any{"snapshot_id": snap})))
	engineData(t, engine.RclonePrepareRepositoryAdvancedByBackup(withTarget(nil)))
}
