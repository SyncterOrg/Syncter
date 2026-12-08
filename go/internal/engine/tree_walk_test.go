//go:build !js

package engine

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/restic/restic/pkg/client_adapter"
)

// Identical subtrees at different paths are streamed once; every path must
// still be present in the walk result, and a nil progress counter must not
// crash the walk.
func TestWalkSnapshotTreeCoversDuplicateSubtrees(t *testing.T) {
	ctx := context.Background()
	be, err := backend.NewRcloneBackend(ctx, "", t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	repo, err := client_adapter.InitRepository(ctx, be, "pw")
	if err != nil {
		t.Fatal(err)
	}

	src := t.TempDir()
	for _, dir := range []string{"a/x", "b/y/x"} {
		if err := os.MkdirAll(filepath.Join(src, dir), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(src, "a", "file.txt"), []byte("a"), 0o644); err != nil {
		t.Fatal(err)
	}

	arch := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	sn, _, _, err := arch.Snapshot(ctx, []string{src}, client_adapter.SnapshotOptions{Time: time.Now(), Hostname: "test"})
	if err != nil {
		t.Fatal(err)
	}

	result := make(map[string]snapshotBrowserDirectoryData)
	walkSnapshotTree(ctx, repo, *sn.Tree, "/", result)

	var ax, byx string
	for path := range result {
		switch {
		case strings.HasSuffix(path, "/a/x"):
			ax = path
		case strings.HasSuffix(path, "/b/y/x"):
			byx = path
		}
	}
	if ax == "" || byx == "" {
		paths := make([]string, 0, len(result))
		for p := range result {
			paths = append(paths, p)
		}
		t.Fatalf("missing duplicate subtree paths: a/x=%q b/y/x=%q in %v", ax, byx, paths)
	}
	if result[ax].TreeID != result[byx].TreeID {
		t.Fatalf("expected identical subtrees, got %s and %s", result[ax].TreeID, result[byx].TreeID)
	}
}
