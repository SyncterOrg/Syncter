//go:build !js

package engine

import (
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// keyTestAppDB points the engine at an empty temp app database, so backup-level
// steps never touch a real database.
func keyTestAppDB(t *testing.T) string {
	t.Helper()
	dbPath := filepath.Join(t.TempDir(), "app.sqlite")
	if err := store.Create(dbPath, ""); err != nil {
		t.Fatal(err)
	}
	driveMu.Lock()
	oldDB := driveDBPath
	driveDBPath = dbPath
	driveMu.Unlock()
	t.Cleanup(func() {
		driveMu.Lock()
		driveDBPath = oldDB
		driveMu.Unlock()
	})
	return dbPath
}

func keyTestEnvelope(t *testing.T, out string) map[string]any {
	t.Helper()
	var env map[string]any
	if err := json.Unmarshal([]byte(out), &env); err != nil {
		t.Fatalf("envelope is not JSON: %v: %s", err, out)
	}
	return env
}

func keyTestDataString(t *testing.T, out, field string) string {
	t.Helper()
	env := keyTestEnvelope(t, out)
	if env["success"] != true {
		t.Fatalf("export failed: %s", out)
	}
	data, _ := env["data"].(map[string]any)
	value, _ := data[field].(string)
	return value
}

func keyTestKey() string {
	return base64.StdEncoding.EncodeToString([]byte(strings.Repeat("k", 32)))
}

// The ID-based twin must answer like the password export and never echo the
// password.
func TestBackupTwinMatchesPasswordExport(t *testing.T) {
	dir := t.TempDir()
	vaultPath := filepath.Join(dir, "vault.json")
	created := VaultCreateLocal(`{"vaultPath":"` + vaultPath + `","vaultKeyB64":"` + keyTestKey() + `"}`)
	if keyTestDataString(t, created, "recoveryKey") == "" {
		t.Fatal("no recovery key on create")
	}

	repoPath := filepath.Join(dir, "repo")
	if out := RcloneInitForBackup("", repoPath, "backup-1"); !envelopeOK(out) {
		t.Fatalf("init for backup: %s", out)
	}
	if out := RcloneInitForBackup("", repoPath+"-again", "backup-1"); keyTestEnvelope(t, out)["code"] != "KEY_EXISTS" {
		t.Fatalf("existing key was replaced: %s", out)
	}

	pw, err := keyStore().Password("backup-1")
	if err != nil {
		t.Fatal(err)
	}
	direct := ResticCheck(pw)
	twin := ResticCheckByBackup("backup-1")
	d, tw := keyTestEnvelope(t, direct), keyTestEnvelope(t, twin)
	if d["success"] != tw["success"] || d["code"] != tw["code"] || d["exit_code"] != tw["exit_code"] {
		t.Fatalf("twin differs: direct=%s twin=%s", direct, twin)
	}
	for _, out := range []string{created, direct, twin} {
		if strings.Contains(out, pw) {
			t.Fatalf("output leaks the access key: %s", out)
		}
	}
	if out := ResticCheckByBackup("missing"); keyTestEnvelope(t, out)["code"] != "KEY_NOT_FOUND" {
		t.Fatalf("missing backup: %s", out)
	}
}

// A new vault is saved together with its recovery state. An app that stops right
// after the file appears must not leave a vault whose backups never get the
// recovery key.
func TestNewVaultHoldsRecoveryStateFromTheStart(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	key := []byte(strings.Repeat("k", 32))
	if _, err := createLocal(path, key); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(path + ".bak"); !os.IsNotExist(err) {
		t.Fatalf("the vault was saved more than once (%v)", err)
	}
	v, err := vault.UnlockWithKey(path, key)
	if err != nil {
		t.Fatal(err)
	}
	s := keystore.New(func() *vault.Vault { return v })
	if _, ok := s.RecoveryPassword(); !ok || !s.RecoveryPending() {
		t.Fatal("the recovery state is not in the new vault")
	}
}

func TestRecoveryRenewInvalidatesOldKey(t *testing.T) {
	keyTestAppDB(t)
	dir := t.TempDir()
	vaultPath := filepath.Join(dir, "vault.json")
	oldKey := VaultCreateLocal(`{"vaultPath":"` + vaultPath + `","vaultKeyB64":"` + keyTestKey() + `"}`)
	old := keyTestDataString(t, oldKey, "recoveryKey")

	renewed := VaultRenewRecoveryKey(`{}`)
	fresh := keyTestDataString(t, renewed, "recoveryKey")
	if fresh == old {
		t.Fatal("renew returned the same key")
	}
	if pending := keyStore().RecoveryPending(); !pending {
		t.Fatal("renew did not mark the key unconfirmed")
	}

	newDeviceKey := base64.StdEncoding.EncodeToString([]byte(strings.Repeat("n", 32)))
	reject := VaultReopenWithRecoveryKey(`{"vaultPath":"` + vaultPath + `","recoveryKey":"` + old + `","newVaultKeyB64":"` + newDeviceKey + `"}`)
	if keyTestEnvelope(t, reject)["code"] != "recovery_key_wrong" {
		t.Fatalf("old recovery key still opened the vault: %s", reject)
	}
	accept := VaultReopenWithRecoveryKey(`{"vaultPath":"` + vaultPath + `","recoveryKey":"` + fresh + `","newVaultKeyB64":"` + newDeviceKey + `"}`)
	if keyTestEnvelope(t, accept)["success"] != true {
		t.Fatalf("new recovery key refused: %s", accept)
	}
}

func TestPasswordVaultConvertsOnce(t *testing.T) {
	keyTestAppDB(t)
	dir := t.TempDir()
	vaultPath := filepath.Join(dir, "vault.json")
	legacy, _, err := vault.Create(vaultPath, "a legacy password here", false, vault.TestKDF)
	if err != nil {
		t.Fatal(err)
	}
	if err := legacy.SetBackupKey("backup-old", "legacy-restic-key"); err != nil {
		t.Fatal(err)
	}
	legacy.Lock()

	out := VaultConvertPasswordVault(`{"vaultPath":"` + vaultPath + `","accountPassword":"a legacy password here","newVaultKeyB64":"` + keyTestKey() + `"}`)
	recovery := keyTestDataString(t, out, "recoveryKey")
	if strings.Contains(out, "legacy-restic-key") {
		t.Fatal("conversion output leaks a backup key")
	}
	if again := VaultConvertPasswordVault(`{"vaultPath":"` + vaultPath + `","accountPassword":"a legacy password here","newVaultKeyB64":"` + keyTestKey() + `"}`); keyTestEnvelope(t, again)["success"] == true {
		t.Fatal("converted vault still opens with the password")
	}
	if pw, err := keyStore().Password("backup-old"); err != nil || pw != "legacy-restic-key" {
		t.Fatalf("backup key after conversion: %v", err)
	}
	reopen := VaultReopenWithRecoveryKey(`{"vaultPath":"` + vaultPath + `","recoveryKey":"` + recovery + `","newVaultKeyB64":"` + keyTestKey() + `"}`)
	if keyTestEnvelope(t, reopen)["success"] != true {
		t.Fatalf("recovery key after conversion: %s", reopen)
	}
}

// A recovery key must open every backup. Renew moves each backup to the new
// key and removes the old one.
func TestRecoveryKeyOpensBackupsAndRenewMovesIt(t *testing.T) {
	dbPath := keyTestAppDB(t)
	dir := t.TempDir()

	first := keyTestDataString(t, VaultCreateLocal(`{"vaultPath":"`+filepath.Join(dir, "vault.json")+`","vaultKeyB64":"`+keyTestKey()+`"}`), "recoveryKey")
	repoPath := filepath.Join(dir, "repo")
	if out := RcloneInitForBackup("", repoPath, "backup-r"); !envelopeOK(out) {
		t.Fatalf("init: %s", out)
	}
	st, err := store.Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	if err := st.UpsertRepository(store.Repository{ID: "backup-r", Name: "r", Path: repoPath, Type: "local"}); err != nil {
		t.Fatal(err)
	}
	st.Close()

	_, oldNorm, err := parseFor(first)
	if err != nil {
		t.Fatal(err)
	}
	oldPw := keystore.RecoveryBackupPassword(oldNorm)
	if !envelopeOK(checkAt(repoPath, oldPw)) {
		t.Fatal("recovery key does not open the backup after init")
	}

	second := keyTestDataString(t, VaultRenewRecoveryKey(`{}`), "recoveryKey")
	_, newNorm, err := parseFor(second)
	if err != nil {
		t.Fatal(err)
	}
	newPw := keystore.RecoveryBackupPassword(newNorm)
	if envelopeOK(checkAt(repoPath, oldPw)) {
		t.Fatal("old recovery key still opens the backup after renew")
	}
	if !envelopeOK(checkAt(repoPath, newPw)) {
		t.Fatal("new recovery key does not open the backup after renew")
	}
	if out := ResticCheckByBackup("backup-r"); !envelopeOK(out) {
		t.Fatalf("backup key stopped working after renew: %s", out)
	}
}

// checkAt runs a restic check of the repository at path with password.
func checkAt(path, password string) string {
	req, _ := json.Marshal(map[string]string{"path": path, "password": password})
	return ResticCheckAdvanced(string(req))
}

func parseFor(display string) (string, []byte, error) {
	norm, err := keystore.ParseRecoveryKey(display)
	return display, norm, err
}

// A backup whose key is gone connects again with the recovery key, and a
// key from before the renew is refused.
func TestConnectBackupWithRecoveryKey(t *testing.T) {
	dbPath := keyTestAppDB(t)
	dir := t.TempDir()
	first := keyTestDataString(t, VaultCreateLocal(`{"vaultPath":"`+filepath.Join(dir, "vault.json")+`","vaultKeyB64":"`+keyTestKey()+`"}`), "recoveryKey")
	repoPath := filepath.Join(dir, "repo")
	if out := RcloneInitForBackup("", repoPath, "backup-c"); !envelopeOK(out) {
		t.Fatalf("init: %s", out)
	}
	// Renew walks the app's backup rows, as the app always has one per backup.
	st, err := store.Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	if err := st.UpsertRepository(store.Repository{ID: "backup-c", Name: "c", Path: repoPath, Type: "local"}); err != nil {
		t.Fatal(err)
	}
	st.Close()
	second := keyTestDataString(t, VaultRenewRecoveryKey(`{}`), "recoveryKey")
	if err := keyStore().Remove("backup-c"); err != nil {
		t.Fatal(err)
	}

	stale := KeyStoreConnectWithRecoveryKey(`{"backupId":"backup-c","recoveryKey":"` + first + `","path":"` + repoPath + `"}`)
	if keyTestEnvelope(t, stale)["code"] != "recovery_key_wrong" {
		t.Fatalf("stale recovery key accepted: %s", stale)
	}
	// A place without the backup says nothing about the key.
	away := KeyStoreConnectWithRecoveryKey(`{"backupId":"backup-c","recoveryKey":"` + second + `","path":"` + filepath.Join(dir, "unplugged") + `"}`)
	if env := keyTestEnvelope(t, away); env["success"] == true || env["code"] == "recovery_key_wrong" {
		t.Fatalf("a backup that is not there = %s, want another code", away)
	}
	// Damaged data does not make the recovery key wrong: the backup still opens.
	if err := os.WriteFile(filepath.Join(repoPath, "snapshots", strings.Repeat("a", 64)), []byte("damaged"), 0o600); err != nil {
		t.Fatal(err)
	}
	ok := KeyStoreConnectWithRecoveryKey(`{"backupId":"backup-c","recoveryKey":"` + second + `","path":"` + repoPath + `"}`)
	if keyTestEnvelope(t, ok)["success"] != true {
		t.Fatalf("connect with recovery key: %s", ok)
	}
	if err := os.Remove(filepath.Join(repoPath, "snapshots", strings.Repeat("a", 64))); err != nil {
		t.Fatal(err)
	}
	if out := ResticCheckByBackup("backup-c"); !envelopeOK(out) {
		t.Fatalf("connected backup does not open: %s", out)
	}
}
