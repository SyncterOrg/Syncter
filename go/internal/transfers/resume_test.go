package transfers

import (
	"context"
	"net"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/object"
)

// A job that finds its connection or folder closed after a restart waits, and
// goes on when they open.
func TestJobWaitsUntilItsPlacesAreOpen(t *testing.T) {
	s := newStorageFixture(t)
	writeFile(t, filepath.Join(s.a, "one.txt"), "one")
	s.m.Stop()
	jobs, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, "one.txt")}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	id := jobs[0].ID

	vaultOpen, folderOpen := false, false
	s.m.hooks.Resolve = func(raw string) (locations.Resolved, error) {
		if !vaultOpen && strings.HasPrefix(raw, "conn:") {
			return locations.Resolved{}, ErrNotReady
		}
		return locations.Resolve(raw, s.src)
	}
	s.m.hooks.Closed = func(p string) bool { return !folderOpen && locations.WithinLocal(p, s.a) }
	start := func() {
		t.Helper()
		if err := s.m.Start(); err != nil {
			t.Fatal(err)
		}
	}
	waits := func(what string) {
		t.Helper()
		for deadline := time.Now().Add(5 * time.Second); !s.m.Waiting(id); time.Sleep(time.Millisecond) {
			if time.Now().After(deadline) {
				t.Fatalf("%s: the job is %+v", what, s.job(id))
			}
		}
		s.waitState(id, StateQueued)
	}
	start()
	waits("folder and vault closed")
	s.m.mu.Lock()
	folderOpen = true
	s.m.mu.Unlock()
	start()
	waits("vault closed")
	s.m.mu.Lock()
	vaultOpen = true
	s.m.mu.Unlock()
	start()
	s.waitState(id, StateDone)
	s.assertStored("one.txt")
}

// A login that is gone for good fails the job.
func TestJobFailsWhenItsConnectionIsGone(t *testing.T) {
	s := newStorageFixture(t)
	s.m.Stop()
	writeFile(t, filepath.Join(s.a, "one.txt"), "one")
	jobs, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, "one.txt")}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	s.src.remotes = nil
	if err := s.m.Start(); err != nil {
		t.Fatal(err)
	}
	if j := s.waitState(jobs[0].ID, StateFailed); j.ErrorCode != "UNKNOWN_LOCATION" {
		t.Fatalf("error code %q", j.ErrorCode)
	}
}

// A pause that was asked for while a file is copied holds over a restart.
func TestPauseDuringAFileHoldsOverRestart(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "d", "1"), "1")
	writeFile(t, filepath.Join(f.a, "d", "2"), "2")
	reached := make(chan struct{})
	beforeStep = func(ctx context.Context, id string) {
		beforeStep = func(context.Context, string) {}
		close(reached)
		<-ctx.Done()
	}
	t.Cleanup(func() { beforeStep = func(context.Context, string) {} })
	id := f.add("copy", "local:a/d", "local:b")
	<-reached
	if err := f.m.Pause(id); err != nil {
		t.Fatal(err)
	}
	f.m.Stop()
	if err := f.m.Start(); err != nil {
		t.Fatal(err)
	}
	time.Sleep(50 * time.Millisecond)
	if got := f.job(id).State; got != StatePaused {
		t.Fatalf("after the restart the job is %s", got)
	}
}

// Pause all reaches the copies behind a job that cannot be paused.
func TestPauseAllPassesHookJobs(t *testing.T) {
	f := newFixture(t)
	f.m.SetHooks(Hooks{Pin: func(ctx context.Context, _ store.TransferJob) error { <-ctx.Done(); return ctx.Err() }})
	pin, err := f.m.AddPin("local:a/x", "p1")
	if err != nil {
		t.Fatal(err)
	}
	writeFile(t, filepath.Join(f.a, "one"), "1")
	reached, goOn := make(chan struct{}), make(chan struct{})
	restore := holdAt(t, func(n int) bool { return n == 1 }, func(string) { close(reached); <-goOn })
	defer restore()
	id := f.add("copy", "local:a/one", "local:b")
	<-reached
	if err := f.m.PauseAll(); err != nil {
		t.Fatalf("pause all: %v", err)
	}
	close(goOn)
	f.waitState(id, StatePaused)
	if got := f.job(pin.ID).State; got != StateRunning {
		t.Fatalf("the pin is %s", got)
	}
}

// The answer to one clash does not decide another one.
func TestAnswerIsNotUsedForAnotherFile(t *testing.T) {
	f := newFixture(t)
	defer swapTrash(os.RemoveAll)()
	for _, n := range []string{"1.txt", "2.txt"} {
		writeFile(t, filepath.Join(f.a, "d", n), "new "+n)
		writeFile(t, filepath.Join(f.b, "d", n), "old "+n)
	}
	id := f.add("copy", "local:a/d", "local:b")
	first := f.waitState(id, StateNeedsAnswer).Clash.Target
	os.Remove(filepath.Join(f.b, "d", "1.txt")) // the person removes the file in the way
	if err := f.m.Answer(id, "replace", false, first); err != nil {
		t.Fatal(err)
	}
	j := f.waitState(id, StateNeedsAnswer)
	for deadline := time.Now().Add(5 * time.Second); (j.Clash == nil || j.Clash.Name != "2.txt") && time.Now().Before(deadline); {
		j = f.job(id)
	}
	if got := readFile(t, filepath.Join(f.b, "d", "2.txt")); got != "old 2.txt" {
		t.Fatalf("2.txt was replaced without a question: %q", got)
	}
	// A late answer to the first question does not count for the second.
	if err := f.m.Answer(id, "replace", false, first); codeOf(err) != "JOB_STATE" {
		t.Fatalf("late answer: %v", err)
	}
	if err := f.m.Answer(id, "skip", false, j.Clash.Target); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
}

// One item that cannot be copied is left out and counted; the rest is copied.
func TestCopyLeavesOutWhatCannotBeRead(t *testing.T) {
	if runtime.GOOS == "windows" || os.Getuid() == 0 {
		t.Skip("file rights do not stop this user")
	}
	f := newFixture(t)
	for _, n := range []string{"a", "closed", "gone", "sub/x", "z"} {
		writeFile(t, filepath.Join(f.a, "d", n), n)
	}
	closed, sub := filepath.Join(f.a, "d", "closed"), filepath.Join(f.a, "d", "sub")
	os.Chmod(closed, 0)
	os.Chmod(sub, 0)
	defer os.Chmod(sub, 0o700)
	t.Chdir(filepath.Join(f.a, "d")) // a socket's path must be short
	socket, err := net.Listen("unix", "socket")
	if err != nil {
		t.Fatal(err)
	}
	defer socket.Close()
	restore := holdAt(t, func(n int) bool { return n == 1 }, func(string) { os.Remove(filepath.Join(f.a, "d", "gone")) })
	defer restore()
	id := f.add("copy", "local:a/d", "local:b")
	j := f.waitState(id, StateDone)
	if got := SkippedItems(j); got != 4 {
		t.Fatalf("%d items left out, want closed, gone, sub and socket", got)
	}
	for _, n := range []string{"a", "z"} {
		readFile(t, filepath.Join(f.b, "d", n))
	}
	// A move leaves such items where they are.
	restore()
	os.Mkdir(filepath.Join(f.b, "moved"), 0o755)
	j = f.waitState(f.add("move", "local:a/d", "local:b/moved"), StateDone)
	if got := SkippedItems(j); got != 2 {
		t.Fatalf("%d items left out of the move, want sub and socket", got)
	}
	os.Chmod(sub, 0o700)
	readFile(t, filepath.Join(sub, "x"))
}

// Replace on this device takes the old file away only when the new one is there.
func TestReplaceKeepsTheOldFileWhenTheCopyFails(t *testing.T) {
	f := newFixture(t)
	trashed := 0
	defer swapTrash(func(p string) error { trashed++; return os.RemoveAll(p) })()
	writeFile(t, filepath.Join(f.a, "d", "x"), "new")
	writeFile(t, filepath.Join(f.b, "d", "x"), "old")
	id := f.add("copy", "local:a/d", "local:b")
	f.waitState(id, StateNeedsAnswer)
	os.Remove(filepath.Join(f.a, "d", "x"))
	restore := holdAt(t, func(int) bool { return true }, func(string) {})
	defer restore()
	writeFile(t, filepath.Join(f.a, "d", "x"), "new")
	beforeStep = func(context.Context, string) { os.Chmod(filepath.Join(f.a, "d", "x"), 0) }
	if err := f.m.Answer(id, "replace", false, ""); err != nil {
		t.Fatal(err)
	}
	f.waitState(id, StateDone)
	if got := readFile(t, filepath.Join(f.b, "d", "x")); got != "old" || trashed != 0 {
		t.Fatalf("the old file is %q, %d in the Trash", got, trashed)
	}
	entries, _ := os.ReadDir(filepath.Join(f.b, "d"))
	if len(entries) != 1 {
		t.Fatalf("%d entries are left in the target", len(entries))
	}
}

// The list counts the bytes of the file that is copied now.
func TestListCountsTheRunningFile(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "big"), strings.Repeat("x", 1000))
	reached, goOn := make(chan string), make(chan struct{})
	restore := holdAt(t, func(int) bool { return true }, func(id string) { reached <- id; <-goOn })
	defer restore()
	f.add("copy", "local:a/big", "local:b")
	id := <-reached
	f.m.mu.Lock()
	f.m.active[id].stats.Bytes(400)
	f.m.mu.Unlock()
	if got := f.job(id).BytesDone; got != 400 {
		t.Fatalf("the list says %d bytes", got)
	}
	close(goOn)
	if got := f.waitState(id, StateDone).BytesDone; got != 1000 {
		t.Fatalf("the finished job says %d bytes", got)
	}
}

func (s *storageFixture) put(names ...string) {
	s.t.Helper()
	ctx := context.Background()
	remote, err := fs.NewFs(ctx, storageRemote+":")
	if err != nil {
		s.t.Fatal(err)
	}
	for _, name := range names {
		body := "stored " + name
		info := object.NewStaticObjectInfo(name, time.Now(), int64(len(body)), true, nil, nil)
		if _, err := remote.Put(ctx, strings.NewReader(body), info); err != nil {
			s.t.Fatal(err)
		}
	}
}

// A copied folder never mixes with a backup repository of the same name, at
// the top or further down.
func TestCopyDoesNotMergeIntoARepository(t *testing.T) {
	s := newStorageFixture(t)
	repo := []string{"config", "keys/k1", "data/00/d1"}
	for _, n := range repo {
		s.put("backup/"+n, "docs/backup/"+n)
	}
	for _, d := range []string{"backup", "docs/backup"} {
		writeFile(t, filepath.Join(s.a, d, "config"), "a normal file")
	}
	if _, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, "backup")}, s.storage); codeOf(err) != "REPOSITORY_WRITE_BLOCKED" {
		t.Fatalf("copy onto a repository: %v", err)
	}
	jobs, err := s.m.AddPicked(context.Background(), []string{filepath.Join(s.a, "docs")}, s.storage)
	if err != nil {
		t.Fatal(err)
	}
	if j := s.waitState(jobs[0].ID, StateFailed); j.ErrorCode != "REPOSITORY_WRITE_BLOCKED" {
		t.Fatalf("copy with a repository inside: %s", j.ErrorCode)
	}
	for _, d := range []string{"backup", "docs/backup"} {
		body, err := locations.ReadFile(context.Background(), s.resolve(d+"/config"), 0)
		if err != nil || string(body) != "stored "+d+"/config" {
			t.Fatalf("the repository's config is now %q (%v)", body, err)
		}
	}
}

// Every lookup in one target folder is answered from one listing.
func TestTargetFolderIsListedOnce(t *testing.T) {
	s := newStorageFixture(t)
	s.put("d/1", "d/sub/x")
	ctx := context.Background()
	v := newTargetView(s.src)
	if ok, err := v.has(ctx, s.resolve("d/1")); err != nil || !ok {
		t.Fatal(ok, err)
	}
	emptyStorage(t, storageRemote) // a second listing would find nothing
	for name, want := range map[string]bool{"d/1": true, "d/2": false, "d/sub": true, "d/none/x": false} {
		if ok, err := v.has(ctx, s.resolve(name)); err != nil || ok != want {
			t.Errorf("%s: %v %v", name, ok, err)
		}
	}
	v.add(s.resolve("d/2"), false)
	if ok, _ := v.has(ctx, s.resolve("d/2")); !ok {
		t.Error("a file the job made is not known")
	}
	v.anyCase = true
	if ok, _ := v.has(ctx, s.resolve("d/SUB")); !ok {
		t.Error("another spelling is not found where case is ignored")
	}
}
