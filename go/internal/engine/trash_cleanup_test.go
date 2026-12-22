//go:build !js

package engine

import (
	"bytes"
	"context"
	"log/slog"
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestCleanTrashOlderThan(t *testing.T) {
	root := t.TempDir()
	trash := filepath.Join(root, "_syncter-trash", "repo")
	if err := os.MkdirAll(trash, 0o755); err != nil {
		t.Fatal(err)
	}
	// Without a date nobody knows when these were trashed: they stay.
	oldPath := filepath.Join(trash, "old.txt")
	newPath := filepath.Join(trash, "new.txt")
	if err := os.WriteFile(oldPath, []byte("old"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(newPath, []byte("new"), 0o644); err != nil {
		t.Fatal(err)
	}
	old := time.Now().Add(-48 * time.Hour)
	if err := os.Chtimes(oldPath, old, old); err != nil {
		t.Fatal(err)
	}

	cleanTrashOlderThan(context.Background(), ":local:"+trash, 1)
	if _, err := os.Stat(oldPath); err != nil {
		t.Fatalf("undated trash file removed: %v", err)
	}
	if _, err := os.Stat(newPath); err != nil {
		t.Fatalf("new trash file removed: %v", err)
	}

	suffixedOld := filepath.Join(trash, "old-mtime.txt.20200101-000000")
	suffixedNew := filepath.Join(trash, "new-mtime.txt.20990101-000000")
	if err := os.WriteFile(suffixedOld, []byte("old"), 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(suffixedNew, []byte("new"), 0o644); err != nil {
		t.Fatal(err)
	}
	cleanTrashOlderThan(context.Background(), ":local:"+trash, 1)
	if _, err := os.Stat(suffixedOld); !os.IsNotExist(err) {
		t.Fatalf("old suffix trash file still exists: %v", err)
	}
	if _, err := os.Stat(suffixedNew); err != nil {
		t.Fatalf("new suffix trash file removed: %v", err)
	}
}

// The first trash-enabled run has no trash folder yet. Cleanup must skip it
// quietly instead of letting rclone log "error listing: directory not found".
func TestCleanTrashOlderThanMissingTrashDirLogsNothing(t *testing.T) {
	missing := filepath.Join(t.TempDir(), "_syncter-trash", "repo")

	var logs bytes.Buffer
	previous := slog.Default()
	slog.SetDefault(slog.New(slog.NewTextHandler(&logs, &slog.HandlerOptions{Level: slog.LevelError})))
	t.Cleanup(func() { slog.SetDefault(previous) })

	cleanTrashOlderThan(context.Background(), ":local:"+missing, 1)

	if got := logs.String(); got != "" {
		t.Fatalf("cleanup of a missing trash folder logged: %s", got)
	}
}
