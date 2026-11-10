//go:build !js

package main

import (
	"context"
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
	if _, err := os.Stat(oldPath); !os.IsNotExist(err) {
		t.Fatalf("old trash file still exists: %v", err)
	}
	if _, err := os.Stat(newPath); err != nil {
		t.Fatalf("new trash file removed: %v", err)
	}
}
