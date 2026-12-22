package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/spf13/cobra"
)

var (
	accountDeleteBackups bool
	accountDeleteYes     bool
)

var accountDeleteCmd = &cobra.Command{
	Use:   "delete [--delete-backups] [--yes]",
	Short: "Delete your Syncter account and its keys",
	Long: `Delete your account and its keys at once. There is no undo.

The review shows the workspaces you own (hand them over first), the storages
with your backups, and the backups on other devices. --delete-backups also
deletes the backups' data at storage; if one cannot be deleted, the account is
kept. You are asked to type the account's email; --yes skips the question for
scripts.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if _, err := unlockVault(); err != nil {
			return err
		}
		return runAccountDelete(accountDeleteOptions{
			deleteBackups: accountDeleteBackups,
			yes:           accountDeleteYes,
		}, os.Stdin, os.Stdout, accountDeleteEngine{email: func() (string, error) {
			st, err := engine.AccountService().Status()
			return st.Email, err
		}})
	},
}

// accountDeleteRunner is what the delete command needs: the review, the email of
// the account and the deletion itself. The real one calls the engine.
type accountDeleteRunner interface {
	Check() (json.RawMessage, error)
	Email() (string, error)
	Delete(deleteBackups bool) (json.RawMessage, error)
}

type accountDeleteOptions struct {
	deleteBackups bool
	yes           bool
}

// accountDeleteEngine calls the engine's account deletion exports.
type accountDeleteEngine struct {
	email func() (string, error)
}

func (accountDeleteEngine) Check() (json.RawMessage, error) {
	return session.ParseEnvelope(engine.AccountDeleteCheck("{}"))
}

func (e accountDeleteEngine) Email() (string, error) {
	return e.email()
}

func (accountDeleteEngine) Delete(deleteBackups bool) (json.RawMessage, error) {
	return session.ParseEnvelope(engine.AccountDelete(session.MustJSON(map[string]any{"deleteBackups": deleteBackups})))
}

// runAccountDelete shows the review, asks for the account's email unless yes is
// set, and deletes the account. Nothing is deleted when the review shows a
// workspace to hand over or the email does not match.
func runAccountDelete(opt accountDeleteOptions, in io.Reader, out io.Writer, r accountDeleteRunner) error {
	raw, err := r.Check()
	if err != nil {
		return err
	}
	var review struct {
		OwnedWorkspaces []struct {
			Name string `json:"name"`
		} `json:"ownedWorkspaces"`
		Storages             []string `json:"storages"`
		BackupsAtStorage     int      `json:"backupsAtStorage"`
		BackupsOnOtherDevice int      `json:"backupsOnOtherDevices"`
	}
	if err := json.Unmarshal(raw, &review); err != nil {
		return err
	}
	if len(review.OwnedWorkspaces) > 0 {
		names := make([]string, 0, len(review.OwnedWorkspaces))
		for _, ws := range review.OwnedWorkspaces {
			names = append(names, ws.Name)
		}
		return fmt.Errorf("hand over ownership of these workspaces first: %s", strings.Join(names, ", "))
	}
	if err := writeAccountDeleteReview(out, review.Storages, review.BackupsAtStorage, review.BackupsOnOtherDevice, opt.deleteBackups); err != nil {
		return err
	}

	if !opt.yes {
		email, err := r.Email()
		if err != nil {
			return err
		}
		// On stderr, so --json leaves only JSON on stdout.
		fmt.Fprint(os.Stderr, "Type the account email to delete the account: ")
		line, err := readStdinLine(in)
		if err != nil {
			return err
		}
		if !strings.EqualFold(strings.TrimSpace(line), strings.TrimSpace(email)) {
			return errors.New("the email does not match; the account was not deleted")
		}
	}

	if _, err := r.Delete(opt.deleteBackups); err != nil {
		var engineErr *session.EngineError
		if errors.As(err, &engineErr) && engineErr.Code == "BACKUPS_NOT_DELETED" {
			return fmt.Errorf("the account was kept, backups not deleted at storage: %s", engineErr.Message)
		}
		return err
	}
	return writeAccountResult(out, map[string]any{"deleted": true}, [][2]string{
		{"account deleted", "yes"},
	})
}

// writeAccountDeleteReview prints what the deletion does, before any question.
func writeAccountDeleteReview(out io.Writer, storages []string, atStorage, otherDevices int, deleteBackups bool) error {
	lines := [][2]string{
		{"storages with backups", strings.Join(storages, ", ")},
		{"backups at storage", fmt.Sprint(atStorage)},
		{"backups on other devices", fmt.Sprint(otherDevices)},
		{"delete backups at storage", yesNo(deleteBackups)},
	}
	if jsonFlag {
		return nil
	}
	for _, kv := range lines {
		if _, err := fmt.Fprintf(out, "%-26s %s\n", kv[0], kv[1]); err != nil {
			return err
		}
	}
	return nil
}

func init() {
	accountDeleteCmd.Flags().BoolVar(&accountDeleteBackups, "delete-backups", false, "also delete the backups' data at storage (not for team backups)")
	accountDeleteCmd.Flags().BoolVar(&accountDeleteYes, "yes", false, "skip the email question (for scripts)")
	accountCmd.AddCommand(accountDeleteCmd)
}
