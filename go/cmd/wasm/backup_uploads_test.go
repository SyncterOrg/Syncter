//go:build js && wasm

package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"slices"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// Run with node:
//
//	GOOS=js GOARCH=wasm go test -exec "$(go env GOROOT)/lib/wasm/go_js_wasm_exec" ./cmd/wasm

func stageForTest(t *testing.T, paths []string) *browserUploadSession {
	t.Helper()
	files := make([]map[string]any, len(paths))
	for i, p := range paths {
		files[i] = map[string]any{"name": p, "relativePath": p, "browserFileToken": fmt.Sprint(i + 1), "size": 1}
	}
	payload, err := json.Marshal(map[string]any{"files": files})
	if err != nil {
		t.Fatal(err)
	}
	return stagePayloadForTest(t, string(payload))
}

func stagePayloadForTest(t *testing.T, payload string) *browserUploadSession {
	t.Helper()
	var reply struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Data    struct {
			SessionID string `json:"session_id"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(stageBackupUploadSessionFromJSON(payload)), &reply); err != nil || !reply.Success {
		t.Fatalf("stage: %v %s", err, reply.Error)
	}
	session, ok := loadBrowserUploadSession(reply.Data.SessionID)
	if !ok {
		t.Fatal("no session")
	}
	t.Cleanup(func() { removeBrowserUploadSession(reply.Data.SessionID) })
	return session
}

func TestPickedFilesKeepTheirNames(t *testing.T) {
	names := []string{`docs/a\b.txt`, "docs/ spaced .txt", "docs/plain.txt", "docs/end "}
	session := stageForTest(t, names)
	for _, name := range names {
		if node := session.Nodes[name]; node == nil || node.IsDir {
			t.Errorf("%q is not in the backup", name)
		}
	}
	if got := strings.Join(session.Nodes["docs"].Children, "|"); got != ` spaced .txt|a\b.txt|end |plain.txt` {
		t.Errorf("folder = %q", got)
	}
}

// The browser hands over a picked folder as a list of its files. The rules for what to
// leave out apply to them, and every name stays as it is.
func TestBackupKeepsTheNamesOfPickedFiles(t *testing.T) {
	const password = "test-password"
	connectTestRepository(t, password)
	names := []string{`docs/a\b.txt`, "docs/end ", "docs/end", " top.txt", "top ", "skip /a.txt", "skip/a.txt", "typed/a.txt", "docs/a.log"}
	files := make([]map[string]any, len(names))
	for i, name := range names {
		files[i] = map[string]any{"name": name, "relativePath": name, "size": 1, "bytesBase64": base64.StdEncoding.EncodeToString([]byte("a"))}
	}
	payload, err := json.Marshal(map[string]any{"files": files})
	if err != nil {
		t.Fatal(err)
	}
	session := stagePayloadForTest(t, string(payload))
	var done struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Data    struct {
			SnapshotID string `json:"snapshot_id"`
		} `json:"data"`
	}
	reply := runBrowserBackup(backupRequest{Password: password, Sources: session.Sources, ExcludePaths: []string{"skip ", ` typed\a.txt`}, ExcludePatterns: []string{"*.log"}}, session)
	if err := json.Unmarshal([]byte(reply), &done); err != nil || !done.Success {
		t.Fatalf("backup: %v %s", err, done.Error)
	}
	ctx := context.Background()
	repo, err := initRepo(ctx, password)
	if err != nil {
		t.Fatal(err)
	}
	id, err := client_adapter.ParseID(done.Data.SnapshotID)
	if err != nil {
		t.Fatal(err)
	}
	sn, err := client_adapter.LoadSnapshot(ctx, repo, id)
	if err != nil {
		t.Fatal(err)
	}
	trees, err := resticops.WalkSnapshotTree(ctx, repo, *sn.Tree, "/")
	if err != nil {
		t.Fatal(err)
	}
	var saved []string
	for folder, tree := range trees {
		for _, entry := range tree.Entries {
			if entry.Type == "file" {
				saved = append(saved, strings.TrimLeft(folder+"/"+entry.Name, "/"))
			}
		}
	}
	slices.Sort(saved)
	want := []string{" top.txt", `docs/a\b.txt`, "docs/end", "docs/end ", "skip/a.txt", "top "}
	if !slices.Equal(saved, want) {
		t.Fatalf("saved files = %q, want %q", saved, want)
	}
}

// Sorting the folder again for each file froze the page for many files.
func TestManyFilesInOneFolderAreStagedAtOnce(t *testing.T) {
	names := make([]string, 50000)
	for i := range names {
		names[i] = fmt.Sprintf("photos/IMG_%05d.jpg", (i*7919)%len(names))
	}
	start := time.Now()
	session := stageForTest(t, names)
	if took := time.Since(start); took > 10*time.Second {
		t.Errorf("staging took %s", took)
	}
	children := session.Nodes["photos"].Children
	if len(children) != len(names) || children[0] != "IMG_00000.jpg" || children[len(names)-1] != "IMG_49999.jpg" {
		t.Errorf("folder has %d files, from %s", len(children), children[0])
	}
}
