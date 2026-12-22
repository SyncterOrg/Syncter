package main

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/transfers"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

const davPassword = "a storage password"

// newDAVServer serves a new folder over WebDAV, behind davPassword.
func newDAVServer(t *testing.T) (url, dir string) {
	t.Helper()
	dir = t.TempDir()
	dav := &webdav.Handler{FileSystem: webdav.Dir(dir), LockSystem: webdav.NewMemLS()}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, pass, _ := r.BasicAuth(); pass != davPassword {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		dav.ServeHTTP(w, r)
	}))
	t.Cleanup(srv.Close)
	return srv.URL, dir
}

// newFilesHome gives the commands an empty home folder, a vault, and a Trash
// that is a folder of the test.
func newFilesHome(t *testing.T) (dataDir, home string) {
	t.Helper()
	dataDir, _ = newSandboxDB(t)
	home = t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", home)
	useDeviceKeyStore(t)
	trashDir, oldTrash := t.TempDir(), locations.TrashFunc
	locations.TrashFunc = func(_ context.Context, path string) error {
		return os.Rename(path, filepath.Join(trashDir, filepath.Base(path)))
	}
	t.Cleanup(func() { locations.TrashFunc = oldTrash })
	mustRunCLI(t, "vault", "init")
	return dataDir, home
}

// newDAVConnection stores the login of a WebDAV server, as the app does, and
// returns the Location of the connection and the server's folder.
func newDAVConnection(t *testing.T) (location, dir string) {
	t.Helper()
	if _, err := unlockVault(); err != nil {
		t.Fatal(err)
	}
	const remote = "cli-files-dav"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	url, dir := newDAVServer(t)
	if _, err := engine.StoreLogin(nil, remote, map[string]string{
		"type": "webdav", "url": url, "vendor": "other", "user": "u", "pass": davPassword,
	}, "", false); err != nil {
		t.Fatal(err)
	}
	return "conn:" + locations.ConnectionToken(remote), dir
}

func writeTestFile(t *testing.T, path, text string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
}

func wantFile(t *testing.T, path, text string) {
	t.Helper()
	got, err := os.ReadFile(path)
	if err != nil || string(got) != text {
		t.Fatalf("%s holds %q (%v), want %q", filepath.Base(path), got, err, text)
	}
}

func TestFilesTransfersRunToTheirEnd(t *testing.T) {
	_, home := newFilesHome(t)
	conn, dir := newDAVConnection(t)
	picked := filepath.Join(t.TempDir(), "report.txt")
	writeTestFile(t, picked, "one")
	writeTestFile(t, filepath.Join(home, "out", "keep"), "")

	if out := mustRunCLI(t, "files", "upload", picked, conn); !strings.Contains(out, "uploaded report.txt") {
		t.Errorf("upload printed %q", out)
	}
	wantFile(t, filepath.Join(dir, "report.txt"), "one")

	mustRunCLI(t, "files", "mkdir", conn, "set")
	mustRunCLI(t, "files", "copy", conn+"/report.txt", conn+"/set")
	mustRunCLI(t, "files", "rename", conn+"/set/report.txt", "second.txt")
	wantFile(t, filepath.Join(dir, "set", "second.txt"), "one")
	mustRunCLI(t, "files", "download", conn+"/report.txt", conn+"/set", filepath.Join(home, "out"))
	wantFile(t, filepath.Join(home, "out", "set", "second.txt"), "one")
	mustRunCLI(t, "files", "move", conn+"/set/second.txt", "local:home/out")
	wantFile(t, filepath.Join(home, "out", "second.txt"), "one")
	if _, err := os.Stat(filepath.Join(dir, "set", "second.txt")); !os.IsNotExist(err) {
		t.Error("the moved file is still at its old place")
	}

	var items struct {
		Items []locations.Item `json:"items"`
	}
	if err := json.Unmarshal([]byte(mustRunCLI(t, "files", "list", conn, "--json")), &items); err != nil || len(items.Items) != 2 {
		t.Fatalf("list = %+v, %v", items, err)
	}
	if out := mustRunCLI(t, "files", "transfers", "list"); strings.Count(out, "\tdone\t") != 5 {
		t.Errorf("transfer list:\n%s", out)
	}
	mustRunCLI(t, "files", "transfers", "clear")
	if out := mustRunCLI(t, "files", "transfers", "list", "--json"); strings.Contains(out, "report.txt") {
		t.Errorf("a finished transfer is still listed: %s", out)
	}
}

func TestFilesAskBeforeSomethingIsLost(t *testing.T) {
	newFilesHome(t)
	conn, dir := newDAVConnection(t)
	picked := filepath.Join(t.TempDir(), "a.txt")
	writeTestFile(t, picked, "new")
	writeTestFile(t, filepath.Join(dir, "a.txt"), "old")

	// Without a terminal the transfer waits for the answer, and nothing changes.
	_, _, err := runCLICapture(t, "files", "upload", picked, conn)
	if err == nil || !strings.Contains(err.Error(), "files transfers answer") {
		t.Fatalf("upload over a file = %v", err)
	}
	wantFile(t, filepath.Join(dir, "a.txt"), "old")
	id := strings.Fields(err.Error()[strings.Index(err.Error(), "answer ")+len("answer "):])[0]
	for _, args := range [][]string{
		{"files", "transfers", "answer", id, "replace"},
		{"files", "upload", picked, conn, "--if-exists", "replace"},
		{"files", "delete", conn + "/a.txt"},
	} {
		if _, _, err := runCLICapture(t, args...); err == nil || !strings.Contains(err.Error(), "can't be recovered; pass --yes") {
			t.Errorf("%v = %v, want it to name the loss", args, err)
		}
	}
	wantFile(t, filepath.Join(dir, "a.txt"), "old")

	mustRunCLI(t, "files", "transfers", "answer", id, "keep")
	wantFile(t, filepath.Join(dir, "a (2).txt"), "new")
	mustRunCLI(t, "files", "upload", picked, conn, "--if-exists", "skip")
	wantFile(t, filepath.Join(dir, "a.txt"), "old")
	mustRunCLI(t, "files", "upload", picked, conn, "--if-exists", "replace", "--yes")
	wantFile(t, filepath.Join(dir, "a.txt"), "new")
	asked := answerQuestions(t, "yes")
	mustRunCLI(t, "files", "delete", conn+"/a.txt")
	if _, err := os.Stat(filepath.Join(dir, "a.txt")); !os.IsNotExist(err) || len(*asked) != 1 {
		t.Errorf("delete: %v, questions %q", err, *asked)
	}
}

func TestFilesDeleteOnThisComputerUsesTheTrash(t *testing.T) {
	_, home := newFilesHome(t)
	writeTestFile(t, filepath.Join(home, "a.txt"), "a")
	if out := mustRunCLI(t, "files", "delete", "local:home/a.txt"); !strings.Contains(out, "deleted a.txt") {
		t.Errorf("delete printed %q", out)
	}
	if _, err := os.Stat(filepath.Join(home, "a.txt")); !os.IsNotExist(err) {
		t.Errorf("the file is still there: %v", err)
	}
}

func TestFilesListShowsPlaces(t *testing.T) {
	newFilesHome(t)
	extra := t.TempDir()
	added := strings.Fields(mustRunCLI(t, "files", "folder", "add", extra))
	out := mustRunCLI(t, "files", "list")
	for _, want := range []string{"local:home", added[1]} {
		if !strings.Contains(out, want) {
			t.Errorf("places lack %s:\n%s", want, out)
		}
	}
	mustRunCLI(t, "files", "folder", "remove", added[1])
	if out := mustRunCLI(t, "files", "list"); strings.Contains(out, added[1]) {
		t.Errorf("a removed folder is still offered:\n%s", out)
	}
}

func TestFilesPinLimit(t *testing.T) {
	newFilesHome(t)
	mustRunCLI(t, "files", "pin-limit", "20G")
	if out := mustRunCLI(t, "files", "pins", "--json"); !strings.Contains(out, `"limit_bytes": 21474836480`) {
		t.Errorf("pins = %s", out)
	}
	mustRunCLI(t, "files", "pin-limit", "off")
	if out := mustRunCLI(t, "files", "pins", "--json"); !strings.Contains(out, `"limit_bytes": 0`) {
		t.Errorf("pins = %s", out)
	}
	if _, _, err := runCLICapture(t, "files", "pin-limit", "0"); err == nil {
		t.Error("a limit of nothing was accepted")
	}
}

func TestFilesRestoreChecksTheApproval(t *testing.T) {
	_, src := newLocalRepo(t, 1)
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", home)
	places := []struct {
		ID, Kind string
	}{}
	if err := json.Unmarshal([]byte(mustRunCLI(t, "files", "list", "--json")), &places); err != nil {
		t.Fatal(err)
	}
	backup := places[slices.IndexFunc(places, func(p struct{ ID, Kind string }) bool { return p.Kind == "backup" })].ID
	item := locations.ID{
		Kind: locations.KindSnap, Head: strings.TrimPrefix(backup, "snap:"), Snapshot: snapshotIDs(t)[0],
		Rel: strings.TrimPrefix(filepath.ToSlash(src), "/") + "/f.txt",
	}.Format()

	acc := &fakeRestoreAccount{workspace: "w1", count: 1, required: true}
	useApprovals(t, acc)
	if _, _, err := runCLICapture(t, "files", "restore", item, "local:home"); err == nil || !strings.Contains(err.Error(), "needs approval") {
		t.Fatalf("restore without approval = %v", err)
	}
	if _, _, err := runCLICapture(t, "files", "copy", item, "local:home"); err == nil || !strings.Contains(err.Error(), "files restore") {
		t.Fatalf("copy out of a backup = %v", err)
	}
	if _, err := os.Stat(filepath.Join(home, "f.txt")); !os.IsNotExist(err) {
		t.Fatalf("a refused restore wrote the file: %v", err)
	}
	acc.required = false
	if out := mustRunCLI(t, "files", "restore", item, "local:home"); !strings.Contains(out, "restored f.txt") {
		t.Errorf("restore printed %q", out)
	}
	wantFile(t, filepath.Join(home, "f.txt"), strings.Repeat("x", 1000))
}

// fakeQueue is a transfer list that another program runs: look is called at
// each look and moves the jobs on.
type fakeQueue struct {
	jobs  []transferJob
	look  func(q *fakeQueue)
	ours  bool
	calls []string
}

func (q *fakeQueue) List() ([]transferJob, error) {
	if q.look != nil {
		q.look(q)
	}
	return slices.Clone(q.jobs), nil
}

func (q *fakeQueue) Answer(id, action, target string, rest bool) error {
	q.calls = append(q.calls, "answer "+id+" "+action+" "+target)
	q.jobs[0].State, q.jobs[0].Clash = transfers.StateDone, nil
	return nil
}

func (q *fakeQueue) Cancel(id string) error {
	q.calls = append(q.calls, "cancel "+id)
	q.jobs[0].State = transfers.StateCancelled
	return nil
}

func (q *fakeQueue) Run([]string) (bool, error) { return q.ours, nil }
func (q *fakeQueue) Stop()                      { q.calls = append(q.calls, "stop") }

func fakeJob(state string) transferJob {
	return transferJob{TransferJob: store.TransferJob{ID: "job-1", Kind: "upload", Source: "local:x/a.txt", State: state}}
}

func TestFollowTransfersCancelsOnInterrupt(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	q := &fakeQueue{jobs: []transferJob{fakeJob(transfers.StateRunning)}}
	q.look = func(*fakeQueue) { cancel() }
	jobs, err := followTransfers(ctx, q, []string{"job-1"}, "")
	if err != nil || strings.Join(q.calls, ",") != "cancel job-1,stop" {
		t.Fatalf("calls = %v, %v", q.calls, err)
	}
	err = printTransfers(jobs)
	if exitCodeOf(err) != 130 {
		t.Errorf("exit code = %d, want 130", exitCodeOf(err))
	}
}

func TestFollowTransfersAsksAboutAFileThatIsThere(t *testing.T) {
	job := fakeJob(transfers.StateNeedsAnswer)
	job.Clash = &store.TransferClash{Name: "a.txt", Target: "conn:t/a.txt"}
	job.LosesOld = true
	q := &fakeQueue{jobs: []transferJob{job}}
	asked := answerQuestions(t, "Keep")
	if _, err := followTransfers(context.Background(), q, []string{"job-1"}, ""); err != nil {
		t.Fatal(err)
	}
	if q.calls[0] != "answer job-1 keep conn:t/a.txt" || !strings.Contains((*asked)[0], "can't be recovered") {
		t.Errorf("calls = %v, asked %q", q.calls, *asked)
	}
}

func TestFollowTransfersEndsWhenAPlaceIsClosed(t *testing.T) {
	job := fakeJob(transfers.StateQueued)
	job.Waiting = true
	q := &fakeQueue{jobs: []transferJob{job}, ours: true}
	q.look = func(q *fakeQueue) { q.jobs[0].Waiting = q.jobs[0].State == transfers.StateQueued }
	jobs, err := followTransfers(context.Background(), q, []string{"job-1"}, "")
	if err != nil || jobs[0].State != transfers.StateFailed {
		t.Fatalf("jobs = %+v, %v", jobs, err)
	}
	if err := printTransfers(jobs); err == nil || exitCodeOf(err) != 1 {
		t.Errorf("result = %v", err)
	}
}

func TestPrintTransfersCountsWhatWasLeftOut(t *testing.T) {
	job := fakeJob(transfers.StateDone)
	job.Skipped = 2
	var err error
	stderr := captureStderrOf(t, func() { err = printTransfers([]transferJob{job}) })
	if exitCodeOf(err) != 3 || !strings.Contains(stderr, "2 item(s) of a.txt could not be copied") {
		t.Errorf("exit %d, stderr %q", exitCodeOf(err), stderr)
	}
}

// While another program runs the list, a command leaves the work to it.
func TestEngineTransfersWaitForTheLock(t *testing.T) {
	dataDir, _ := newFilesHome(t)
	release, err := instance.AcquireFile(dataDir, instance.SchedulerLockFile)
	if err != nil {
		t.Fatal(err)
	}
	q := &engineTransfers{}
	defer q.Stop()
	if ours, err := q.Run(nil); ours || err != nil {
		t.Fatalf("run beside another program = %v, %v", ours, err)
	}
	release()
	if ours, err := q.Run(nil); !ours || err != nil {
		t.Fatalf("run = %v, %v", ours, err)
	}
	q.Stop()
	if release, err = instance.AcquireFile(dataDir, instance.SchedulerLockFile); errors.Is(err, instance.ErrHeld) {
		t.Fatal("the lock is still held after the transfers ended")
	}
	release()
}
