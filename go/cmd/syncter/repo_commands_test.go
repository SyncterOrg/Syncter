package main

import (
	"context"
	"encoding/json"
	"io/fs"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// newLocalRepo makes a vault and a local repository "r" with n snapshots of one
// folder. It returns the repository's folder and the backed-up folder.
func newLocalRepo(t *testing.T, n int) (repoDir, src string) {
	t.Helper()
	newSandboxDB(t)
	repoDir, src = filepath.Join(t.TempDir(), "repo"), t.TempDir()
	mustRunCLI(t, "vault", "init")
	mustRunCLI(t, "repo", "add", "--name", "r", "--path", repoDir, "--init")
	for i := 0; i < n; i++ {
		if err := os.WriteFile(filepath.Join(src, "f.txt"), []byte(strings.Repeat("x", 1000+i)), 0o600); err != nil {
			t.Fatal(err)
		}
		mustRunCLI(t, "backup", src)
	}
	return repoDir, src
}

// mustRunCLI runs a command that has to work and returns its stdout.
func mustRunCLI(t *testing.T, args ...string) string {
	t.Helper()
	out, stderr, err := runCLICapture(t, args...)
	if err != nil {
		t.Fatalf("syncter %s: %v\nstdout: %s\nstderr: %s", strings.Join(args, " "), err, out, stderr)
	}
	return out
}

func snapshotIDs(t *testing.T) []string {
	t.Helper()
	var list []struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(mustRunCLI(t, "snapshots", "--json")), &list); err != nil {
		t.Fatal(err)
	}
	ids := make([]string, 0, len(list))
	for _, s := range list {
		ids = append(ids, s.ID)
	}
	return ids
}

// useApprovals makes acc the account the commands ask for approvals.
func useApprovals(t *testing.T, acc restoreAccount) {
	t.Helper()
	old := approvals
	approvals = acc
	t.Cleanup(func() { approvals = old })
}

func TestForgetDryRunWithIDsRemovesNothing(t *testing.T) {
	newLocalRepo(t, 2)
	ids := snapshotIDs(t)
	for _, args := range [][]string{
		{"forget", ids[0], "--dry-run"},
		{"forget", ids[0], "--dry-run", "--yes"},
	} {
		out := mustRunCLI(t, args...)
		if !strings.Contains(out, "would remove snapshot "+shortID(ids[0])) {
			t.Errorf("%v printed %q", args, out)
		}
	}
	if after := snapshotIDs(t); len(after) != 2 {
		t.Fatalf("a dry run removed a snapshot: %d left of 2", len(after))
	}
	if _, _, err := runCLICapture(t, "forget", ids[0]); err == nil {
		t.Fatal("forget without --yes was accepted")
	}
	mustRunCLI(t, "forget", ids[0], "--yes")
	if after := snapshotIDs(t); len(after) != 1 || after[0] != ids[1] {
		t.Fatalf("snapshots after forget = %v, want only %s", after, ids[1])
	}
}

func TestForgetRefusesNegativeKeepCounts(t *testing.T) {
	newLocalRepo(t, 1)
	_, _, err := runCLICapture(t, "forget", "--keep-daily", "3", "--keep-last", "-1", "--yes")
	if err == nil || !strings.Contains(err.Error(), "--keep-last must be 0 or more, got -1") {
		t.Fatalf("err = %v", err)
	}
	if n := len(snapshotIDs(t)); n != 1 {
		t.Fatalf("snapshots = %d, want 1", n)
	}
}

func TestCheckExitsOneOnADamagedRepository(t *testing.T) {
	repoDir, _ := newLocalRepo(t, 1)
	mustRunCLI(t, "check", "--json")
	var pack string
	_ = filepath.WalkDir(filepath.Join(repoDir, "data"), func(p string, d fs.DirEntry, err error) error {
		if err == nil && !d.IsDir() && pack == "" {
			pack = p
		}
		return err
	})
	if err := os.Chmod(filepath.Dir(pack), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.Remove(pack); err != nil {
		t.Fatal(err)
	}
	for _, args := range [][]string{{"check"}, {"check", "--json"}} {
		out, _, err := runCLICapture(t, args...)
		if err == nil || exitCodeOf(err) != 1 {
			t.Errorf("%v: err = %v, want exit code 1", args, err)
		}
		if len(args) == 2 && !json.Valid([]byte(out)) {
			t.Errorf("%v printed no JSON: %q", args, out)
		}
	}
}

// TestInterruptChild is the process TestInterruptBeforeTheOperationStops stops:
// a command that got Ctrl-C while it was still connecting.
func TestInterruptChild(t *testing.T) {
	if os.Getenv("SYNCTER_TEST_INTERRUPT_CHILD") != "1" {
		t.Skip("runs only as a child process")
	}
	defer cancelOnInterrupt()()
	proc, _ := os.FindProcess(os.Getpid())
	_ = proc.Signal(os.Interrupt)
	time.Sleep(5 * time.Second)
	t.Log("still running")
}

func TestInterruptBeforeTheOperationStopsTheCommand(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("os.Interrupt cannot be delivered to the own process on Windows")
	}
	child := exec.Command(os.Args[0], "-test.run=^TestInterruptChild$", "-test.v")
	child.Env = append(os.Environ(), "SYNCTER_TEST_INTERRUPT_CHILD=1")
	out, _ := child.CombinedOutput()
	if code := child.ProcessState.ExitCode(); code != 130 || strings.Contains(string(out), "still running") {
		t.Fatalf("exit code = %d, want 130\n%s", code, out)
	}
}

func TestDumpKeepsTheFilePrivateAndLeavesNoCopy(t *testing.T) {
	_, src := newLocalRepo(t, 1)
	tmp := t.TempDir()
	t.Setenv("TMPDIR", tmp)
	t.Setenv("TMP", tmp)
	out := filepath.Join(t.TempDir(), "out.txt")
	mustRunCLI(t, "dump", "latest", filepath.ToSlash(filepath.Join(src, "f.txt")), "--out", out)
	info, err := os.Stat(out)
	if err != nil {
		t.Fatal(err)
	}
	if runtime.GOOS != "windows" && info.Mode().Perm() != 0o600 {
		t.Errorf("mode = %v, want 0600", info.Mode().Perm())
	}
	_ = filepath.WalkDir(tmp, func(p string, d fs.DirEntry, err error) error {
		if err == nil && d.Name() == "f.txt" {
			t.Errorf("a plain copy stayed in the temporary folder: %s", p)
		}
		return nil
	})
}

// An approval works once, so a mistake in the command must not use it up.
func TestMistakesDoNotUseTheApproval(t *testing.T) {
	_, src := newLocalRepo(t, 1)
	inBackup := filepath.ToSlash(filepath.Join(src, "f.txt"))
	exists := filepath.Join(t.TempDir(), "exists.txt")
	if err := os.WriteFile(exists, []byte("mine"), 0o600); err != nil {
		t.Fatal(err)
	}
	s, err := openRepo("")
	if err != nil {
		t.Fatal(err)
	}
	whole := &fakeRestoreAccount{workspace: "ws", count: 1, required: true, req: approvedRequest(s.Repo.ID, "restore")}
	useApprovals(t, whole)
	if _, _, err := runCLICapture(t, "restore", "ffffffff", "--target", t.TempDir(), "--approval", "req-1"); err == nil {
		t.Fatal("restore of an unknown snapshot worked")
	}
	copyOut := &fakeRestoreAccount{workspace: "ws", count: 1, required: true, req: approvedRequest(s.Repo.ID, "copy_out")}
	useApprovals(t, copyOut)
	for _, args := range [][]string{
		{"dump", "ffffffff", inBackup, "--out", filepath.Join(t.TempDir(), "o"), "--approval", "req-1"},
		{"dump", "latest", inBackup, "--out", exists, "--approval", "req-1"},
		{"dump", "latest", inBackup + "x", "--out", filepath.Join(t.TempDir(), "o"), "--approval", "req-1"},
	} {
		if _, _, err := runCLICapture(t, args...); err == nil {
			t.Errorf("%v worked", args)
		}
	}
	if whole.useCalls+copyOut.useCalls != 0 {
		t.Fatalf("a failed command used the approval: restore %d, dump %d", whole.useCalls, copyOut.useCalls)
	}
	mustRunCLI(t, "dump", "latest", inBackup, "--out", filepath.Join(t.TempDir(), "o"), "--approval", "req-1")
	if copyOut.useCalls != 1 {
		t.Fatalf("approval used %d times, want 1", copyOut.useCalls)
	}
}

func TestIncompleteRestoreExitsThreeAndListsTheFiles(t *testing.T) {
	data := json.RawMessage(`{"status":"incomplete","failed_count":3,"failed_files":[{"path":"/a/b.bin","reason":"damaged"},{"path":"/a/c.bin","reason":"no space"}]}`)
	out, err := captureStdout(t, func() error { return printRestored(data, "restored x to y") })
	if exitCodeOf(err) != 3 {
		t.Fatalf("exit code = %d, want 3 (%v)", exitCodeOf(err), err)
	}
	for _, want := range []string{"3 file(s) could not be restored", "/a/b.bin (damaged)", "/a/c.bin (no space)", "and 1 more"} {
		if !strings.Contains(out, want) {
			t.Errorf("output lacks %q:\n%s", want, out)
		}
	}
	if strings.Contains(out, "restored x to y") {
		t.Errorf("an incomplete restore reads as restored:\n%s", out)
	}
}

func TestRestoreDryRunSaysWouldRestore(t *testing.T) {
	newLocalRepo(t, 1)
	out := mustRunCLI(t, "restore", "latest", "--target", t.TempDir(), "--dry-run")
	if !strings.HasPrefix(out, "would restore ") {
		t.Fatalf("dry run printed %q", out)
	}
}

func TestConfirmLoss(t *testing.T) {
	oldAsk, oldLine := canAsk, askLine
	t.Cleanup(func() { canAsk, askLine = oldAsk, oldLine })
	canAsk = func() bool { return false }
	if err := confirmLoss(false, "this deletes X", ""); err == nil || !strings.Contains(err.Error(), "pass --yes") {
		t.Fatalf("no terminal and no --yes: %v", err)
	}
	if err := confirmLoss(true, "this deletes X", "X"); err != nil {
		t.Fatalf("--yes: %v", err)
	}
	canAsk = func() bool { return true }
	for _, c := range []struct {
		name, answer string
		ok           bool
	}{{"", "yes", true}, {"", "y", false}, {"", "", false}, {"Acme", "Acme", true}, {"Acme", "yes", false}, {"Acme", "acme", false}} {
		askLine = func(question string) (string, error) {
			if !strings.Contains(question, "this deletes X") {
				t.Errorf("the question does not name the loss: %q", question)
			}
			return c.answer, nil
		}
		if err := confirmLoss(false, "this deletes X", c.name); (err == nil) != c.ok {
			t.Errorf("name %q answer %q: %v", c.name, c.answer, err)
		}
	}
}

func TestSnapshotsSaysWhenSomeCouldNotBeRead(t *testing.T) {
	repoDir, _ := newLocalRepo(t, 2)
	bad := filepath.Join(repoDir, "snapshots", snapshotIDs(t)[0])
	if err := os.Chmod(bad, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(bad, []byte("damaged"), 0o600); err != nil {
		t.Fatal(err)
	}
	out, stderr, err := runCLICapture(t, "snapshots", "--json")
	if err != nil {
		t.Fatal(err)
	}
	var list []json.RawMessage
	if err := json.Unmarshal([]byte(out), &list); err != nil || len(list) != 1 {
		t.Fatalf("list = %s (%v), want the readable snapshot", out, err)
	}
	if !strings.Contains(stderr, "1 snapshot(s) could not be read") {
		t.Errorf("stderr = %q, want the missing snapshot named", stderr)
	}
}

func TestPairRunKeepsProgressOutOfTheJSON(t *testing.T) {
	waiting := map[string]any{"phase": "waiting_empty_side", "waiting": map[string]any{"try": 1.0, "tries": 3.0, "name": "Photos"}}
	jsonFlag = true
	defer func() { jsonFlag = false }()
	out, _ := captureStdout(t, func() error {
		pairProgress(newProgressLine())(store.SyncRun{}, waiting)
		return nil
	})
	if out != "" {
		t.Fatalf("stdout = %q, want only the result there", out)
	}
	jsonFlag = false
	out, _ = captureStdout(t, func() error {
		pairProgress(newProgressLine())(store.SyncRun{}, waiting)
		return nil
	})
	if out != "waiting for Photos: try 1 of 3\n" {
		t.Fatalf("stdout = %q", out)
	}
}

// TestInterruptPairChild is the process TestASecondInterruptEndsAStuckSync
// stops: work that got Ctrl-C and does not end by itself.
func TestInterruptPairChild(t *testing.T) {
	mode := os.Getenv("SYNCTER_TEST_INTERRUPT_PAIR_CHILD")
	if mode == "" {
		t.Skip("runs only as a child process")
	}
	ctx, stop := interruptContext(context.Background())
	defer stop()
	proc, _ := os.FindProcess(os.Getpid())
	_ = proc.Signal(os.Interrupt)
	<-ctx.Done()
	if mode == "once" {
		return
	}
	time.Sleep(200 * time.Millisecond)
	_ = proc.Signal(os.Interrupt)
	time.Sleep(5 * time.Second)
	t.Fatal("still running")
}

func TestASecondInterruptEndsAStuckSync(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("os.Interrupt cannot be delivered to the own process on Windows")
	}
	for mode, want := range map[string]int{"once": 0, "twice": 130} {
		child := exec.Command(os.Args[0], "-test.run=^TestInterruptPairChild$", "-test.v")
		child.Env = append(os.Environ(), "SYNCTER_TEST_INTERRUPT_PAIR_CHILD="+mode)
		out, _ := child.CombinedOutput()
		if code := child.ProcessState.ExitCode(); code != want {
			t.Errorf("%s: exit code = %d, want %d\n%s", mode, code, want, out)
		}
	}
}

func TestRepoAddWithTheRecoveryKey(t *testing.T) {
	newSandboxDB(t)
	repoDir := filepath.Join(t.TempDir(), "repo")
	_, stderr, err := runCLICapture(t, "vault", "init")
	if err != nil {
		t.Fatal(err)
	}
	key := recoveryKeyFromStderr(t, stderr)
	mustRunCLI(t, "repo", "add", "--name", "r", "--path", repoDir, "--init")
	mustRunCLI(t, "repo", "remove", "r", "--yes", "--forget-key")

	add := []string{"repo", "add", "--name", "again", "--path", repoDir, "--existing", "--recovery-key"}
	stdinFrom(t, "not a key\n")
	if _, _, err := runCLICapture(t, add...); err == nil {
		t.Fatal("a wrong recovery key was accepted")
	}
	if out := mustRunCLI(t, "repo", "list"); strings.Contains(out, "again") {
		t.Error("the repository was added without its key")
	}
	stdinFrom(t, key+"\n")
	mustRunCLI(t, add...)
	mustRunCLI(t, "snapshots")
}
