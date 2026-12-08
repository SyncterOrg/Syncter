//go:build !js

package engine

import (
	"context"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/restic/restic/pkg/client_adapter"
)

// A dry-run backup must never mark the cached, shared repository as dry-run:
// that would make every later backup on the connection a silent no-op.
func TestDryRunRepositoryIsDetachedFromCache(t *testing.T) {
	ctx := context.Background()
	be, err := backend.NewRcloneBackend(ctx, "", t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := client_adapter.InitRepository(ctx, be, "pw"); err != nil {
		t.Fatal(err)
	}

	repoStateMu.Lock()
	prevBackend, prevGen := currentRcloneBackend, repoGeneration
	currentRcloneBackend = be
	repoGeneration++
	cachedRepo, cachedRepoPwd, cachedRepoCompression, cachedKeyHint = nil, "", "", ""
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		currentRcloneBackend, repoGeneration = prevBackend, prevGen+1
		cachedRepo, cachedRepoPwd, cachedRepoCompression, cachedKeyHint = nil, "", "", ""
		repoStateMu.Unlock()
	})

	cached, err := initRepoWithCompression(ctx, "pw", "")
	if err != nil {
		t.Fatal(err)
	}
	detached, err := initDetachedRepoWithCompression(ctx, "pw", "")
	if err != nil {
		t.Fatal(err)
	}
	if detached == cached {
		t.Fatal("detached repository is the cached instance")
	}
	client_adapter.SetRepositoryDryRun(detached)

	again, err := initRepoWithCompression(ctx, "pw", "")
	if err != nil {
		t.Fatal(err)
	}
	if again != cached {
		t.Fatal("cache was replaced by the detached repository")
	}

	tree := client_adapter.ID{}
	sn := &client_adapter.Snapshot{Time: time.Now(), Tree: &tree, Paths: []string{"/x"}}
	if _, err := client_adapter.SaveSnapshot(ctx, detached, sn); err != nil {
		t.Fatal(err)
	}
	if n := countSnapshots(t, cached); n != 0 {
		t.Fatalf("dry-run repository persisted %d snapshot(s)", n)
	}
	if _, err := client_adapter.SaveSnapshot(ctx, again, sn); err != nil {
		t.Fatal(err)
	}
	if n := countSnapshots(t, cached); n != 1 {
		t.Fatalf("cached repository persisted %d snapshot(s), want 1", n)
	}
}

func countSnapshots(t *testing.T, repo *client_adapter.Repository) int {
	t.Helper()
	n := 0
	err := client_adapter.ForAllSnapshots(context.Background(), repo, nil, func(client_adapter.ID, *client_adapter.Snapshot, error) error {
		n++
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return n
}
