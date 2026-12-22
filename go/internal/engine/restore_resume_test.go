//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

// restoreLocation is where the restorer places a path of the snapshot: the
// root separator plus the path, with the Windows drive letter without its
// colon (restic stores "C", not "C:" — archiver/tree.go pathComponents, and
// the restorer joins locations with the OS separator).
func restoreLocation(parts ...string) string {
	joined := filepath.ToSlash(filepath.Join(parts...))
	if len(joined) >= 2 && joined[1] == ':' {
		if letter := joined[0]; (letter >= 'A' && letter <= 'Z') || (letter >= 'a' && letter <= 'z') {
			joined = joined[:1] + joined[2:]
		}
	}
	return filepath.Join(string(filepath.Separator), filepath.FromSlash(strings.TrimLeft(joined, "/")))
}

func TestRestoreResumeSkipsFilesAlreadyWritten(t *testing.T) {
	_, _, source := useTestRepository(t)
	if err := os.WriteFile(filepath.Join(source, "keep.txt"), []byte("already restored"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(source, "other.txt"), []byte("second file"), 0600); err != nil {
		t.Fatal(err)
	}
	ctx := context.Background()
	var backup struct {
		Success bool `json:"success"`
		Data    struct {
			SnapshotID string `json:"snapshot_id"`
		} `json:"data"`
	}
	backupReq, err := json.Marshal(map[string]any{
		"password": "pw",
		"sources":  []string{source},
		"remote":   "",
		"path":     "",
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(RcloneBackupAdvancedContext(ctx, string(backupReq))), &backup); err != nil || !backup.Success {
		t.Fatalf("backup = %+v, err %v", backup, err)
	}

	dest := t.TempDir()
	req := restoreRequest{
		SnapshotID:  backup.Data.SnapshotID,
		Destination: dest,
		Password:    "pw",
		Overwrite:   "if-changed",
	}
	var first struct {
		Success bool
		Code    string
	}
	if err := json.Unmarshal([]byte(runRestore(req)), &first); err != nil || !first.Success {
		t.Fatalf("first restore = %+v, err %v", first, err)
	}
	findRestored := func(name string) string {
		var found string
		_ = filepath.WalkDir(dest, func(path string, d os.DirEntry, err error) error {
			if err == nil && !d.IsDir() && d.Name() == name {
				found = path
			}
			return nil
		})
		return found
	}
	kept := findRestored("keep.txt")
	if kept == "" {
		t.Fatal("keep.txt was not restored")
	}
	before, err := os.Stat(kept)
	if err != nil {
		t.Fatal(err)
	}

	// Pausing/restarting resumes the restore with the rest of the files;
	// files already written are skipped instead of downloaded again.
	other := findRestored("other.txt")
	if other == "" {
		t.Fatal("other.txt was not restored")
	}
	if err := os.Remove(other); err != nil {
		t.Fatal(err)
	}
	var second struct {
		Success bool
		Code    string
	}
	if err := json.Unmarshal([]byte(runRestore(req)), &second); err != nil || !second.Success {
		t.Fatalf("resume restore = %+v, err %v", second, err)
	}
	after, err := os.Stat(kept)
	if err != nil {
		t.Fatal(err)
	}
	if !os.SameFile(before, after) {
		t.Error("keep.txt was rewritten on resume; if-changed must skip files already written")
	}
	data, err := os.ReadFile(kept)
	if err != nil || string(data) != "already restored" {
		t.Errorf("keep.txt = %q, %v", data, err)
	}
	if _, err := os.Stat(other); err != nil {
		t.Errorf("other.txt was not restored on resume: %v", err)
	}
}

func TestRestoreResumeHonorsIncludePaths(t *testing.T) {
	_, _, source := useTestRepository(t)
	for name, content := range map[string]string{
		"keep.txt":  "already restored",
		"other.txt": "second selected file",
		"skip.txt":  "not selected",
	} {
		if err := os.WriteFile(filepath.Join(source, name), []byte(content), 0600); err != nil {
			t.Fatal(err)
		}
	}
	ctx := context.Background()
	var backup struct {
		Success bool `json:"success"`
		Data    struct {
			SnapshotID string `json:"snapshot_id"`
		} `json:"data"`
	}
	backupReq, err := json.Marshal(map[string]any{
		"password": "pw",
		"sources":  []string{source},
		"remote":   "",
		"path":     "",
	})
	if err != nil {
		t.Fatal(err)
	}
	if err := json.Unmarshal([]byte(RcloneBackupAdvancedContext(ctx, string(backupReq))), &backup); err != nil || !backup.Success {
		t.Fatalf("backup = %+v, err %v", backup, err)
	}

	dest := t.TempDir()
	reqJSON, err := json.Marshal(map[string]any{
		"snapshot_id": backup.Data.SnapshotID,
		"destination": dest,
		"password":    "pw",
		"overwrite":   "if-changed",
		"include_paths": []string{
			filepath.Join(source, "keep.txt"),
			filepath.Join(source, "other.txt"),
		},
	})
	if err != nil {
		t.Fatal(err)
	}
	findRestored := func(name string) string {
		var found string
		_ = filepath.WalkDir(dest, func(path string, d os.DirEntry, err error) error {
			if err == nil && !d.IsDir() && d.Name() == name {
				found = path
			}
			return nil
		})
		return found
	}
	var first struct {
		Success bool
		Code    string
	}
	if err := json.Unmarshal([]byte(RcloneRestoreAdvanced(string(reqJSON))), &first); err != nil || !first.Success {
		t.Fatalf("first restore = %+v, err %v", first, err)
	}
	if findRestored("keep.txt") == "" || findRestored("other.txt") == "" {
		t.Fatal("selected files were not restored")
	}
	if findRestored("skip.txt") != "" {
		t.Fatal("an unselected file was restored")
	}
	kept := findRestored("keep.txt")
	before, err := os.Stat(kept)
	if err != nil {
		t.Fatal(err)
	}
	other := findRestored("other.txt")
	if err := os.Remove(other); err != nil {
		t.Fatal(err)
	}

	// Resume keeps the include paths, skips what is already written and does
	// not restore unselected files.
	var second struct {
		Success bool
		Code    string
	}
	if err := json.Unmarshal([]byte(RcloneRestoreAdvanced(string(reqJSON))), &second); err != nil || !second.Success {
		t.Fatalf("resume restore = %+v, err %v", second, err)
	}
	after, err := os.Stat(kept)
	if err != nil {
		t.Fatal(err)
	}
	if !os.SameFile(before, after) {
		t.Error("keep.txt was rewritten on resume")
	}
	if findRestored("other.txt") == "" {
		t.Error("other.txt was not restored on resume")
	}
	if findRestored("skip.txt") != "" {
		t.Error("an unselected file was restored on resume")
	}
}

// A restore cancelled while writing files under "never" keeps its plan, and a
// resumed run completes the files it planned without touching the user's own
// file or an edit made after the cancel.
func TestRestoreCancelUnderNeverKeepsPlanAndResumes(t *testing.T) {
	_, _, source := useTestRepository(t)
	const files = 400
	if err := os.WriteFile(filepath.Join(source, "mine.txt"), []byte("backup mine"), 0o600); err != nil {
		t.Fatal(err)
	}
	for i := 0; i < files; i++ {
		name := fmt.Sprintf("file-%03d.txt", i)
		content := strings.Repeat(fmt.Sprintf("%03d", i), 80)
		if err := os.WriteFile(filepath.Join(source, name), []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	var backup struct {
		Data struct {
			SnapshotID string `json:"snapshot_id"`
		} `json:"data"`
	}
	backupReq, _ := json.Marshal(map[string]any{"password": "pw", "sources": []string{source}})
	if err := json.Unmarshal([]byte(RcloneBackupAdvancedContext(context.Background(), string(backupReq))), &backup); err != nil || backup.Data.SnapshotID == "" {
		t.Fatalf("backup = %+v, err %v", backup, err)
	}

	dest := t.TempDir()
	restored := filepath.Join(dest, restoreLocation(source))
	if err := os.MkdirAll(restored, 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(restored, "mine.txt"), []byte("mine"), 0o600); err != nil {
		t.Fatal(err)
	}
	plan := filepath.Join(t.TempDir(), "restores", "cancel.json")
	req := restoreRequest{
		SnapshotID: backup.Data.SnapshotID, Destination: dest, Password: "pw",
		Overwrite: "never", ResumeFile: plan,
	}
	type result struct {
		Success bool
		Code    string
	}
	done := make(chan result, 1)
	go func() {
		out := runRestore(req)
		var decoded result
		if err := json.Unmarshal([]byte(out), &decoded); err != nil {
			t.Errorf("decode cancel result %q: %v", out, err)
		}
		done <- decoded
	}()

	// Wait until the plan is on disk and content writing has started; the
	// remaining files make the cancel land mid-restore.
	first := filepath.Join(restored, "file-000.txt")
	deadline := time.Now().Add(10 * time.Second)
	for {
		_, planErr := os.Stat(plan)
		_, fileErr := os.Stat(first)
		if planErr == nil && fileErr == nil {
			break
		}
		if time.Now().After(deadline) {
			t.Fatal("restore did not start writing")
		}
		time.Sleep(time.Millisecond)
	}
	cancelOK, cancelCode := decodeCode(t, CancelOperation("restore"))
	got := <-done
	if !cancelOK {
		t.Fatalf("cancel = %v %q, restore = %+v; the restore finished before the cancel landed", cancelOK, cancelCode, got)
	}
	if got.Success || got.Code != "CANCELLED" {
		t.Fatalf("cancelled restore = %+v, want CANCELLED", got)
	}
	var left restorePlan
	data, err := os.ReadFile(plan)
	if err != nil {
		t.Fatalf("plan after cancel: %v", err)
	}
	if err := json.Unmarshal(data, &left); err != nil {
		t.Fatal(err)
	}
	if !left.Stopped || len(left.Files) != files {
		t.Fatalf("plan after cancel: stopped=%v files=%d, want stopped with %d", left.Stopped, len(left.Files), files)
	}
	if _, ok := left.Files[restoreLocation(filepath.Join(source, "mine.txt"))]; ok {
		t.Error("the skipped user file was planned")
	}

	// An edit made while stopped belongs to the user under "never".
	if err := os.WriteFile(first, []byte("edited while paused"), 0o600); err != nil {
		t.Fatal(err)
	}
	if ok, code := decodeCode(t, runRestore(req)); !ok {
		t.Fatalf("resume failed: %s", code)
	}
	if _, err := os.Stat(plan); !os.IsNotExist(err) {
		t.Errorf("plan must be removed after a finished restore: %v", err)
	}
	if got, err := os.ReadFile(filepath.Join(restored, "mine.txt")); err != nil || string(got) != "mine" {
		t.Errorf("mine.txt = %q, %v; want user's file", got, err)
	}
	if got, err := os.ReadFile(first); err != nil || string(got) != "edited while paused" {
		t.Errorf("file-000.txt = %q, %v; want user's edit", got, err)
	}
	for i := 1; i < files; i++ {
		name := fmt.Sprintf("file-%03d.txt", i)
		want := strings.Repeat(fmt.Sprintf("%03d", i), 80)
		got, err := os.ReadFile(filepath.Join(restored, name))
		if err != nil || string(got) != want {
			t.Fatalf("%s not completed on resume: err=%v len=%d want=%d", name, err, len(got), len(want))
		}
	}
}

func TestUnlockRegistersUnderUnlockKind(t *testing.T) {
	_, finish := operation("unlock")
	failed := encodeResponse(false, nil, "context canceled", "INTERRUPTED")
	if ok, code := decodeCode(t, CancelOperation("unlock")); !ok {
		t.Fatalf("cancelling unlock returned %v %q", ok, code)
	}
	if ok, code := decodeCode(t, finish(failed)); ok || code != "CANCELLED" {
		t.Fatalf("cancelled unlock returned %v %q, want CANCELLED", ok, code)
	}
}

// A restore stopped halfway leaves partial files. Resuming under "never" or
// "if-newer" must complete those without touching what the user already had or
// edited in the meantime.
func TestRestoreResumeKeepsOverwritePolicy(t *testing.T) {
	for _, policy := range []string{"never", "if-newer"} {
		t.Run(policy, func(t *testing.T) {
			_, _, source := useTestRepository(t)
			names := []string{"mine.txt", "half.txt", "edited.txt", "missing.txt"}
			for _, name := range names {
				if err := os.WriteFile(filepath.Join(source, name), []byte("backup of "+name), 0o600); err != nil {
					t.Fatal(err)
				}
			}
			var backup struct {
				Data struct {
					SnapshotID string `json:"snapshot_id"`
				} `json:"data"`
			}
			backupReq, _ := json.Marshal(map[string]any{"password": "pw", "sources": []string{source}})
			if err := json.Unmarshal([]byte(RcloneBackupAdvancedContext(context.Background(), string(backupReq))), &backup); err != nil || backup.Data.SnapshotID == "" {
				t.Fatalf("backup = %+v, err %v", backup, err)
			}

			dest := t.TempDir()
			restored := filepath.Join(dest, restoreLocation(source))
			write := func(name, content string) {
				t.Helper()
				if err := os.MkdirAll(restored, 0o700); err != nil {
					t.Fatal(err)
				}
				if err := os.WriteFile(filepath.Join(restored, name), []byte(content), 0o600); err != nil {
					t.Fatal(err)
				}
			}
			write("mine.txt", "already there")
			write("half.txt", "back")
			write("edited.txt", "backup of edited.txt")

			// What a run stopped halfway leaves: "mine.txt" was skipped, the
			// other three were planned and "missing.txt" was not reached.
			plan := filepath.Join(t.TempDir(), "restores", "r1.json")
			left := restorePlan{Stopped: true, Files: map[string]fileStamp{}}
			for _, name := range names[1:] {
				left.Files[restoreLocation(filepath.Join(source, name))] = stampOf(filepath.Join(restored, name))
			}
			if err := left.save(plan); err != nil {
				t.Fatal(err)
			}
			write("edited.txt", "edited while paused")
			req := restoreRequest{
				SnapshotID: backup.Data.SnapshotID, Destination: dest, Password: "pw",
				Overwrite: policy, ResumeFile: plan,
			}

			// Without a saved plan nothing may be written: the next resume
			// could not tell partial files apart.
			if err := os.Mkdir(plan+".tmp", 0o700); err != nil {
				t.Fatal(err)
			}
			if ok, _ := decodeCode(t, runRestore(req)); ok {
				t.Error("a restore that cannot save its plan must fail")
			}
			if _, err := os.Stat(filepath.Join(restored, "missing.txt")); !os.IsNotExist(err) {
				t.Errorf("files were written before the plan was saved: %v", err)
			}
			if err := os.Remove(plan + ".tmp"); err != nil {
				t.Fatal(err)
			}

			ok, code := decodeCode(t, runRestore(req))
			if !ok {
				t.Fatalf("resume failed: %s", code)
			}
			for name, want := range map[string]string{
				"mine.txt":    "already there",
				"half.txt":    "backup of half.txt",
				"edited.txt":  "edited while paused",
				"missing.txt": "backup of missing.txt",
			} {
				if got, err := os.ReadFile(filepath.Join(restored, name)); err != nil || string(got) != want {
					t.Errorf("%s = %q, %v; want %q", name, got, err, want)
				}
			}
			if _, err := os.Stat(plan); !os.IsNotExist(err) {
				t.Errorf("the plan must be removed after a finished restore: %v", err)
			}
		})
	}
}

// The plan is on disk before the first write and is stamped when the restore
// stops, so it survives both a crash and a pause.
func TestRestorePlanLifecycle(t *testing.T) {
	dest := t.TempDir()
	file := filepath.Join(t.TempDir(), "plan.json")
	load := func() (p restorePlan) {
		t.Helper()
		data, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		if err := json.Unmarshal(data, &p); err != nil {
			t.Fatal(err)
		}
		return p
	}

	var first client_adapter.RestoreOptions
	finish, err := trackRestorePlan(&first, file, dest)
	if err != nil {
		t.Fatal(err)
	}
	if first.Resumed("/a") {
		t.Error("a first run has nothing to resume")
	}
	if err := first.Planned([]string{"/a"}); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dest, "a"), []byte("half"), 0o600); err != nil {
		t.Fatal(err)
	}
	if load().Stopped {
		t.Error("the plan must not claim to know how files were left yet")
	}

	// Crash: only the name is known, and that is enough to complete it.
	var crashed client_adapter.RestoreOptions
	if _, err := trackRestorePlan(&crashed, file, dest); err != nil || !crashed.Resumed("/a") || crashed.Resumed("/b") {
		t.Errorf("after a crash only planned files resume, err %v", err)
	}

	if err := finish(restoreOutcome{}, context.Canceled); err != nil {
		t.Fatal(err)
	}
	if p := load(); !p.Stopped || p.Files["/a"].Size != 4 {
		t.Errorf("stopped plan = %+v", p)
	}

	// Stopping a resumed run before it plans keeps the earlier stamps, so an
	// edit made in between is still recognised as the user's.
	if err := os.WriteFile(filepath.Join(dest, "a"), []byte("edited"), 0o600); err != nil {
		t.Fatal(err)
	}
	var second client_adapter.RestoreOptions
	finish, err = trackRestorePlan(&second, file, dest)
	if err != nil {
		t.Fatal(err)
	}
	if err := finish(restoreOutcome{}, context.Canceled); err != nil {
		t.Fatal(err)
	}
	if second.Resumed("/a") || load().Files["/a"].Size != 4 {
		t.Error("an edited file must not be taken for a partial copy")
	}
	if runtime.GOOS != "windows" {
		info, err := os.Stat(file)
		if err != nil {
			t.Fatal(err)
		}
		if perm := info.Mode().Perm(); perm&0o077 != 0 {
			t.Errorf("plan file mode = %o, want 0600", perm)
		}
	}
}

// A failed save in Planned must not replace the plan the previous run left,
// and a relative destination must stamp the paths the restorer writes.
func TestRestorePlanFailedSaveAndRelativeDestination(t *testing.T) {
	dest := t.TempDir()
	file := filepath.Join(t.TempDir(), "plan.json")
	var first client_adapter.RestoreOptions
	finish, err := trackRestorePlan(&first, file, dest)
	if err != nil {
		t.Fatal(err)
	}
	if err := first.Planned([]string{"/a"}); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dest, "a"), []byte("half"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := finish(restoreOutcome{}, context.Canceled); err != nil {
		t.Fatal(err)
	}

	var blocked client_adapter.RestoreOptions
	finishBlocked, err := trackRestorePlan(&blocked, file, dest)
	if err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(file+".tmp", 0o700); err != nil {
		t.Fatal(err)
	}
	plannedErr := blocked.Planned([]string{"/a"})
	if plannedErr == nil {
		t.Fatal("Planned succeeded although saving failed")
	}
	if err := finishBlocked(restoreOutcome{}, plannedErr); err != nil {
		t.Fatal(err)
	}
	data, err := os.ReadFile(file)
	if err != nil {
		t.Fatal(err)
	}
	var kept restorePlan
	if err := json.Unmarshal(data, &kept); err != nil {
		t.Fatal(err)
	}
	if !kept.Stopped || kept.Files["/a"].Size != 4 {
		t.Fatalf("previous plan after failed Planned = %+v", kept)
	}
	if err := os.Remove(file + ".tmp"); err != nil {
		t.Fatal(err)
	}

	// A relative destination is resolved the same way RestoreTo resolves it.
	work := t.TempDir()
	t.Chdir(work)
	planRel := filepath.Join(t.TempDir(), "relative.json")
	var rel client_adapter.RestoreOptions
	finish, err = trackRestorePlan(&rel, planRel, "rel")
	if err != nil {
		t.Fatal(err)
	}
	if err := rel.Planned([]string{"/a"}); err != nil {
		t.Fatal(err)
	}
	if err := os.MkdirAll("rel", 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join("rel", "a"), []byte("half"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := finish(restoreOutcome{}, context.Canceled); err != nil {
		t.Fatal(err)
	}
	var again client_adapter.RestoreOptions
	if _, err := trackRestorePlan(&again, planRel, "rel"); err != nil {
		t.Fatal(err)
	}
	if !again.Resumed("/a") {
		t.Error("relative destination stamp does not match on resume")
	}
}
