package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sort"
	"strings"
	"time"

	"charm.land/huh/v2"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// confirmFlag turns a missing --yes into an actionable error.
func confirmFlag(yes bool, what string) error {
	if !yes {
		return fmt.Errorf("%s; pass --yes to confirm", what)
	}
	return nil
}

// canAsk reports whether a person can answer a question here. Tests replace it.
var canAsk = func() bool { return stdinIsTTY() && stderrIsTTY() }

// askLine asks on the terminal and reads one line. The question goes to stderr
// so stdout stays clean for pipes. Tests replace it.
var askLine = func(question string) (string, error) {
	fmt.Fprint(os.Stderr, question)
	return readStdinLine(os.Stdin)
}

// confirmLoss asks before something is lost that cannot be brought back. --yes
// answers it for scripts. Without a terminal and without --yes it refuses. With
// a name, the person types that name instead of "yes".
func confirmLoss(yes bool, lost, name string) error {
	if yes || !canAsk() {
		return confirmFlag(yes, lost)
	}
	want, question := "yes", lost+".\nType yes to go on: "
	if name != "" {
		want, question = name, lost+".\nType "+name+" to go on: "
	}
	answer, err := askLine(question)
	if err != nil {
		return err
	}
	if strings.TrimSpace(answer) != strings.TrimSpace(want) {
		return errors.New("stopped; nothing was changed")
	}
	return nil
}

// matchID turns an ID or its unique start, as the lists print it, into the full
// ID. kind names the thing in the error text.
func matchID(kind, ref string, ids []string) (string, error) {
	var matches []string
	for _, id := range ids {
		if id == ref {
			return id, nil
		}
		if len(ref) >= 4 && strings.HasPrefix(id, ref) {
			matches = append(matches, id)
		}
	}
	switch len(matches) {
	case 0:
		return "", fmt.Errorf("no %s matches %q", kind, ref)
	case 1:
		return matches[0], nil
	}
	return "", fmt.Errorf("%s id %q is ambiguous; give more characters", kind, ref)
}

// printData writes an engine data payload to stdout. With --json it is the
// raw JSON; otherwise an object becomes sorted "key  value" lines and any
// other JSON value is indented.
func printData(data json.RawMessage) error {
	if jsonFlag {
		return printJSON(data)
	}
	var obj map[string]json.RawMessage
	if err := json.Unmarshal(data, &obj); err == nil && obj != nil {
		keys := make([]string, 0, len(obj))
		for key := range obj {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		pairs := make([][2]string, 0, len(keys))
		for _, key := range keys {
			pairs = append(pairs, [2]string{key, renderScalar(obj[key])})
		}
		printKV(pairs)
		return nil
	}
	var buf bytes.Buffer
	if err := json.Indent(&buf, data, "", "  "); err != nil {
		fmt.Println(string(data))
		return nil
	}
	fmt.Println(buf.String())
	return nil
}

// renderScalar formats one JSON value for a "key  value" line: strings,
// numbers and booleans plainly, everything else as compact JSON.
func renderScalar(raw json.RawMessage) string {
	var s string
	if err := json.Unmarshal(raw, &s); err == nil {
		return s
	}
	var b bool
	if err := json.Unmarshal(raw, &b); err == nil {
		return fmt.Sprintf("%t", b)
	}
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) > 0 && (trimmed[0] == '-' || (trimmed[0] >= '0' && trimmed[0] <= '9')) {
		return string(trimmed)
	}
	var buf bytes.Buffer
	if err := json.Compact(&buf, trimmed); err != nil {
		return string(trimmed)
	}
	return buf.String()
}

// compactJSON re-encodes raw JSON without whitespace; invalid input is
// returned unchanged so a caller never loses data it cannot parse.
func compactJSON(raw json.RawMessage) string {
	var buf bytes.Buffer
	if err := json.Compact(&buf, raw); err != nil {
		return string(raw)
	}
	return buf.String()
}

// readSecret reads a secret from the environment, or asks on the terminal
// when both stdin and stderr allow it.
func readSecret(title, envVar string) (string, error) {
	if v := os.Getenv(envVar); v != "" {
		return v, nil
	}
	if stdinIsTTY() && stderrIsTTY() {
		var secret string
		field := huh.NewInput().
			Title(title).
			EchoMode(huh.EchoModePassword).
			Value(&secret)
		if err := huh.NewForm(huh.NewGroup(field)).WithOutput(os.Stderr).Run(); err != nil {
			return "", err
		}
		return secret, nil
	}
	return "", fmt.Errorf("%s required: set %s", title, envVar)
}

// readNewSecret reads a new secret from the environment, or asks for it
// twice interactively so a typo cannot lock the user out.
func readNewSecret(title, envVar string) (string, error) {
	if v := os.Getenv(envVar); v != "" {
		return v, nil
	}
	if !stdinIsTTY() || !stderrIsTTY() {
		return "", fmt.Errorf("%s required: set %s", title, envVar)
	}
	var first, second string
	enter := huh.NewInput().
		Title(title).
		EchoMode(huh.EchoModePassword).
		Value(&first)
	repeat := huh.NewInput().
		Title("Repeat " + title).
		EchoMode(huh.EchoModePassword).
		Value(&second)
	if err := huh.NewForm(huh.NewGroup(enter, repeat)).WithOutput(os.Stderr).Run(); err != nil {
		return "", err
	}
	if first != second {
		return "", errors.New("entries do not match")
	}
	return first, nil
}

// unlockVault opens the vault for a command. A password-free vault opens with
// the device key. A vault that still has a password converts once: the
// password comes from SYNCTER_VAULT_PASSWORD, --vault-password-file or a prompt.
func unlockVault() (*vault.Vault, error) {
	v, recoveryKey, err := openVault()
	if err != nil || recoveryKey == "" {
		return v, err
	}
	const converted = "This vault now opens with this device's key. Its password is no longer used."
	if stderrIsTTY() {
		printNewRecoveryKey(recoveryKey, converted+" Save this recovery key now. It is shown once.")
	} else {
		// A service writes stderr to its log, where a key must not stand.
		fmt.Fprintln(os.Stderr, converted+" Make a recovery key for it with: syncter vault recovery renew")
	}
	return v, nil
}

// openVault opens the vault. Opening a vault that still has a password takes the
// password away and returns the vault's new recovery key.
func openVault() (v *vault.Vault, recoveryKey string, err error) {
	path := appdirs.VaultPath()
	rec, err := vault.Load(path)
	if err != nil {
		return nil, "", err
	}
	if rec.Passwordless {
		if passwordSet() {
			fmt.Fprintln(os.Stderr, "note: this vault opens with the device key; the vault password is ignored.")
		}
		v, err := engine.OpenDeviceKeyVault(path)
		if err != nil {
			return nil, "", err
		}
		finishRecoveryKeyRemovals(v)
		return v, "", nil
	}
	pw, err := vaultPassword(vaultPasswordFile, os.Getenv,
		stdinIsTTY() && stderrIsTTY(), promptVaultPassword)
	if err != nil {
		return nil, "", err
	}
	recoveryKey, v, err = engine.ConvertPasswordVault(path, pw, nil)
	return v, recoveryKey, err
}

// finishRecoveryKeyRemovals removes old recovery keys still pending, but does not hold
// the command up when a backup's storage is slow or away. What is left waits for the
// next command.
func finishRecoveryKeyRemovals(v *vault.Vault) {
	select {
	case <-engine.StartRecoveryKeyRemovals(v):
	case <-time.After(3 * time.Second):
	}
}

// passwordSet reports whether a vault password was given by environment or file.
func passwordSet() bool {
	return os.Getenv("SYNCTER_VAULT_PASSWORD") != "" || vaultPasswordFile != ""
}
