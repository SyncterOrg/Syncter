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
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// filesEnv gives the test its own home folder, app data folder and database,
// so nothing real is touched. The queue is reset to open that database.
func filesEnv(t *testing.T) (home, dataDir string) {
	t.Helper()
	home = t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", home)
	t.Setenv("LocalAppData", t.TempDir()) // the cache on Windows
	dataDir = t.TempDir()
	dbPath := filepath.Join(t.TempDir(), "app.sqlite")
	if err := store.Create(dbPath, ""); err != nil {
		t.Fatal(err)
	}
	driveMu.Lock()
	oldDir, oldDB := driveDataDir, driveDBPath
	driveDataDir, driveDBPath = dataDir, dbPath
	driveMu.Unlock()
	resetTransfers()
	t.Cleanup(func() {
		driveMu.Lock()
		driveDataDir, driveDBPath = oldDir, oldDB
		driveMu.Unlock()
		resetTransfers()
	})
	return home, dataDir
}

// resetTransfers stops the process queue so the next test starts a new one.
func resetTransfers() {
	transfersMu.Lock()
	defer transfersMu.Unlock()
	if transfersSingle != nil {
		transfersSingle.Stop()
	}
	transfersSingle = nil
}

// withRecordedTrash replaces the Trash with one that removes the item and
// records it. The real Trash is never touched.
func withRecordedTrash(t *testing.T) *[]string {
	t.Helper()
	var removed []string
	old := locations.TrashFunc
	locations.TrashFunc = func(_ context.Context, path string) error {
		removed = append(removed, path)
		return os.RemoveAll(path)
	}
	t.Cleanup(func() { locations.TrashFunc = old })
	return &removed
}

func filesJSON(t *testing.T, v any) string {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(b)
}

// addFolder adds a folder through the export and returns its Location ID.
func addFolder(t *testing.T, path string) string {
	t.Helper()
	env := decodeLocations(t, LocationsAddLocal(filesJSON(t, map[string]string{"path": path})))
	if !env.Success {
		t.Fatalf("add %s: %s (%s)", path, env.Error, env.Code)
	}
	var data struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(env.Data, &data); err != nil {
		t.Fatal(err)
	}
	return data.ID
}

func TestLocalFolderAddListRemove(t *testing.T) {
	home, dataDir := filesEnv(t)
	folder := filepath.Join(home, "Projects")
	if err := os.Mkdir(folder, 0o755); err != nil {
		t.Fatal(err)
	}
	id := addFolder(t, folder)
	if !strings.HasPrefix(id, "local:f") {
		t.Fatalf("added folder ID = %q", id)
	}
	if again := addFolder(t, folder); again != id {
		t.Fatalf("second add gave %q, want %q", again, id)
	}

	// Defaults come first; the added folder is last.
	var list struct {
		Locations []struct {
			ID   string `json:"id"`
			Root string `json:"root"`
		} `json:"locations"`
	}
	env := decodeLocations(t, LocationsList())
	if err := json.Unmarshal(env.Data, &list); err != nil {
		t.Fatal(err)
	}
	if n := len(list.Locations); n == 0 || list.Locations[n-1].ID != id {
		t.Fatalf("list = %+v, want %q last", list.Locations, id)
	}
	if got := list.Locations[len(list.Locations)-1].Root; !sameDir(t, got, folder) {
		t.Fatalf("added folder root = %q, want %q", got, folder)
	}
	if list.Locations[0].Root == "" {
		t.Fatal("default place has no root")
	}
	if res := decodeLocations(t, LocationsResolve(filesJSON(t, map[string]string{"id": id}))); !res.Success {
		t.Fatalf("resolve: %s", res.Error)
	}

	if env := decodeLocations(t, LocationsRemoveLocal(filesJSON(t, map[string]string{"id": "local:home"}))); env.Code != "INVALID_INPUT" {
		t.Fatalf("remove a default = %q", env.Code)
	}
	if env := decodeLocations(t, LocationsRemoveLocal(filesJSON(t, map[string]string{"id": id}))); !env.Success {
		t.Fatalf("remove: %s", env.Error)
	}
	if _, err := os.Stat(folder); err != nil {
		t.Fatalf("remove touched the folder: %v", err)
	}
	env = decodeLocations(t, LocationsList())
	if strings.Contains(string(env.Data), id) {
		t.Fatal("removed folder still listed")
	}

	if err := os.Mkdir(filepath.Join(dataDir, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, ".zshrc"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}
	refused := map[string]string{
		dataDir:                        "PLACE_REFUSED",
		filepath.Join(dataDir, "sub"):  "PLACE_REFUSED",
		filepath.Join(home, "missing"): "NOT_FOUND",
		filepath.Join(home, ".zshrc"):  "INVALID_INPUT",
		"":                             "INVALID_INPUT",
	}
	for path, code := range refused {
		if env := decodeLocations(t, LocationsAddLocal(filesJSON(t, map[string]string{"path": path}))); env.Code != code {
			t.Errorf("add %q: code %q, want %q", path, env.Code, code)
		}
	}
}

func TestLocalFolderInsideBackupRepositoryRefused(t *testing.T) {
	home, _ := filesEnv(t)
	repo := filepath.Join(home, "backups")
	if err := os.Mkdir(repo, 0o755); err != nil {
		t.Fatal(err)
	}
	key := repoKey("local", repo)
	repoStateMu.Lock()
	parkedRepos[key] = parkedRepo{}
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		delete(parkedRepos, key)
		repoStateMu.Unlock()
	})
	env := decodeLocations(t, LocationsAddLocal(filesJSON(t, map[string]string{"path": filepath.Join(repo, "inner")})))
	if env.Code != "NOT_FOUND" {
		t.Fatalf("inner folder missing: %q", env.Code)
	}
	if err := os.Mkdir(filepath.Join(repo, "inner"), 0o755); err != nil {
		t.Fatal(err)
	}
	env = decodeLocations(t, LocationsAddLocal(filesJSON(t, map[string]string{"path": filepath.Join(repo, "inner")})))
	if env.Code != "PLACE_REFUSED" {
		t.Fatalf("folder inside a repository: %q", env.Code)
	}
}

func TestFilesActionsThroughExports(t *testing.T) {
	home, _ := filesEnv(t)
	trashed := withRecordedTrash(t)
	work := filepath.Join(home, "Work")
	if err := os.Mkdir(work, 0o755); err != nil {
		t.Fatal(err)
	}
	parent := addFolder(t, work)

	env := decodeLocations(t, FilesNewFolder(filesJSON(t, map[string]string{"parent": parent, "name": "Notes"})))
	if !env.Success {
		t.Fatalf("new folder: %s (%s)", env.Error, env.Code)
	}
	var made struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(env.Data, &made); err != nil {
		t.Fatal(err)
	}
	if fi, err := os.Stat(filepath.Join(work, "Notes")); err != nil || !fi.IsDir() {
		t.Fatalf("folder not made: %v", err)
	}

	env = decodeLocations(t, FilesRename(filesJSON(t, map[string]string{"id": made.ID, "name": "Archive"})))
	if !env.Success {
		t.Fatalf("rename: %s (%s)", env.Error, env.Code)
	}
	var renamed struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(env.Data, &renamed); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(work, "Archive")); err != nil {
		t.Fatalf("rename did not happen: %v", err)
	}

	env = decodeLocations(t, FilesDelete(filesJSON(t, map[string]string{"id": renamed.ID})))
	if !env.Success {
		t.Fatalf("delete: %s (%s)", env.Error, env.Code)
	}
	if len(*trashed) != 1 || filepath.Base((*trashed)[0]) != "Archive" {
		t.Fatalf("trashed %v", *trashed)
	}
	if env := decodeLocations(t, FilesDelete(filesJSON(t, map[string]string{"id": renamed.ID}))); env.Code != "NOT_FOUND" {
		t.Fatalf("delete of a missing item = %q", env.Code)
	}
}

func TestTransfersQueueThroughExports(t *testing.T) {
	home, _ := filesEnv(t)
	src := filepath.Join(home, "Src")
	dst := filepath.Join(home, "Dst")
	for _, d := range []string{src, dst} {
		if err := os.Mkdir(d, 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("a"), 0o644); err != nil {
		t.Fatal(err)
	}
	srcID := addFolder(t, src)
	dstID := addFolder(t, dst)

	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	env := decodeLocations(t, TransfersAdd(filesJSON(t, map[string]string{
		"kind": "copy", "source": srcID + "/a.txt", "dest": dstID,
	})))
	if !env.Success {
		t.Fatalf("add: %s (%s)", env.Error, env.Code)
	}
	var job struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal(env.Data, &job); err != nil {
		t.Fatal(err)
	}

	deadline := time.Now().Add(15 * time.Second)
	for {
		var list struct {
			Jobs []struct {
				ID    string `json:"id"`
				State string `json:"state"`
			} `json:"jobs"`
		}
		env := decodeLocations(t, TransfersList())
		if err := json.Unmarshal(env.Data, &list); err != nil {
			t.Fatal(err)
		}
		done := false
		for _, j := range list.Jobs {
			if j.ID == job.ID && j.State == "done" {
				done = true
			}
		}
		if done {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("job did not finish: %s", string(env.Data))
		}
		time.Sleep(10 * time.Millisecond)
	}
	if _, err := os.Stat(filepath.Join(dst, "a.txt")); err != nil {
		t.Fatalf("copy missing: %v", err)
	}
	if env := decodeLocations(t, TransfersClearFinished()); !env.Success {
		t.Fatalf("clear: %s", env.Error)
	}
	if env := decodeLocations(t, TransfersPause("0000000000000000")); env.Code != "NOT_FOUND" {
		t.Fatalf("pause unknown job = %q", env.Code)
	}
	if env := decodeLocations(t, TransfersAdd(`{"kind":"sideways","source":"local:x","dest":"local:y"}`)); env.Code != "INVALID_INPUT" {
		t.Fatalf("bad kind = %q", env.Code)
	}
	TransfersStop()
}

// An upload takes the items the person picked, with absolute paths, and no
// output names those paths.
func TestUploadThroughExports(t *testing.T) {
	home, _ := filesEnv(t)
	pick := filepath.Join(home, "Picked")
	if err := os.MkdirAll(filepath.Join(pick, "sub"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(pick, "sub", "a.txt"), []byte("a"), 0o644); err != nil {
		t.Fatal(err)
	}
	dst := filepath.Join(home, "Dst")
	if err := os.Mkdir(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	dstID := addFolder(t, dst)
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()

	env := decodeLocations(t, TransfersAddUpload(filesJSON(t, map[string]any{
		"paths": []string{pick}, "dest": dstID,
	})))
	if !env.Success {
		t.Fatalf("upload: %s (%s)", env.Error, env.Code)
	}
	if strings.Contains(string(env.Data), home) {
		t.Fatalf("upload output names a picked path: %s", env.Data)
	}
	var out struct {
		Jobs []struct {
			ID string `json:"id"`
		} `json:"jobs"`
	}
	if err := json.Unmarshal(env.Data, &out); err != nil || len(out.Jobs) != 1 {
		t.Fatalf("jobs = %s (%v)", env.Data, err)
	}
	deadline := time.Now().Add(10 * time.Second)
	for {
		list := decodeLocations(t, TransfersList())
		var jobs struct {
			Jobs []struct {
				ID    string `json:"id"`
				State string `json:"state"`
			} `json:"jobs"`
		}
		if err := json.Unmarshal(list.Data, &jobs); err != nil {
			t.Fatal(err)
		}
		if len(jobs.Jobs) == 1 && jobs.Jobs[0].State == "done" {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("upload did not finish: %s", list.Data)
		}
		time.Sleep(10 * time.Millisecond)
	}
	if got, err := os.ReadFile(filepath.Join(dst, "Picked", "sub", "a.txt")); err != nil || string(got) != "a" {
		t.Fatalf("uploaded file = %q, %v", got, err)
	}

	if env := decodeLocations(t, TransfersAddUpload(filesJSON(t, map[string]any{
		"paths": []string{filepath.Join(home, "missing")}, "dest": dstID,
	}))); env.Code != "NOT_FOUND" {
		t.Fatalf("missing path = %q", env.Code)
	}
	if env := decodeLocations(t, TransfersAddUpload(filesJSON(t, map[string]any{
		"paths": []string{"relative/file"}, "dest": dstID,
	}))); env.Code != "INVALID_INPUT" {
		t.Fatalf("relative path = %q", env.Code)
	}
	if env := decodeLocations(t, TransfersAddUpload(`not json`)); env.Code != "INVALID_INPUT" {
		t.Fatalf("bad JSON = %q", env.Code)
	}
}

// sameDir reports whether two paths name the same folder (temp folders on
// macOS may be reached through a link).
func sameDir(t *testing.T, a, b string) bool {
	t.Helper()
	ia, errA := os.Stat(a)
	ib, errB := os.Stat(b)
	return errA == nil && errB == nil && os.SameFile(ia, ib)
}
