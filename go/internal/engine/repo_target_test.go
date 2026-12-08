//go:build !js

package engine

import (
	"context"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

func TestTargetedRequestUsesItsOwnRepository(t *testing.T) {
	ctx := context.Background()
	newRepo := func(pwd string) (string, *backend.RcloneBackend) {
		dir := t.TempDir()
		be, err := backend.NewRcloneBackend(ctx, "local", dir)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := resticops.InitRepository(ctx, be, pwd); err != nil {
			t.Fatal(err)
		}
		return dir, be
	}
	dirA, _ := newRepo("password-a")
	dirB, beB := newRepo("password-b")

	repoStateMu.Lock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	setCurrentLocked("local", dirB, parkedRepo{backend: beB})
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})

	// B is connected; a request naming A opens A with A's password.
	targeted := repoTarget{Path: dirA}.context(ctx)
	repoA, err := initRepo(targeted, "password-a")
	if err != nil {
		t.Fatalf("targeted open: %v", err)
	}
	again, err := initRepo(targeted, "password-a")
	if err != nil || again != repoA {
		t.Fatalf("second targeted open did not reuse the parked repository: %v", err)
	}
	repoStateMu.RLock()
	stillB := currentBackendPath == dirB
	parkedA := parkedRepos[repoKey("local", dirA)].repo == repoA
	repoStateMu.RUnlock()
	if !stillB || !parkedA {
		t.Fatalf("current changed (%v) or A not parked (%v)", !stillB, !parkedA)
	}

	// Untargeted calls still use the current connection (B).
	if _, err := initRepo(ctx, "password-a"); err == nil {
		t.Fatal("untargeted open with A's password succeeded on B")
	}
	if _, err := initRepo(ctx, "password-b"); err != nil {
		t.Fatalf("untargeted open of B: %v", err)
	}
}
