package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"runtime"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"

	// Public Adapter Import
	"github.com/restic/restic/pkg/client_adapter"
)

// Global state for current backend
var (
	currentRcloneBackend *backend.RcloneBackend
	// Cached initialized repository — avoids repeated SearchKey + LoadIndex
	// on every RcloneListDir / RcloneExtractFile call.
	cachedRepo    *client_adapter.Repository
	cachedRepoPwd string
)

// Helper to initialize repository
func initRepo(ctx context.Context, pwd string) (*client_adapter.Repository, error) {
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] called: pwd_len=%d, has_backend=%v, cached=%v\n", len(pwd), currentRcloneBackend != nil, cachedRepo != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] ERROR: no backend connected\n")
		return nil, fmt.Errorf("no backend connected")
	}

	// Fast path: reuse cached repo (skips SearchKey + LoadIndex each time)
	if cachedRepo != nil && cachedRepoPwd == pwd {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] returning cached repo\n")
		return cachedRepo, nil
	}

	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] backend remote=%q basePath=%q\n",
		currentRcloneBackend.Remote(), currentRcloneBackend.BasePath())

	repo, err := client_adapter.NewRepository(currentRcloneBackend, client_adapter.Options{})
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to create repo: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] NewRepository: OK\n")

	// Pre-check: count key files before SearchKey so we can give a clear error
	// when the repo was never initialized (as opposed to a wrong password).
	keyCount := 0
	_ = currentRcloneBackend.List(ctx, client_adapter.KeyFile, func(_ client_adapter.FileInfo) error {
		keyCount++
		return nil
	})
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] key file count=%d\n", keyCount)
	if keyCount == 0 {
		return nil, fmt.Errorf("repository not initialized: no key files found — run Setup → Create first")
	}

	if err := repo.SearchKey(ctx, pwd, 10, ""); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] SearchKey ERROR: %v\n", err)
		return nil, fmt.Errorf("invalid password: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] SearchKey: OK (password accepted)\n")

	if err := repo.LoadIndex(ctx, nil); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG initRepo] LoadIndex ERROR: %v\n", err)
		return nil, fmt.Errorf("failed to load index: %w", err)
	}
	fmt.Fprintf(os.Stderr, "[DEBUG initRepo] LoadIndex: OK\n")

	cachedRepo = repo
	cachedRepoPwd = pwd
	return repo, nil
}

// ============================================================================
// RCLONE BACKEND EXPORTS
// ============================================================================

//export RcloneConnect
func RcloneConnect(remoteName *C.char, path *C.char) *C.char {
	ctx := context.Background()

	rName := C.GoString(remoteName)
	rPath := C.GoString(path)

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] remote=%q path=%q\n", rName, rPath)

	// Validate inputs - path is always required, remoteName can be empty for local repos
	if rPath == "" {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] ERROR: path is empty\n")
		return encodeResponse(false, nil,
			"path is required", "INVALID_INPUT")
	}

	// For local repos, use "local" as the remote name if empty
	effectiveRemote := rName
	if effectiveRemote == "" {
		effectiveRemote = "local"
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] effectiveRemote=%q\n", effectiveRemote)

	// Initialize backend
	b, err := backend.NewRcloneBackend(ctx, effectiveRemote, rPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] NewRcloneBackend ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to connect: %v", err), "RCLONE_ERROR")
	}

	// Store for subsequent calls; invalidate repo cache (new backend = new index)
	currentRcloneBackend = b
	cachedRepo = nil
	cachedRepoPwd = ""
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneConnect] OK: backend set, remote=%q path=%q\n", effectiveRemote, rPath)

	return encodeResponse(true, map[string]string{
		"status": "connected",
		"remote": effectiveRemote,
		"path":   rPath,
	}, "", "")
}

//export RcloneListSnapshots
func RcloneListSnapshots() *C.char {
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] has_backend=%v\n", currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] ERROR: no backend connected\n")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	snapshots, err := currentRcloneBackend.ListSnapshots(ctx)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] ListSnapshots ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to list snapshots: %v", err), "LIST_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneListSnapshots] OK: count=%d\n", len(snapshots))

	return encodeResponse(true, snapshots, "", "")
}

//export RcloneGetSnapshot
func RcloneGetSnapshot(snapshotID *C.char, password *C.char) *C.char {
	id := C.GoString(snapshotID)
	pwd := C.GoString(password)
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] id=%q has_backend=%v\n", id, currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] ERROR: no backend connected\n")
		return encodeResponse(false, nil,
			"no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] initRepo ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(id)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] ParseID ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("invalid snapshot ID: %v", err), "INVALID_ID")
	}

	sn, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] LoadSnapshot ERROR: %v\n", err)
		return encodeResponse(false, nil,
			fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneGetSnapshot] OK: id=%q time=%v\n", id, sn.Time)

	return encodeResponse(true, map[string]interface{}{
		"id":       id,
		"time":     sn.Time.Format("2006-01-02T15:04:05Z07:00"),
		"paths":    sn.Paths,
		"hostname": sn.Hostname,
		"username": sn.Username,
		"tags":     sn.Tags,
	}, "", "")
}

//export RcloneBackup
func RcloneBackup(sourcePath *C.char, password *C.char) *C.char {
	src := C.GoString(sourcePath)
	pwd := C.GoString(password)
	ctx := context.Background()

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] src=%q pwd_len=%d has_backend=%v\n", src, len(pwd), currentRcloneBackend != nil)

	// 0. Validate source path exists
	if src == "" {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] ERROR: source path empty\n")
		return encodeResponse(false, nil, "source path is required", "INVALID_INPUT")
	}
	if fi, statErr := os.Stat(src); statErr != nil {
		if os.IsNotExist(statErr) {
			fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] source not found: %s\n", src)
			return encodeResponse(false, nil,
				fmt.Sprintf("source path not found: %s", src), "INVALID_PATH")
		}
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] stat ERROR: %v\n", statErr)
		return encodeResponse(false, nil,
			fmt.Sprintf("cannot access source path: %v", statErr), "INVALID_PATH")
	} else {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] source stat OK: isDir=%v size=%d\n", fi.IsDir(), fi.Size())
	}

	// 1. Init Repo
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "REPO_ERROR")
	}

	// 2. Archive
	opts := client_adapter.ArchiverOptions{}
	arch := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), opts)

	// Scan & Snapshot
	targets := []string{src}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] calling arch.Snapshot targets=%v\n", targets)

	// Dump goroutine stacks after 30 s if we're still blocked
	snapshotDone := make(chan struct{})
	go func() {
		select {
		case <-snapshotDone:
		case <-time.After(30 * time.Second):
			buf := make([]byte, 1<<20)
			n := runtime.Stack(buf, true)
			fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] TIMEOUT – goroutine dump:\n%s\n", buf[:n])
		}
	}()

	// Restic v0.18.2: Snapshot returns (snapshot, id, duplicate, err)
	sn, id, _, err := arch.Snapshot(ctx, targets, client_adapter.SnapshotOptions{
		Time: time.Now(),
		Tags: []string{"flutter-app"},
	})
	close(snapshotDone)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] Snapshot ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("backup failed: %v", err), "BACKUP_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneBackup] Snapshot OK: id=%s\n", id.String())

	// Avoid unused var error if sn is unused
	_ = sn

	return encodeResponse(true, map[string]interface{}{
		"snapshot_id": id.String(),
		"size":        0, // Summary not available in simple snapshot
		"files":       0,
	}, "", "")
}

//export RcloneRestore
func RcloneRestore(snapshotID *C.char, destPath *C.char, password *C.char) *C.char {
	sID := C.GoString(snapshotID)
	dst := C.GoString(destPath)
	pwd := C.GoString(password)
	ctx := context.Background()

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] snapshotID=%q dest=%q pwd_len=%d has_backend=%v\n", sID, dst, len(pwd), currentRcloneBackend != nil)

	// 1. Init Repo
	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "REPO_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] initRepo OK\n")

	// 2. Load Snapshot
	id, err := client_adapter.ParseID(sID)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] ParseID ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("invalid snapshot id: %v", err), "INVALID_ID")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] ParseID OK: %s\n", id.String())

	sn, err := client_adapter.LoadSnapshot(ctx, repo, id)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] LoadSnapshot ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to load snapshot: %v", err), "LOAD_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] LoadSnapshot OK\n")

	// 3. Restore
	// v0.18.2 NewRestorer takes Options
	opts := client_adapter.RestoreOptions{
		Sparse: false,
	}
	res := client_adapter.NewRestorer(repo, sn, opts)

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] starting RestoreTo dest=%q\n", dst)
	// RestoreTo returns (count, err) in v0.18.2
	if _, err := res.RestoreTo(ctx, dst); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] RestoreTo ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("restore failed: %v", err), "RESTORE_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneRestore] RestoreTo OK: dest=%q\n", dst)

	return encodeResponse(true, map[string]string{
		"status":      "restored",
		"destination": dst,
		"snapshot_id": sID,
	}, "", "")
}

//export RcloneDisconnect
func RcloneDisconnect() *C.char {
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneDisconnect] was_connected=%v\n", currentRcloneBackend != nil)
	currentRcloneBackend = nil
	cachedRepo = nil
	cachedRepoPwd = ""
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneDisconnect] backend cleared\n")
	return encodeResponse(true, nil, "", "")
}

// ============================================================================
// HELPER FUNCTIONS
// ============================================================================

//export RcloneInit
func RcloneInit(remoteName *C.char, path *C.char, password *C.char) *C.char {
	rName := C.GoString(remoteName)
	rPath := C.GoString(path)
	pwd := C.GoString(password)
	ctx := context.Background()

	fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] remote=%q path=%q pwd_len=%d\n", rName, rPath, len(pwd))

	// Normalize empty remote name to "local" (consistent with RcloneConnect)
	if rName == "" {
		rName = "local"
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] normalized: remote=%q path=%q pwd_len=%d\n", rName, rPath, len(pwd))
	// Path is required
	if rPath == "" {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] ERROR: path empty\n")
		return encodeResponse(false, nil, "path is required", "INVALID_INPUT")
	}

	// 1. Connect Backend
	b, err := backend.NewRcloneBackend(ctx, rName, rPath)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] NewRcloneBackend ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to connect: %v", err), "CONNECT_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] backend created OK\n")

	// 2. Initialize repository
	repo, err := client_adapter.InitRepository(ctx, b, pwd)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] InitRepository ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("init failed: %v", err), "INIT_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneInit] InitRepository OK: id=%s\n", repo.Config().ID)

	currentRcloneBackend = b

	return encodeResponse(true, map[string]string{
		"message": "repository initialized",
		"id":      repo.Config().ID,
	}, "", "")
}

// Note: ResticCheck is exported from check.go with full implementation.
// The duplicate RcloneCheck that was here has been removed.

// ============================================================================
// SNAPSHOT BROWSER EXPORTS
// ============================================================================

// RcloneListDir lists the entries of a directory inside a snapshot.
// snapshotID: full hex ID; browseDir: absolute path inside snapshot (e.g. "/" or "/home/user");
// password: repo password.
// Returns JSON array of {name, type ("file"|"dir"), size, mtime} under data.
//
//export RcloneListDir
func RcloneListDir(snapshotID *C.char, browseDir *C.char, password *C.char) *C.char {
	sID := C.GoString(snapshotID)
	dir := C.GoString(browseDir)
	pwd := C.GoString(password)
	ctx := context.Background()

	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(sID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	// Walk tree to the requested directory
	tree, err := loadTreeAtPath(ctx, repo, sn.Tree, dir)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("list dir: %v", err), "TREE_ERROR")
	}

	type Entry struct {
		Name  string `json:"name"`
		Type  string `json:"type"`
		Size  uint64 `json:"size"`
		Mtime string `json:"mtime"`
	}
	entries := make([]Entry, 0, len(tree.Nodes))
	for _, n := range tree.Nodes {
		t := "file"
		if n.Type == "dir" {
			t = "dir"
		}
		entries = append(entries, Entry{
			Name:  n.Name,
			Type:  t,
			Size:  n.Size,
			Mtime: n.ModTime.Format(time.RFC3339),
		})
	}
	return encodeResponse(true, entries, "", "")
}

// RcloneExtractFile extracts a single file from a snapshot to a temp directory
// and returns its local path so Flutter can open/share it.
//
//export RcloneExtractFile
func RcloneExtractFile(snapshotID *C.char, filePath *C.char, password *C.char) *C.char {
	sID := C.GoString(snapshotID)
	fPath := C.GoString(filePath)
	pwd := C.GoString(password)
	ctx := context.Background()

	repo, err := initRepo(ctx, pwd)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "REPO_ERROR")
	}

	parsedID, err := client_adapter.ParseID(sID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid id: %v", err), "INVALID_ID")
	}
	sn, err := client_adapter.LoadSnapshot(ctx, repo, parsedID)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("load snapshot: %v", err), "LOAD_ERROR")
	}

	// Navigate to parent dir then find the node
	dir := fPath[:max(0, lastSlash(fPath))]
	if dir == "" {
		dir = "/"
	}
	name := fPath[lastSlash(fPath)+1:]

	tree, err := loadTreeAtPath(ctx, repo, sn.Tree, dir)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("tree: %v", err), "TREE_ERROR")
	}

	var node *client_adapter.Node
	for _, n := range tree.Nodes {
		if n.Name == name {
			node = n
			break
		}
	}
	if node == nil {
		return encodeResponse(false, nil, fmt.Sprintf("file not found: %s", fPath), "NOT_FOUND")
	}
	if node.Type != "file" {
		return encodeResponse(false, nil, "not a file", "NOT_A_FILE")
	}

	// Write to a temp file
	tmpDir, err := os.MkdirTemp("", "restic-preview-*")
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("mktemp: %v", err), "IO_ERROR")
	}
	outPath := tmpDir + "/" + node.Name
	f, err := os.Create(outPath)
	if err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("create: %v", err), "IO_ERROR")
	}
	defer f.Close()

	// Reassemble blobs
	for _, blobID := range node.Content {
		blob, err := repo.LoadBlob(ctx, client_adapter.DataBlob, blobID, nil)
		if err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("load blob %s: %v", blobID, err), "BLOB_ERROR")
		}
		if _, err := f.Write(blob); err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("write: %v", err), "IO_ERROR")
		}
	}
	fmt.Fprintf(os.Stderr, "[DEBUG RcloneExtractFile] OK: %s\n", outPath)
	return encodeResponse(true, map[string]string{"local_path": outPath}, "", "")
}

// loadTreeAtPath navigates the restic tree hierarchy to the given absolute path.
func loadTreeAtPath(ctx context.Context, repo *client_adapter.Repository, treeID *client_adapter.ID, absPath string) (*client_adapter.Tree, error) {
	// Normalise: strip trailing slash, ensure leading slash
	p := absPath
	for len(p) > 1 && p[len(p)-1] == '/' {
		p = p[:len(p)-1]
	}
	if p == "" || p == "/" {
		return client_adapter.LoadTree(ctx, repo, *treeID)
	}

	// Split into components
	parts := splitPath(p)
	current, err := client_adapter.LoadTree(ctx, repo, *treeID)
	if err != nil {
		return nil, err
	}
	for _, part := range parts {
		var next *client_adapter.ID
		for _, n := range current.Nodes {
			if n.Name == part && n.Type == "dir" && n.Subtree != nil {
				next = n.Subtree
				break
			}
		}
		if next == nil {
			return nil, fmt.Errorf("directory %q not found", part)
		}
		current, err = client_adapter.LoadTree(ctx, repo, *next)
		if err != nil {
			return nil, err
		}
	}
	return current, nil
}

func splitPath(p string) []string {
	var parts []string
	for _, seg := range splitOn(p, '/') {
		if seg != "" {
			parts = append(parts, seg)
		}
	}
	return parts
}

func splitOn(s string, sep byte) []string {
	var out []string
	start := 0
	for i := 0; i < len(s); i++ {
		if s[i] == sep {
			out = append(out, s[start:i])
			start = i + 1
		}
	}
	out = append(out, s[start:])
	return out
}

func lastSlash(s string) int {
	for i := len(s) - 1; i >= 0; i-- {
		if s[i] == '/' {
			return i
		}
	}
	return -1
}

func max(a, b int) int {
	if a > b {
		return a
	}
	return b
}

func encodeResponse(success bool, data interface{}, errMsg, code string) *C.char {
	resp := map[string]interface{}{
		"success": success,
	}

	if data != nil {
		resp["data"] = data
	}

	if errMsg != "" {
		resp["error"] = errMsg
	}

	if code != "" {
		resp["code"] = code
	}

	jsonBytes, _ := json.Marshal(resp)
	return C.CString(string(jsonBytes))
}

func main() {}
