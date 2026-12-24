//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// A restore through a named target that was kept open before a backup made
// through another connection reads the new snapshot's tree and blobs.
func TestNamedTargetRestoresBackupMadeThroughAnotherConnection(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	be, err := backend.NewRcloneBackend(ctx, "local", dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, "password-r"); err != nil {
		t.Fatal(err)
	}
	current, err := backend.NewRcloneBackend(ctx, "local", dir)
	if err != nil {
		t.Fatal(err)
	}
	repoStateMu.Lock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	setCurrentLocked("local", dir, parkedRepo{backend: current})
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})

	source := t.TempDir()
	if err := os.WriteFile(filepath.Join(source, "first.txt"), []byte("first"), 0o600); err != nil {
		t.Fatal(err)
	}
	if raw := RcloneBackupAdvancedContext(ctx, mustJSON(backupRequest{Sources: []string{source}, Password: "password-r"})); !envOK(raw) {
		t.Fatalf("first backup = %s", raw)
	}
	targeted := repoTarget{Remote: "local", Path: dir}.context(ctx)
	parked, err := initRepo(targeted, "password-r")
	if err != nil {
		t.Fatalf("targeted open: %v", err)
	}
	before := snapshotIDs(t, parked)

	if err := os.WriteFile(filepath.Join(source, "second.txt"), []byte("second restore content"), 0o600); err != nil {
		t.Fatal(err)
	}
	if raw := RcloneBackupAdvancedContext(ctx, mustJSON(backupRequest{Sources: []string{source}, Password: "password-r"})); !envOK(raw) {
		t.Fatalf("second backup = %s", raw)
	}
	var newID string
	for _, id := range snapshotIDs(t, parked) {
		if !containsString(before, id) {
			newID = id
		}
	}
	if newID == "" {
		t.Fatal("second snapshot not visible through the target")
	}

	dest := t.TempDir()
	raw := RcloneRestoreAdvanced(mustJSON(map[string]any{
		"remote": "local", "path": dir, "password": "password-r",
		"snapshot_id": newID, "destination": dest, "overwrite": "always",
	}))
	var env struct {
		Success bool   `json:"success"`
		Code    string `json:"code"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil || !env.Success {
		t.Fatalf("restore through named target = %s (%v), want success", raw, err)
	}
	got, err := os.ReadFile(filepath.Join(dest, inSnapshot(source), "second.txt"))
	if err != nil || string(got) != "second restore content" {
		t.Fatalf("restored file = %q, %v", got, err)
	}
}
