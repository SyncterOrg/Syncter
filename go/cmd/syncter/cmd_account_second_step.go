package main

import (
	"errors"
	"fmt"
	"io"
	"os"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/spf13/cobra"
)

// tapPollInterval is how often a waiting sign-in asks whether its tap was answered.
var tapPollInterval = 2 * time.Second

// secondStepMethods maps the command's names to the server's method names.
var secondStepMethods = map[string]string{
	"app":         "totp",
	"email":       "email",
	"device":      "device",
	"backup-code": "recovery_code",
}

// runAccountSecondStep finishes a sign-in that asks for a second step. want is one
// of app, email, device or backup-code; empty picks the first step the server
// offered. A device tap needs no code and no terminal: the number is shown on
// status, and the sign-in waits for the answer on the other device.
func runAccountSecondStep(c accountClient, want string, offered []string, code func() (string, error), status io.Writer) (account.SignInResult, error) {
	method, err := pickSecondStep(want, offered)
	if err != nil {
		return account.SignInResult{}, err
	}
	if method == "device" {
		return runSignInTap(c, status)
	}
	if code == nil {
		return account.SignInResult{}, errors.New("this account uses two-factor sign-in: run sign-in in a terminal to enter the code, or pass --code-stdin")
	}
	if method == "email" {
		if _, err := c.SignInSendEmailCode(); err != nil {
			return account.SignInResult{}, err
		}
		fmt.Fprintln(status, "A code was sent to your email.")
	}
	value, err := code()
	if err != nil {
		return account.SignInResult{}, err
	}
	return c.SignInMFA(value, method)
}

// pickSecondStep returns the server's method name for the step the person asked
// for, or for the first offered step when none was asked for.
func pickSecondStep(want string, offered []string) (string, error) {
	if want == "" {
		if len(offered) == 0 {
			return "totp", nil
		}
		return offered[0], nil
	}
	method, ok := secondStepMethods[want]
	if !ok {
		return "", fmt.Errorf("unknown second step %q: use app, email, device or backup-code", want)
	}
	if len(offered) > 0 && !containsString(offered, method) {
		return "", fmt.Errorf("this sign-in does not offer %s: it offers %s", want, strings.Join(offered, ", "))
	}
	return method, nil
}

func containsString(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}

// runSignInTap asks the account's other devices to approve this sign-in. The
// number to pick on them is shown on status while the sign-in waits.
func runSignInTap(c accountClient, status io.Writer) (account.SignInResult, error) {
	tap, err := c.SignInRequestTap()
	if err != nil {
		return account.SignInResult{}, err
	}
	fmt.Fprintf(status, "Approve this sign-in on another device. Pick %s there.\n", tap.Number)
	deadline := time.Now().Add(time.Duration(tap.ExpiresIn) * time.Second)
	for {
		st, err := c.SignInTapStatus()
		if err != nil {
			return account.SignInResult{}, err
		}
		switch st.Status {
		case "approved":
			return c.SignInMFA("", "device")
		case "denied":
			return account.SignInResult{}, errors.New("This sign-in was not approved on the other device.")
		case "expired":
			return account.SignInResult{}, errors.New("This sign-in expired. Start again.")
		}
		if time.Now().After(deadline) {
			return account.SignInResult{}, errors.New("This sign-in expired. Start again.")
		}
		time.Sleep(tapPollInterval)
	}
}

// twoStepClient is the part of account.Service the two-step commands use.
type twoStepClient interface {
	TwoStepStatus() (account.TwoStepStatus, error)
	TwoStepAppSetup(code string) (account.TOTPSetup, error)
	TwoStepAppEnable(code string) (account.TwoStepStatus, error)
	TwoStepAppDisable(code string) (account.TwoStepStatus, error)
	TwoStepEmailSend() (account.CodeSentResult, error)
	TwoStepEmailEnable(code string) (account.TwoStepStatus, error)
	TwoStepEmailDisable(code string) (account.TwoStepStatus, error)
	TwoStepDeviceEnable(code string) (account.TwoStepStatus, error)
	TwoStepDeviceDisable(code string) (account.TwoStepStatus, error)
	TwoStepBackupCodes(code string) (account.RecoveryCodes, error)
}

// twoStepPrompts supply the code a change needs. code is nil when no code source
// exists (no terminal and no --code-stdin).
type twoStepPrompts struct {
	code     func() (string, error)
	terminal bool
}

func (p twoStepPrompts) needCode() (string, error) {
	if p.code == nil {
		return "", errors.New("this change needs a code: run it in a terminal, or pass --code-stdin")
	}
	return p.code()
}

// withSecondStep runs a change that takes a code from a second step. The first try is
// without one, because the server asks only while a second step is on.
func withSecondStep[T any](p twoStepPrompts, change func(code string) (T, error)) (T, error) {
	res, err := change("")
	var ae *account.Error
	if !errors.As(err, &ae) || ae.Code != "second_step_required" {
		return res, err
	}
	code, err := p.needCode()
	if err != nil {
		return res, err
	}
	return change(code)
}

func runTwoStepStatus(c twoStepClient, out io.Writer) error {
	st, err := c.TwoStepStatus()
	if err != nil {
		return err
	}
	return writeAccountResult(out, st, [][2]string{
		{"authenticator app", yesNo(st.TOTPEnabled)},
		{"email code", yesNo(st.EmailEnabled)},
		{"tap on another device", yesNo(st.DeviceEnabled)},
		{"backup codes left", fmt.Sprint(st.RecoveryCodesRemaining)},
	})
}

// runTwoStepAppOn starts the authenticator app. The setup key is shown on a
// terminal only, and the first code from the app turns the step on. While another
// second step is on, a code from it is asked for first.
func runTwoStepAppOn(c twoStepClient, p twoStepPrompts, out, status io.Writer) error {
	if !p.terminal {
		return errors.New("the setup key shows only in a terminal: run this in a terminal")
	}
	setup, err := withSecondStep(p, c.TwoStepAppSetup)
	if err != nil {
		return err
	}
	fmt.Fprintf(status, "Add this key to your authenticator app: %s\n", setup.Secret)
	code, err := p.needCode()
	if err != nil {
		return err
	}
	st, err := c.TwoStepAppEnable(code)
	if err != nil {
		return err
	}
	return writeAccountResult(out, st, [][2]string{{"authenticator app", yesNo(st.TOTPEnabled)}})
}

func runTwoStepAppOff(c twoStepClient, p twoStepPrompts, out io.Writer) error {
	code, err := p.needCode()
	if err != nil {
		return err
	}
	st, err := c.TwoStepAppDisable(code)
	if err != nil {
		return err
	}
	return writeAccountResult(out, st, [][2]string{{"authenticator app", yesNo(st.TOTPEnabled)}})
}

// runTwoStepEmailOn emails a code and turns the email step on with it.
func runTwoStepEmailOn(c twoStepClient, p twoStepPrompts, out, status io.Writer) error {
	if _, err := c.TwoStepEmailSend(); err != nil {
		return err
	}
	fmt.Fprintln(status, "A code was sent to your email.")
	code, err := p.needCode()
	if err != nil {
		return err
	}
	st, err := c.TwoStepEmailEnable(code)
	if err != nil {
		return err
	}
	return writeAccountResult(out, st, [][2]string{{"email code", yesNo(st.EmailEnabled)}})
}

func runTwoStepEmailOff(c twoStepClient, p twoStepPrompts, out io.Writer) error {
	code, err := p.needCode()
	if err != nil {
		return err
	}
	st, err := c.TwoStepEmailDisable(code)
	if err != nil {
		return err
	}
	return writeAccountResult(out, st, [][2]string{{"email code", yesNo(st.EmailEnabled)}})
}

func runTwoStepEmailSend(c twoStepClient, out, status io.Writer) error {
	sent, err := c.TwoStepEmailSend()
	if err != nil {
		return err
	}
	fmt.Fprintln(status, "A code was sent to your email.")
	return writeAccountResult(out, sent, [][2]string{{"code valid for", fmt.Sprintf("%d seconds", sent.ExpiresIn)}})
}

// runTwoStepDeviceOn turns the tap step on. Another signed-in device must answer taps.
func runTwoStepDeviceOn(c twoStepClient, p twoStepPrompts, out io.Writer) error {
	st, err := withSecondStep(p, c.TwoStepDeviceEnable)
	if err != nil {
		return err
	}
	return writeAccountResult(out, st, [][2]string{{"tap on another device", yesNo(st.DeviceEnabled)}})
}

func runTwoStepDeviceOff(c twoStepClient, p twoStepPrompts, out io.Writer) error {
	code, err := p.needCode()
	if err != nil {
		return err
	}
	st, err := c.TwoStepDeviceDisable(code)
	if err != nil {
		return err
	}
	return writeAccountResult(out, st, [][2]string{{"tap on another device", yesNo(st.DeviceEnabled)}})
}

// runTwoStepBackupCodes makes new backup codes. They print only on a terminal;
// the old codes stop working.
func runTwoStepBackupCodes(c twoStepClient, p twoStepPrompts, out io.Writer, stdoutTerminal bool) error {
	if !stdoutTerminal {
		return errors.New("backup codes show only in a terminal: run this in a terminal")
	}
	code, err := p.needCode()
	if err != nil {
		return err
	}
	res, err := c.TwoStepBackupCodes(code)
	if err != nil {
		return err
	}
	lines := make([][2]string, 0, len(res.RecoveryCodes))
	for _, recovery := range res.RecoveryCodes {
		lines = append(lines, [2]string{"", recovery})
	}
	return writeAccountResult(out, res, lines)
}

// approvalsClient is the part of account.Service the approval commands use.
type approvalsClient interface {
	ApprovalList() ([]account.Approval, error)
	ApprovalRespond(id, number string, notMe bool) (string, error)
}

func runApprovalsList(c approvalsClient, out io.Writer) error {
	list, err := c.ApprovalList()
	if err != nil {
		return err
	}
	lines := make([][2]string, 0, len(list))
	for _, a := range list {
		kind := "new device"
		if a.Kind == "sign_in" {
			kind = "sign-in"
		}
		lines = append(lines, [2]string{shortID(a.ID), fmt.Sprintf("%s · %s · %s · %s · %s",
			kind, a.DeviceName, a.Platform, a.City, strings.Join(a.Numbers, " "))})
	}
	return writeAccountResult(out, map[string]any{"approvals": list}, lines)
}

// runApprovalsAnswer answers a request with the number shown on the new device, or
// with notMe. A sign-in answered here hands over no keys.
func runApprovalsAnswer(c approvalsClient, ref, number string, notMe bool, out io.Writer) error {
	if notMe == (number != "") {
		return errors.New("give the number shown on the new device, or --not-me")
	}
	list, err := c.ApprovalList()
	if err != nil {
		return err
	}
	ids := make([]string, 0, len(list))
	for _, a := range list {
		ids = append(ids, a.ID)
	}
	id, err := matchID("request", ref, ids)
	if err != nil {
		return err
	}
	status, err := c.ApprovalRespond(id, number, notMe)
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]string{"status": status}, [][2]string{{"status", status}})
}

// Command wiring. Each command runs on the vault of this computer.

var accountTwoStepCmd = &cobra.Command{
	Use:   "two-step",
	Short: "Show and change the second steps for signing in",
	Args:  cobra.NoArgs,
}

var accountTwoStepStatusCmd = &cobra.Command{
	Use:   "status",
	Short: "Show which second steps are on",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepStatus(svc, os.Stdout)
		})
	},
}

func twoStepPromptsFor() twoStepPrompts {
	return twoStepPrompts{code: codeSource(), terminal: stdinIsTTY() && stderrIsTTY()}
}

var accountTwoStepAppCmd = &cobra.Command{Use: "app", Short: "Turn the authenticator app step on or off", Args: cobra.NoArgs}

var accountTwoStepAppOnCmd = &cobra.Command{
	Use:   "on",
	Short: "Set up an authenticator app",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepAppOn(svc, twoStepPromptsFor(), os.Stdout, os.Stderr)
		})
	},
}

var accountTwoStepAppOffCmd = &cobra.Command{
	Use:   "off",
	Short: "Turn the authenticator app step off",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepAppOff(svc, twoStepPromptsFor(), os.Stdout)
		})
	},
}

var accountTwoStepEmailCmd = &cobra.Command{Use: "email", Short: "Turn the email code step on or off", Args: cobra.NoArgs}

var accountTwoStepEmailOnCmd = &cobra.Command{
	Use:   "on",
	Short: "Turn the email code step on",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepEmailOn(svc, twoStepPromptsFor(), os.Stdout, os.Stderr)
		})
	},
}

var accountTwoStepEmailOffCmd = &cobra.Command{
	Use:   "off",
	Short: "Turn the email code step off",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepEmailOff(svc, twoStepPromptsFor(), os.Stdout)
		})
	},
}

var accountTwoStepEmailSendCmd = &cobra.Command{
	Use:   "send",
	Short: "Email a code for a change to the second steps",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepEmailSend(svc, os.Stdout, os.Stderr)
		})
	},
}

var accountTwoStepDeviceCmd = &cobra.Command{Use: "device", Short: "Turn tap on another device on or off", Args: cobra.NoArgs}

var accountTwoStepDeviceOnCmd = &cobra.Command{
	Use:   "on",
	Short: "Turn tap on another device on",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepDeviceOn(svc, twoStepPromptsFor(), os.Stdout)
		})
	},
}

var accountTwoStepDeviceOffCmd = &cobra.Command{
	Use:   "off",
	Short: "Turn tap on another device off",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepDeviceOff(svc, twoStepPromptsFor(), os.Stdout)
		})
	},
}

var accountTwoStepBackupCodesCmd = &cobra.Command{
	Use:   "backup-codes",
	Short: "Make new backup codes; the old ones stop working",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runTwoStepBackupCodes(svc, twoStepPromptsFor(), os.Stdout, stdoutIsTTY())
		})
	},
}

var accountApprovalsCmd = &cobra.Command{
	Use:   "approvals",
	Short: "Requests from other devices that wait for an answer here",
	Args:  cobra.NoArgs,
}

var accountApprovalsListCmd = &cobra.Command{
	Use:   "list",
	Short: "List the requests waiting for an answer",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runApprovalsList(svc, os.Stdout)
		})
	},
}

var accountApprovalsAnswerNotMe bool

var accountApprovalsAnswerCmd = &cobra.Command{
	Use:   "answer <id> [number]",
	Short: "Answer a request with the number shown on the new device, or --not-me",
	Args:  cobra.RangeArgs(1, 2),
	RunE: func(cmd *cobra.Command, args []string) error {
		number := ""
		if len(args) == 2 {
			number = args[1]
		}
		return accountCommand(func(svc *account.Service) error {
			return runApprovalsAnswer(svc, args[0], number, accountApprovalsAnswerNotMe, os.Stdout)
		})
	},
}

// codeSource reads a code from the terminal, or from stdin with --code-stdin.
func codeSource() func() (string, error) {
	if accountCodeStdin {
		return func() (string, error) {
			line, err := readStdinLine(os.Stdin)
			return strings.TrimSpace(line), err
		}
	}
	if !stdinIsTTY() {
		return nil
	}
	return readTerminalCode
}

var accountCodeStdin bool

func init() {
	accountTwoStepCmd.PersistentFlags().BoolVar(&accountCodeStdin, "code-stdin", false, "read the second-step code from stdin")
	accountTwoStepAppCmd.AddCommand(accountTwoStepAppOnCmd, accountTwoStepAppOffCmd)
	accountTwoStepEmailCmd.AddCommand(accountTwoStepEmailOnCmd, accountTwoStepEmailOffCmd, accountTwoStepEmailSendCmd)
	accountTwoStepDeviceCmd.AddCommand(accountTwoStepDeviceOnCmd, accountTwoStepDeviceOffCmd)
	accountTwoStepCmd.AddCommand(accountTwoStepStatusCmd, accountTwoStepAppCmd, accountTwoStepEmailCmd,
		accountTwoStepDeviceCmd, accountTwoStepBackupCodesCmd)
	accountApprovalsAnswerCmd.Flags().BoolVar(&accountApprovalsAnswerNotMe, "not-me", false, "answer that the request is not this person's")
	accountApprovalsCmd.AddCommand(accountApprovalsListCmd, accountApprovalsAnswerCmd)
	accountCmd.AddCommand(accountTwoStepCmd, accountApprovalsCmd)
}
