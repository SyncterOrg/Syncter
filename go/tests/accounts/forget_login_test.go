package accounts

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
)

// TestForgetStorageLoginAgainstRealServer: a storage login no backup uses is
// removed, and it is gone from the key store afterwards. A login a backup still
// stores files at stays, and the answer is LOGIN_IN_USE. The removal itself stays
// secret-free.
func TestForgetStorageLoginAgainstRealServer(t *testing.T) {
	setupDeleteAccount(t, "forget-login@example.com")

	unused, _ := webdavStore(t, "forget-unused-remote", "unused-user")
	out := engine.KeyStoreForgetLogin(mustJSON(map[string]any{"token": unused}))
	noSecretIn(t, out, "DELETE-LOGIN-SECRET")
	engineData(t, out)
	if code := engineCode(engine.KeyStoreLoginDisplay(mustJSON(map[string]any{"token": unused}))); code == "" {
		t.Fatal("the removed login is still in the key store")
	}
	// A second removal of a login that is gone is a no-op, not an error.
	engineData(t, engine.KeyStoreForgetLogin(mustJSON(map[string]any{"token": unused})))

	inUse, _ := webdavStore(t, "forget-in-use-remote", "in-use-user")
	engineData(t, engine.KeyStoreBackupSettingsPut(mustJSON(map[string]any{
		"backupId": "forget-backup",
		"settings": map[string]any{
			"name": "Docs", "connection": inUse, "storageType": "webdav", "storageName": "WebDAV",
			"path": "forget-backup-folder", "sourceFolders": []string{}, "excludeRules": []string{},
		},
	})))
	inUseOut := engine.KeyStoreForgetLogin(mustJSON(map[string]any{"token": inUse}))
	if code := engineCode(inUseOut); code != "LOGIN_IN_USE" {
		t.Fatalf("forget a login in use: code %q, want LOGIN_IN_USE", code)
	}
	noSecretIn(t, inUseOut, "DELETE-LOGIN-SECRET")
	if code := engineCode(engine.KeyStoreLoginDisplay(mustJSON(map[string]any{"token": inUse}))); code != "" {
		t.Fatalf("the login in use was removed: code %q", code)
	}
}
