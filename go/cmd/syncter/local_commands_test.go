package main

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
)

func TestDaemonRefusesHeadlessFlagsWithoutHeadless(t *testing.T) {
	newSandboxDB(t)
	// No Syncter app to start, should the check ever fail.
	t.Setenv("PATH", t.TempDir())
	t.Setenv("HOME", t.TempDir())
	for _, args := range [][]string{
		{"daemon", "--once"},
		{"daemon", "--interval", "5m"},
		{"daemon", "--sync-interval", "5m"},
		{"daemon", "--data-dir", t.TempDir()},
	} {
		_, _, err := runCLICapture(t, args...)
		if err == nil || !strings.Contains(err.Error(), args[1]+" needs --headless") {
			t.Errorf("%v: err = %v", args, err)
		}
	}
}

func TestHeadlessDaemonSurvivesAFailedVaultRead(t *testing.T) {
	newSandboxDB(t)
	t.Setenv("SYNCTER_VAULT_PASSWORD", "")
	mustRunCLI(t, "vault", "init")
	logFile := filepath.Join(t.TempDir(), "log")
	stderr, err := os.Create(logFile)
	if err != nil {
		t.Fatal(err)
	}
	defer stderr.Close()
	old := os.Stderr
	os.Stderr = stderr
	defer func() { os.Stderr = old }()
	waitForLog := func(text string) {
		t.Helper()
		for end := time.Now().Add(20 * time.Second); time.Now().Before(end); time.Sleep(20 * time.Millisecond) {
			if raw, _ := os.ReadFile(logFile); strings.Count(string(raw), text) >= 2 {
				return
			}
		}
		raw, _ := os.ReadFile(logFile)
		t.Fatalf("the log lacks %q twice:\n%s", text, raw)
	}

	resetNewFlags()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan error, 1)
	go func() {
		root := newRootCmd()
		root.SetArgs([]string{"daemon", "--headless", "--interval", "20ms"})
		done <- root.ExecuteContext(ctx)
	}()
	// The scheduler lock shows that the vault is open and the rounds start.
	for end := time.Now().Add(20 * time.Second); !instance.HeldFile(appdirs.DataDir(), instance.SchedulerLockFile); time.Sleep(20 * time.Millisecond) {
		if time.Now().After(end) {
			t.Fatal("the daemon did not start")
		}
	}
	// The vault falls back to its copy, so both are gone for the daemon.
	for _, file := range []string{appdirs.VaultPath(), appdirs.VaultPath() + ".bak"} {
		if err := os.Remove(file); err != nil && !os.IsNotExist(err) {
			t.Fatal(err)
		}
	}
	// Two failed rounds: the first one did not end the daemon.
	waitForLog("read the vault")
	cancel()
	select {
	case err := <-done:
		if err != nil {
			t.Fatalf("daemon: %v", err)
		}
	case <-time.After(10 * time.Second):
		t.Fatal("the daemon did not stop")
	}
}

func TestStatusMakesNoDatabaseAndReportsABrokenOne(t *testing.T) {
	dir := t.TempDir()
	t.Setenv("SYNCTER_DATA_DIR", dir)
	mustRunCLI(t, "status")
	if entries, _ := os.ReadDir(dir); len(entries) != 0 {
		t.Fatalf("status made files: %v", entries)
	}
	if err := os.WriteFile(filepath.Join(dir, "syncter.sqlite"), []byte("this is not a database at all"), 0o600); err != nil {
		t.Fatal(err)
	}
	out, _, err := runCLICapture(t, "status", "--json")
	if err == nil {
		t.Fatal("status of a broken database exits 0")
	}
	var info struct {
		Repositories *int   `json:"repositories"`
		Error        string `json:"error"`
	}
	if jsonErr := json.Unmarshal([]byte(out), &info); jsonErr != nil || info.Repositories == nil || info.Error == "" {
		t.Fatalf("status --json = %s (%v)", out, jsonErr)
	}
	if _, _, err := runCLICapture(t, "status"); err == nil {
		t.Fatal("text status of a broken database exits 0")
	}
}

func TestInstallRefusesATemporaryCopy(t *testing.T) {
	for exe, want := range map[string]bool{
		"/private/var/folders/x/AppTranslocation/ABC/d/Syncter.app/Contents/Helpers/syncter": true,
		"/Volumes/No Such Image/Syncter.app/Contents/Helpers/syncter":                        true,
		"/Applications/Syncter.app/Contents/Helpers/syncter":                                 false,
	} {
		if got := temporaryCopy(exe); got != want {
			t.Errorf("temporaryCopy(%s) = %v, want %v", exe, got, want)
		}
	}
}
