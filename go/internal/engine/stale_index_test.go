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

// A named target keeps its repository open. A backup made afterwards through
// another connection writes new packs and an index the open repository has
// not read. Browsing and extracting the new snapshot through the target must
// reload the index once instead of failing with TREE_ERROR.
func TestNamedTargetReadsBackupMadeThroughAnotherConnection(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	be, err := backend.NewRcloneBackend(ctx, "local", dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, "password-a"); err != nil {
		t.Fatal(err)
	}

	source := t.TempDir()
	writeSource := func(name, content string) {
		t.Helper()
		if err := os.WriteFile(filepath.Join(source, name), []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}

	// The app's own connection to the same repository.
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

	// First backup, then open the repository through the named target and keep it open.
	writeSource("first.txt", "first")
	if raw := RcloneBackupAdvancedContext(ctx, mustJSON(backupRequest{Sources: []string{source}, Password: "password-a"})); !envOK(raw) {
		t.Fatalf("first backup = %s", raw)
	}
	targeted := repoTarget{Remote: "local", Path: dir}.context(ctx)
	parked, err := initRepo(targeted, "password-a")
	if err != nil {
		t.Fatalf("targeted open: %v", err)
	}
	before := snapshotIDs(t, parked)

	// Second backup through the app's connection, after the target opened.
	writeSource("second.txt", "second content, written after the target was opened")
	if raw := RcloneBackupAdvancedContext(ctx, mustJSON(backupRequest{Sources: []string{source}, Password: "password-a"})); !envOK(raw) {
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

	// Browse the new snapshot and extract a file from it through the target.
	raw := RcloneExtractFileWithProgress(mustJSON(map[string]any{
		"remote":      "local",
		"path":        dir,
		"snapshot_id": newID,
		"file_path":   inSnapshot(filepath.Join(source, "second.txt")),
		"password":    "password-a",
	}))
	var env struct {
		Success bool              `json:"success"`
		Error   string            `json:"error"`
		Code    string            `json:"code"`
		Data    map[string]string `json:"data"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil || !env.Success {
		t.Fatalf("extract through named target = %s (%v), want success", raw, err)
	}
	got, err := os.ReadFile(env.Data["local_path"])
	if err != nil {
		t.Fatal(err)
	}
	if string(got) != "second content, written after the target was opened" {
		t.Fatalf("extracted content = %q", got)
	}
}

func envOK(raw string) bool {
	var env struct {
		Success bool `json:"success"`
	}
	return json.Unmarshal([]byte(raw), &env) == nil && env.Success
}

func containsString(list []string, s string) bool {
	for _, x := range list {
		if x == s {
			return true
		}
	}
	return false
}
