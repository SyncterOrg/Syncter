//go:build !js

package engine

import (
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
)

// A vault this device cannot open is renamed with its backup copy, and a new one can be
// made. An open vault stays.
func TestVaultSetAsideKeepsTheOldVault(t *testing.T) {
	defer devicekey.Use(devicekey.NewMemoryCredentials(), false)()
	defer setKeyVault(nil)
	dir := t.TempDir()
	path := filepath.Join(dir, "vault.json")
	in := jsonOf(map[string]any{"vaultPath": path})
	recovery := keyTestDataString(t, VaultCreateLocal(in), "recoveryKey")
	mustEnvelope(t, VaultConfirmRecoveryKeySaved("{}")) // the second write makes the backup copy
	if out := VaultSetAside(in); keyTestEnvelope(t, out)["code"] != "VAULT_OPEN" {
		t.Fatalf("an open vault = %s, want VAULT_OPEN", out)
	}

	defer devicekey.Use(devicekey.NewMemoryCredentials(), false)() // the device key is lost
	setKeyVault(nil)
	mustEnvelope(t, VaultSetAside(in))
	if out := VaultStatus(in); keyTestEnvelope(t, out)["data"].(map[string]any)["exists"] != false {
		t.Fatalf("status = %s, want no vault", out)
	}
	mustEnvelope(t, VaultCreateLocal(in))
	setKeyVault(nil)

	old, err := filepath.Glob(path + ".*.old")
	if err != nil || len(old) != 2 {
		t.Fatalf("renamed files = %v (%v), want the vault and its backup copy", old, err)
	}
	for _, name := range old {
		restored := filepath.Join(t.TempDir(), "vault.json")
		raw, err := os.ReadFile(name)
		if err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(restored, raw, 0o600); err != nil {
			t.Fatal(err)
		}
		mustEnvelope(t, VaultReopenWithRecoveryKey(jsonOf(map[string]any{"vaultPath": restored, "recoveryKey": recovery})))
	}
}
