package main

import (
	"bufio"
	"errors"
	"fmt"
	"io"
	"os"
	"strconv"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

// accountKeysClient is the part of account.Service the commands use that make an
// account, set a forgotten password and open the account's keys.
type accountKeysClient interface {
	SignUp(account.SignUpInput) (account.SignUpResult, error)
	ConfirmEmail(code string) (account.ConfirmResult, error)
	ResendCode() (account.ResendResult, error)
	RequestPasswordReset(email, serverURL string) (account.CodeSentResult, error)
	ResetPassword(account.ResetPasswordInput) error
	Unlock() error
	UnlockWithPassword(password string) error
	UnlockWithRecoveryKey(recoveryKey string) error
	RequestApproval() (account.ApprovalRequest, error)
	ApprovalStatus(id string) (account.ApprovalStatusResult, error)
	StartOverCode() (account.CodeSentResult, error)
	StartOver(account.StartOverInput) (account.StartOverResult, error)
	RenewRecoveryKey() (string, error)
	TryPreviousRecoveryKey(recoveryKey string) (account.PreviousKeys, error)
	RenameDevice(id, name string) (account.Device, error)
	ListDevices() ([]account.Device, error)
	Pass() (account.PassResult, error)
}

// secretReader supplies one password, key or code. label is the question on a
// terminal.
type secretReader func(label string) (string, error)

// accountSecrets reads what a command asks for: one line of stdin each when
// fromStdin is set, else the terminal without echo. It is nil when there is neither.
func accountSecrets(fromStdin bool) secretReader {
	if fromStdin {
		in := bufio.NewReader(os.Stdin)
		return func(string) (string, error) { return readStdinLine(in) }
	}
	if !stdinIsTTY() || !stderrIsTTY() {
		return nil
	}
	return readTerminalSecret
}

// newPassword reads a new password. On a terminal it is typed twice, so a typo
// cannot lock the person out.
func (ask secretReader) newPassword(fromStdin bool) (string, error) {
	first, err := ask("New account password: ")
	if err != nil {
		return "", err
	}
	if first == "" {
		return "", errors.New("no password given")
	}
	if fromStdin {
		return first, nil
	}
	second, err := ask("Repeat the new password: ")
	if err != nil {
		return "", err
	}
	if first != second {
		return "", errors.New("entries do not match")
	}
	return first, nil
}

// accountErrorCode is the code of an account error, or "" for any other error.
func accountErrorCode(err error) string {
	var ae *account.Error
	if errors.As(err, &ae) {
		return ae.Code
	}
	return ""
}

// printAccountRecoveryKey shows a new recovery key of the account once.
func printAccountRecoveryKey(key string) {
	printNewRecoveryKey(key, "Save this recovery key now. It is shown once and opens your keys on another device.\n"+
		"When it is saved, run: syncter account recovery-key saved")
}

const codeSentText = "A code was sent to your email."

// runAccountCreate makes an account. Without a terminal it ends after the code is
// sent, and confirm-email finishes it.
func runAccountCreate(c accountKeysClient, opt signInOptions, ask secretReader, out, status io.Writer) error {
	if opt.Email == "" {
		return errors.New("--email is required")
	}
	if ask == nil {
		return errors.New("the password needs a terminal: run in a terminal, or pass --password-stdin")
	}
	password, err := ask.newPassword(opt.PasswordStdin)
	if err != nil {
		return err
	}
	if opt.DeviceName == "" {
		opt.DeviceName = defaultDeviceName()
	}
	res, err := c.SignUp(account.SignUpInput{
		Email: opt.Email, Password: password, DeviceName: opt.DeviceName, ServerURL: opt.Server,
	})
	if err != nil {
		return err
	}
	if res.EmailCodeSent {
		fmt.Fprintln(status, codeSentText)
	}
	switch {
	case !res.EmailCodeSent:
		fmt.Fprintln(status, "The account is made, but its code could not be sent. Get a new one with: syncter account confirm-email --resend")
	case opt.PasswordStdin:
		fmt.Fprintln(status, "Finish the account with: syncter account confirm-email --code-stdin")
	default:
		if err := confirmEmail(c, ask, out); err != nil {
			fmt.Fprintln(status, "The account is made. Finish it with: syncter account confirm-email")
			return err
		}
		return nil
	}
	return writeAccountResult(out, map[string]any{"created": true, "emailConfirmed": false}, [][2]string{
		{"account made", "yes"},
		{"email confirmed", "no"},
	})
}

// runAccountConfirmEmail finishes a new account with the code from its email.
// resend sends a new code first.
func runAccountConfirmEmail(c accountKeysClient, resend bool, ask secretReader, out, status io.Writer) error {
	if resend {
		sent, err := c.ResendCode()
		if err != nil {
			return err
		}
		if !sent.EmailCodeSent {
			return errors.New("this email is confirmed already")
		}
		fmt.Fprintln(status, codeSentText)
		if ask == nil {
			return writeAccountResult(out, sent, [][2]string{{"code valid for", fmt.Sprintf("%d seconds", sent.ExpiresIn)}})
		}
	}
	if ask == nil {
		return errors.New("the code needs a terminal: run in a terminal, or pass --code-stdin")
	}
	return confirmEmail(c, ask, out)
}

func confirmEmail(c accountKeysClient, ask secretReader, out io.Writer) error {
	code, err := ask("Code from the email: ")
	if err != nil {
		return err
	}
	res, err := c.ConfirmEmail(code)
	if err != nil {
		return err
	}
	if res.RecoveryKey != "" {
		printAccountRecoveryKey(res.RecoveryKey)
	}
	return writeAccountResult(out, map[string]any{"created": true, "emailConfirmed": res.EmailVerified, "setupDone": res.SetupDone}, [][2]string{
		{"email confirmed", yesNo(res.EmailVerified)},
		{"keys made", yesNo(res.SetupDone)},
	})
}

// passwordResetOptions are the flags of password reset.
type passwordResetOptions struct {
	Server, Email string
	// TwoStep names the second step when the account has one: app, email or backup-code.
	TwoStep string
	// CodeStdin takes the code, the new password and a second-step code from stdin.
	// No new code is sent then.
	CodeStdin bool
}

// runAccountPasswordReset sets a new password with a code from the account's
// email. Without a terminal it only sends the code.
func runAccountPasswordReset(c accountKeysClient, opt passwordResetOptions, ask secretReader, out, status io.Writer) error {
	if opt.Email == "" {
		return errors.New("--email is required")
	}
	method := secondStepMethods[opt.TwoStep]
	if method == "" || method == "device" {
		return fmt.Errorf("--two-step must be app, email or backup-code, got %q", opt.TwoStep)
	}
	if !opt.CodeStdin {
		sent, err := c.RequestPasswordReset(opt.Email, opt.Server)
		if err != nil {
			return err
		}
		fmt.Fprintf(status, "If %s has an account, a code was sent to it.\n", opt.Email)
		if ask == nil {
			fmt.Fprintln(status, "Set the new password with: syncter account password reset --code-stdin")
			return writeAccountResult(out, sent, [][2]string{{"code valid for", fmt.Sprintf("%d seconds", sent.ExpiresIn)}})
		}
	}
	code, err := ask("Code from the email: ")
	if err != nil {
		return err
	}
	password, err := ask.newPassword(opt.CodeStdin)
	if err != nil {
		return err
	}
	in := account.ResetPasswordInput{Email: opt.Email, Code: code, Password: password, ServerURL: opt.Server}
	err = c.ResetPassword(in)
	if accountErrorCode(err) == "mfa_required" {
		// The code from the email is the email step, so that one asks for no other.
		if in.MFAMethod = method; method != "email" {
			if in.MFACode, err = ask("Two-factor code: "); err != nil {
				return err
			}
		}
		err = c.ResetPassword(in)
	}
	if err != nil {
		return err
	}
	fmt.Fprintf(status, "Sign in with: syncter account sign-in --email %s\n", opt.Email)
	return writeAccountResult(out, map[string]any{"passwordChanged": true}, [][2]string{{"password changed", "yes"}})
}

// runAccountUnlock opens the account's keys on this computer. with is device,
// password or recovery-key; empty takes only what this computer has already.
func runAccountUnlock(c accountKeysClient, with string, ask secretReader, out, status io.Writer) error {
	switch with {
	case "", "device", "password", "recovery-key":
	default:
		return fmt.Errorf("--with must be device, password or recovery-key, got %q", with)
	}
	err := c.Unlock()
	if err != nil {
		if ask == nil && (with == "password" || with == "recovery-key") {
			return errors.New("this needs a terminal: run in a terminal, or pass --secret-stdin")
		}
		switch with {
		case "device":
			err = unlockByApproval(c, status)
		case "password":
			var password string
			if password, err = ask("Syncter account password: "); err == nil {
				err = c.UnlockWithPassword(password)
			}
		case "recovery-key":
			var key string
			if key, err = ask("Recovery key: "); err == nil {
				err = c.UnlockWithRecoveryKey(key)
			}
		default:
			if accountErrorCode(err) == "device_copy_missing" {
				return errors.New("your keys are not on this computer yet; open them with --with device, --with password or --with recovery-key")
			}
		}
	}
	if err != nil {
		return err
	}
	// The backups made here before sign-in move into the account now.
	if err := waitForPass(c); err != nil && !accountPassQuiet(err) {
		fmt.Fprintf(status, "Your keys are open, but not everything is up to date yet: %v\n", err)
	}
	return writeAccountResult(out, map[string]any{"bundleOpen": true}, [][2]string{{"keys open", "yes"}})
}

// unlockByApproval asks the account's other devices for the keys. The number to
// pick on them is shown on status while the command waits.
func unlockByApproval(c accountKeysClient, status io.Writer) error {
	req, err := c.RequestApproval()
	if err != nil {
		return err
	}
	fmt.Fprintf(status, "Approve this computer on another device. Pick %s there.\n", req.Number)
	for {
		st, err := c.ApprovalStatus(req.ApprovalID)
		switch {
		case accountErrorCode(err) == "network_error": // the wait goes on
		case err != nil:
			return err
		case st.Status == "approved" && st.BundleOpen:
			return nil
		case st.Status == "approved":
			return errors.New("This computer was approved, but its keys did not open. Try again.")
		case st.Status == "denied":
			return errors.New("This computer was not approved on the other device.")
		}
		if st.Status == "expired" || (req.ExpiresAt > 0 && time.Now().Unix() >= req.ExpiresAt) {
			return errors.New("The request expired. Start again.")
		}
		time.Sleep(tapPollInterval)
	}
}

// startOverOptions are the flags of start-over.
type startOverOptions struct {
	Yes bool
	// TwoStep names the second step when the account has one: app or backup-code.
	TwoStep string
	// CodeStdin takes the code and a second-step code from stdin. No new code is
	// sent then.
	CodeStdin bool
}

// runAccountStartOver gives the account new keys when nothing opens the old ones.
// Without a terminal it only sends the code.
func runAccountStartOver(c accountKeysClient, opt startOverOptions, ask secretReader, out, status io.Writer) error {
	method := secondStepMethods[opt.TwoStep]
	if method != "totp" && method != "recovery_code" {
		return fmt.Errorf("--two-step must be app or backup-code, got %q", opt.TwoStep)
	}
	if err := c.Unlock(); err == nil {
		return account.Fail("start_over_not_needed")
	} else if accountErrorCode(err) == "not_signed_in" {
		return err
	}
	if err := confirmLoss(opt.Yes, "your account gets new keys, and your earlier backups stay locked until you find your old recovery key", ""); err != nil {
		return err
	}
	if !opt.CodeStdin {
		sent, err := c.StartOverCode()
		if err != nil {
			return err
		}
		fmt.Fprintln(status, codeSentText)
		if ask == nil {
			fmt.Fprintln(status, "Go on with: syncter account start-over --yes --code-stdin")
			return writeAccountResult(out, sent, [][2]string{{"code valid for", fmt.Sprintf("%d seconds", sent.ExpiresIn)}})
		}
	}
	code, err := ask("Code from the email: ")
	if err != nil {
		return err
	}
	in := account.StartOverInput{Code: code}
	res, err := c.StartOver(in)
	if accountErrorCode(err) == "mfa_required" {
		in.MFAMethod = method
		if in.MFACode, err = ask("Two-factor code: "); err != nil {
			return err
		}
		res, err = c.StartOver(in)
	}
	if err != nil {
		return err
	}
	printAccountRecoveryKey(res.RecoveryKey)
	return writeAccountResult(out, map[string]any{"startedOver": true, "bundleOpen": true}, [][2]string{{"keys open", "yes"}})
}

// runAccountRecoveryRenew makes a new recovery key for the account.
func runAccountRecoveryRenew(c accountKeysClient, yes bool, out io.Writer) error {
	if err := confirmLoss(yes, "the recovery key you saved before stops working", ""); err != nil {
		return err
	}
	key, err := c.RenewRecoveryKey()
	if err != nil {
		return err
	}
	printAccountRecoveryKey(key)
	return writeAccountResult(out, map[string]any{"renewed": true}, [][2]string{{"recovery key renewed", "yes"}})
}

// runAccountRecoveryTryOld opens the backups from before Start over with their
// recovery key.
func runAccountRecoveryTryOld(c accountKeysClient, ask secretReader, out io.Writer) error {
	if ask == nil {
		return errors.New("this needs a terminal: run in a terminal, or pass --secret-stdin")
	}
	key, err := ask("Old recovery key: ")
	if err != nil {
		return err
	}
	res, err := c.TryPreviousRecoveryKey(key)
	if err != nil {
		return err
	}
	return writeAccountResult(out, res, [][2]string{
		{"backups this key opens", strconv.Itoa(res.BackupCount)},
		{"backups added", strconv.Itoa(len(res.RestoredBackups))},
	})
}

// runAccountDeviceRename changes the name shown for a device of the account.
func runAccountDeviceRename(c accountKeysClient, ref, name string, out io.Writer) error {
	devices, err := c.ListDevices()
	if err != nil {
		return err
	}
	ids := make([]string, 0, len(devices))
	for _, d := range devices {
		ids = append(ids, d.ID)
	}
	id, err := matchID("device", ref, ids)
	if err != nil {
		return err
	}
	d, err := c.RenameDevice(id, name)
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"device": d}, [][2]string{
		{"device", shortID(d.ID)},
		{"name", d.Name},
	})
}

// Command wiring.

var (
	accountResend        bool
	accountResetTwoStep  string
	accountUnlockWith    string
	accountSecretStdin   bool
	accountStartOverYes  bool
	accountStartOverStep string
	accountRecoveryYes   bool
)

var accountCreateCmd = &cobra.Command{
	Use:   "create",
	Short: "Create a Syncter account and sign this computer in",
	Long: `Create an account and sign this computer in. A code goes to the email address
and is asked for on the terminal. With --password-stdin the command ends after
the code is sent; finish with 'syncter account confirm-email --code-stdin'.
The account's recovery key is shown once, on stderr.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountCreate(svc, signInOptions{
				Server: accountServer, Email: accountEmail, DeviceName: accountDeviceName,
				PasswordStdin: accountPasswordStdin,
			}, accountSecrets(accountPasswordStdin), os.Stdout, os.Stderr)
		})
	},
}

var accountConfirmEmailCmd = &cobra.Command{
	Use:   "confirm-email",
	Short: "Finish a new account with the code from its email",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountConfirmEmail(svc, accountResend, accountSecrets(accountCodeStdin), os.Stdout, os.Stderr)
		})
	},
}

var accountPasswordResetCmd = &cobra.Command{
	Use:   "reset",
	Short: "Set a new password when you forgot yours",
	Long: `Set a new password with a code from the account's email. This computer need not
be signed in. Without a terminal the command only sends the code; run it again
with --code-stdin to give the code, the new password and, when the account has a
second step, its code, one per line.

The new password signs in, but it opens your keys only after another device or
the recovery key opened them once. See 'syncter account unlock'.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return runAccountPasswordReset(engine.AccountService(), passwordResetOptions{
			Server: accountServer, Email: accountEmail, TwoStep: accountResetTwoStep, CodeStdin: accountCodeStdin,
		}, accountSecrets(accountCodeStdin), os.Stdout, os.Stderr)
	},
}

var accountUnlockCmd = &cobra.Command{
	Use:   "unlock",
	Short: "Open the account's keys on this computer",
	Long: `Open the account's keys on this computer after sign-in, when 'syncter account
status' says they are not open. --with device asks your other devices: the command
shows a number, and you pick it there. --with password and --with recovery-key ask
for it on the terminal without echo, or read it from stdin with --secret-stdin.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountUnlock(svc, accountUnlockWith, accountSecrets(accountSecretStdin), os.Stdout, os.Stderr)
		})
	},
}

var accountStartOverCmd = &cobra.Command{
	Use:   "start-over",
	Short: "Give the account new keys when nothing opens the old ones",
	Long: `Give the account new keys. Use this only when no other device, password,
passkey or recovery key opens the old ones. Nothing is deleted: your earlier
backups stay locked until you find your old recovery key, and workspace backups
come back from your team.

A code goes to the account's email. Without a terminal the command only sends
it; run it again with --code-stdin to give the code and, when the account has a
second step, its code, one per line. The new recovery key is shown once, on stderr.
The command asks first; --yes skips the question.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountStartOver(svc, startOverOptions{
				Yes: accountStartOverYes, TwoStep: accountStartOverStep, CodeStdin: accountCodeStdin,
			}, accountSecrets(accountCodeStdin), os.Stdout, os.Stderr)
		})
	},
}

var accountRecoveryCmd = &cobra.Command{
	Use:   "recovery-key",
	Short: "Manage the account's recovery key",
	Args:  cobra.NoArgs,
}

var accountRecoveryRenewCmd = &cobra.Command{
	Use:   "renew",
	Short: "Make a new recovery key and stop the old one",
	Long: `Make a new recovery key for the account. The old one stops working. The new key
is shown once, on stderr. The command asks first; --yes skips the question.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountRecoveryRenew(svc, accountRecoveryYes, os.Stdout)
		})
	},
}

var accountRecoverySavedCmd = &cobra.Command{
	Use:   "saved",
	Short: "Say that you saved the recovery key",
	Long: `Say that you saved the account's recovery key. The recovery key this computer had
before it signed in then stops working for your backups.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if _, err := unlockVault(); err != nil {
			return err
		}
		data, err := parseEnvelope(engine.AccountConfirmRecoveryKeySaved("{}"))
		if err != nil {
			return err
		}
		return writeAccountResult(os.Stdout, data, [][2]string{{"recovery key saved", "yes"}})
	},
}

var accountRecoveryTryOldCmd = &cobra.Command{
	Use:   "try-old",
	Short: "Open backups from before Start over with their recovery key",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountRecoveryTryOld(svc, accountSecrets(accountSecretStdin), os.Stdout)
		})
	},
}

var accountDevicesRenameCmd = &cobra.Command{
	Use:   "rename <device-id> <name>",
	Short: "Rename a device of this account",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountDeviceRename(svc, args[0], args[1], os.Stdout)
		})
	},
}

func init() {
	const serverUsage = "Syncter server address (https://, or http:// on this computer or a private network)"
	for _, c := range []*cobra.Command{accountCreateCmd, accountPasswordResetCmd} {
		c.Flags().StringVar(&accountServer, "server", defaultAccountServer, serverUsage)
		c.Flags().StringVar(&accountEmail, "email", "", "account email (required)")
	}
	accountCreateCmd.Flags().StringVar(&accountDeviceName, "device-name", "", "name for this computer in the account's device list (default: this computer's host name)")
	accountCreateCmd.Flags().BoolVar(&accountPasswordStdin, "password-stdin", false, "read the password from stdin instead of the terminal")
	accountConfirmEmailCmd.Flags().BoolVar(&accountResend, "resend", false, "send a new code first")
	accountConfirmEmailCmd.Flags().BoolVar(&accountCodeStdin, "code-stdin", false, "read the code from stdin instead of the terminal")
	accountPasswordResetCmd.Flags().StringVar(&accountResetTwoStep, "two-step", "app", "second step to use when the account has one: app, email or backup-code")
	accountPasswordResetCmd.Flags().BoolVar(&accountCodeStdin, "code-stdin", false, "read the code, the new password and a second-step code from stdin, one per line")
	accountUnlockCmd.Flags().StringVar(&accountUnlockWith, "with", "", "open the keys with device, password or recovery-key")
	accountStartOverCmd.Flags().BoolVar(&accountStartOverYes, "yes", false, "start over without asking")
	accountStartOverCmd.Flags().StringVar(&accountStartOverStep, "two-step", "app", "second step to use when the account has one: app or backup-code")
	accountStartOverCmd.Flags().BoolVar(&accountCodeStdin, "code-stdin", false, "read the code and a second-step code from stdin, one per line")
	accountRecoveryRenewCmd.Flags().BoolVar(&accountRecoveryYes, "yes", false, "renew without asking")
	for _, c := range []*cobra.Command{accountUnlockCmd, accountRecoveryTryOldCmd} {
		c.Flags().BoolVar(&accountSecretStdin, "secret-stdin", false, "read the password or recovery key from stdin instead of the terminal")
	}
	accountRecoveryCmd.AddCommand(accountRecoveryRenewCmd, accountRecoverySavedCmd, accountRecoveryTryOldCmd)
	accountPasswordCmd.AddCommand(accountPasswordResetCmd)
	accountDevicesCmd.AddCommand(accountDevicesRenameCmd)
	accountCmd.AddCommand(accountCreateCmd, accountConfirmEmailCmd, accountUnlockCmd, accountStartOverCmd, accountRecoveryCmd)
}
