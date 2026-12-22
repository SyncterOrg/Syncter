package main

import (
	"errors"
	"io"
	"os"
	"regexp"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// recoveryKeyLine matches the display form of a recovery key: 8 groups of 4
// characters from the recovery alphabet, joined by dashes.
var recoveryKeyLine = regexp.MustCompile(`^[2-9A-HJKMNP-TV-Z]{4}(-[2-9A-HJKMNP-TV-Z]{4}){7}$`)

// useDeviceKeyStore keeps device keys in memory, so tests never reach the OS
// credential store.
func useDeviceKeyStore(t *testing.T) func() {
	t.Helper()
	restore := devicekey.Use(devicekey.NewMemoryCredentials(), false)
	t.Cleanup(restore)
	return restore
}

// stdinFrom feeds input to os.Stdin, which is not a terminal in tests.
func stdinFrom(t *testing.T, input string) {
	t.Helper()
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatalf("stdin pipe: %v", err)
	}
	old := os.Stdin
	os.Stdin = r
	t.Cleanup(func() {
		os.Stdin = old
		r.Close()
	})
	go func() {
		_, _ = io.WriteString(w, input)
		w.Close()
	}()
}

// recoveryKeyFromStderr returns the one recovery key line the CLI printed. It
// never includes the key in a failure message.
func recoveryKeyFromStderr(t *testing.T, stderr string) string {
	t.Helper()
	for _, line := range strings.Split(stderr, "\n") {
		line = strings.TrimSpace(line)
		if recoveryKeyLine.MatchString(line) {
			return line
		}
	}
	t.Fatal("no recovery key line on stderr")
	return ""
}

// redact hides secrets in text before it reaches test output.
func redact(text string, secrets ...string) string {
	for _, s := range secrets {
		if s != "" {
			text = strings.ReplaceAll(text, s, "<redacted>")
		}
	}
	return text
}

func TestVaultInitMakesAVaultAndPrintsRecoveryKeyOnce(t *testing.T) {
	newSandboxDB(t)
	useDeviceKeyStore(t)

	stdout, stderr, err := runCLICapture(t, "vault", "init")
	if err != nil {
		t.Fatalf("vault init: %v", err)
	}
	key := recoveryKeyFromStderr(t, stderr)
	if n := strings.Count(stderr, key); n != 1 {
		t.Errorf("recovery key printed %d times on stderr, want once", n)
	}
	if strings.Contains(stdout, key) {
		t.Error("recovery key on stdout; it must stay on stderr")
	}
	if _, err := vault.Load(appdirs.VaultPath()); err != nil {
		t.Fatalf("load vault: %v", err)
	}
	if _, err := devicekey.Read(appdirs.DataDir()); err != nil {
		t.Errorf("no device key after vault init: %v", err)
	}
}

func TestDaemonUnlockOpensTheVaultWithDeviceKey(t *testing.T) {
	newSandboxDB(t)
	useDeviceKeyStore(t)
	// An empty stdin makes any prompt fail, so a prompt would show up here.
	stdinFrom(t, "")
	if _, _, err := runCLICapture(t, "vault", "init"); err != nil {
		t.Fatalf("vault init: %v", err)
	}

	// The daemon calls unlockVault at start; the vault opens with the device key alone.
	v, err := unlockVault()
	if err != nil {
		t.Fatalf("unlockVault: %v", err)
	}
	if !v.Unlocked() {
		t.Error("vault is not unlocked after the device key open")
	}
}

func TestVaultRecoverOpensOnNewDeviceAndStoresDeviceKey(t *testing.T) {
	newSandboxDB(t)
	restoreOld := useDeviceKeyStore(t)
	stdout, stderr, err := runCLICapture(t, "vault", "init")
	if err != nil {
		t.Fatalf("vault init: %v", err)
	}
	key := recoveryKeyFromStderr(t, stderr)
	if strings.Contains(stdout, key) {
		t.Error("recovery key on stdout; it must stay on stderr")
	}

	// The new device starts with an empty device key store.
	restoreOld()
	useDeviceKeyStore(t)
	if _, err := devicekey.Read(appdirs.DataDir()); !errors.Is(err, devicekey.ErrNotFound) {
		t.Fatalf("new device already has a device key: %v", err)
	}
	stdinFrom(t, key+"\n")

	stdout, _, err = runCLICapture(t, "vault", "recover")
	if err != nil {
		t.Fatalf("vault recover: %v", err)
	}
	if !strings.Contains(stdout, "vault opened") {
		t.Errorf("vault recover stdout = %q, want the opened line", stdout)
	}
	if strings.Contains(stdout, key) {
		t.Error("recovery key echoed on stdout")
	}
	if _, err := devicekey.Read(appdirs.DataDir()); err != nil {
		t.Errorf("recover did not store a device key: %v", err)
	}
	if _, err := unlockVault(); err != nil {
		t.Errorf("vault does not open with the new device key: %v", err)
	}
}

func TestVaultRecoverRefusesWrongRecoveryKey(t *testing.T) {
	newSandboxDB(t)
	restoreOld := useDeviceKeyStore(t)
	_, stderr, err := runCLICapture(t, "vault", "init")
	if err != nil {
		t.Fatalf("vault init: %v", err)
	}
	key := recoveryKeyFromStderr(t, stderr)

	wrong, _, err := keystore.NewRecoveryKey()
	if err != nil {
		t.Fatalf("make wrong key: %v", err)
	}
	if wrong == key {
		t.Skip("random key matched the vault key")
	}

	restoreOld()
	useDeviceKeyStore(t)
	stdinFrom(t, wrong+"\n")
	stdout, stderr, err := runCLICapture(t, "vault", "recover")
	if err == nil {
		t.Fatal("vault recover with a wrong recovery key succeeded")
	}
	var verr *vault.Error
	if !errors.As(err, &verr) || verr.Code != "recovery_key_wrong" {
		t.Errorf("error = %v, want code recovery_key_wrong", redact(err.Error(), key, wrong))
	}
	if want := "That recovery key does not open this vault."; err.Error() != want {
		t.Errorf("error text = %q, want %q", redact(err.Error(), key, wrong), want)
	}
	if code := exitCodeOf(err); code != 1 {
		t.Errorf("exit code = %d, want 1", code)
	}
	if _, rerr := devicekey.Read(appdirs.DataDir()); !errors.Is(rerr, devicekey.ErrNotFound) {
		t.Errorf("a wrong key stored a device key: %v", rerr)
	}
	for _, out := range []string{stdout, stderr, err.Error()} {
		if strings.Contains(out, key) || strings.Contains(out, wrong) {
			t.Error("a recovery key appeared in the command output or error")
		}
	}
}
