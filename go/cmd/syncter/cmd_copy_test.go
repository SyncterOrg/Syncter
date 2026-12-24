package main

import (
	"archive/zip"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// newRepoWithTwoFolders is a local repository with one snapshot of keep/a.txt
// and drop/b.txt.
func newRepoWithTwoFolders(t *testing.T) (src string) {
	t.Helper()
	_, src = newLocalRepo(t, 0)
	writeTestFile(t, filepath.Join(src, "keep", "a.txt"), "a")
	writeTestFile(t, filepath.Join(src, "drop", "b.txt"), "b")
	mustRunCLI(t, "backup", src)
	return src
}

func wantNoFile(t *testing.T, path string) {
	t.Helper()
	if _, err := os.Lstat(path); !os.IsNotExist(err) {
		t.Errorf("%s is there (%v)", filepath.Base(path), err)
	}
}

func TestRestoreOnlyTheChosenFolder(t *testing.T) {
	src := newRepoWithTwoFolders(t)
	acc := &fakeRestoreAccount{workspace: "w1", count: 1, required: true}
	useApprovals(t, acc)
	target := t.TempDir()
	keep := filepath.ToSlash(filepath.Join(src, "keep"))

	if _, _, err := runCLICapture(t, "restore", "latest", "--target", target, "--include", keep+"x"); err == nil || !strings.Contains(err.Error(), "no file or folder") {
		t.Errorf("a mistyped --include: %v", err)
	}
	// Chosen items ask for the approval of items, not of the whole backup.
	if _, _, err := runCLICapture(t, "restore", "latest", "--target", target, "--include", keep); err == nil || !strings.Contains(err.Error(), "--scope "+scopeItems+",") {
		t.Errorf("without an approval: %v", err)
	}
	acc.required = false
	mustRunCLI(t, "restore", "latest", "--target", target, "--include", keep)
	wantFile(t, filepath.Join(target, snapshotPath(src), "keep", "a.txt"), "a")
	wantNoFile(t, filepath.Join(target, snapshotPath(src), "drop"))
}

func TestExportWritesTheZip(t *testing.T) {
	newRepoWithTwoFolders(t)
	acc := &fakeRestoreAccount{workspace: "w1", count: 1, required: true}
	useApprovals(t, acc)
	file := filepath.Join(t.TempDir(), "all.zip")
	if _, _, err := runCLICapture(t, "export", "latest", file); err == nil || !strings.Contains(err.Error(), "--scope "+scopeBulkDownload) {
		t.Errorf("without an approval: %v", err)
	}
	wantNoFile(t, file)
	acc.required = false
	mustRunCLI(t, "export", "latest", file)
	z, err := zip.OpenReader(file)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for _, f := range z.File {
		names = append(names, f.Name)
	}
	z.Close()
	if all := strings.Join(names, " "); !strings.Contains(all, "keep/a.txt") || !strings.Contains(all, "drop/b.txt") {
		t.Errorf("the ZIP holds %q", all)
	}
	if _, _, err := runCLICapture(t, "export", "latest", file); err == nil || !strings.Contains(err.Error(), "pass --force") {
		t.Errorf("over an existing file: %v", err)
	}
	mustRunCLI(t, "export", "latest", file, "--force")
}

func TestCopyIntoAnotherBackup(t *testing.T) {
	newLocalRepo(t, 2)
	mustRunCLI(t, "repo", "add", "--name", "second", "--path", filepath.Join(t.TempDir(), "second"), "--init")
	acc := &fakeRestoreAccount{workspace: "w1", count: 1, required: true}
	useApprovals(t, acc)

	if _, _, err := runCLICapture(t, "copy", "-r", "r", "--to", "second"); err == nil || !strings.Contains(err.Error(), "--scope "+scopeCopyOut) {
		t.Errorf("without an approval: %v", err)
	}
	if _, _, err := runCLICapture(t, "copy", "-r", "r", "--to", "r"); err == nil || !strings.Contains(err.Error(), "name another one") {
		t.Errorf("into itself: %v", err)
	}
	acc.required = false
	mustRunCLI(t, "copy", "-r", "r", "--to", "second", "latest")
	if out := mustRunCLI(t, "copy", "-r", "r", "--to", "second"); !strings.Contains(out, "copied 1 snapshot(s) to second; 1 there already") {
		t.Errorf("copy printed %q", out)
	}
	var list []json.RawMessage
	if err := json.Unmarshal([]byte(mustRunCLI(t, "snapshots", "-r", "second", "--json")), &list); err != nil || len(list) != 2 {
		t.Errorf("the other backup holds %d snapshots (%v), want 2", len(list), err)
	}
}

func TestRewriteLeavesPathsOut(t *testing.T) {
	src := newRepoWithTwoFolders(t)
	old := snapshotIDs(t)[0]
	drop := filepath.ToSlash(filepath.Join(src, "drop"))
	if _, _, err := runCLICapture(t, "rewrite", old, "--exclude", drop+"x"); err == nil || !strings.Contains(err.Error(), "no file or folder") {
		t.Errorf("a mistyped --exclude: %v", err)
	}
	if n := len(snapshotIDs(t)); n != 1 {
		t.Fatalf("%d snapshots after a refused rewrite", n)
	}
	var made struct {
		ID string `json:"new_snapshot_id"`
	}
	if err := json.Unmarshal([]byte(mustRunCLI(t, "rewrite", old, "--exclude", drop+"/", "--json")), &made); err != nil {
		t.Fatal(err)
	}
	if n := len(snapshotIDs(t)); n != 2 {
		t.Errorf("%d snapshots, want the old one and the new one", n)
	}
	target := t.TempDir()
	mustRunCLI(t, "restore", made.ID, "--target", target)
	wantFile(t, filepath.Join(target, snapshotPath(src), "keep", "a.txt"), "a")
	wantNoFile(t, filepath.Join(target, snapshotPath(src), "drop"))
}
