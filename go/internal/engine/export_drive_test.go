//go:build !js

package engine

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	_ "github.com/mattn/go-sqlite3"
	_ "github.com/rclone/rclone/backend/memory"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/object"
)

// memDriveSecrets keeps the drive secret in memory.
type memDriveSecrets struct {
	mu    sync.Mutex
	value string
	ok    bool
}

func (s *memDriveSecrets) Load() (string, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.value, s.ok, nil
}

func (s *memDriveSecrets) Save(v string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.value, s.ok = v, true
	return nil
}

func (s *memDriveSecrets) Delete() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.value, s.ok = "", false
	return nil
}

func resetDriveForTest() {
	driveMu.Lock()
	defer driveMu.Unlock()
	if driveSingle != nil {
		driveSingle.SetLease(false)
	}
	driveSingle = nil
	driveVaultFn = nil
}

// setupDrive points the app data folder at a temp folder with a new database.
// The drive keeps its secret in memory.
func setupDrive(t *testing.T) *memDriveSecrets {
	t.Helper()
	t.Setenv("SYNCTER_DATA_DIR", t.TempDir())
	if err := store.Create(appdirs.DatabasePath(), "https://sync.example.test"); err != nil {
		t.Fatal(err)
	}
	secrets := &memDriveSecrets{}
	driveSecretsFor = func(string) drive.Secrets { return secrets }
	resetDriveForTest()
	t.Cleanup(func() {
		resetDriveForTest()
		driveSecretsFor = drive.NewSecrets
	})
	return secrets
}

// insertRow runs one statement against the test database, the way the app
// writes its rows.
func insertRow(t *testing.T, query string, args ...any) {
	t.Helper()
	db, err := sql.Open("sqlite3", "file:"+appdirs.DatabasePath())
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if _, err := db.Exec(query, args...); err != nil {
		t.Fatal(err)
	}
}

// driveEnvelope decodes an export response.
func driveEnvelope(t *testing.T, raw string) (bool, string, json.RawMessage) {
	t.Helper()
	var env struct {
		Success bool            `json:"success"`
		Error   string          `json:"error"`
		Code    string          `json:"code"`
		Data    json.RawMessage `json:"data"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		t.Fatalf("envelope %q: %v", raw, err)
	}
	if !env.Success {
		return false, env.Code, nil
	}
	return true, "", env.Data
}

func TestDriveStartAndStopWithoutLease(t *testing.T) {
	secrets := setupDrive(t)

	ok, _, data := driveEnvelope(t, DriveStart())
	if !ok {
		t.Fatal("DriveStart failed")
	}
	var status struct {
		Enabled bool `json:"enabled"`
		Serving bool `json:"serving"`
		Waiting bool `json:"waiting"`
	}
	json.Unmarshal(data, &status)
	if !status.Enabled || status.Serving || !status.Waiting {
		t.Fatalf("status after start without lease = %+v", status)
	}
	if _, ok, _ := secrets.Load(); !ok {
		t.Fatal("DriveStart made no secret")
	}

	ok, _, data = driveEnvelope(t, DriveStop())
	if !ok {
		t.Fatal("DriveStop failed")
	}
	json.Unmarshal(data, &status)
	if status.Enabled {
		t.Fatal("drive still on after DriveStop")
	}
	if _, ok, _ := secrets.Load(); ok {
		t.Fatal("secret kept after DriveStop")
	}
}

func TestDriveServesOnlyWhileLeaseHeld(t *testing.T) {
	setupDrive(t)
	driveEnvelope(t, DriveStart())

	DriveLeaseAcquired("", "", nil)
	ok, _, data := driveEnvelope(t, DriveStatus())
	if !ok {
		t.Fatal("DriveStatus failed")
	}
	var status struct {
		Serving bool   `json:"serving"`
		Address string `json:"address"`
	}
	json.Unmarshal(data, &status)
	if !status.Serving || !strings.HasPrefix(status.Address, "http://127.0.0.1:") {
		t.Fatalf("serving status = %+v", status)
	}

	DriveLeaseReleased()
	_, _, data = driveEnvelope(t, DriveStatus())
	json.Unmarshal(data, &status)
	if status.Serving {
		t.Fatal("server still up after the lease was released")
	}
}

func TestDriveWindowsLimitRefusedOffWindows(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the limit exists on Windows")
	}
	setupDrive(t)
	if ok, code, _ := driveEnvelope(t, DriveWindowsLimit()); ok || code != "MOUNT_UNSUPPORTED" {
		t.Fatalf("limit read off Windows: ok=%v code=%s", ok, code)
	}
}

// insertPair adds a local sync pair whose two sides are folders.
func insertPair(t *testing.T, id, source, dest string) {
	t.Helper()
	sources, _ := json.Marshal([]map[string]string{{"kind": "local", "localPath": source}})
	dests, _ := json.Marshal([]map[string]string{{"kind": "local", "localPath": dest}})
	insertRow(t, `INSERT INTO sync_pairs (id, repository_id, name, sources_json, destinations_json, created_at, updated_at)
		VALUES (?, 'repo-none', ?, ?, ?, 1, 1)`, id, "Pair "+id, string(sources), string(dests))
}

func TestDriveFilesOnLocalPairSides(t *testing.T) {
	setupDrive(t)
	src, dst := t.TempDir(), t.TempDir()
	insertPair(t, "pair-local", src, dst)
	ctx := context.Background()
	files := driveFiles{}

	sideA := locations.ID{Kind: locations.KindPair, Head: "pair-local", Side: "a"}.Format()
	if err := files.Mkdir(ctx, sideA+"/docs"); err != nil {
		t.Fatalf("mkdir in source side: %v", err)
	}
	if err := files.Create(ctx, sideA+"/docs/a.txt", strings.NewReader("hello")); err != nil {
		t.Fatalf("create in source side: %v", err)
	}
	if data, _ := os.ReadFile(filepath.Join(src, "docs", "a.txt")); string(data) != "hello" {
		t.Fatalf("file not written under the source folder: %q", data)
	}

	entries, err := files.List(ctx, sideA+"/docs")
	if err != nil || len(entries) != 1 || entries[0].Name != "a.txt" || entries[0].Size != 5 {
		t.Fatalf("list = %+v %v", entries, err)
	}
	rc, err := files.Open(ctx, sideA+"/docs/a.txt", 2)
	if err != nil {
		t.Fatal(err)
	}
	rest, _ := io.ReadAll(rc)
	rc.Close()
	if string(rest) != "llo" {
		t.Fatalf("ranged open = %q", rest)
	}

	if err := files.Move(ctx, sideA+"/docs/a.txt", sideA+"/docs/b.txt", false); err != nil {
		t.Fatalf("rename: %v", err)
	}
	if _, err := os.Stat(filepath.Join(src, "docs", "b.txt")); err != nil {
		t.Fatalf("rename did not happen: %v", err)
	}

	// A delete on a local folder moves the file to the trash, not away.
	trashed := fakeTrash(t, nil)
	if err := files.Remove(ctx, sideA+"/docs/b.txt", false); err != nil {
		t.Fatalf("local delete: %v", err)
	}
	if len(trashed.paths) != 1 || filepath.Base(trashed.paths[0]) != "b.txt" {
		t.Fatalf("trash calls = %v", trashed.paths)
	}

	sideB := locations.ID{Kind: locations.KindPair, Head: "pair-local", Side: "b"}.Format()
	if err := files.Move(ctx, sideA+"/docs", sideB+"/docs", true); err != nil {
		t.Fatalf("folder move across sides: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dst, "docs")); err != nil {
		t.Fatalf("folder did not move: %v", err)
	}
	if _, err := os.Stat(filepath.Join(src, "docs")); !os.IsNotExist(err) {
		t.Fatalf("source folder still there: %v", err)
	}
}

func TestDriveFilesOnMemoryConnection(t *testing.T) {
	setupDrive(t)
	const remote = "syncter-test-memory"
	fsconfig.FileSetValue(remote, "type", "memory")
	// Remove the whole section: an empty one would still list as a connection.
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(remote) })
	insertRow(t, `INSERT INTO connections (id, provider, display_name, rclone_config, created_at, updated_at)
		VALUES (?, 'memory', 'Test memory', '', 1, 1)`, remote)

	// Put a file in the memory remote through rclone itself.
	ctx := context.Background()
	f, err := fs.NewFs(ctx, remote+":bucket")
	if err != nil {
		t.Fatal(err)
	}
	info := object.NewStaticObjectInfo("day1.txt", time.Now(), int64(len("memory bytes")), true, nil, nil)
	if _, err := f.Put(ctx, strings.NewReader("memory bytes"), info); err != nil {
		t.Fatal(err)
	}

	files := driveFiles{}
	conn := locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(remote)}.Format()
	entries, err := files.List(ctx, conn+"/bucket")
	if err != nil || len(entries) != 1 || entries[0].Name != "day1.txt" || entries[0].Size != int64(len("memory bytes")) {
		t.Fatalf("list = %+v %v", entries, err)
	}
	rc, err := files.Open(ctx, conn+"/bucket/day1.txt", 7)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := io.ReadAll(rc)
	rc.Close()
	if string(body) != "bytes" {
		t.Fatalf("ranged read = %q", body)
	}
	if _, err := files.Stat(ctx, conn+"/bucket/nothing"); err == nil {
		t.Fatal("missing file reported as present")
	}

	// A memory remote is read-only in the capability table, so writes are refused.
	if err := files.Create(ctx, conn+"/bucket/new.txt", strings.NewReader("x")); err == nil {
		t.Fatal("write to a read-only connection was allowed")
	} else if de, ok := err.(*drive.Error); !ok || de.Code != "CAPABILITY_DENIED" {
		t.Fatalf("write error = %v", err)
	}
}

// findInSnapshot walks a snapshot tree for a file name and returns its ID.
func findInSnapshot(t *testing.T, files driveFiles, folderID, name string) string {
	t.Helper()
	entries, err := files.List(context.Background(), folderID)
	if err != nil {
		t.Fatalf("list %s: %v", folderID, err)
	}
	for _, e := range entries {
		id := folderID + "/" + e.Name
		if !e.IsDir && e.Name == name {
			return id
		}
		if e.IsDir {
			if found := findInSnapshotOrEmpty(files, id, name); found != "" {
				return found
			}
		}
	}
	t.Fatalf("%s not in snapshot", name)
	return ""
}

func findInSnapshotOrEmpty(files driveFiles, folderID, name string) string {
	entries, err := files.List(context.Background(), folderID)
	if err != nil {
		return ""
	}
	for _, e := range entries {
		id := folderID + "/" + e.Name
		if !e.IsDir && e.Name == name {
			return id
		}
		if e.IsDir {
			if found := findInSnapshotOrEmpty(files, id, name); found != "" {
				return found
			}
		}
	}
	return ""
}

// TestDriveBackupsReadSnapshots makes a real repository and snapshot, then reads
// it through the drive's Files: listing, content, and refused writes.
func TestDriveBackupsReadSnapshots(t *testing.T) {
	setupDrive(t)
	ctx := context.Background()

	repoDir := t.TempDir()
	source := filepath.Join(t.TempDir(), "source")
	if err := os.MkdirAll(source, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(source, "notes.txt"), []byte("backup text"), 0o644); err != nil {
		t.Fatal(err)
	}
	const password = "backup-password-for-test"
	be, err := backend.NewRcloneBackend(ctx, "local", repoDir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, password); err != nil {
		t.Fatal(err)
	}
	req, _ := json.Marshal(backupRequest{Sources: []string{source}, Password: password, Remote: "local", Path: repoDir, JobID: "job-drive-test"})
	if raw := RcloneBackupAdvancedContext(ctx, string(req)); !strings.Contains(raw, `"success":true`) {
		t.Fatalf("backup failed: %s", raw)
	}

	insertRow(t, `INSERT INTO repositories (id, name, path, password) VALUES ('repo-drive', 'Laptop', ?, '')`, repoDir)
	v, _, err := vault.Create(filepath.Join(t.TempDir(), "vault.json"), "vault password for test", false, vault.TestKDF)
	if err != nil {
		t.Fatal(err)
	}
	if err := v.SetBackupKey("repo-drive", password); err != nil {
		t.Fatal(err)
	}
	driveMu.Lock()
	driveVaultFn = func() *vault.Vault { return v }
	driveMu.Unlock()

	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	row, err := st.Repository("repo-drive")
	st.Close()
	if err != nil {
		t.Fatal(err)
	}
	snaps, _, err := driveSnapshotList(ctx, row, password)
	if err != nil || len(snaps) != 1 {
		t.Fatalf("snapshots = %+v %v", snaps, err)
	}

	backupsKey := drive.RepositoryKey(row)
	snapID := locations.ID{Kind: locations.KindSnap, Head: backupsKey, Snapshot: snaps[0].ID}.Format()
	files := driveFiles{}
	// The snapshot stores the source's absolute path, so walk down to the file.
	fileID := findInSnapshot(t, files, snapID, "notes.txt")
	rc, err := files.Open(ctx, fileID, 0)
	if err != nil {
		t.Fatalf("open file in snapshot: %v", err)
	}
	body, _ := io.ReadAll(rc)
	rc.Close()
	if string(body) != "backup text" {
		t.Fatalf("snapshot file = %q", body)
	}
	if err := files.Create(ctx, fileID, strings.NewReader("no")); err == nil {
		t.Fatal("write into a backup was allowed")
	}
	if err := files.Mkdir(ctx, snapID+"/new"); err == nil {
		t.Fatal("folder created in a backup")
	}
}

// TestDriveWritesBlockedInsideRepository puts a restic repository in a pair
// folder. Writes inside it fail, and so do writes into its parent's delete.
func TestDriveWritesBlockedInsideRepository(t *testing.T) {
	setupDrive(t)
	ctx := context.Background()
	src, dst := t.TempDir(), t.TempDir()
	repoDir := filepath.Join(src, "repo")
	if err := os.MkdirAll(repoDir, 0o755); err != nil {
		t.Fatal(err)
	}
	be, err := backend.NewRcloneBackend(ctx, "local", repoDir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, "repo-password-for-test"); err != nil {
		t.Fatal(err)
	}
	insertPair(t, "pair-repo", src, dst)
	files := driveFiles{}
	side := locations.ID{Kind: locations.KindPair, Head: "pair-repo", Side: "a"}.Format()

	err = files.Create(ctx, side+"/repo/index/new.txt", strings.NewReader("x"))
	if de, ok := err.(*drive.Error); !ok || de.Code != "REPOSITORY_WRITE_BLOCKED" {
		t.Fatalf("write inside a repository = %v, want REPOSITORY_WRITE_BLOCKED", err)
	}
	err = files.Remove(ctx, side+"/repo", true)
	if de, ok := err.(*drive.Error); !ok || (de.Code != "REPOSITORY_WRITE_BLOCKED" && de.Code != "CAPABILITY_DENIED") {
		t.Fatalf("delete of a repository = %v", err)
	}
	if _, err := os.Stat(filepath.Join(repoDir, "config")); err != nil {
		t.Fatalf("repository was touched: %v", err)
	}
}

// The drive's folder, move, rename and delete return the shared Files errors,
// so a WebDAV client gets the same answer the app would.
func TestDriveFilesUseSharedActionErrors(t *testing.T) {
	setupDrive(t)
	src, dst := t.TempDir(), t.TempDir()
	insertPair(t, "pair-shared", src, dst)
	ctx := context.Background()
	files := driveFiles{}
	sideA := locations.ID{Kind: locations.KindPair, Head: "pair-shared", Side: "a"}.Format()
	if err := os.WriteFile(filepath.Join(src, "taken"), []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}

	codeOf := func(err error) string {
		t.Helper()
		var de *drive.Error
		if !errors.As(err, &de) {
			t.Fatalf("error %v is not a drive error", err)
		}
		return de.Code
	}
	if got := codeOf(files.Mkdir(ctx, sideA+"/taken")); got != "NAME_EXISTS" {
		t.Errorf("mkdir over a file = %s, want NAME_EXISTS", got)
	}
	if got := codeOf(files.Move(ctx, sideA+"/missing", sideA+"/other", false)); got != "NOT_FOUND" {
		t.Errorf("move of a missing item = %s, want NOT_FOUND", got)
	}
	if got := codeOf(files.Remove(ctx, sideA, true)); got != "INVALID_INPUT" {
		t.Errorf("delete of a side root = %s, want INVALID_INPUT", got)
	}
	if runtime.GOOS == "windows" {
		if got := codeOf(files.Mkdir(ctx, sideA+"/CON")); got != "INVALID_NAME" {
			t.Errorf("reserved name on Windows = %s, want INVALID_NAME", got)
		}
	}
}
