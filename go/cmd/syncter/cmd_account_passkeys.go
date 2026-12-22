package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/spf13/cobra"
)

// passkeysClient is the part of account.Service the passkey commands use.
type passkeysClient interface {
	PasskeyList() ([]account.PasskeyView, error)
	PasskeyRename(id, name string) (account.PasskeyView, error)
	PasskeyRemove(id, code string) error
}

// runPasskeysList prints the passkeys and security keys on the account.
func runPasskeysList(c passkeysClient, out io.Writer) error {
	list, err := c.PasskeyList()
	if err != nil {
		return err
	}
	lines := make([][2]string, 0, len(list))
	for _, p := range list {
		kind := "passkey"
		if p.Kind == "security_key" {
			kind = "security key"
		}
		keys := "second step only"
		if p.PRFCopy {
			keys = "opens keys"
		}
		lines = append(lines, [2]string{p.ID, fmt.Sprintf("%s · %s · %s", p.Name, kind, keys)})
	}
	return writeAccountResult(out, map[string]any{"passkeys": list}, lines)
}

// runPasskeysRename changes the name shown for a passkey.
func runPasskeysRename(c passkeysClient, id, name string, out io.Writer) error {
	p, err := c.PasskeyRename(id, name)
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"passkey": p}, [][2]string{
		{"passkey", p.ID},
		{"name", p.Name},
	})
}

// runPasskeysRemove deletes a passkey from the account. A server that wants a code
// from a second step for this gets one from code.
func runPasskeysRemove(c passkeysClient, id string, yes bool, code func() (string, error), out io.Writer) error {
	if !yes {
		list, err := c.PasskeyList()
		if err != nil {
			return err
		}
		name := id
		for _, p := range list {
			if p.ID == id {
				name = p.Name
			}
		}
		if err := confirmLoss(false, name+" no longer signs you in or opens your keys", ""); err != nil {
			return err
		}
	}
	err := c.PasskeyRemove(id, "")
	var ae *account.Error
	if errors.As(err, &ae) && ae.Code == "second_step_required" {
		typed, cerr := twoStepPrompts{code: code}.needCode()
		if cerr != nil {
			return cerr
		}
		err = c.PasskeyRemove(id, typed)
	}
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"success": true, "id": id}, [][2]string{
		{"removed", id},
	})
}

var accountPasskeysCmd = &cobra.Command{
	Use:   "passkeys",
	Short: "Passkeys and security keys on the account (adding one needs a phone, computer or browser)",
	Args:  cobra.NoArgs,
}

var accountPasskeysListCmd = &cobra.Command{
	Use:   "list",
	Short: "List passkeys and security keys",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runPasskeysList(svc, os.Stdout)
		})
	},
}

var accountPasskeysRenameCmd = &cobra.Command{
	Use:   "rename <id> <name>",
	Short: "Rename a passkey or security key",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runPasskeysRename(svc, args[0], strings.Join(args[1:], " "), os.Stdout)
		})
	},
}

var accountPasskeyYes bool

var accountPasskeysRemoveCmd = &cobra.Command{
	Use:   "remove <id>",
	Short: "Remove a passkey or security key",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runPasskeysRemove(svc, args[0], accountPasskeyYes, codeSource(), os.Stdout)
		})
	},
}

func init() {
	accountPasskeysRemoveCmd.Flags().BoolVar(&accountCodeStdin, "code-stdin", false, "read the second-step code from stdin")
	accountPasskeysRemoveCmd.Flags().BoolVar(&accountPasskeyYes, "yes", false, "remove without asking")
	accountPasskeysCmd.AddCommand(accountPasskeysListCmd, accountPasskeysRenameCmd, accountPasskeysRemoveCmd)
	accountCmd.AddCommand(accountPasskeysCmd)
}
