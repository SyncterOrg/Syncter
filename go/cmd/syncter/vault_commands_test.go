package main

import (
	"regexp"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

var recoveryKeyText = regexp.MustCompile(`(?m)^[A-Z0-9]{4}(-[A-Z0-9]{4}){7}$`)

func newPasswordVault(t *testing.T) {
	t.Helper()
	newSandboxDB(t)
	if _, _, err := vault.Create(appdirs.VaultPath(), "a legacy password here", false, vault.TestKDF); err != nil {
		t.Fatal(err)
	}
	t.Setenv("SYNCTER_VAULT_PASSWORD", "a legacy password here")
}

// The daemon opens an old vault in a service, whose stderr is a log file.
func TestConvertingAVaultKeepsTheRecoveryKeyOutOfLogs(t *testing.T) {
	newPasswordVault(t)
	_, stderr, err := runCLICapture(t, "vault", "check")
	if err != nil {
		t.Fatal(err)
	}
	if recoveryKeyText.MatchString(stderr) || !strings.Contains(stderr, "syncter vault recovery renew") {
		t.Fatalf("stderr = %q, want the command that makes a key and no key", stderr)
	}
	t.Setenv("SYNCTER_VAULT_PASSWORD", "")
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

func TestRenewingAnOldVaultMakesOneKey(t *testing.T) {
	newPasswordVault(t)
	_, stderr, err := runCLICapture(t, "vault", "recovery", "renew", "--yes")
	if err != nil || len(recoveryKeyText.FindAllString(stderr, -1)) != 1 {
		t.Fatalf("err = %v, stderr = %q, want one key", err, stderr)
	}
}

// These commands changed a password that nothing asks for any more, and said so
// with a success.
func TestVaultPasswordCommandsSayThereIsNoPassword(t *testing.T) {
	newPasswordVault(t)
	for _, args := range [][]string{
		{"vault", "passwd"}, {"vault", "recovery", "enable"}, {"vault", "recovery", "disable", "--yes"},
	} {
		_, _, err := runCLICapture(t, args...)
		if err == nil || !strings.Contains(err.Error(), "vaults have no password any more") {
			t.Errorf("%v: err = %v", args, err)
		}
	}
	if rec, err := vault.Load(appdirs.VaultPath()); err != nil || rec.Passwordless {
		t.Fatalf("a refused command changed the vault: %v", err)
	}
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
