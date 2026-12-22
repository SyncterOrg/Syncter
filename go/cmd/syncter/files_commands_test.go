package main

import (
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

// A command starts with no backup connected and the vault closed. It opens the
// vault itself and finds the backup by its location.
func TestFilesCommandsConnectByThemselves(t *testing.T) {
	repoDir, src := newLocalRepo(t, 1)
	place := "snap:" + locations.RepositoryToken("local", repoDir)
	item := place + "/" + snapshotIDs(t)[0] + filepath.ToSlash(filepath.Join(src, "f.txt"))
	for _, args := range [][]string{
		{"files", "versions", item, "--json"},
		{"files", "index", "on", place},
		{"files", "index", "rebuild", place},
	} {
		engine.RcloneDisconnect()
		out := mustRunCLI(t, args...)
		if args[1] != "versions" {
			continue
		}
		var got struct {
			Versions []json.RawMessage `json:"versions"`
		}
		if err := json.Unmarshal([]byte(out), &got); err != nil || len(got.Versions) != 1 {
			t.Fatalf("versions: %v\n%s", err, out)
		}
	}
	// This process still has the first vault open. A command that opens the
	// vault itself sees that this data folder has none.
	newSandboxDB(t)
	for _, args := range [][]string{
		{"files", "versions", item},
		{"files", "pin", "conn:0011223344556677/f.txt"},
		{"files", "index", "on", place},
		{"files", "index", "rebuild", place},
	} {
		if _, _, err := runCLICapture(t, args...); err == nil || !strings.Contains(err.Error(), "vault") {
			t.Errorf("%v without a vault: %v", args, err)
		}
	}
}
