//go:build !js

package engine

import (
	"encoding/base64"
	"encoding/json"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// rotationEnv is a password-free vault with two backups in the test app
// database. Each backup got the recovery key when it was made.
type rotationEnv struct {
	t        *testing.T
	dbPath   string
	idA      string
	repoA    string
	idB      string
	repoB    string
	recovery string
	oldNorm  []byte
}

func newRotationEnv(t *testing.T) *rotationEnv {
	t.Helper()
	dbPath := keyTestAppDB(t)
	vaultPath := filepath.Join(t.TempDir(), "vault.json")
	created := VaultCreateLocal(`{"vaultPath":"` + vaultPath + `","vaultKeyB64":"` + keyTestKey() + `"}`)
	recovery := keyTestDataString(t, created, "recoveryKey")
	normalized, err := keystore.ParseRecoveryKey(recovery)
	if err != nil {
		t.Fatal(err)
	}
	e := &rotationEnv{t: t, dbPath: dbPath, recovery: recovery, oldNorm: normalized}
	e.idA, e.repoA = e.addBackup("a")
	e.idB, e.repoB = e.addBackup("b")
	return e
}

// addBackup makes a repository with an engine-made key and lists it in the
// app database, as the app does.
func (e *rotationEnv) addBackup(label string) (string, string) {
	e.t.Helper()
	id := "rotation-" + label
	path := filepath.Join(e.t.TempDir(), "repo")
	mustEnvelope(e.t, RcloneInitForBackup("", path, id))
	st, err := store.Open(e.dbPath)
	if err != nil {
		e.t.Fatal(err)
	}
	defer st.Close()
	if err := st.UpsertRepository(store.Repository{ID: id, Name: label, Path: path, Type: "local"}); err != nil {
		e.t.Fatal(err)
	}
	return id, path
}

// keyCount is the number of restic keys the repository holds.
func (e *rotationEnv) keyCount(id, path string) int {
	e.t.Helper()
	pw, err := keyStore().Password(id)
	if err != nil {
		e.t.Fatal(err)
	}
	out := ResticListKeys(jsonOf(map[string]any{"remote": "", "path": path, "password": pw}))
	mustEnvelope(e.t, out)
	keys, _ := keyTestEnvelope(e.t, out)["data"].(map[string]any)["keys"].([]any)
	return len(keys)
}

// opens reports whether the repository opens with password.
func opens(path, password string) bool {
	return envelopeOK(ResticCheckAdvanced(jsonOf(map[string]any{"remote": "", "path": path, "password": password})))
}

func oldRecoveryPassword(e *rotationEnv) string {
	return keystore.RecoveryBackupPassword(e.oldNorm)
}

// failAddOn makes the nth restic key add fail. The returned function restores it.
func failAddOn(n int) func() {
	orig := addBackupKey
	calls := 0
	addBackupKey = func(pw, remote, path, newPw string) (string, error) {
		calls++
		if calls == n {
			return "", errRecoverySlot
		}
		return orig(pw, remote, path, newPw)
	}
	return func() { addBackupKey = orig }
}

// failRemoveFor makes the removal of a key from the repository at path fail.
func failRemoveFor(path string) func() {
	orig := removeBackupKey
	removeBackupKey = func(pw, remote, p, keyID string) error {
		if p == path {
			return errRecoverySlot
		}
		return orig(pw, remote, p, keyID)
	}
	return func() { removeBackupKey = orig }
}

// TestRenewRollsBackKeysAddedBeforeAFailure: a failure while the new recovery
// key goes into the backups leaves no new key behind, and the old key still
// opens every backup and the vault.
func TestRenewRollsBackKeysAddedBeforeAFailure(t *testing.T) {
	e := newRotationEnv(t)
	beforeA, beforeB := e.keyCount(e.idA, e.repoA), e.keyCount(e.idB, e.repoB)

	restore := failAddOn(2)
	out := VaultRenewRecoveryKey("{}")
	restore()

	if keyTestEnvelope(t, out)["code"] != "RECOVERY_SLOT_FAILED" {
		t.Fatalf("renew with a failing backup: %s", out)
	}
	if got := e.keyCount(e.idA, e.repoA); got != beforeA {
		t.Fatalf("backup A has %d keys after the failed renew, had %d: orphan key", got, beforeA)
	}
	if got := e.keyCount(e.idB, e.repoB); got != beforeB {
		t.Fatalf("backup B has %d keys after the failed renew, had %d: orphan key", got, beforeB)
	}
	if n := len(keyStore().PendingRemovals()); n != 0 {
		t.Fatalf("%d pending removals after a rolled-back renew", n)
	}
	if !opens(e.repoA, oldRecoveryPassword(e)) || !opens(e.repoB, oldRecoveryPassword(e)) {
		t.Fatal("the old recovery key no longer opens a backup")
	}
}

// TestRenewResumesAfterAFailedAttempt: after a failed renew, a second renew
// finishes: each backup ends with its owner key and the new recovery key, and
// the old recovery key is gone.
func TestRenewResumesAfterAFailedAttempt(t *testing.T) {
	e := newRotationEnv(t)
	restore := failAddOn(2)
	if out := VaultRenewRecoveryKey("{}"); keyTestEnvelope(t, out)["success"] == true {
		t.Fatalf("renew should fail on the second backup: %s", out)
	}
	restore()

	out := VaultRenewRecoveryKey("{}")
	mustEnvelope(t, out)
	newRecovery := keyTestDataString(t, out, "recoveryKey")
	if pending := keyTestEnvelope(t, out)["data"].(map[string]any)["pendingRemovals"]; pending != float64(0) {
		t.Fatalf("pendingRemovals = %v, want 0", pending)
	}
	newNorm, err := keystore.ParseRecoveryKey(newRecovery)
	if err != nil {
		t.Fatal(err)
	}
	for _, b := range []struct{ id, path string }{{e.idA, e.repoA}, {e.idB, e.repoB}} {
		if got := e.keyCount(b.id, b.path); got != 2 {
			t.Fatalf("backup %s has %d keys, want 2 (owner and new recovery)", b.id, got)
		}
		if opens(b.path, oldRecoveryPassword(e)) {
			t.Fatalf("backup %s still opens with the old recovery key", b.id)
		}
		if !opens(b.path, keystore.RecoveryBackupPassword(newNorm)) {
			t.Fatalf("backup %s does not open with the new recovery key", b.id)
		}
	}
	if strings.Contains(out, keyStoreTestPassword(t, e.idA)) {
		t.Fatal("renew output carries a backup key")
	}
}

// TestUnreachableBackupStaysPendingUntilALaterOpen: a backup that cannot be
// reached keeps its old key on the pending list. The renew still succeeds,
// and the next open removes the key.
func TestUnreachableBackupStaysPendingUntilALaterOpen(t *testing.T) {
	e := newRotationEnv(t)
	restore := failRemoveFor(e.repoB)
	out := VaultRenewRecoveryKey("{}")
	restore()
	mustEnvelope(t, out)
	if pending := keyTestEnvelope(t, out)["data"].(map[string]any)["pendingRemovals"]; pending != float64(1) {
		t.Fatalf("pendingRemovals = %v, want 1", pending)
	}
	pending := keyStore().PendingRemovals()
	if len(pending) != 1 || pending[0].BackupID != e.idB {
		t.Fatalf("pending = %+v, want the old key of backup B", pending)
	}
	if got := e.keyCount(e.idB, e.repoB); got != 3 {
		t.Fatalf("backup B has %d keys, want 3 while its old key is pending", got)
	}
	if !opens(e.repoB, oldRecoveryPassword(e)) {
		t.Fatal("the old key should still open backup B until it is removed")
	}

	finished := VaultFinishRecoveryKeyRemovals("{}")
	if pending := keyTestEnvelope(t, finished)["data"].(map[string]any)["pendingRemovals"]; pending != float64(0) {
		t.Fatalf("after finish pendingRemovals = %v, want 0", pending)
	}
	if got := e.keyCount(e.idB, e.repoB); got != 2 {
		t.Fatalf("backup B has %d keys after finish, want 2", got)
	}
	if opens(e.repoB, oldRecoveryPassword(e)) {
		t.Fatal("the old recovery key still opens backup B after finish")
	}
}

// The vault opens at once also when an old recovery key waits on a storage that does not
// answer. The removal goes on behind it.
func TestVaultOpensWhileOldRecoveryKeysWait(t *testing.T) {
	e := newRotationEnv(t)
	restore := failRemoveFor(e.repoB)
	mustEnvelope(t, VaultRenewRecoveryKey("{}"))
	restore()
	v := currentKeyVault()
	if n := len(keyStore().PendingRemovals()); n != 1 {
		t.Fatalf("setup: %d pending removals, want 1", n)
	}

	defer devicekey.Use(devicekey.NewMemoryCredentials(), false)()
	key, err := deviceKey(keyTestKey())
	if err != nil {
		t.Fatal(err)
	}
	if err := devicekey.Save(filepath.Dir(v.Path), key); err != nil {
		t.Fatal(err)
	}
	setKeyVault(nil)

	recoveryRemovalsMu.Lock() // the storage does not answer
	opened := make(chan string, 1)
	go func() { opened <- VaultOpenWithDeviceKey(jsonOf(map[string]any{"vaultPath": v.Path})) }()
	select {
	case out := <-opened:
		recoveryRemovalsMu.Unlock()
		mustEnvelope(t, out)
	case <-time.After(20 * time.Second):
		recoveryRemovalsMu.Unlock()
		t.Fatal("the vault waits for the storage")
	}
	mustEnvelope(t, VaultFinishRecoveryKeyRemovals("{}"))
	if n := len(keyStore().PendingRemovals()); n != 0 {
		t.Fatalf("%d pending removals left, want 0", n)
	}
}

func jsonOf(v any) string {
	raw, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return string(raw)
}

// keyStoreTestPassword is a backup's stored access key, for scanning outputs.
func keyStoreTestPassword(t *testing.T, id string) string {
	t.Helper()
	pw, err := keyStore().Password(id)
	if err != nil {
		t.Fatal(err)
	}
	return pw
}

// TestConvertKeepsPasswordWhenABackupFails: a failure while the password vault
// is converted leaves the vault as it was: the password still opens it, and no
// recovery key is left on any backup.
func TestConvertKeepsPasswordWhenABackupFails(t *testing.T) {
	dbPath := keyTestAppDB(t)
	vaultPath := filepath.Join(t.TempDir(), "vault.json")
	if _, _, err := vault.Create(vaultPath, "old-password", false, vault.TestKDF); err != nil {
		t.Fatal(err)
	}
	v, err := vault.Open(vaultPath)
	if err != nil {
		t.Fatal(err)
	}
	if err := v.Unlock("old-password"); err != nil {
		t.Fatal(err)
	}
	setKeyVault(v)
	e := &rotationEnv{t: t, dbPath: dbPath}
	e.idA, e.repoA = e.addBackup("a")
	e.idB, e.repoB = e.addBackup("b")
	beforeA, beforeB := e.keyCount(e.idA, e.repoA), e.keyCount(e.idB, e.repoB)
	setKeyVault(nil)

	restore := failAddOn(2)
	out := VaultConvertPasswordVault(jsonOf(map[string]any{
		"vaultPath":       vaultPath,
		"accountPassword": "old-password",
		"newVaultKeyB64":  keyTestKey(),
	}))
	restore()
	if keyTestEnvelope(t, out)["code"] != "RECOVERY_SLOT_FAILED" {
		t.Fatalf("convert with a failing backup: %s", out)
	}

	reopened, err := vault.Open(vaultPath)
	if err != nil {
		t.Fatal(err)
	}
	if err := reopened.Unlock("old-password"); err != nil {
		t.Fatalf("the password no longer opens the vault: %v", err)
	}
	if rec, err := vault.Load(vaultPath); err != nil || rec.Passwordless {
		t.Fatal("the vault changed to password-free after a failed convert")
	}
	setKeyVault(reopened)
	if got := e.keyCount(e.idA, e.repoA); got != beforeA {
		t.Fatalf("backup A has %d keys after failed convert, had %d", got, beforeA)
	}
	if got := e.keyCount(e.idB, e.repoB); got != beforeB {
		t.Fatalf("backup B has %d keys after failed convert, had %d", got, beforeB)
	}
}

// TestDeviceKeyVaultRoundTrip covers the desktop path: the engine makes the
// device key, the vault opens with it, a lost device key is reported, and the
// recovery key opens the vault again on a device that stores a new device key.
func TestDeviceKeyVaultRoundTrip(t *testing.T) {
	restore := devicekey.Use(devicekey.NewMemoryCredentials(), false)
	defer restore()
	dir := t.TempDir()
	vaultPath := filepath.Join(dir, "vault.json")

	created := VaultCreateLocal(jsonOf(map[string]any{"vaultPath": vaultPath}))
	recovery := keyTestDataString(t, created, "recoveryKey")
	key, err := devicekey.Read(dir)
	if err != nil {
		t.Fatalf("device key not stored: %v", err)
	}
	encodedKey := base64.StdEncoding.EncodeToString(key)

	status := VaultStatus(jsonOf(map[string]any{"vaultPath": vaultPath}))
	mustEnvelope(t, status)
	st := keyTestEnvelope(t, status)["data"].(map[string]any)
	if st["exists"] != true || st["kind"] != "passwordless" || st["open"] != true ||
		st["deviceKeyPresent"] != true || st["recoveryKeyUnconfirmed"] != true || st["pendingRemovals"] != float64(0) {
		t.Fatalf("status after create: %v", st)
	}

	setKeyVault(nil)
	closed := VaultStatus(jsonOf(map[string]any{"vaultPath": vaultPath}))
	if keyTestEnvelope(t, closed)["data"].(map[string]any)["recoveryKeyUnconfirmed"] != nil {
		t.Fatal("recovery state is shown for a vault that is not open")
	}
	mustEnvelope(t, VaultOpenWithDeviceKey(jsonOf(map[string]any{"vaultPath": vaultPath})))
	if keyTestEnvelope(t, VaultStatus(jsonOf(map[string]any{"vaultPath": vaultPath})))["data"].(map[string]any)["open"] != true {
		t.Fatal("vault not open after VaultOpenWithDeviceKey")
	}

	// A device without the old key: its store is empty, so the open reports it.
	restoreLost := devicekey.Use(devicekey.NewMemoryCredentials(), false)
	defer restoreLost()
	setKeyVault(nil)
	if out := VaultOpenWithDeviceKey(jsonOf(map[string]any{"vaultPath": vaultPath})); keyTestEnvelope(t, out)["code"] != "DEVICE_KEY_MISSING" {
		t.Fatalf("open without device key: %s", out)
	}
	wrong, _, err := keystore.NewRecoveryKey()
	if err != nil {
		t.Fatal(err)
	}
	if out := VaultReopenWithRecoveryKey(jsonOf(map[string]any{"vaultPath": vaultPath, "recoveryKey": wrong})); keyTestEnvelope(t, out)["code"] != "recovery_key_wrong" {
		t.Fatalf("reopen with wrong key: %s", out)
	}
	reopened := VaultReopenWithRecoveryKey(jsonOf(map[string]any{"vaultPath": vaultPath, "recoveryKey": recovery}))
	mustEnvelope(t, reopened)
	setKeyVault(nil)
	mustEnvelope(t, VaultOpenWithDeviceKey(jsonOf(map[string]any{"vaultPath": vaultPath})))

	for name, out := range map[string]string{"create": created, "status": status, "closed": closed, "reopen": reopened} {
		if strings.Contains(out, encodedKey) {
			t.Fatalf("%s output carries the device key", name)
		}
	}
}

// TestDeviceKeyFileIsUserOnly: where no credential store is used, the key
// file is readable only by the user.
func TestDeviceKeyFileIsUserOnly(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("file modes are not checked on Windows")
	}
	restore := devicekey.Use(nil, true)
	defer restore()
	dir := t.TempDir()
	vaultPath := filepath.Join(dir, "vault.json")
	mustEnvelope(t, VaultCreateLocal(jsonOf(map[string]any{"vaultPath": vaultPath})))
	info, err := os.Stat(filepath.Join(dir, "device.key"))
	if err != nil {
		t.Fatal(err)
	}
	if info.Mode().Perm() != 0o600 {
		t.Fatalf("device key file mode %v, want 0600", info.Mode().Perm())
	}
	setKeyVault(nil)
	mustEnvelope(t, VaultOpenWithDeviceKey(jsonOf(map[string]any{"vaultPath": vaultPath})))
}

func TestVaultStatusWithoutVault(t *testing.T) {
	out := VaultStatus(jsonOf(map[string]any{"vaultPath": filepath.Join(t.TempDir(), "none.json")}))
	mustEnvelope(t, out)
	data := keyTestEnvelope(t, out)["data"].(map[string]any)
	if data["exists"] != false || data["kind"] != "" || data["open"] != false {
		t.Fatalf("status without vault: %v", data)
	}
}

// TestResticAddKeyByBackupReportsAfterSuccess: the typed key is added by backup
// ID, the export is reported once, and a failed add is not reported.
func TestResticAddKeyByBackupReportsAfterSuccess(t *testing.T) {
	e := newRotationEnv(t)
	reports := 0
	orig := reportKeyExport
	reportKeyExport = func() error { reports++; return nil }
	defer func() { reportKeyExport = orig }()

	typed := "typed-outside-key-" + e.idA
	out := ResticAddKeyByBackup(jsonOf(map[string]any{
		"backupId":     e.idA,
		"path":         e.repoA,
		"remote":       "",
		"new_password": typed,
	}))
	mustEnvelope(t, out)
	if id, _ := keyTestEnvelope(t, out)["data"].(map[string]any)["id"].(string); id == "" {
		t.Fatalf("no key id returned: %s", out)
	}
	if reports != 1 {
		t.Fatalf("reports = %d after a successful add, want 1", reports)
	}
	if strings.Contains(out, typed) || strings.Contains(out, keyStoreTestPassword(t, e.idA)) {
		t.Fatal("add output carries a key")
	}
	if !opens(e.repoA, typed) {
		t.Fatal("the typed key does not open the backup")
	}

	failed := ResticAddKeyByBackup(jsonOf(map[string]any{
		"backupId":     "no-such-backup",
		"path":         e.repoA,
		"remote":       "",
		"new_password": typed,
	}))
	if keyTestEnvelope(t, failed)["success"] == true {
		t.Fatal("add with an unknown backup succeeded")
	}
	if reports != 1 {
		t.Fatalf("reports = %d after a failed add, want 1", reports)
	}
}

// TestVaultStatusOfPasswordVault checks that an old password vault reports its
// kind and no recovery state while closed.
func TestVaultStatusOfPasswordVault(t *testing.T) {
	restore := devicekey.Use(devicekey.NewMemoryCredentials(), false)
	defer restore()
	vaultPath := filepath.Join(t.TempDir(), "vault.json")
	if _, _, err := vault.Create(vaultPath, "old-password", false, vault.TestKDF); err != nil {
		t.Fatal(err)
	}
	st := keyTestEnvelope(t, VaultStatus(jsonOf(map[string]any{"vaultPath": vaultPath})))["data"].(map[string]any)
	if st["exists"] != true || st["kind"] != "password" || st["open"] != false ||
		st["deviceKeyPresent"] != false || st["recoveryKeyUnconfirmed"] != nil || st["pendingRemovals"] != nil {
		t.Fatalf("status of password vault: %v", st)
	}
}
