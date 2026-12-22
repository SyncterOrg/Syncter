package main

import (
	"regexp"
	"strings"
	"testing"
)

var recoveryKeyText = regexp.MustCompile(`(?m)^[A-Z0-9]{4}(-[A-Z0-9]{4}){7}$`)

func TestRecoveryRenewReplacesTheRecoveryKey(t *testing.T) {
	newSandboxDB(t)
	mustRunCLI(t, "vault", "init")
	key := func() string {
		out, stderr, err := runCLICapture(t, "vault", "recovery", "renew", "--yes")
		if err != nil {
			t.Fatal(err)
		}
		if recoveryKeyText.MatchString(out) || len(recoveryKeyText.FindAllString(stderr, -1)) != 1 {
			t.Fatalf("stdout = %q, stderr = %q, want one key on stderr", out, stderr)
		}
		return recoveryKeyText.FindString(stderr)
	}
	first, second := key(), key()
	if first == second {
		t.Fatal("renew printed the old key")
	}
	stdinFrom(t, first+"\n")
	if _, _, err := runCLICapture(t, "vault", "recover"); err == nil {
		t.Fatal("the old recovery key still opens the vault")
	}
	stdinFrom(t, second+"\n")
	mustRunCLI(t, "vault", "recover")
}

func TestRecoveryRenewAsksFirst(t *testing.T) {
	newLocalRepo(t, 0)
	if _, _, err := runCLICapture(t, "vault", "recovery", "renew"); err == nil || !strings.Contains(err.Error(), "--yes") {
		t.Fatalf("err = %v, want --yes asked for", err)
	}
}

func TestPrefsSetRefusesAValueNothingCanRead(t *testing.T) {
	newSandboxDB(t)
	mustRunCLI(t, "prefs", "set", "notify", "true")
	mustRunCLI(t, "prefs", "set", "notify", "false")
	mustRunCLI(t, "prefs", "set", "columns", `["a"]`)
	for _, args := range [][]string{
		{"notify", "yess"}, {"columns", `["a"`}, {"sync_policy::repo-1", "{}"},
	} {
		if _, _, err := runCLICapture(t, "prefs", "set", args[0], args[1]); err == nil {
			t.Errorf("prefs set %v was accepted", args)
		}
	}
	if got := mustRunCLI(t, "prefs", "get", "notify"); strings.TrimSpace(got) != "false" {
		t.Errorf("notify = %q, want false", got)
	}
}
