//go:build !js

package engine

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
)

func TestDetectIgnoreFilesEnvelopeTopLevelAndRecursive(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, "nested"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, ".syncterignore"), []byte("*.tmp\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "nested", ".gitignore"), []byte("*.log\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	type response struct {
		Success bool `json:"success"`
		Code    string
		Error   string
		Data    struct {
			Folders []struct {
				Path             string `json:"path"`
				HasGitignore     bool   `json:"has_gitignore"`
				HasStignore      bool   `json:"has_stignore"`
				HasSyncterignore bool   `json:"has_syncterignore"`
			} `json:"folders"`
			HasGitignore     bool `json:"has_gitignore"`
			HasStignore      bool `json:"has_stignore"`
			HasSyncterignore bool `json:"has_syncterignore"`
		} `json:"data"`
	}
	call := func(input string) response {
		t.Helper()
		var out response
		if err := json.Unmarshal([]byte(DetectIgnoreFiles(input)), &out); err != nil {
			t.Fatalf("decode detect response: %v", err)
		}
		return out
	}

	// JSON-encode the request: a Windows temp path holds backslashes, which
	// raw string concatenation would not escape.
	encode := func(value any) string {
		t.Helper()
		raw, err := json.Marshal(value)
		if err != nil {
			t.Fatal(err)
		}
		return string(raw)
	}
	top := call(encode(map[string]any{"paths": []string{root}, "recursive": false}))
	if !top.Success || len(top.Data.Folders) != 1 ||
		!top.Data.Folders[0].HasSyncterignore || top.Data.Folders[0].HasGitignore || top.Data.HasGitignore {
		t.Fatalf("top-level detect = %+v", top)
	}
	deep := call(encode(map[string]any{"paths": []string{root}, "recursive": true}))
	if !deep.Success || !deep.Data.HasGitignore || !deep.Data.HasSyncterignore {
		t.Fatalf("recursive detect = %+v", deep)
	}
	missing := call(encode(map[string]any{"paths": []string{filepath.Join(root, "missing")}}))
	if !missing.Success || len(missing.Data.Folders) != 1 || missing.Data.Folders[0].Path != filepath.Join(root, "missing") ||
		missing.Data.HasGitignore || missing.Data.HasStignore || missing.Data.HasSyncterignore {
		t.Fatalf("missing folder detect = %+v", missing)
	}
	invalid := call(`{"paths":"not-an-array"}`)
	if invalid.Success || invalid.Code != "INVALID_INPUT" {
		t.Fatalf("invalid detect = %+v, want INVALID_INPUT", invalid)
	}
}
