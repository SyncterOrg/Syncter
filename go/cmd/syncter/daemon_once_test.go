package main

import (
	"context"
	"os"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// cron and systemd see only the exit code of `daemon --headless --once`: a round in which
// something failed must not look like a good one.
func TestDaemonOnceFailsWhenARunFailed(t *testing.T) {
	once := func(t *testing.T, wantFail bool) {
		t.Helper()
		_, stderr, err := runCLICapture(t, "daemon", "--headless", "--once")
		if (err != nil) != wantFail {
			t.Fatalf("daemon --once = %v, want a failure: %v\n%s", err, wantFail, stderr)
		}
		if wantFail && exitCodeOf(err) != 1 {
			t.Fatalf("exit code %d, want 1", exitCodeOf(err))
		}
	}
	gone := func(t *testing.T, dir string) {
		t.Helper()
		if err := os.Rename(dir, dir+"-gone"); err != nil {
			t.Fatal(err)
		}
	}
	t.Run("backup", func(t *testing.T) {
		repoDir, src := newLocalRepo(t, 1)
		mustRunCLI(t, "policy", "set", "r", "--trigger", "scheduled", "--schedule", "@hourly", "--source", src)
		once(t, false)
		mustRunCLI(t, "policy", "set", "r", "--trigger", "onAppOpen")
		gone(t, repoDir)
		once(t, true)
	})
	t.Run("health check", func(t *testing.T) {
		repoDir, src := newLocalRepo(t, 1)
		mustRunCLI(t, "policy", "set", "r", "--trigger", "onFileChange", "--source", src, "--auto-check")
		once(t, false)
		gone(t, repoDir)
		once(t, false) // nothing is due yet
		st, err := store.Open(appdirs.DatabasePath())
		if err != nil {
			t.Fatal(err)
		}
		defer st.Close()
		repos, err := st.Repositories()
		if err != nil {
			t.Fatal(err)
		}
		if err := st.SetPreference("maintenance_last_check::"+repos[0].ID, "0"); err != nil {
			t.Fatal(err)
		}
		once(t, true)
	})
	t.Run("folder sync", func(t *testing.T) {
		newLocalRepo(t, 0)
		st, err := store.Open(appdirs.DatabasePath())
		if err != nil {
			t.Fatal(err)
		}
		// A connection without a login: the run cannot open it.
		if err := st.SaveConnection(store.Connection{ID: "conn-1", Provider: "webdav", DisplayName: "Gone", RcloneConfig: `{"type":"webdav","url":"http://127.0.0.1:1"}`}); err != nil {
			t.Fatal(err)
		}
		st.Close()
		mustRunCLI(t, "pair", "add", "copy-it", "--from", t.TempDir(), "--to", "conn-1:x", "--mode", "copy", "--schedule", "interval")
		once(t, true)
	})
}

func TestDaemonRefusesAnIntervalWithoutAPause(t *testing.T) {
	newSandboxDB(t)
	for _, interval := range []string{"0", "-1m", "10ms"} {
		_, _, err := runCLICapture(t, "daemon", "--headless", "--interval", interval)
		if err == nil || !strings.Contains(err.Error(), "--interval") {
			t.Errorf("--interval %s: %v", interval, err)
		}
	}
}

// A stop while the daemon waits for the app is a normal stop, as during its work.
func TestDaemonStoppedWhileItWaitsForTheApp(t *testing.T) {
	newLocalRepo(t, 0)
	release, err := instance.AcquireFile(appdirs.DataDir(), instance.SchedulerLockFile)
	if err != nil {
		t.Fatal(err)
	}
	defer release()
	resetNewFlags()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	root := newRootCmd()
	root.SetArgs([]string{"daemon", "--headless"})
	ended := make(chan error, 1)
	go func() { ended <- root.ExecuteContext(ctx) }()
	select {
	case err := <-ended:
		t.Fatalf("the daemon did not wait for the lock: %v", err)
	case <-time.After(300 * time.Millisecond):
	}
	cancel()
	select {
	case err := <-ended:
		if err != nil {
			t.Fatalf("stopped daemon = %v, want no error", err)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("the daemon did not stop")
	}
}
