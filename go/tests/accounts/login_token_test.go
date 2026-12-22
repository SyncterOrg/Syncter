package accounts

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// TestRefreshedLoginTokenReachesSecondDeviceAgainstRealServer: device A keeps a
// storage login in the account. rclone refreshes its token during a backup;
// the engine writes the new token into the login. Device B signs in and
// registers the remote from the login alone, and it gets the new token.
func TestRefreshedLoginTokenReachesSecondDeviceAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	const email = "login-token@example.test"
	dirA, dirB := t.TempDir(), t.TempDir()
	dataDir := t.TempDir()
	source := filepath.Join(dataDir, "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("login"), 0o600))

	const remote = "login-device-test"
	oldToken := `{"access_token":"OLD-ACCESS","token_type":"Bearer","expiry":"2031-01-01T00:00:00.000Z"}`
	newToken := `{"access_token":"NEW-ACCESS-SECOND-DEVICE","token_type":"Bearer","expiry":"2031-06-01T00:00:00.000Z"}`

	// Device A: vault, sign-up, the login, then a backup that refreshes the token.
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
	engineData(t, engine.KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "local", "token": oldToken},
	})))
	engineData(t, engine.RcloneRegisterRemoteByLogin(mustJSON(map[string]any{"remoteName": remote})))

	repoA := filepath.Join(dataDir, "repo-login")
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": "backup-login",
		"settings": map[string]any{"name": "Login", "sourceFolders": []string{source}, "excludeRules": []string{}},
	})))
	engineData(t, engine.RcloneInitForBackup(remote, repoA, "backup-login"))
	registerBackup(t, dbPath, "backup-login", repoA)
	// rclone refreshes the token in memory while the backup runs.
	fsconfig.FileSetValue(remote, "token", newToken)
	engineData(t, engine.RcloneBackupAdvancedByBackup(mustJSON(map[string]any{
		"backupId": "backup-login", "sources": []string{source}, "remote": remote, "path": repoA,
	})))
	token := locations.ConnectionToken(remote)
	if out := engine.KeyStoreLoginDisplay(mustJSON(map[string]string{"token": token})); strings.Contains(out, "NEW-ACCESS") {
		t.Fatalf("display shows the token: %s", out)
	}

	// Device B: its own data folder, sign-in, then the remote from the login only.
	useDevice(t, dirB)
	must(t, store.Create(appdirs.DatabasePath(), ""))
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{
		"vaultPath": filepath.Join(dirB, "b-vault.json"), "vaultKeyB64": randomVaultKey(t),
	})))
	engineData(t, engine.AccountSignIn(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "Second device",
		"platform": "linux", "serverUrl": root,
	})))
	fsconfig.FileSetValue(remote, "token", oldToken)
	engineData(t, engine.RcloneRegisterRemoteByLogin(mustJSON(map[string]any{"remoteName": remote})))
	if got := fsconfig.GetValue(remote, "token"); got != newToken {
		var v map[string]any
		_ = json.Unmarshal([]byte(got), &v)
		t.Fatalf("device B registered the old token, got access %v", v["access_token"])
	}
	noSecretIn(t, engine.KeyStoreLoginDisplay(mustJSON(map[string]string{"token": token})), "NEW-ACCESS-SECOND-DEVICE")
}
