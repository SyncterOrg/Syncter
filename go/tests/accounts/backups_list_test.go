package accounts

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// TestOtherDeviceListsAndRestoresBackupAgainstRealServer runs device A, which
// makes and runs a backup in the account, and device B, which signs in later.
// B lists A's backup under the other devices with A's last status and device
// name, and restores one file from it by ID. B never gets A's access key: the
// engine reads it from the account bundle.
func TestOtherDeviceListsAndRestoresBackupAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	const email = "backups-list@example.test"
	dirA, dirB := t.TempDir(), t.TempDir()
	dataDir := t.TempDir()
	source := filepath.Join(dataDir, "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("first"), 0o600))

	// Device A: a no-account vault, then sign-up and the email code.
	useDevice(t, dirA)
	dbPath := appdirs.DatabasePath()
	must(t, store.Create(dbPath, ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dirA, "a-vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	engineData(t, engine.AccountSignUp(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "First device",
		"platform": "linux", "serverUrl": root,
	})))
	engineData(t, engine.AccountConfirmEmail(mustJSON(map[string]any{"code": waitCode(t, logs, email, "signup_verify")})))

	// A makes the backup with its settings entry, then runs it.
	repoA := filepath.Join(dataDir, "repo-a")
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": "backup-a",
		"settings": map[string]any{"name": "Docs", "sourceFolders": []string{source}, "excludeRules": []string{}},
	})))
	engineData(t, engine.RcloneInitForBackup("", repoA, "backup-a"))
	registerBackup(t, dbPath, "backup-a", repoA)
	snap, _ := engineData(t, engine.RcloneBackupByBackup(source, "backup-a"))["snapshot_id"].(string)
	if snap == "" {
		t.Fatal("device A's backup returned no snapshot ID")
	}

	// Device B: its own no-account vault, then sign-in to the same account.
	useDevice(t, dirB)
	must(t, store.Create(appdirs.DatabasePath(), ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dirB, "b-vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	engineData(t, engine.AccountSignIn(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "Second device",
		"platform": "linux", "serverUrl": root,
	})))

	// B lists A's backup under the other devices, with A's name and last status.
	list := engineData(t, engine.KeyStoreBackupsList("{}"))
	noSecretIn(t, mustJSON(list), accountPassword)
	row := listedBackup(t, list, "backup-a")
	if row["thisDevice"] != false || row["ownerDeviceName"] != "First device" || row["name"] != "Docs" {
		t.Fatalf("backup A on device B = %v, want other device, owner First device, name Docs", row)
	}
	status, _ := row["lastStatus"].(map[string]any)
	if status == nil || status["result"] != "ok" {
		t.Fatalf("backup A last status on device B = %v, want result ok", row["lastStatus"])
	}

	// B opens A's repository by ID first, as the app does on connect. Its key comes
	// from the bundle. A restore straight after a cold open of the repository
	// failed with TREE_ERROR in this test.
	if code := backupOpensCode("backup-a", repoA); code != "" {
		t.Fatalf("device B cannot open backup A through the bundle: %s", code)
	}
	// B restores one file from A's backup by ID.
	got := engineData(t, engine.RcloneExtractFileWithProgressByBackup(mustJSON(map[string]any{
		"backupId": "backup-a", "remote": "", "path": repoA,
		"snapshot_id": snap, "file_path": filepath.Join(source, "note.txt"),
	})))
	localPath, _ := got["local_path"].(string)
	content, err := os.ReadFile(localPath)
	must(t, err)
	if string(content) != "first" {
		t.Fatalf("restored file = %q, want %q", content, "first")
	}
}

// listedBackup returns the list row of one backup id.
func listedBackup(t *testing.T, list map[string]any, id string) map[string]any {
	t.Helper()
	rows, _ := list["backups"].([]any)
	for _, r := range rows {
		row, _ := r.(map[string]any)
		if row["id"] == id {
			return row
		}
	}
	t.Fatalf("backup %q is not in the list: %v", id, list)
	return nil
}
