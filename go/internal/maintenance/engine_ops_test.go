package maintenance

import (
	"context"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// A cancel that arrives before the engine has registered its owned operation
// must still cancel it once it registers.
func TestCancelOwnerOnCancelCatchesLateRegistration(t *testing.T) {
	kind, owner := opcancel.Check, "maintenance:repo-1"
	ctx, cancel := context.WithCancel(context.Background())
	stop := cancelOwnerOnCancel(ctx, kind, owner)
	cancel()
	time.Sleep(20 * time.Millisecond)

	lateCtx, release := opcancel.StartOwned(context.Background(), kind, owner)
	defer release()
	deadline := time.Now().Add(time.Second)
	for lateCtx.Err() == nil && time.Now().Before(deadline) {
		time.Sleep(5 * time.Millisecond)
	}
	if lateCtx.Err() == nil {
		t.Fatal("operation registered after cancel was not cancelled")
	}
	stop()
}

// Cancelling a scheduled check/forget/prune must cancel only the engine
// operation owned by this repository's maintenance run, never a UI operation
// of the same kind.
func TestEngineOpsCancelsOnlyMaintenanceOwner(t *testing.T) {
	st := newStore(t)
	addRepository(t, st, "repo-1")
	vaultPath := filepath.Join(t.TempDir(), "vault.json")
	v, err := vault.CreateWithKey(vaultPath, make([]byte, 32), make([]byte, 32), nil)
	if err != nil {
		t.Fatalf("vault.CreateWithKey: %v", err)
	}
	ops := engineOps{st: st, v: v}
	repo := store.Repository{ID: "repo-1", Name: "repo-1", Path: "/tmp/repo-1", Type: "local"}
	owner := maintenanceOwner(repo)

	cases := []struct {
		name string
		kind string
		call func(context.Context) error
	}{
		{
			name: "check",
			kind: opcancel.Check,
			call: func(ctx context.Context) error {
				_, _, err := ops.Check(ctx, repo)
				return err
			},
		},
		{
			name: "forget",
			kind: opcancel.Forget,
			call: func(ctx context.Context) error {
				_, err := ops.Forget(ctx, repo, Retention{Hourly: 1})
				return err
			},
		},
		{
			name: "prune",
			kind: opcancel.Prune,
			call: func(ctx context.Context) error {
				return ops.Prune(ctx, repo)
			},
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			uiCtx, releaseUI := opcancel.Start(context.Background(), tc.kind)
			defer releaseUI()
			maintCtx, releaseMaint := opcancel.StartOwned(context.Background(), tc.kind, owner)
			defer releaseMaint()

			ctx, cancel := context.WithCancel(context.Background())
			cancel()
			_ = tc.call(ctx)

			deadline := time.Now().Add(time.Second)
			for maintCtx.Err() == nil && time.Now().Before(deadline) {
				time.Sleep(5 * time.Millisecond)
			}
			if maintCtx.Err() == nil {
				t.Fatal("maintenance cancel did not cancel the owned engine operation")
			}
			if !opcancel.ByUser(maintCtx) {
				t.Fatal("owned engine operation was not cancelled by the maintenance owner")
			}
			if uiCtx.Err() != nil {
				t.Fatal("maintenance cancel also cancelled a UI operation of the same kind")
			}
		})
	}
}

// A backup without any version left is no failed clean-up: its data stays and
// the clean-up after the next backup frees the space.
func TestPruneWithoutVersionsIsNoFailure(t *testing.T) {
	if err := pruneResult(&session.EngineError{Code: "PRUNE_NO_VERSIONS", Message: "no version was found"}); err != nil {
		t.Fatalf("err = %v, want nil", err)
	}
	failed := &session.EngineError{Code: "PRUNE_ERROR", Message: "disk error"}
	if err := pruneResult(failed); err != failed {
		t.Fatalf("err = %v, want the engine's error", err)
	}
}
