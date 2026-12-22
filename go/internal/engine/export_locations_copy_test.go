//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/object"
)

// memoryConnection registers an in-memory connection and puts one file at rel
// below its root. The memory backend keeps files for the whole process, so
// paths must be unique to the test.
func memoryConnection(t *testing.T, remote, rel, body string) string {
	t.Helper()
	fsconfig.FileSetValue(remote, "type", "memory")
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(remote) })
	ctx := context.Background()
	f, err := fs.NewFs(ctx, remote+":")
	if err != nil {
		t.Fatal(err)
	}
	info := object.NewStaticObjectInfo(rel, time.Now(), int64(len(body)), true, nil, nil)
	if _, err := f.Put(ctx, strings.NewReader(body), info); err != nil {
		t.Fatal(err)
	}
	return "conn:" + locations.ConnectionToken(remote)
}

// A download copies a connection file into a picked folder; the job output
// names neither the folder nor the path of the picked folder.
func TestDownloadThroughExports(t *testing.T) {
	home, dataDir := filesEnv(t)
	base := memoryConnection(t, "syncter-engine-download", "exports/doc.txt", "doc")
	dl := filepath.Join(home, "Picked")
	if err := os.Mkdir(dl, 0o755); err != nil {
		t.Fatal(err)
	}
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()

	env := decodeLocations(t, TransfersAddDownload(filesJSON(t, map[string]any{
		"sources": []string{base + "/exports/doc.txt"}, "folder": dl,
	})))
	if !env.Success {
		t.Fatalf("download: %s (%s)", env.Error, env.Code)
	}
	if strings.Contains(string(env.Data), home) {
		t.Fatalf("download output names the picked folder: %s", env.Data)
	}
	waitQueueDone(t, 1)
	if got, err := os.ReadFile(filepath.Join(dl, "doc.txt")); err != nil || string(got) != "doc" {
		t.Fatalf("downloaded file = %q, %v", got, err)
	}

	refused := decodeLocations(t, TransfersAddDownload(filesJSON(t, map[string]any{
		"sources": []string{base + "/exports/doc.txt"}, "folder": dataDir,
	})))
	if refused.Code != "PLACE_REFUSED" {
		t.Fatalf("download into app data code = %q, want PLACE_REFUSED", refused.Code)
	}
}

// waitQueueDone waits until the queue holds n jobs and all are done.
func waitQueueDone(t *testing.T, n int) {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for {
		list := decodeLocations(t, TransfersList())
		var jobs struct {
			Jobs []struct {
				State string `json:"state"`
			} `json:"jobs"`
		}
		if err := json.Unmarshal(list.Data, &jobs); err != nil {
			t.Fatal(err)
		}
		done := 0
		for _, j := range jobs.Jobs {
			if j.State == "done" {
				done++
			}
		}
		if len(jobs.Jobs) == n && done == n {
			return
		}
		if time.Now().After(deadline) {
			t.Fatalf("jobs did not finish: %s", list.Data)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// A local file is opened in place; a connection file is copied to the cache,
// and a file above max_bytes is refused with TOO_LARGE.
func TestLocalCopyThroughExports(t *testing.T) {
	home, _ := filesEnv(t)
	dir := filepath.Join(home, "Places")
	if err := os.Mkdir(dir, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "note.txt"), []byte("note"), 0o644); err != nil {
		t.Fatal(err)
	}
	placeID := addFolder(t, dir)

	env := decodeLocations(t, LocationsLocalCopy(filesJSON(t, map[string]any{"id": placeID + "/note.txt"})))
	if !env.Success {
		t.Fatalf("local copy: %s (%s)", env.Error, env.Code)
	}
	var got struct {
		Path   string `json:"path"`
		Cached bool   `json:"cached"`
	}
	if err := json.Unmarshal(env.Data, &got); err != nil {
		t.Fatal(err)
	}
	if got.Path != filepath.Join(dir, "note.txt") || got.Cached {
		t.Fatalf("local copy = %+v", got)
	}

	base := memoryConnection(t, "syncter-engine-copy", "exports/big.bin", strings.Repeat("x", 50))
	if env := decodeLocations(t, LocationsLocalCopy(filesJSON(t, map[string]any{
		"id": base + "/exports/big.bin", "max_bytes": 10,
	}))); env.Code != "TOO_LARGE" {
		t.Fatalf("over the cap code = %q, want TOO_LARGE", env.Code)
	}
	env = decodeLocations(t, LocationsLocalCopy(filesJSON(t, map[string]any{"id": base + "/exports/big.bin"})))
	if !env.Success {
		t.Fatalf("connection copy: %s (%s)", env.Error, env.Code)
	}
	if err := json.Unmarshal(env.Data, &got); err != nil {
		t.Fatal(err)
	}
	if b, err := os.ReadFile(got.Path); err != nil || len(b) != 50 {
		t.Fatalf("cached copy = %d bytes, %v", len(b), err)
	}

	if env := decodeLocations(t, LocationsLocalCopyCancel("")); !env.Success {
		t.Fatalf("cancel with no ID: %s", env.Error)
	}
	if env := decodeLocations(t, LocationsLocalCopy(`{"id": 5}`)); env.Code != "INVALID_INPUT" {
		t.Fatalf("bad JSON code = %q", env.Code)
	}
}
