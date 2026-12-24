//go:build !js

package engine

import (
	"path/filepath"
	"testing"
)

// statusTestVault makes a no-account vault as the key vault for one test.
func statusTestVault(t *testing.T) {
	t.Helper()
	vaultPath := filepath.Join(t.TempDir(), "vault.json")
	if out := VaultCreateLocal(`{"vaultPath":"` + filepath.ToSlash(vaultPath) + `","vaultKeyB64":"` + keyTestKey() + `"}`); !envelopeOK(out) {
		t.Fatalf("create vault: %s", out)
	}
}

// lastStatusOf returns a backup's last status result, or "" when it has none.
func lastStatusOf(t *testing.T, backupID string) (string, float64) {
	t.Helper()
	env := keyTestEnvelope(t, KeyStoreBackupSettingsGet(`{"backupId":"`+backupID+`"}`))
	data, _ := env["data"].(map[string]any)
	if found, _ := data["found"].(bool); !found {
		return "", 0
	}
	settings, _ := data["settings"].(map[string]any)
	status, _ := settings["lastStatus"].(map[string]any)
	if status == nil {
		return "", 0
	}
	result, _ := status["result"].(string)
	size, _ := status["size"].(float64)
	return result, size
}

// A finished run is recorded in the backup's existing settings entry.
func TestRunStatusRecordedInExistingSettings(t *testing.T) {
	statusTestVault(t)
	if out := KeyStoreBackupSettingsPut(`{"backupId":"backup-1","settings":{"name":"Docs"}}`); !envelopeOK(out) {
		t.Fatalf("settings put: %s", out)
	}
	RecordBackupRunStatus("backup-1", `{"success":true,"exit_code":0,"data":{"size":2048}}`)
	if result, size := lastStatusOf(t, "backup-1"); result != "ok" || size != 2048 {
		t.Fatalf("last status = %q size %v, want ok 2048", result, size)
	}
	RecordBackupRunStatus("backup-1", `{"success":false,"exit_code":3,"error":"interrupted","code":"CANCELLED"}`)
	if result, _ := lastStatusOf(t, "backup-1"); result != "cancelled" {
		t.Fatalf("last status after cancel = %q, want cancelled", result)
	}
}

// A run never creates a settings entry, and a run that never started is not recorded.
func TestRunStatusSkipsMissingEntryAndBusyRuns(t *testing.T) {
	statusTestVault(t)
	if out := KeyStoreBackupSettingsPut(`{"backupId":"backup-2","settings":{"name":"Photos"}}`); !envelopeOK(out) {
		t.Fatalf("settings put: %s", out)
	}
	RecordBackupRunStatus("missing", `{"success":true,"exit_code":0,"data":{"size":1}}`)
	if out := KeyStoreBackupSettingsGet(`{"backupId":"missing"}`); keyTestEnvelope(t, out)["success"] != true {
		t.Fatalf("settings get for missing backup failed: %s", out)
	}
	if result, _ := lastStatusOf(t, "missing"); result != "" {
		t.Fatalf("a run created a status for a backup without settings: %q", result)
	}
	RecordBackupRunStatus("backup-2", `{"success":false,"exit_code":1,"error":"busy","code":"BACKUP_BUSY"}`)
	if result, _ := lastStatusOf(t, "backup-2"); result != "" {
		t.Fatalf("a run that never started was recorded as %q", result)
	}
}
