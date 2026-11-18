package adapter

import (
	"bytes"
	"context"
	"errors"
	"io"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/rclone"
)

func newLocalAdapter(t *testing.T, dir string) *RESTAdapter {
	t.Helper()
	rfs, err := rclone.NewRcloneFS(context.Background(), "", dir)
	if err != nil {
		t.Fatal(err)
	}
	return NewRESTAdapter(rfs)
}

func TestGetBlobRangeZeroLengthReadsToEOF(t *testing.T) {
	ctx := context.Background()
	a := newLocalAdapter(t, t.TempDir())
	if err := a.SaveBlob(ctx, "", "data", "blob", bytes.NewReader([]byte("0123456789"))); err != nil {
		t.Fatal(err)
	}

	for _, tc := range []struct {
		offset, length int64
		want           string
	}{
		{0, 0, "0123456789"},
		{4, 0, "456789"}, // restic: length 0 means "to the end"
		{2, 3, "234"},
	} {
		rc, err := a.GetBlobRange(ctx, "", "data", "blob", tc.offset, tc.length)
		if err != nil {
			t.Fatal(err)
		}
		got, err := io.ReadAll(rc)
		_ = rc.Close()
		if err != nil {
			t.Fatal(err)
		}
		if string(got) != tc.want {
			t.Fatalf("range(%d,%d) = %q, want %q", tc.offset, tc.length, got, tc.want)
		}
	}
}

// Listings must not be cached: restic needs to see snapshots, locks and
// indexes written by other devices (here: another adapter instance).
func TestListSeesWritesFromOtherClients(t *testing.T) {
	ctx := context.Background()
	dir := t.TempDir()
	deviceA := newLocalAdapter(t, dir)
	deviceB := newLocalAdapter(t, dir)

	names, err := deviceA.ListBlobs(ctx, "", "snapshot")
	if err != nil {
		t.Fatal(err)
	}
	if len(names) != 0 {
		t.Fatalf("initial listing = %v", names)
	}
	if err := deviceB.SaveBlob(ctx, "", "snapshot", "abc", bytes.NewReader([]byte("x"))); err != nil {
		t.Fatal(err)
	}
	names, err = deviceA.ListBlobs(ctx, "", "snapshot")
	if err != nil {
		t.Fatal(err)
	}
	if len(names) != 1 || names[0] != "abc" {
		t.Fatalf("listing after another client's write = %v, want [abc]", names)
	}
}

func TestOperationsHonourCancellation(t *testing.T) {
	a := newLocalAdapter(t, t.TempDir())
	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	err := a.SaveBlob(ctx, "", "data", "blob", bytes.NewReader([]byte("x")))
	if !errors.Is(err, context.Canceled) {
		t.Fatalf("SaveBlob with cancelled context: err = %v, want context.Canceled", err)
	}
}

func TestDeleteMissingBlobSucceeds(t *testing.T) {
	a := newLocalAdapter(t, t.TempDir())
	if err := a.DeleteBlob(context.Background(), "", "data", "missing"); err != nil {
		t.Fatalf("DeleteBlob(missing) = %v", err)
	}
}

func TestIsNotFound(t *testing.T) {
	a := newLocalAdapter(t, t.TempDir())
	_, err := a.GetBlob(context.Background(), "", "data", "missing")
	if !IsNotFound(err) {
		t.Fatalf("IsNotFound(%v) = false", err)
	}
	if IsNotFound(errors.New("permission denied")) {
		t.Fatal("permission errors must not count as not-found")
	}
}
