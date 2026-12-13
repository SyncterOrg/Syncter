package main

import (
	"fmt"
	"os"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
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
				"path":        appdirs.VaultPath(),
				"generation":  rec.Generation,
				"kdf":         rec.KDF,
				"memoryKib":   rec.MemoryKiB,
				"iterations":  rec.Iterations,
				"parallelism": rec.Parallelism,
				"recovery":    rec.RecoveryEnvelope != nil,
				"passkey":     rec.Passkey != nil,
				"passkeyOnly": rec.PasskeyOnly,
				"updatedAt":   rec.UpdatedAt,
			})
		}
		printKV([][2]string{
			{"path", appdirs.VaultPath()},
			{"generation", fmt.Sprintf("%d", rec.Generation)},
			{"kdf", rec.KDF},
			{"memoryKib", fmt.Sprintf("%d", rec.MemoryKiB)},
			{"iterations", fmt.Sprintf("%d", rec.Iterations)},
			{"parallelism", fmt.Sprintf("%d", rec.Parallelism)},
			{"recovery", yesNo(rec.RecoveryEnvelope != nil)},
			{"passkey", yesNo(rec.Passkey != nil)},
			{"passkeyOnly", yesNo(rec.PasskeyOnly)},
			{"updatedAt", rec.UpdatedAt},
		})
		return nil
	},
}

var vaultInitRecovery bool

var vaultInitCmd = &cobra.Command{
	Use:   "init",
	Short: "Create the vault on a machine where the app was never set up",
	Long: "Create the vault on a machine where the app was never set up.\n" +
		"The password comes from SYNCTER_VAULT_PASSWORD, --vault-password-file, or a prompt.",
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		pw, err := vaultPassword(vaultPasswordFile, os.Getenv, false, nil)
		if err != nil {
			if pw, err = readNewSecret("Vault password", "SYNCTER_VAULT_PASSWORD"); err != nil {
				return err
			}
		}
		_, code, err := vault.Create(appdirs.VaultPath(), pw, vaultInitRecovery, vault.DefaultKDF)
		if err != nil {
			return err
		}
		if jsonFlag {
			out := map[string]any{"created": true, "path": appdirs.VaultPath()}
			if code != "" {
				out["recoveryCode"] = code
			}
			return printJSON(out)
		}
		lipgloss.Println(okStyle.Render("vault created at " + appdirs.VaultPath()))
		if code != "" {
			lipgloss.Println(dimStyle.Render(
				"Store this recovery code somewhere safe; it is shown once."))
			fmt.Println(code)
		}
		return nil
	},
}

var vaultCheckCmd = &cobra.Command{
	Use:   "check",
	Short: "Unlock the vault and count the stored keys",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		v, err := unlockVault()
		if err != nil {
			return err
		}
		count := len(v.BackupKeys())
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
	Short: "Manage the recovery code",
}

var vaultRecoveryEnableCmd = &cobra.Command{
	Use:   "enable",
	Short: "Create a recovery code for the vault",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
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

func init() {
	vaultCmd.AddCommand(vaultInitCmd, vaultStatusCmd, vaultCheckCmd, vaultPasswdCmd, vaultRecoveryCmd)
	vaultRecoveryCmd.AddCommand(vaultRecoveryEnableCmd, vaultRecoveryDisableCmd)
	vaultInitCmd.Flags().BoolVar(&vaultInitRecovery, "recovery", false, "also create a recovery code")
	vaultRecoveryDisableCmd.Flags().BoolVar(&vaultRecoveryYes, "yes", false, "confirm removing the recovery code")
}
