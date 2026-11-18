package integration

import (
	"bytes"
	"context"
	"io"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

type BackendTestSuite struct {
	Name        string
	RemoteName  string
	BasePath    string
	ConfigureFn func(*testing.T)
}

func (s *BackendTestSuite) connect(t *testing.T) *backend.RcloneBackend {
	helpers.InitTestRcloneConfig()
	s.ConfigureFn(t)

	be, err := backend.NewRcloneBackend(context.Background(), s.RemoteName, s.BasePath)
	if err != nil {
		t.Fatalf("NewRcloneBackend(%q, %q) failed: %v", s.RemoteName, s.BasePath, err)
	}
	t.Cleanup(func() { be.Close() })
	return be
}

func (s *BackendTestSuite) createRepo(t *testing.T) *backend.RcloneBackend {
	be := s.connect(t)
	if err := be.Adapter().CreateRepository(context.Background(), be.BasePath()); err != nil {
		be.Close()
		t.Fatalf("CreateRepository failed: %v", err)
	}
	return be
}

func (s *BackendTestSuite) withBackend(t *testing.T, fn func(t *testing.T, be *backend.RcloneBackend)) {
	be := s.createRepo(t)
	fn(t, be)
}

func (s *BackendTestSuite) Run(t *testing.T) {
	t.Run("ConnectAndVerify", func(t *testing.T) {
		be := s.connect(t)
		if be == nil {
			t.Fatal("expected non-nil backend")
		}
		if be.Location() != s.RemoteName {
			t.Fatalf("Location() = %q, want %q", be.Location(), s.RemoteName)
		}
		if be.Connections() != 10 {
			t.Fatalf("Connections() = %d, want 10", be.Connections())
		}
	})

	t.Run("InitRepository", func(t *testing.T) {
		be := s.createRepo(t)
		adp := be.Adapter()
		for _, dir := range []string{"data", "snapshots", "index", "locks", "keys"} {
			blobs, err := adp.ListBlobs(context.Background(), be.BasePath(), dir)
			if err != nil {
				t.Fatalf("listing initialized %q directory failed: %v", dir, err)
			}
			t.Logf("directory %q: %d entries", dir, len(blobs))
		}
	})

	t.Run("SaveLoadDelete", func(t *testing.T) {
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()
			data := []byte("Hello, Syncter integration test! This is blob data.")
			blobName := helpers.SHA256Hex(data)

			err := adp.SaveBlob(context.Background(), be.BasePath(), "data", blobName, newBytesReadCloser(data))
			if err != nil {
				t.Fatalf("SaveBlob failed: %v", err)
			}
			loaded, err := adp.GetBlob(context.Background(), be.BasePath(), "data", blobName)
			if err != nil {
				t.Fatalf("GetBlob failed: %v", err)
			}
			if !bytes.Equal(loaded, data) {
				t.Fatalf("loaded data mismatch: got %q, want %q", string(loaded), string(data))
			}
			if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", blobName); err != nil {
				t.Fatalf("DeleteBlob failed: %v", err)
			}
			_, err = adp.GetBlob(context.Background(), be.BasePath(), "data", blobName)
			if err == nil {
				t.Fatal("expected error getting deleted blob")
			}
		})
	})

	t.Run("RangeReads", func(t *testing.T) {
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()
			data := make([]byte, 10000)
			for i := range data {
				data[i] = byte(i % 256)
			}
			blobName := helpers.SHA256Hex(data)
			if err := adp.SaveBlob(context.Background(), be.BasePath(), "data", blobName, newBytesReadCloser(data)); err != nil {
				t.Fatalf("SaveBlob failed: %v", err)
			}

			rc, err := adp.GetBlobRange(context.Background(), be.BasePath(), "data", blobName, 0, 100)
			if err != nil {
				t.Fatalf("GetBlobRange(0,100) failed: %v", err)
			}
			chunk := readAll(t, rc)
			if err := rc.Close(); err != nil {
				t.Fatalf("close range [0,100] failed: %v", err)
			}
			if !bytes.Equal(chunk, data[:100]) {
				t.Fatal("range [0,100] mismatch")
			}

			rc, err = adp.GetBlobRange(context.Background(), be.BasePath(), "data", blobName, 500, 200)
			if err != nil {
				t.Fatalf("GetBlobRange(500,200) failed: %v", err)
			}
			chunk = readAll(t, rc)
			if err := rc.Close(); err != nil {
				t.Fatalf("close range [500,200] failed: %v", err)
			}
			if !bytes.Equal(chunk, data[500:700]) {
				t.Fatal("range [500,200] mismatch")
			}

			rc, err = adp.GetBlobRange(context.Background(), be.BasePath(), "data", blobName, int64(len(data)-50), 50)
			if err != nil {
				t.Fatalf("GetBlobRange tail failed: %v", err)
			}
			chunk = readAll(t, rc)
			if err := rc.Close(); err != nil {
				t.Fatalf("close tail range failed: %v", err)
			}
			if !bytes.Equal(chunk, data[len(data)-50:]) {
				t.Fatal("tail range mismatch")
			}

			if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", blobName); err != nil {
				t.Fatalf("DeleteBlob after range reads failed: %v", err)
			}
		})
	})

	t.Run("ListOperations", func(t *testing.T) {
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()

			names, err := adp.ListBlobs(context.Background(), be.BasePath(), "data")
			if err != nil {
				t.Fatalf("ListBlobs on empty dir failed: %v", err)
			}
			if len(names) != 0 {
				t.Fatalf("expected 0 blobs, got %d", len(names))
			}

			blobs := map[string][]byte{
				"aaaa-test": []byte("first blob"),
				"bbbb-test": []byte("second blob"),
				"cccc-test": []byte("third blob"),
			}
			for name, data := range blobs {
				if err := adp.SaveBlob(context.Background(), be.BasePath(), "data", name, newBytesReadCloser(data)); err != nil {
					t.Fatalf("SaveBlob(%q) failed: %v", name, err)
				}
			}

			names, err = adp.ListBlobs(context.Background(), be.BasePath(), "data")
			if err != nil {
				t.Fatalf("ListBlobs failed: %v", err)
			}
			if len(names) != 3 {
				t.Fatalf("expected 3 blobs, got %d: %v", len(names), names)
			}

			infos, err := adp.ListBlobsWithInfo(context.Background(), be.BasePath(), "data")
			if err != nil {
				t.Fatalf("ListBlobsWithInfo failed: %v", err)
			}
			if len(infos) != 3 {
				t.Fatalf("expected 3 info entries, got %d", len(infos))
			}

			for name := range blobs {
				if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", name); err != nil {
					t.Fatalf("DeleteBlob(%q) failed: %v", name, err)
				}
			}
		})
	})

	t.Run("EmptyBlobs", func(t *testing.T) {
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()
			if err := adp.SaveBlob(context.Background(), be.BasePath(), "data", "empty-blob", newBytesReadCloser([]byte{})); err != nil {
				t.Fatalf("SaveBlob(empty) failed: %v", err)
			}
			loaded, err := adp.GetBlob(context.Background(), be.BasePath(), "data", "empty-blob")
			if err != nil {
				t.Fatalf("GetBlob(empty) failed: %v", err)
			}
			if len(loaded) != 0 {
				t.Fatalf("expected 0 bytes, got %d", len(loaded))
			}
			if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", "empty-blob"); err != nil {
				t.Fatalf("DeleteBlob(empty) failed: %v", err)
			}
		})
	})

	t.Run("UnicodeBlobNames", func(t *testing.T) {
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()
			names := []string{"\u4f60\u597d.txt", "\U0001f600_test", "caf\u00e9.txt"}
			for _, name := range names {
				data := []byte("content for " + name)
				if err := adp.SaveBlob(context.Background(), be.BasePath(), "data", name, newBytesReadCloser(data)); err != nil {
					t.Fatalf("SaveBlob(%q) failed: %v", name, err)
				}
				loaded, err := adp.GetBlob(context.Background(), be.BasePath(), "data", name)
				if err != nil {
					t.Fatalf("GetBlob(%q) failed: %v", name, err)
				}
				if !bytes.Equal(loaded, data) {
					t.Fatalf("data mismatch for %q", name)
				}
				if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", name); err != nil {
					t.Fatalf("DeleteBlob(%q) failed: %v", name, err)
				}
			}
		})
	})

	t.Run("LargeBlob", func(t *testing.T) {
		if testing.Short() {
			t.Skip("skipping large blob test in short mode")
		}
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()
			size := 5 * 1024 * 1024
			data := helpers.RandomData(42, size)
			blobName := helpers.SHA256Hex(data)
			if err := adp.SaveBlob(context.Background(), be.BasePath(), "data", blobName, newBytesReadCloser(data)); err != nil {
				t.Fatalf("SaveBlob(large) failed: %v", err)
			}
			loaded, err := adp.GetBlob(context.Background(), be.BasePath(), "data", blobName)
			if err != nil {
				t.Fatalf("GetBlob(large) failed: %v", err)
			}
			if len(loaded) != size {
				t.Fatalf("size mismatch: want %d, got %d", size, len(loaded))
			}
			if helpers.SHA256Hex(loaded) != blobName {
				t.Fatal("SHA256 mismatch on large blob")
			}
			if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", blobName); err != nil {
				t.Fatalf("DeleteBlob(large) failed: %v", err)
			}
		})
	})

	t.Run("StatOperations", func(t *testing.T) {
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()
			data := []byte("stat test data")
			blobName := helpers.SHA256Hex(data)
			_, err := adp.StatBlob(context.Background(), be.BasePath(), "data", blobName)
			if err == nil {
				t.Fatal("expected error stat'ing non-existent blob")
			}
			if err := adp.SaveBlob(context.Background(), be.BasePath(), "data", blobName, newBytesReadCloser(data)); err != nil {
				t.Fatalf("SaveBlob(stat) failed: %v", err)
			}
			info, err := adp.StatBlob(context.Background(), be.BasePath(), "data", blobName)
			if err != nil {
				t.Fatalf("StatBlob failed: %v", err)
			}
			if info.Size() != int64(len(data)) {
				t.Fatalf("StatBlob size: want %d, got %d", len(data), info.Size())
			}
			if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", blobName); err != nil {
				t.Fatalf("DeleteBlob(stat) failed: %v", err)
			}
		})
	})

	t.Run("DeleteIdempotent", func(t *testing.T) {
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()
			err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", "nonexistent-blob-xyz")
			if err != nil {
				t.Fatalf("DeleteBlob(non-existent) should be idempotent: %v", err)
			}
			if err := adp.SaveBlob(context.Background(), be.BasePath(), "data", "temp-blob", newBytesReadCloser([]byte("x"))); err != nil {
				t.Fatalf("SaveBlob(temp) failed: %v", err)
			}
			if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", "temp-blob"); err != nil {
				t.Fatalf("first DeleteBlob(temp) failed: %v", err)
			}
			err = adp.DeleteBlob(context.Background(), be.BasePath(), "data", "temp-blob")
			if err != nil {
				t.Fatalf("DeleteBlob(already-deleted) should be idempotent: %v", err)
			}
		})
	})

	t.Run("GetBlobStream", func(t *testing.T) {
		s.withBackend(t, func(t *testing.T, be *backend.RcloneBackend) {
			adp := be.Adapter()
			data := []byte("stream test data content")
			blobName := helpers.SHA256Hex(data)
			if err := adp.SaveBlob(context.Background(), be.BasePath(), "data", blobName, newBytesReadCloser(data)); err != nil {
				t.Fatalf("SaveBlob(stream) failed: %v", err)
			}
			rc, err := be.GetBlobStream(context.Background(), "data", blobName)
			if err != nil {
				t.Fatalf("GetBlobStream failed: %v", err)
			}
			loaded, err := io.ReadAll(rc)
			if err != nil {
				t.Fatalf("reading stream failed: %v", err)
			}
			if !bytes.Equal(loaded, data) {
				t.Fatal("stream data mismatch")
			}
			if err := rc.Close(); err != nil {
				t.Fatalf("closing blob stream failed: %v", err)
			}
			if err := adp.DeleteBlob(context.Background(), be.BasePath(), "data", blobName); err != nil {
				t.Fatalf("DeleteBlob(stream) failed: %v", err)
			}
		})
	})
}

type bytesReadCloser struct {
	data   []byte
	offset int
}

func newBytesReadCloser(data []byte) io.ReadCloser {
	b := make([]byte, len(data))
	copy(b, data)
	return &bytesReadCloser{data: b}
}

func (b *bytesReadCloser) Read(p []byte) (int, error) {
	if b.offset >= len(b.data) {
		return 0, io.EOF
	}
	n := copy(p, b.data[b.offset:])
	b.offset += n
	return n, nil
}

func (b *bytesReadCloser) Close() error { return nil }

func readAll(t testing.TB, rc io.ReadCloser) []byte {
	data, err := io.ReadAll(rc)
	if err != nil {
		t.Fatalf("readAll failed: %v", err)
	}
	return data
}
