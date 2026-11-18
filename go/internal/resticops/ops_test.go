package resticops

import (
	"context"
	"testing"

	"github.com/restic/restic/pkg/client_adapter"
)

func newRepoWithSnapshots(t *testing.T, n int) (*client_adapter.Repository, []client_adapter.ID) {
	t.Helper()
	repo, err := InitRepository(context.Background(), newBackend(t, t.TempDir()), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	ids := make([]client_adapter.ID, 0, n)
	src := writeSource(t)
	for range n {
		ids = append(ids, backup(t, repo, src))
	}
	return repo, ids
}

func TestForgetSnapshotsValidatesBeforeDeleting(t *testing.T) {
	ctx := context.Background()
	repo, ids := newRepoWithSnapshots(t, 2)
	_, err := ForgetSnapshots(ctx, repo, []string{ids[0].String(), "not-an-id"})
	if Code(err, "") != "INVALID_ID" {
		t.Fatalf("err = %v, want INVALID_ID", err)
	}
	if _, err := client_adapter.LoadSnapshot(ctx, repo, ids[0]); err != nil {
		t.Fatalf("a valid snapshot was deleted despite the invalid ID: %v", err)
	}

	forgotten, err := ForgetSnapshots(ctx, repo, []string{ids[0].String()})
	if err != nil || len(forgotten) != 1 {
		t.Fatalf("forget = %v, %v", forgotten, err)
	}
}

func TestForgetByPolicyAndPrune(t *testing.T) {
	ctx := context.Background()
	repo, ids := newRepoWithSnapshots(t, 3)

	preview, err := ForgetByPolicy(ctx, repo, client_adapter.ExpirePolicy{Last: 1}, client_adapter.SnapshotGroupByOptions{Host: true}, true)
	if err != nil || len(preview.Removed) != 2 || !preview.DryRun {
		t.Fatalf("dry run = %+v, %v", preview, err)
	}
	if _, err := client_adapter.LoadSnapshot(ctx, repo, ids[0]); err != nil {
		t.Fatal("dry run removed a snapshot")
	}

	result, err := ForgetByPolicy(ctx, repo, client_adapter.ExpirePolicy{Last: 1}, client_adapter.SnapshotGroupByOptions{Host: true}, false)
	if err != nil || len(result.Removed) != 2 {
		t.Fatalf("forget = %+v, %v", result, err)
	}

	if _, err := Prune(ctx, repo, PruneRequest{UnusedPercent: "0"}); err != nil {
		t.Fatal(err)
	}
	check, err := Check(ctx, repo, true)
	if err != nil || !check.Healthy {
		t.Fatalf("check after prune = %+v, %v", check, err)
	}
}

func TestRewriteRejectsMissingInput(t *testing.T) {
	repo, ids := newRepoWithSnapshots(t, 1)
	if _, err := Rewrite(context.Background(), repo, ids[0].String(), nil, nil); Code(err, "") != "INVALID_INPUT" {
		t.Fatalf("err = %v, want INVALID_INPUT", err)
	}
	result, err := Rewrite(context.Background(), repo, ids[0].String(), []string{"/nonexistent"}, nil)
	if err != nil || result.NewSnapshotID == "" {
		t.Fatalf("rewrite = %+v, %v", result, err)
	}
}
