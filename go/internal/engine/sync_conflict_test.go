//go:build !js

package engine

import (
	"context"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/operations"
)

// conflictOnDoc edits doc.txt on both sides and syncs, which makes a conflict.
func conflictOnDoc(t *testing.T, req *syncStartRequest, left, right, local, remote string) []syncConflictInfo {
	t.Helper()
	writeSyncFile(t, filepath.Join(left, "doc.txt"), local)
	writeSyncFile(t, filepath.Join(right, "doc.txt"), remote)
	reporter := &syncConflictTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), req, reporter); err != nil {
		t.Fatal(err)
	}
	return reporter.conflicts
}

// conflictPair is a synced two-way pair with doc.txt and one more file.
func conflictPair(t *testing.T) (string, string, func(string) *syncStartRequest) {
	t.Helper()
	_, left, right, _, _, newReq := newTwoWayPair(t)
	writeSyncFile(t, filepath.Join(left, "doc.txt"), "base")
	writeSyncFile(t, filepath.Join(left, "stable.txt"), "stable")
	emptySyncDir(t, right)
	with := func(id string) *syncStartRequest {
		req := withTrash(newReq(id))
		req.ConflictResolve, req.ConflictLoser = "none", "num"
		return req
	}
	mustSync(t, with("first"))
	return left, right, with
}

func resolveDoc(left, right, path, choice string) (*syncConflictResolveResponse, error) {
	return resolveConflict(context.Background(), &syncConflictResolveRequest{
		Source: syncEndpoint{Path: left}, Destination: syncEndpoint{Path: right},
		Path: path, Choice: choice,
	})
}

func TestConflictIsReportedOncePerFile(t *testing.T) {
	left, right, with := conflictPair(t)
	got := conflictOnDoc(t, with("next1"), left, right, "L1", "R1-")
	want := []syncConflictInfo{{Path: "doc.txt..syncter-conflict2", Side: "path1", Original: "doc.txt"}}
	if !slices.Equal(got, want) {
		t.Fatalf("conflicts = %+v, want %+v", got, want)
	}
	got = conflictOnDoc(t, with("next2"), left, right, "L2", "R2-")
	want[0].Path = "doc.txt..syncter-conflict4"
	if !slices.Equal(got, want) {
		t.Fatalf("conflicts after the second one = %+v, want %+v", got, want)
	}
}

// A file that conflicts again before the first conflict is resolved: the
// person means the newest two versions, whichever copy the row names.
func TestResolveConflictKeepsTheNewestVersions(t *testing.T) {
	for _, test := range []struct{ choice, want string }{{"local", "L2 newest"}, {"remote", "R2 newest!"}} {
		for _, path := range []string{"doc.txt..syncter-conflict1", "doc.txt..syncter-conflict4"} {
			t.Run(test.choice+" "+path, func(t *testing.T) {
				left, right, with := conflictPair(t)
				conflictOnDoc(t, with("next1"), left, right, "L1", "R1-")
				writeSyncFile(t, filepath.Join(left, "doc.txt"), "work since")
				mustSync(t, with("next2"))
				conflictOnDoc(t, with("next3"), left, right, "L2 newest", "R2 newest!")
				writeSyncFile(t, filepath.Join(left, "doc.txt"), "work after")

				if _, err := resolveDoc(left, right, path, test.choice); err != nil {
					t.Fatal(err)
				}
				for _, root := range []string{left, right} {
					wantFiles(t, root, "doc.txt", "stable.txt")
					if got := readSyncFile(t, filepath.Join(root, "doc.txt")); got != test.want {
						t.Errorf("doc.txt = %q, want %q", got, test.want)
					}
				}
				// Nothing is gone: every other version is in the trash.
				trash := filepath.Join(filepath.Dir(left), "_syncter-trash", "left")
				var kept []string
				for _, name := range dirEntries(t, trash) {
					kept = append(kept, readSyncFile(t, filepath.Join(trash, name)))
				}
				for _, version := range []string{"L1", "R1-", "L2 newest", "R2 newest!", "work after"} {
					if !slices.Contains(kept, version) {
						t.Errorf("version %q is not in the trash: %q", version, kept)
					}
				}
				mustSync(t, with("next4"))
				wantFiles(t, right, "doc.txt", "stable.txt")
			})
		}
	}
}

func TestResolveConflictKeepBothTrashesOnlyOlderCopies(t *testing.T) {
	left, right, with := conflictPair(t)
	conflictOnDoc(t, with("next1"), left, right, "L1", "R1-")
	conflictOnDoc(t, with("next2"), left, right, "L2", "R2-")
	if _, err := resolveDoc(left, right, "doc.txt..syncter-conflict4", "both"); err != nil {
		t.Fatal(err)
	}
	for _, root := range []string{left, right} {
		for kind, want := range map[string]string{"local": "L2", "remote": "R2-"} {
			files, _ := filepath.Glob(filepath.Join(root, "doc.txt.syncter-kept-"+kind+"-*"))
			if len(files) != 1 || readSyncFile(t, files[0]) != want {
				t.Errorf("kept %s copies in %s = %v, want one with %q", kind, filepath.Base(root), files, want)
			}
		}
	}
	wantNames(t, "trash", trashed(t, filepath.Join(filepath.Dir(left), "_syncter-trash", "left")),
		"doc.txt..syncter-conflict1", "doc.txt..syncter-conflict2")
}

// With a copy removed by hand the numbers no longer say which side the others
// came from, so nothing is guessed and nothing is replaced.
func TestResolveConflictDoesNotGuessTheSide(t *testing.T) {
	left, right, with := conflictPair(t)
	conflictOnDoc(t, with("next1"), left, right, "L1", "R1-")
	for _, root := range []string{left, right} {
		if err := os.Remove(filepath.Join(root, "doc.txt..syncter-conflict1")); err != nil {
			t.Fatal(err)
		}
	}
	for _, choice := range []string{"local", "remote"} {
		if _, err := resolveDoc(left, right, "doc.txt..syncter-conflict2", choice); err == nil || !strings.Contains(err.Error(), "keep both") {
			t.Errorf("%s = %v, want a refusal", choice, err)
		}
	}
	wantFiles(t, left, "doc.txt..syncter-conflict2", "stable.txt")
	if _, err := resolveDoc(left, right, "doc.txt..syncter-conflict2", "both"); err != nil {
		t.Fatal(err)
	}
	files, _ := filepath.Glob(filepath.Join(right, "doc.txt.syncter-kept-*"))
	if len(files) != 1 || readSyncFile(t, files[0]) != "R1-" {
		t.Errorf("kept copies = %v", files)
	}
}

// Without its trash a conflict is not resolved: nothing is deleted for good.
func TestResolveConflictStopsWithoutTheTrash(t *testing.T) {
	left, right, with := conflictPair(t)
	conflictOnDoc(t, with("next1"), left, right, "L1", "R1-")
	trash := filepath.Join(filepath.Dir(right), "blocked")
	writeSyncFile(t, trash, "a file where the trash folder should be")
	_, err := resolveConflict(context.Background(), &syncConflictResolveRequest{
		Source: syncEndpoint{Path: left}, Destination: syncEndpoint{Path: right},
		Path: "doc.txt..syncter-conflict2", Choice: "local", TrashPath: "blocked",
	})
	if err == nil {
		t.Fatal("resolved without a trash folder")
	}
	for _, root := range []string{left, right} {
		for _, name := range []string{"doc.txt..syncter-conflict1", "doc.txt..syncter-conflict2"} {
			if _, err := os.Stat(filepath.Join(root, name)); err != nil {
				t.Errorf("%s: %v", name, err)
			}
		}
	}
}

// An encrypted destination is a remote with nothing after its name.
func TestResolveConflictOnEncryptedDestination(t *testing.T) {
	root, left, _, _, _, newReq := newTwoWayPair(t)
	const remote = "syncter_conflict_crypt"
	cloud := filepath.Join(root, "cloud")
	if out := RcloneRegisterRemote(mustJSON(map[string]any{"remoteName": remote, "config": map[string]string{
		"type": "crypt", "remote": cloud, "password": "some password value",
		"filename_encryption": "off", "directory_name_encryption": "false", "suffix": "none",
	}})); !strings.Contains(out, `"success":true`) {
		t.Fatal(out)
	}
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	with := func(id string) *syncStartRequest {
		req := withTrash(newReq(id))
		req.Destinations = []syncEndpoint{{Remote: remote}}
		req.ConflictResolve, req.ConflictLoser = "none", "num"
		return req
	}
	writeSyncFiles(t, left, "doc.txt", "stable.txt")
	mustSync(t, with("first"))

	other := filepath.Join(root, "other")
	writeSyncFile(t, filepath.Join(other, "doc.txt"), "R1-")
	if err := operations.CopyFile(context.Background(), openSyncFs(t, remote+":"), openSyncFs(t, other), "doc.txt", "doc.txt"); err != nil {
		t.Fatal(err)
	}
	writeSyncFile(t, filepath.Join(left, "doc.txt"), "L1")
	reporter := &syncConflictTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(context.Background(), with("next1"), reporter); err != nil {
		t.Fatal(err)
	}
	if len(reporter.conflicts) != 1 {
		t.Fatalf("conflicts = %+v", reporter.conflicts)
	}
	if _, err := resolveConflict(context.Background(), &syncConflictResolveRequest{
		Source: syncEndpoint{Path: left}, Destination: syncEndpoint{Remote: remote},
		Path: reporter.conflicts[0].Path, Choice: "remote",
	}); err != nil {
		t.Fatal(err)
	}
	if got := readSyncFile(t, filepath.Join(left, "doc.txt")); got != "R1-" {
		t.Errorf("doc.txt = %q, want the remote version", got)
	}
	mustSync(t, with("next2"))
	wantFiles(t, left, "doc.txt", "stable.txt")
}

func openSyncFs(t *testing.T, path string) fs.Fs {
	t.Helper()
	f, err := fs.NewFs(context.Background(), path)
	if err != nil {
		t.Fatal(err)
	}
	return f
}

func TestSplitConflictCopy(t *testing.T) {
	for _, test := range []struct {
		name, suffix, original string
		number                 int
	}{
		{"a/doc.txt..syncter-conflict12", "", "a/doc.txt", 12},
		{"doc.txt.mine3", "mine", "doc.txt", 3},
		{"doc.txt..syncter-conflict1..syncter-conflict2", "", "doc.txt..syncter-conflict1", 2},
		{"doc.txt..syncter-conflict", "", "doc.txt..syncter-conflict", 0},
		{"doc.txt..syncter-conflict-notes.txt", "", "doc.txt..syncter-conflict-notes.txt", 0},
		{"a/..syncter-conflict1", "", "a/..syncter-conflict1", 0},
		{"doc.txt", "", "doc.txt", 0},
	} {
		original, number := SplitConflictCopy(test.name, test.suffix)
		if original != test.original || number != test.number {
			t.Errorf("SplitConflictCopy(%q, %q) = %q, %d; want %q, %d",
				test.name, test.suffix, original, number, test.original, test.number)
		}
	}
}
