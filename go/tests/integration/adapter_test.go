package integration

import (
	"bytes"
	"context"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

func newAdapterS3(t *testing.T, remoteName, path string) *adapter.RESTAdapter {
	t.Helper()
	helpers.InitTestRcloneConfig()
	helpers.ConfigureAndCleanup(t, remoteName, helpers.S3Config("", path))
	rfs, err := rclone.NewRcloneFS(context.Background(), remoteName, path)
	if err != nil {
		t.Fatalf("NewRcloneFS failed: %v", err)
	}
	return adapter.NewRESTAdapter(rfs)
}

func TestAdapter_GetConfig_Empty(t *testing.T) {
	helpers.EnsureService(t, "minio")
	a := newAdapterS3(t, "test-adapter-cfg", helpers.RandomName("syncter-adp-cfg-"))

	_, err := a.GetConfig(context.Background(), "")
	if err == nil {
		t.Fatal("expected error getting config on fresh backend")
	}
	t.Logf("expected error: %v", err)
}

func TestAdapter_SaveAndGetConfig(t *testing.T) {
	helpers.EnsureService(t, "minio")
	a := newAdapterS3(t, "test-adapter-cfg2", helpers.RandomName("syncter-adp-cfg2-"))

	testConfig := []byte("test repository config data")
	if err := a.SaveConfig(context.Background(), "", testConfig); err != nil {
		t.Fatalf("SaveConfig failed: %v", err)
	}

	loaded, err := a.GetConfig(context.Background(), "")
	if err != nil {
		t.Fatalf("GetConfig failed: %v", err)
	}
	if !bytes.Equal(loaded, testConfig) {
		t.Fatalf("config mismatch: got %q, want %q", string(loaded), string(testConfig))
	}
}

func TestAdapter_CreateRepository(t *testing.T) {
	helpers.EnsureService(t, "minio")
	a := newAdapterS3(t, "test-adapter-repo", helpers.RandomName("syncter-adp-repo-"))

	if err := a.CreateRepository(context.Background(), ""); err != nil {
		t.Fatalf("CreateRepository failed: %v", err)
	}

	for _, dir := range []string{"data", "snapshot", "index", "lock", "key"} {
		blobs, err := a.ListBlobs(context.Background(), "", dir)
		if err != nil {
			t.Fatalf("listing %q after init failed: %v", dir, err)
		}
		if len(blobs) != 0 {
			t.Fatalf("expected 0 blobs in %q, got %d", dir, len(blobs))
		}
	}
}

func TestAdapter_CreateRepositoryIdempotent(t *testing.T) {
	helpers.EnsureService(t, "minio")
	a := newAdapterS3(t, "test-adapter-rp2", helpers.RandomName("syncter-adp-rp2-"))

	if err := a.CreateRepository(context.Background(), ""); err != nil {
		t.Fatalf("first CreateRepository failed: %v", err)
	}
	if err := a.CreateRepository(context.Background(), ""); err != nil {
		t.Fatalf("second CreateRepository failed: %v", err)
	}
}

func TestAdapter_SaveBlobCreatesDirs(t *testing.T) {
	helpers.EnsureService(t, "minio")
	a := newAdapterS3(t, "test-adapter-dir", helpers.RandomName("syncter-adp-dir-"))

	data := []byte("autocreated directory test")
	err := a.SaveBlob(context.Background(), "myrepo", "data", "test-blob", newBytesReadCloser(data))
	if err != nil {
		t.Fatalf("SaveBlob failed: %v", err)
	}

	loaded, err := a.GetBlob(context.Background(), "myrepo", "data", "test-blob")
	if err != nil {
		t.Fatalf("GetBlob failed: %v", err)
	}
	if !bytes.Equal(loaded, data) {
		t.Fatal("data mismatch")
	}
}

func TestAdapter_DirCacheInvalidation(t *testing.T) {
	helpers.EnsureService(t, "minio")
	a := newAdapterS3(t, "test-adapter-cache", helpers.RandomName("syncter-cache-"))
	a.CreateRepository(context.Background(), "")

	names, err := a.ListBlobs(context.Background(), "", "data")
	if err != nil {
		t.Fatalf("initial list failed: %v", err)
	}
	if len(names) != 0 {
		t.Fatalf("expected 0 blobs, got %d", len(names))
	}

	err = a.SaveBlob(context.Background(), "", "data", "new-blob", newBytesReadCloser([]byte("hello")))
	if err != nil {
		t.Fatalf("SaveBlob failed: %v", err)
	}

	names, err = a.ListBlobs(context.Background(), "", "data")
	if err != nil {
		t.Fatalf("list after save failed: %v", err)
	}
	if len(names) != 1 {
		t.Fatalf("expected 1 blob after save, got %d: %v", len(names), names)
	}

	a.DeleteBlob(context.Background(), "", "data", "new-blob")
	names, err = a.ListBlobs(context.Background(), "", "data")
	if err != nil {
		t.Fatalf("list after delete failed: %v", err)
	}
	if len(names) != 0 {
		t.Fatalf("expected 0 blobs after delete, got %d", len(names))
	}
}

func TestAdapter_SaveBlobSameName(t *testing.T) {
	helpers.EnsureService(t, "minio")
	a := newAdapterS3(t, "test-adapter-ow", helpers.RandomName("syncter-ow-"))
	a.CreateRepository(context.Background(), "")

	err := a.SaveBlob(context.Background(), "", "data", "overwrite-test", newBytesReadCloser([]byte("v1")))
	if err != nil {
		t.Fatalf("first save failed: %v", err)
	}

	err = a.SaveBlob(context.Background(), "", "data", "overwrite-test", newBytesReadCloser([]byte("v2")))
	if err != nil {
		t.Fatalf("second save failed: %v", err)
	}

	loaded, err := a.GetBlob(context.Background(), "", "data", "overwrite-test")
	if err != nil {
		t.Fatalf("GetBlob failed: %v", err)
	}
	if !bytes.Equal(loaded, []byte("v2")) {
		t.Fatalf("expected v2, got %q", string(loaded))
	}
}
