package transfers

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// backupFixture is a queue that knows one backup. Its staged item is the file
// or folder that write makes at the path it is given.
type backupFixture struct {
	*storageFixture
	root   string // the staging folder for storages
	item   string // the Location ID of a backup item named "notes.txt"
	staged []Staging
	write  func(at string) error
}

func newBackupFixture(t *testing.T) *backupFixture {
	t.Helper()
	b := &backupFixture{storageFixture: newStorageFixture(t), root: filepath.Join(t.TempDir(), "restore")}
	b.src.repos = []locations.Repository{{Remote: "local", Path: "/nowhere/repo"}}
	b.item = locations.ID{Kind: locations.KindSnap, Head: locations.RepositoryToken("local", "/nowhere/repo"),
		Snapshot: strings.Repeat("a", 64), Rel: "docs/notes.txt"}.Format()
	b.write = func(at string) error { return os.WriteFile(at, []byte("from the backup"), 0o644) }
	b.m.SetHooks(Hooks{
		StageRoot: func() string { return b.root },
		Stage: func(_ context.Context, _ store.TransferJob, _ locations.Resolved, s Staging) (string, error) {
			b.staged = append(b.staged, s)
			at := filepath.Join(s.Dir, "docs", "notes.txt")
			if err := os.MkdirAll(filepath.Dir(at), 0o755); err != nil {
				return "", err
			}
			return at, b.write(at)
		},
	})
	return b
}

func (b *backupFixture) restore(dest, replace string) string {
	b.t.Helper()
	j, err := b.m.AddRestore(context.Background(), Restore{Item: b.item, Dest: dest, Replace: replace})
	if err != nil {
		b.t.Fatal(err)
	}
	return j.ID
}

func assertEmptyFolder(t *testing.T, dir string) {
	t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil && !os.IsNotExist(err) {
		t.Fatal(err)
	}
	for _, e := range entries {
		t.Errorf("%s is left in the staging folder", e.Name())
	}
}

func (b *backupFixture) assertNames(dir string, want ...string) {
	b.t.Helper()
	entries, err := os.ReadDir(dir)
	if err != nil {
		b.t.Fatal(err)
	}
	var got []string
	for _, e := range entries {
		got = append(got, e.Name())
	}
	if strings.Join(got, ",") != strings.Join(want, ",") {
		b.t.Fatalf("the folder holds %q, want %q", got, want)
	}
}

// Copy on a backup item gives the backup's content, never a file of this
// device that has the same path. A move is refused.
func TestCopyOutOfBackupRestores(t *testing.T) {
	b := newBackupFixture(t)
	t.Chdir(t.TempDir())
	writeFile(t, filepath.Join("docs", "notes.txt"), "today's text")
	job, err := b.m.Add(context.Background(), "copy", b.item, "local:b")
	if err != nil {
		t.Fatal(err)
	}
	if job.Kind != KindRestore {
		t.Fatalf("the job is a %s", job.Kind)
	}
	b.waitState(job.ID, StateDone)
	if got := readFile(t, filepath.Join(b.b, "notes.txt")); got != "from the backup" {
		t.Fatalf("the copy holds %q", got)
	}
	for _, kind := range []string{"move", "upload", "download"} {
		if _, err := b.m.Add(context.Background(), kind, b.item, "local:b"); codeOf(err) != "INVALID_INPUT" {
			t.Errorf("%s of a backup item: %v", kind, err)
		}
	}
}

// A restore to this device stages inside the folder it goes into, so it needs
// no room on another disk, and leaves nothing but the item.
func TestRestoreHereStagesInTheTargetFolder(t *testing.T) {
	b := newBackupFixture(t)
	id := b.restore("local:b", "")
	b.waitState(id, StateDone)
	if got := filepath.Dir(b.staged[0].Dir); got != b.b {
		t.Fatalf("staged in %s", got)
	}
	b.assertNames(b.b, "notes.txt")
}

// Replace takes the current item away only when the restored one is complete.
func TestRestoreReplaceKeepsTheCurrentItemUntilTheEnd(t *testing.T) {
	b := newBackupFixture(t)
	current := filepath.Join(b.b, "notes.txt")
	writeFile(t, current, "today's text")
	var trashed []string
	defer swapTrash(func(p string) error { trashed = append(trashed, p); return os.Remove(p) })()

	good := b.write
	b.write = func(string) error {
		return &locations.Error{Code: "REPO_ERROR", Message: "the backup could not be read"}
	}
	id := b.restore("local:b", "local:b/notes.txt")
	b.waitState(id, StateFailed)
	if got := readFile(t, current); got != "today's text" || len(trashed) != 0 {
		t.Fatalf("a restore that failed changed the current file: %q, %d in the Trash", got, len(trashed))
	}
	b.assertNames(b.b, "notes.txt")

	b.write = good
	if err := b.m.Retry(id); err != nil {
		t.Fatal(err)
	}
	b.waitState(id, StateDone)
	if got := readFile(t, current); got != "from the backup" || len(trashed) != 1 {
		t.Fatalf("after the retry: %q, %d in the Trash", got, len(trashed))
	}
}

func TestRestoreReplaceNeedsAnItemOfThatFolder(t *testing.T) {
	b := newBackupFixture(t)
	writeFile(t, filepath.Join(b.a, "notes.txt"), "elsewhere")
	writeFile(t, filepath.Join(b.b, "other.txt"), "other")
	for _, current := range []string{"local:a/notes.txt", "local:b/other.txt"} {
		_, err := b.m.AddRestore(context.Background(), Restore{Item: b.item, Dest: "local:b", Replace: current})
		if codeOf(err) != "INVALID_INPUT" {
			t.Errorf("replace %s: %v", current, err)
		}
	}
}

// On a storage a replaced file is overwritten, and a replaced folder goes once
// the restored one is on this device.
func TestRestoreReplaceOnStorage(t *testing.T) {
	b := newBackupFixture(t)
	writeFile(t, filepath.Join(b.a, "notes.txt"), "old")
	id := b.add("copy", "local:a/notes.txt", b.storage)
	b.waitState(id, StateDone)
	b.waitState(b.restore(b.storage, b.storage+"/notes.txt"), StateDone)
	if body, err := locations.ReadFile(context.Background(), b.resolve("notes.txt"), 0); err != nil || string(body) != "from the backup" {
		t.Fatalf("the storage holds %q (%v)", body, err)
	}

	b.write = func(at string) error {
		if err := os.Mkdir(at, 0o755); err != nil {
			return err
		}
		return os.WriteFile(filepath.Join(at, "new"), []byte("new"), 0o644)
	}
	b.waitState(b.restore(b.storage, b.storage+"/notes.txt"), StateDone)
	b.assertStored("notes.txt/new")
	assertEmptyFolder(t, b.root)
}

// The decrypted copy of a restore goes when the job is cancelled or cleared,
// and at the next start when nothing needs it.
func TestRestoreLeavesNoStagedCopy(t *testing.T) {
	b := newBackupFixture(t)
	writeFile(t, filepath.Join(b.a, "notes.txt"), "there already")
	b.waitState(b.add("copy", "local:a/notes.txt", b.storage), StateDone)

	id := b.restore(b.storage, "")
	b.waitState(id, StateNeedsAnswer)
	if err := b.m.Cancel(id); err != nil {
		t.Fatal(err)
	}
	b.waitState(id, StateCancelled)
	assertEmptyFolder(t, b.root)

	// Failed, then cleared. The staged copy stays until then, for Retry.
	id = b.restore(b.storage, "")
	b.waitState(id, StateNeedsAnswer)
	fails := func() {
		if err := b.m.update(id, func(j *store.TransferJob) { j.State = StateFailed }); err != nil {
			t.Fatal(err)
		}
	}
	fails()
	if _, err := os.Stat(filepath.Join(b.root, "job-"+id, "docs", "notes.txt")); err != nil {
		t.Fatalf("the staged copy of a failed job: %v", err)
	}
	if _, err := b.m.ClearFinished(); err != nil {
		t.Fatal(err)
	}
	assertEmptyFolder(t, b.root)

	// Failed a while ago, and a folder that no job knows.
	id = b.restore(b.storage, "")
	b.waitState(id, StateNeedsAnswer)
	fails()
	writeFile(t, filepath.Join(b.root, "job-unknown", "secret.txt"), "decrypted")
	b.m.Stop()
	b.m.now = func() time.Time { return time.Now().Add(25 * time.Hour) }
	if err := b.m.Start(); err != nil {
		t.Fatal(err)
	}
	deadline := time.Now().Add(5 * time.Second)
	for {
		entries, _ := os.ReadDir(b.root)
		if len(entries) == 0 {
			break
		}
		if time.Now().After(deadline) {
			t.Fatalf("%d staged copies are left after the start", len(entries))
		}
		time.Sleep(5 * time.Millisecond)
	}
	// Retry stages the item again under the name it had.
	if err := b.m.Retry(id); err != nil {
		t.Fatal(err)
	}
	b.waitState(id, StateNeedsAnswer)
	if last := b.staged[len(b.staged)-1]; last.Name != "notes.txt" {
		t.Fatalf("staged again as %q", last.Name)
	}
}

// A backup may hold a repository. Restoring it leaves nothing out.
func TestRestoreFolderThatHoldsARepository(t *testing.T) {
	b := newBackupFixture(t)
	b.write = func(at string) error {
		writeFile(t, filepath.Join(at, "repo", "config"), "c")
		writeFile(t, filepath.Join(at, "repo", "keys", "k"), "k")
		return nil
	}
	id := b.restore(b.storage, "")
	j := b.waitState(id, StateDone)
	b.assertStored("notes.txt/repo/config")
	if SkippedOwnFolders(j) != 0 {
		t.Fatal("the job left a folder out")
	}
}

// A check runs the tests of a restore and queues nothing.
func TestRestoreCheckOnly(t *testing.T) {
	b := newBackupFixture(t)
	answer := error(nil)
	b.m.hooks.CheckRestore = func(context.Context, locations.Resolved, locations.Resolved) error { return answer }
	req := Restore{Item: b.item, Dest: "local:b", CheckOnly: true}
	if _, err := b.m.AddRestore(context.Background(), req); err != nil {
		t.Fatal(err)
	}
	answer = fail("NOT_ENOUGH_SPACE", "no room")
	if _, err := b.m.AddRestore(context.Background(), req); codeOf(err) != "NOT_ENOUGH_SPACE" {
		t.Fatalf("check: %v", err)
	}
	if jobs, _ := b.m.List(); len(jobs) != 0 {
		t.Fatalf("a check queued %d jobs", len(jobs))
	}
}

// A restore that could not read every file brings the rest and does not end as
// done, also when it stopped at a clash in between.
func TestIncompleteRestoreIsNotDone(t *testing.T) {
	b := newBackupFixture(t)
	stage := b.m.hooks.Stage
	b.m.hooks.Stage = func(ctx context.Context, j store.TransferJob, dst locations.Resolved, s Staging) (string, error) {
		at, err := stage(ctx, j, dst, s)
		if err != nil {
			return "", err
		}
		return at, &locations.Error{Code: "INCOMPLETE_RESTORE", Message: "2 files could not be restored"}
	}
	ended := func(id, message string) {
		t.Helper()
		b.waitState(id, StateFailed)
		if j := b.job(id); j.ErrorCode != "INCOMPLETE_RESTORE" || j.ErrorMessage != message {
			t.Fatalf("the job ended with %s: %s", j.ErrorCode, j.ErrorMessage)
		}
	}

	ended(b.restore("local:b", ""), "2 files could not be restored; the rest is there")
	at := filepath.Join(b.b, "notes.txt")
	if got := readFile(t, at); got != "from the backup" {
		t.Fatalf("what could be read is not there: %q", got)
	}

	// The name is taken: the job asks first.
	writeFile(t, at, "today's text")
	id := b.restore("local:b", "")
	b.waitState(id, StateNeedsAnswer)
	if err := b.m.Answer(id, "keep", false, ""); err != nil {
		t.Fatal(err)
	}
	ended(id, "2 files could not be restored; the rest is there")

	// It never takes the place of a good item.
	ended(b.restore("local:b", "local:b/notes.txt"), "2 files could not be restored; the current item stays as it is")
	if got := readFile(t, at); got != "today's text" {
		t.Fatalf("the current item holds %q", got)
	}
	b.assertNames(b.b, "notes (2).txt", "notes.txt")
}
