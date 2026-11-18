//go:build !js

package main

import (
	"context"
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

func TestBackupRefreshesIndexAfterExternalPrune(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	source := t.TempDir()
	if err := os.WriteFile(filepath.Join(source, "file"), []byte("backup content"), 0600); err != nil {
		t.Fatal(err)
	}
	be, err := backend.NewRcloneBackend(ctx, "", root)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, "pw"); err != nil {
		t.Fatal(err)
	}

	repoStateMu.Lock()
	previousBackend := currentRcloneBackend
	currentRcloneBackend = be
	repoGeneration++
	cachedRepo, cachedRepoPwd, cachedRepoCompression, cachedKeyHint = nil, "", "", ""
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		defer repoStateMu.Unlock()
		currentRcloneBackend = previousBackend
		repoGeneration++
		cachedRepo, cachedRepoPwd, cachedRepoCompression, cachedKeyHint = nil, "", "", ""
	})

	req := backupRequest{Sources: []string{source}, Password: "pw"}
	FreeCString(runBackup(req))
	external := func() *client_adapter.Repository {
		t.Helper()
		externalBackend, err := backend.NewRcloneBackend(ctx, "", root)
		if err != nil {
			t.Fatal(err)
		}
		repo, err := resticops.OpenRepository(ctx, externalBackend, "pw", resticops.OpenOptions{})
		if err != nil {
			t.Fatal(err)
		}
		return repo
	}
	externalRepo := external()
	var ids []string
	err = client_adapter.ForAllSnapshots(ctx, externalRepo, nil, func(id client_adapter.ID, sn *client_adapter.Snapshot, err error) error {
		if err != nil {
			return err
		}
		ids = append(ids, id.String())
		return nil
	})
	if err != nil || len(ids) != 1 {
		t.Fatalf("first backup snapshot ids %v, error %v", ids, err)
	}
	if _, err := resticops.ForgetSnapshots(ctx, externalRepo, ids); err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.Prune(ctx, externalRepo, resticops.PruneRequest{}); err != nil {
		t.Fatal(err)
	}
	FreeCString(runBackup(req))
	reopened := external()
	if n := countSnapshots(t, reopened); n != 1 {
		t.Fatalf("second backup snapshot count = %d, want 1", n)
	}
	result, err := resticops.Check(ctx, reopened, true)
	if err != nil {
		t.Fatal(err)
	}
	if !result.Healthy {
		t.Fatalf("second backup failed repository check: %v", result.Errors)
	}
}
