package engine

import (
	"encoding/json"
	"path/filepath"
	"testing"
)

// A pending recovery key that something else already removed from the backup
// counts as removed, so it does not stay pending for ever. A wrong password
// still fails.
func TestRemoveBackupKeyAlreadyGoneCountsAsRemoved(t *testing.T) {
	repo := filepath.Join(t.TempDir(), "repo")
	const pw = "gone-key-password"
	mustEnvelope(t, RcloneInit("", repo, pw))
	req, _ := json.Marshal(map[string]string{"remote": "", "path": repo, "password": pw, "new_password": "gone-key-extra"})
	out := ResticAddKey(string(req))
	mustEnvelope(t, out)
	id := keyTestEnvelope(t, out)["data"].(map[string]any)["id"].(string)

	if err := removeBackupKeyReal(pw, "", repo, id); err != nil {
		t.Fatalf("first removal: %v", err)
	}
	if err := removeBackupKeyReal(pw, "", repo, id); err != nil {
		t.Fatalf("removal of a key that is already gone: %v", err)
	}
	if err := removeBackupKeyReal("not-the-password", "", repo, id); err == nil {
		t.Fatal("a wrong password must fail")
	}
}
