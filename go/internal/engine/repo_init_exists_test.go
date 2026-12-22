//go:build !js

package engine

import (
	"encoding/json"
	"errors"
	"io/fs"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// Creating a backup where one already exists must answer REPOSITORY_EXISTS,
// not the generic INIT_ERROR, so the app can offer Connect existing backup.
func TestRcloneInitReportsAnExistingRepository(t *testing.T) {
	dir := t.TempDir()
	t.Cleanup(func() {
		// Runs before the temp folder is removed (cleanups run last in first
		// out): RcloneInit creates the first backup's folders in the background.
		settleTree(dir)
		repoStateMu.Lock()
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})

	first := decodeInitEnvelope(t, RcloneInit("local", dir, "pw"))
	if first["success"] != true {
		t.Fatalf("first init failed: %v", first["error"])
	}

	second := decodeInitEnvelope(t, RcloneInit("local", dir, "pw"))
	if second["success"] == true {
		t.Fatal("second init on the same location succeeded")
	}
	if second["code"] != "REPOSITORY_EXISTS" {
		t.Fatalf("code = %v, want REPOSITORY_EXISTS (error: %v)", second["code"], second["error"])
	}
}

func TestIsRepositoryExistsErrorMatchesOnlyRepositoryMessages(t *testing.T) {
	for _, text := range []string{
		"repository master key and config already initialized",
		"repository already contains keys",
		"repository already contains snapshots",
	} {
		if !resticops.IsRepositoryExists(errors.New(text)) {
			t.Errorf("%q not matched", text)
		}
	}
	for _, text := range []string{"connection refused", "permission denied"} {
		if resticops.IsRepositoryExists(errors.New(text)) {
			t.Errorf("%q matched", text)
		}
	}
}

// settleTree returns once the folder tree under dir has stopped changing for
// about 100 ms. Removing the temp folder while the background folder setup is
// still creating folders fails with "directory not empty".
func settleTree(dir string) {
	count := func() int {
		n := 0
		_ = filepath.WalkDir(dir, func(string, fs.DirEntry, error) error {
			n++
			return nil
		})
		return n
	}
	last, quiet := -1, 0
	for deadline := time.Now().Add(5 * time.Second); quiet < 10 && time.Now().Before(deadline); {
		if n := count(); n == last {
			quiet++
		} else {
			last, quiet = n, 0
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func decodeInitEnvelope(t *testing.T, raw string) map[string]interface{} {
	t.Helper()
	var out map[string]interface{}
	if err := json.Unmarshal([]byte(raw), &out); err != nil {
		t.Fatalf("response is not JSON: %v", err)
	}
	return out
}
