//go:build js && wasm

package main

import (
	"encoding/json"
	"fmt"
	"strings"
	"testing"
	"time"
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
	var reply struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Data    struct {
			SessionID string `json:"session_id"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(stageBackupUploadSessionFromJSON(string(payload))), &reply); err != nil || !reply.Success {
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
