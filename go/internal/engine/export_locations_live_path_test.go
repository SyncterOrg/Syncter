//go:build !js

package engine

import (
	"path/filepath"
	"runtime"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// restic keeps Windows paths as /C/Users/...; they map to C:\Users\... on Windows.
// Unix paths stay "/" plus rel.
func TestSnapshotLocalPathWindowsAndUnix(t *testing.T) {
	cases := []struct {
		rel, goos, want string
	}{
		{"C/Users/me/Docs/a.txt", "windows", `C:\Users\me\Docs\a.txt`},
		{"d/Data", "windows", `d:\Data`},
		{"C", "windows", `C:\`},
		{"home/me/a.txt", "linux", "/home/me/a.txt"},
		{"C/Users/me/a.txt", "linux", "/C/Users/me/a.txt"},
	}
	for _, c := range cases {
		if c.goos != "windows" && runtime.GOOS == "windows" {
			continue // the function uses the separator of this computer
		}
		if got := snapshotLocalPath(c.rel, c.goos); got != c.want {
			t.Errorf("snapshotLocalPath(%q, %q) = %q, want %q", c.rel, c.goos, got, c.want)
		}
	}
	if got := snapshotLocalPath("home/me/a.txt", "linux"); got != filepath.FromSlash("/home/me/a.txt") {
		t.Errorf("unix form = %q, want the slash path for this OS", got)
	}
}

// refusedFromRuns reads the newest finished run that copied: a running run and a
// dry run are skipped, and a later copy that refuses nothing clears the list.
func TestRefusedFromRunsSkipsRunningAndDryRuns(t *testing.T) {
	stats := func(path, reason string) []byte {
		return []byte(`{"refused":[{"path":"` + path + `","side":"path2","reason":"` + reason + `"}]}`)
	}
	runs := []store.SyncRun{
		{Status: "running", Stats: stats("new.bin", "quota_exceeded")},
		{Status: "success", DryRun: true, Stats: stats("dry.bin", "permission")},
		{Status: "success", Stats: stats("big.raw", "quota_exceeded")},
		{Status: "success", Stats: stats("old.bin", "permission")},
	}
	got := refusedFromRuns(runs)
	if len(got) != 1 || got["big.raw"] != "quota_exceeded" {
		t.Fatalf("refusedFromRuns = %v, want only big.raw", got)
	}
	if cleared := refusedFromRuns([]store.SyncRun{{Status: "success", Stats: []byte(`{}`)}}); len(cleared) != 0 {
		t.Fatalf("a later run without refusals = %v, want none", cleared)
	}
}
