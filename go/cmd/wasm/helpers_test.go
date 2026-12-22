//go:build js && wasm

package main

import (
	"context"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// The page keeps a backup open. A version that another device saved since then
// can be listed and its files can be downloaded.
func TestVersionOfAnotherDeviceOpens(t *testing.T) {
	ctx := context.Background()
	const password = "test-password"
	root, src := t.TempDir(), t.TempDir()
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("from another device"), 0o600); err != nil {
		t.Fatal(err)
	}
	open := func() *client_adapter.Repository {
		be, err := backend.NewRcloneBackend(ctx, "", root)
		if err != nil {
			t.Fatal(err)
		}
		repo, err := resticops.OpenRepository(ctx, be, password, resticops.OpenOptions{})
		if err != nil {
			t.Fatal(err)
		}
		return repo
	}
	be, err := backend.NewRcloneBackend(ctx, "", root)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, password); err != nil {
		t.Fatal(err)
	}
	listing, download := open(), open()

	arch := client_adapter.NewArchiver(open(), client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	sn, id, _, err := arch.Snapshot(ctx, []string{src}, client_adapter.SnapshotOptions{Time: time.Now(), Hostname: "other"})
	if err != nil {
		t.Fatal(err)
	}
	tree, err := loadTreeAtPath(ctx, listing, id.String(), sn.Tree, src)
	if err != nil {
		t.Fatalf("list the version: %v", err)
	}
	if _, _, err := extractSingleFileFromTreeToObjectURL(ctx, download, id.String(), filepath.Join(src, "a.txt"), false, tree); err != nil {
		t.Fatalf("download a file of it: %v", err)
	}
}
