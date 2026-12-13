package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// TestDispatchTableMatchesFFIExports asserts the dispatch table covers
// exactly the engine functions exported by cmd/ffi.
func TestDispatchTableMatchesFFIExports(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("..", "ffi", "exports.go"))
	if err != nil {
		t.Fatalf("read exports: %v", err)
	}
	exportRe := regexp.MustCompile(`^//export\s+(\w+)`)
	exports := map[string]bool{}
	for _, line := range strings.Split(string(raw), "\n") {
		if m := exportRe.FindStringSubmatch(line); m != nil {
			exports[m[1]] = true
		}
	}
	delete(exports, "FreeCString")
	delete(exports, "SyncterHoldAppLock")

	for name := range methods {
		if !exports[name] {
			t.Errorf("method %q has no //export in cmd/ffi", name)
		}
		delete(exports, name)
	}
	for name := range exports {
		t.Errorf("//export %q is missing from the dispatch table", name)
	}
	if len(methods) != 56 {
		t.Errorf("dispatch table has %d methods, want 56", len(methods))
	}
}

// TestDispatchZeroArgMethod runs a zero-argument method through the
// dispatcher; RcloneGetBackupProgress is safe without a connection.
func TestDispatchZeroArgMethod(t *testing.T) {
	raw, err := dispatchMethod("RcloneGetBackupProgress", "")
	if err != nil {
		t.Fatalf("dispatch: %v", err)
	}
	var env struct {
		Success bool `json:"success"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		t.Fatalf("envelope: %v", err)
	}
	if !env.Success {
		t.Fatalf("success = false: %s", raw)
	}
}

// TestDispatchRejectsWrongStringArity checks that a 3-string method given 2
// strings fails with a clear error.
func TestDispatchRejectsWrongStringArity(t *testing.T) {
	_, err := dispatchMethod("RcloneListDir", `["a","b"]`)
	if err == nil {
		t.Fatal("expected an error")
	}
	if !strings.Contains(err.Error(), "3") {
		t.Errorf("error %q should mention the expected arity of 3", err)
	}
}

// TestDispatchJSONMethodRejectsArray checks that a JSON-object method given
// an array fails with a clear error.
func TestDispatchJSONMethodRejectsArray(t *testing.T) {
	_, err := dispatchMethod("RcloneBackupAdvanced", `["x"]`)
	if err == nil {
		t.Fatal("expected an error")
	}
	if !strings.Contains(err.Error(), "JSON object") {
		t.Errorf("error %q should say a JSON object is required", err)
	}
}
