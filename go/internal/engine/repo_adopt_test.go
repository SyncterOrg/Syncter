//go:build !js

package engine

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

// The first backup after setup uses the repository setup created, without
// opening it again, and what it writes reads back from a fresh open.
func TestFirstBackupUsesTheRepositorySetupCreated(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	b, err := backend.NewRcloneBackend(ctx, "local", dir)
	if err != nil {
		t.Fatal(err)
	}
	repo, err := resticops.InitRepository(ctx, b, "pw")
	if err != nil {
		t.Fatal(err)
	}
	repoStateMu.Lock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})

	adoptNewRepository("local", dir, b, repo, "pw")

	got, err := initRepoWithCompression(ctx, "pw", "auto")
	if err != nil {
		t.Fatal(err)
	}
	if got != repo {
		t.Fatal("the first backup opened the repository again")
	}

	src := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("alpha"), 0o644); err != nil {
		t.Fatal(err)
	}
	arch := client_adapter.NewArchiver(got, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	_, id, _, err := arch.Snapshot(ctx, []string{src}, client_adapter.SnapshotOptions{Time: time.Now(), Hostname: "test"})
	if err != nil {
		t.Fatal(err)
	}

	fresh, err := resticops.OpenRepository(ctx, b, "pw", resticops.OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := client_adapter.LoadSnapshot(ctx, fresh, id); err != nil {
		t.Fatalf("snapshot from the adopted repository: %v", err)
	}

	// The folders the first backup writes to were created in the background.
	deadline := time.Now().Add(5 * time.Second)
	for _, sub := range []string{"locks", "data", "index", "snapshots"} {
		for {
			if _, err := os.Stat(filepath.Join(dir, sub)); err == nil {
				break
			}
			if time.Now().After(deadline) {
				t.Fatalf("%s was not created", sub)
			}
			time.Sleep(5 * time.Millisecond)
		}
	}
}
