package main

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"

	"charm.land/huh/v2"
	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/spf13/cobra"
)

var vaultCmd = &cobra.Command{
	Use:   "vault",
	Short: "Inspect and manage the encrypted vault",
}

var vaultStatusCmd = &cobra.Command{
	Use:   "status",
	Short: "Show vault status without unlocking it",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		rec, err := vault.Load(appdirs.VaultPath())
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]any{
				"path":         appdirs.VaultPath(),
				"generation":   rec.Generation,
				"kdf":          rec.KDF,
				"memoryKib":    rec.MemoryKiB,
				"iterations":   rec.Iterations,
				"parallelism":  rec.Parallelism,
				"passwordless": rec.Passwordless,
				"recovery":     rec.RecoveryEnvelope != nil || rec.DeviceRecovery != nil,
				"passkey":      rec.Passkey != nil,
				"passkeyOnly":  rec.PasskeyOnly,
				"updatedAt":    rec.UpdatedAt,
			})
		}
		printKV([][2]string{
			{"path", appdirs.VaultPath()},
			{"generation", fmt.Sprintf("%d", rec.Generation)},
			{"kdf", rec.KDF},
			{"memoryKib", fmt.Sprintf("%d", rec.MemoryKiB)},
			{"iterations", fmt.Sprintf("%d", rec.Iterations)},
			{"parallelism", fmt.Sprintf("%d", rec.Parallelism)},
			{"passwordless", yesNo(rec.Passwordless)},
			{"recovery", yesNo(rec.RecoveryEnvelope != nil || rec.DeviceRecovery != nil)},
			{"passkey", yesNo(rec.Passkey != nil)},
			{"passkeyOnly", yesNo(rec.PasskeyOnly)},
			{"updatedAt", rec.UpdatedAt},
		})
		return nil
	},
}

var vaultInitCmd = &cobra.Command{
	Use:   "init",
	Short: "Create the vault on a machine where the app was never set up",
	Long: "Create the vault on a machine where the app was never set up.\n" +
		"The vault has no password. This device's key opens it: the engine keeps the key in\n" +
		"the macOS Keychain or Windows Credential Manager, or in a file only you can read on Linux.\n" +
		"The recovery key is printed once, on stderr. Save it: it reopens the vault on another device.",
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		path := appdirs.VaultPath()
		recoveryKey, err := engine.CreateDeviceKeyVault(path)
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]any{"created": true, "path": path, "recoveryKey": recoveryKey})
		}
		lipgloss.Println(okStyle.Render("vault created at " + path))
		printNewRecoveryKey(recoveryKey,
			"Save this recovery key now. It is shown once and reopens this vault on another device.")
		return nil
	},
}

var vaultRecoverCmd = &cobra.Command{
	Use:   "recover",
	Short: "Open the vault with its recovery key on a device that lost its device key",
	Long: "Open the password-free vault with its recovery key, and make a new device key\n" +
		"for this device. The recovery key is read from the terminal, or from stdin when\n" +
		"stdin is not a terminal.",
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		key, err := readRecoveryKey()
		if err != nil {
			return err
		}
		v, err := engine.ReopenVaultWithRecoveryKey(appdirs.VaultPath(), key, nil)
		if err != nil {
			return err
		}
		_, _ = engine.FinishRecoveryKeyRemovals(v)
		if jsonFlag {
			return printJSON(map[string]any{"opened": true})
		}
		lipgloss.Println(okStyle.Render("vault opened; this device has a new device key"))
		return nil
	},
}

var vaultCheckCmd = &cobra.Command{
	Use:   "check",
	Short: "Unlock the vault and count the stored keys",
	Long:  "Unlock the vault and count the backup keys this device can use: those in the vault and, signed in, those in the account.",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		v, err := unlockVault()
		if err != nil {
			return err
		}
		keys := map[string]bool{}
		for id := range v.BackupKeys() {
			keys[id] = true
		}
		// Signed in, the account keeps the keys and the vault holds none.
		if st, err := store.Open(appdirs.DatabasePath()); err == nil {
			defer st.Close()
			repos, err := st.Repositories()
			if err != nil {
				return err
			}
			for _, repo := range repos {
				if _, err := engine.BackupKey(v, repo.ID); err == nil {
					keys[repo.ID] = true
				}
			}
		}
		count := len(keys)
		if jsonFlag {
			return printJSON(map[string]any{"unlocked": true, "repositoryKeys": count})
		}
		lipgloss.Println(okStyle.Render(
			fmt.Sprintf("vault unlocked; %d repository keys", count)))
		return nil
	},
}

var vaultPasswdCmd = &cobra.Command{
	Use:   "passwd",
	Short: "Change the vault password",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := refusePasswordless(); err != nil {
			return err
		}
		v, err := unlockVault()
		if err != nil {
			return err
		}
		newPassword, err := readNewSecret("New vault password", "SYNCTER_NEW_VAULT_PASSWORD")
		if err != nil {
			return err
		}
		if err := v.ChangePassword(newPassword); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]any{"changed": true})
		}
		lipgloss.Println(okStyle.Render("vault password changed"))
		return nil
	},
}

var vaultRecoveryCmd = &cobra.Command{
	Use:   "recovery",
	Short: "Manage the recovery code of a vault that still has a password",
}

var vaultRecoveryEnableCmd = &cobra.Command{
	Use:   "enable",
	Short: "Create a recovery code for the vault",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := refusePasswordless(); err != nil {
			return err
		}
		v, err := unlockVault()
		if err != nil {
			return err
		}
		code, err := v.EnableRecovery()
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"recoveryCode": code})
		}
		lipgloss.Println(dimStyle.Render(
			"Store this recovery code somewhere safe; it is shown once."))
		fmt.Println(code)
		return nil
	},
}

var vaultRecoveryDisableCmd = &cobra.Command{
	Use:   "disable",
	Short: "Remove the recovery code",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := refusePasswordless(); err != nil {
			return err
		}
		if err := confirmFlag(vaultRecoveryYes,
			"disable recovery removes the recovery code"); err != nil {
			return err
		}
		v, err := unlockVault()
		if err != nil {
			return err
		}
		if err := v.DisableRecovery(); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]any{"recovery": false})
		}
		lipgloss.Println(okStyle.Render("recovery disabled"))
		return nil
	},
}

var vaultRecoveryYes bool

// refusePasswordless stops the password commands on a password-free vault,
// which has no password to change and always keeps its recovery key.
func refusePasswordless() error {
	rec, err := vault.Load(appdirs.VaultPath())
	if err != nil {
		return err
	}
	if rec.Passwordless {
		return errors.New("this vault has no password; it opens with this device's key")
	}
	return nil
}

// printNewRecoveryKey shows a new recovery key once. It goes to stderr so the
// output on stdout stays clean for pipes.
func printNewRecoveryKey(key, note string) {
	fmt.Fprintln(os.Stderr, note)
	fmt.Fprintln(os.Stderr, key)
}

// readRecoveryKey asks for the recovery key on a terminal, or reads one line
// from stdin when stdin is not a terminal.
func readRecoveryKey() (string, error) {
	if stdinIsTTY() && stderrIsTTY() {
		var key string
		field := huh.NewInput().Title("Recovery key").Value(&key)
		if err := huh.NewForm(huh.NewGroup(field)).WithOutput(os.Stderr).Run(); err != nil {
			return "", err
		}
		return strings.TrimSpace(key), nil
	}
	line, err := bufio.NewReader(os.Stdin).ReadString('\n')
	if err != nil && !(errors.Is(err, io.EOF) && line != "") {
		return "", errors.New("no recovery key on stdin")
	}
	return strings.TrimSpace(line), nil
}

func init() {
	vaultCmd.AddCommand(vaultInitCmd, vaultRecoverCmd, vaultStatusCmd, vaultCheckCmd, vaultPasswdCmd, vaultRecoveryCmd)
	vaultRecoveryCmd.AddCommand(vaultRecoveryEnableCmd, vaultRecoveryDisableCmd)
	vaultRecoveryDisableCmd.Flags().BoolVar(&vaultRecoveryYes, "yes", false, "confirm removing the recovery code")
}
