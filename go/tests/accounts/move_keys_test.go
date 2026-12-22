package accounts

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// engineData runs one engine export and returns its data object. It fails when
// the export did not succeed.
func engineData(t *testing.T, out string) map[string]any {
	t.Helper()
	var env struct {
		Success bool           `json:"success"`
		Error   string         `json:"error"`
		Code    string         `json:"code"`
		Data    map[string]any `json:"data"`
	}
	if err := json.Unmarshal([]byte(out), &env); err != nil {
		t.Fatalf("envelope: %v", err)
	}
	if !env.Success {
		t.Fatalf("export failed: code %q", env.Code)
	}
	return env.Data
}

// engineCode returns the error code of a failed export, or "" on success.
func engineCode(out string) string {
	var env struct {
		Success bool   `json:"success"`
		Code    string `json:"code"`
	}
	if json.Unmarshal([]byte(out), &env) != nil || env.Success {
		return ""
	}
	return env.Code
}

// noSecretIn fails when out carries one of the secrets.
func noSecretIn(t *testing.T, out string, secrets ...string) {
	t.Helper()
	for _, s := range secrets {
		if s != "" && strings.Contains(out, s) {
			t.Fatalf("an export output carries a secret")
		}
	}
}

// randomVaultKey is a 32-byte vault key in base64, as a phone app passes it.
func randomVaultKey(t *testing.T) string {
	t.Helper()
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		t.Fatal(err)
	}
	return base64.StdEncoding.EncodeToString(b)
}

// oldLocalPassword is the restic password the local recovery key derives.
func oldLocalPassword(t *testing.T, recovery string) string {
	t.Helper()
	norm, err := keystore.ParseRecoveryKey(recovery)
	must(t, err)
	return keystore.RecoveryBackupPassword(norm)
}

// opensWith reports whether the repository at path opens with password.
func opensWith(path, password string) bool {
	out := engine.ResticCheckAdvanced(mustJSON(map[string]any{"remote": "", "path": path, "password": password}))
	return engineCode(out) == ""
}

func mustJSON(v any) string {
	raw, _ := json.Marshal(v)
	return string(raw)
}

// backupOpensCode asks the engine to open backupID's repository at path with the
// key the key store holds for it, and returns the error code ("" when it opens).
func backupOpensCode(backupID, path string) string {
	return engineCode(engine.ResticCheckAdvancedByBackup(mustJSON(map[string]any{
		"backupId": backupID, "remote": "", "path": path,
	})))
}

// useDevice points the engine at the app data folder of one device.
func useDevice(t *testing.T, dir string) {
	t.Helper()
	t.Setenv("SYNCTER_DATA_DIR", dir)
}

// registerBackup lists a repository in the app database, as the app does.
func registerBackup(t *testing.T, dbPath, id, path string) {
	t.Helper()
	st, err := store.Open(dbPath)
	must(t, err)
	defer st.Close()
	must(t, st.UpsertRepository(store.Repository{ID: id, Name: id, Path: path, Type: "local"}))
}

// TestNoAccountKeysMoveIntoAccountAgainstRealServer runs two no-account devices
// through the engine. Device A's local backup moves into the new account at
// sign-up, and it runs and browses from the bundle. Device B signs in and its
// backup merges in. After the account's recovery key is confirmed, the old local
// recovery key stops opening the backups. Sign-out stops the backups on the
// device, and sign-in again restores them.
func TestNoAccountKeysMoveIntoAccountAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	const email = "move-keys@example.test"
	// Each device has its own data folder, so its app database lists only its
	// own backups, as on a real device.
	dirA, dirB := t.TempDir(), t.TempDir()
	useDevice(t, dirA)
	dbPath := appdirs.DatabasePath()
	must(t, store.Create(dbPath, ""))
	dataDir := t.TempDir()
	source := filepath.Join(dataDir, "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("first"), 0o600))

	// Device A: a no-account vault with one local backup.
	keyA := randomVaultKey(t)
	vaultA := filepath.Join(dirA, "a-vault.json")
	createdA := engine.VaultCreateLocal(mustJSON(map[string]any{"vaultPath": vaultA, "vaultKeyB64": keyA}))
	recoveryA := engineData(t, createdA)["recoveryKey"].(string)
	repoA := filepath.Join(dataDir, "repo-a")
	engineData(t, engine.RcloneInitForBackup("", repoA, "backup-a"))
	registerBackup(t, dbPath, "backup-a", repoA)
	engineData(t, engine.RcloneBackupByBackup(source, "backup-a"))
	oldA := oldLocalPassword(t, recoveryA)
	if !opensWith(repoA, oldA) {
		t.Fatal("the local recovery key must open backup A before sign-up")
	}

	// Sign-up moves A's keys into the new account's bundle.
	engineData(t, engine.AccountSignUp(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "First device",
		"platform": "linux", "serverUrl": root,
	})))
	confA := engineData(t, engine.AccountConfirmEmail(mustJSON(map[string]any{"code": waitCode(t, logs, email, "signup_verify")})))
	accountRecovery, _ := confA["recoveryKey"].(string)
	noSecretIn(t, mustJSON(confA), accountPassword, oldA)
	vOpen, err := vault.UnlockWithKey(vaultA, mustBase64(t, keyA))
	must(t, err)
	if _, ok := vOpen.BackupKey("backup-a"); ok {
		t.Fatal("backup A's key is still in the vault after sign-up")
	}

	// The backup runs and browses by ID through the bundle.
	source2 := filepath.Join(dataDir, "source-2")
	must(t, os.MkdirAll(source2, 0o700))
	must(t, os.WriteFile(filepath.Join(source2, "note.txt"), []byte("second"), 0o600))
	snap, _ := engineData(t, engine.RcloneBackupByBackup(source2, "backup-a"))["snapshot_id"].(string)
	if snap == "" {
		t.Fatal("the backup returned no snapshot ID")
	}
	engineData(t, engine.RcloneListDirByBackup(snap, "", "backup-a"))

	// Confirming the account's recovery key retires the local key on every backup.
	engineData(t, engine.AccountConfirmRecoveryKeySaved("{}"))
	if opensWith(repoA, oldA) {
		t.Fatal("the old local recovery key still opens backup A after the account confirmed")
	}
	status := engineData(t, engine.KeyStoreLocalRecoveryKeyStatus("{}"))
	if status["working"] != false {
		t.Fatalf("local recovery key working = %v, want false", status["working"])
	}
	noSecretIn(t, mustJSON(status), recoveryA, accountRecovery, oldA)
	// Signed in, the local recovery key cannot be renewed: it would be added back.
	var renew map[string]any
	must(t, json.Unmarshal([]byte(engine.VaultRenewRecoveryKey("{}")), &renew))
	if renew["success"] == true || renew["code"] != "ACCOUNT_RECOVERY_KEY" {
		t.Fatalf("renew while signed in = %v, want ACCOUNT_RECOVERY_KEY", renew)
	}
	if opensWith(repoA, oldA) {
		t.Fatal("the refused renew added a local recovery key back to backup A")
	}

	// Device B: a second no-account vault with its own backup, then sign-in.
	useDevice(t, dirB)
	dbPathB := appdirs.DatabasePath()
	must(t, store.Create(dbPathB, ""))
	keyB := randomVaultKey(t)
	vaultB := filepath.Join(dirB, "b-vault.json")
	recoveryB := engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{"vaultPath": vaultB, "vaultKeyB64": keyB})))["recoveryKey"].(string)
	repoB := filepath.Join(dataDir, "repo-b")
	engineData(t, engine.RcloneInitForBackup("", repoB, "backup-b"))
	registerBackup(t, dbPathB, "backup-b", repoB)
	engineData(t, engine.RcloneBackupByBackup(source, "backup-b"))
	oldB := oldLocalPassword(t, recoveryB)

	signIn := engineData(t, engine.AccountSignIn(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "Second device",
		"platform": "linux", "serverUrl": root,
	})))
	if moved, _ := signIn["backupsMoved"].(float64); moved != 1 {
		t.Fatalf("backupsMoved on device B = %v, want 1", signIn["backupsMoved"])
	}
	noSecretIn(t, mustJSON(signIn), accountPassword, oldB)
	// Device B's backup merged in, and so did A's: both open through the bundle.
	if code := backupOpensCode("backup-b", repoB); code != "" {
		t.Fatalf("device B cannot open its own backup through the bundle: %s", code)
	}
	if code := backupOpensCode("backup-a", repoA); code != "" {
		t.Fatalf("device B cannot open backup A through the bundle: %s", code)
	}
	// The app's pass on device B retires B's local recovery key, as the account's
	// recovery key is already confirmed.
	engineData(t, engine.AccountPass("{}"))
	if opensWith(repoB, oldB) {
		t.Fatal("device B's old local recovery key still opens backup B")
	}

	// Sign-out on device A stops its backups; sign-in again restores them.
	useDevice(t, dirA)
	engineData(t, engine.AccountOpenVault(mustJSON(map[string]any{"vaultPath": vaultA, "vaultKeyB64": keyA})))
	check := engineData(t, engine.AccountSignOutCheck("{}"))
	if check["signedIn"] != true || check["backupsStopping"] != float64(1) || check["keysNotMoved"] != float64(0) {
		t.Fatalf("sign-out check = %v", check)
	}
	engineData(t, engine.AccountSignOutThisDevice("{}"))
	if code := backupOpensCode("backup-a", repoA); code != "KEY_NOT_FOUND" {
		t.Fatalf("after sign-out backup A opens with code %q, want KEY_NOT_FOUND", code)
	}
	engineData(t, engine.AccountSignIn(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "First device",
		"platform": "linux", "serverUrl": root,
	})))
	if code := backupOpensCode("backup-a", repoA); code != "" {
		t.Fatalf("after sign-in again backup A cannot open: %s", code)
	}
}

func mustBase64(t *testing.T, b64 string) []byte {
	t.Helper()
	raw, err := base64.StdEncoding.DecodeString(b64)
	must(t, err)
	return raw
}
