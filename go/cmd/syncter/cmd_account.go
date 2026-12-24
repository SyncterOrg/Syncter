package main

import (
	"bufio"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/url"
	"os"
	"os/exec"
	"os/signal"
	"runtime"
	"strconv"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/spf13/cobra"
	"golang.org/x/term"
)

// accountRefreshEvery keeps the headless daemon's session fresh. The access
// token lasts 15 minutes; the refresh token lasts 30 days from its last use.
const accountRefreshEvery = 10 * time.Minute

// accountTeamSyncEvery runs the account pass in the headless daemon. Keys for
// a waiting device go out at once, so the pass runs every minute.
const accountTeamSyncEvery = time.Minute

// defaultAccountServer is the hosted Syncter server. Self-hosters
// pass --server.
const defaultAccountServer = store.DefaultServerURL

// accountClient is the part of account.Service the account commands use.
type accountClient interface {
	SignIn(account.SignInInput) (account.SignInResult, error)
	SignInMFA(code, method string) (account.SignInResult, error)
	Status() (account.Status, error)
	SignOutThisDevice() (bool, error)
	RefreshSession() (int64, error)
	Pass() (account.PassResult, error)
	ListDevices() ([]account.Device, error)
	SignOutDevice(id string) (string, error)
	ChangePassword(current, next string) error
	SetPasswordAfterNotMe(next string) error
	Alerts() (account.AlertList, error)
	MarkAlertsRead(ids []string) (int, error)
	HandoverNotMe(id string) (string, error)
	SignInSendEmailCode() (account.CodeSentResult, error)
	SignInRequestTap() (account.SignInTapResult, error)
	SignInTapStatus() (account.SignInTapStatusResult, error)
}

// signInOptions are the sign-in flags.
type signInOptions struct {
	Server, Email, DeviceName string
	PasswordStdin             bool
	// TwoStep names the second step to use: app, email, device or backup-code.
	TwoStep   string
	CodeStdin bool
}

// signInPrompts supply what sign-in asks for. The terminal functions run only
// when interactive is true.
type signInPrompts struct {
	stdin       io.Reader
	interactive bool
	password    func() (string, error)
	code        func() (string, error)
	// status gets the progress texts, such as a tap number. Nil means stderr.
	status io.Writer
}

var (
	accountServer        string
	accountEmail         string
	accountDeviceName    string
	accountPasswordStdin bool
	accountTwoStep       string
	accountNotMeStdin    bool
	accountChangeStdin   bool
	accountAlertIDs      []string
	accountWith          string
	accountCompany       bool
	accountNoBrowser     bool
	accountSignOutYes    bool
	accountDeviceYes     bool
)

var accountCmd = &cobra.Command{
	Use:   "account",
	Short: "Sign this computer in to a Syncter account and manage it",
	Long: `Sign this computer in to a Syncter account so 'syncter daemon --headless'
can keep the account session fresh and hand out keys to the account's other
devices. Passwords are asked for on the terminal without echo, or read from
stdin with --password-stdin. A new recovery key is shown once, on stderr; no
command prints any other key.`,
	Args: cobra.NoArgs,
}

var accountSignInCmd = &cobra.Command{
	Use:   "sign-in",
	Short: "Sign this computer in to a Syncter account",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		if accountWith != "" || accountCompany {
			return accountCommand(func(svc *account.Service) error {
				return runAccountBrowserSignIn(svc, browserSignInOptions{
					Server:     accountServer,
					Method:     accountWith,
					Company:    accountCompany,
					Email:      accountEmail,
					DeviceName: accountDeviceName,
					NoBrowser:  accountNoBrowser,
				}, signInPrompts{
					stdin:       os.Stdin,
					interactive: stdinIsTTY() && stderrIsTTY(),
					code:        readTerminalCode,
				}, os.Stdout, os.Stderr)
			})
		}
		return accountCommand(func(svc *account.Service) error {
			return runAccountSignIn(svc, signInOptions{
				Server:        accountServer,
				Email:         accountEmail,
				DeviceName:    accountDeviceName,
				PasswordStdin: accountPasswordStdin,
				TwoStep:       accountTwoStep,
				CodeStdin:     accountCodeStdin,
			}, signInPrompts{
				stdin:       os.Stdin,
				interactive: stdinIsTTY() && stderrIsTTY(),
				password:    readTerminalPassword,
				code:        readTerminalCode,
			}, os.Stdout)
		})
	},
}

var accountStatusCmd = &cobra.Command{
	Use:   "status",
	Short: "Show the account this computer is signed in to",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			st, err := svc.Status()
			if err != nil {
				return err
			}
			return writeAccountStatus(os.Stdout, st)
		})
	},
}

var accountSignOutCmd = &cobra.Command{
	Use:   "sign-out",
	Short: "Sign this computer out of its Syncter account",
	Long: `Sign this computer out. Its account keys are removed from this computer.
Backup access keys and storage logins are not replaced. Backups on this computer
stop until it signs in again, so the command asks first; --yes skips the question.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			if err := confirmSignOutHere(accountSignOutYes); err != nil {
				return err
			}
			serverSignedOut, err := svc.SignOutThisDevice()
			if err != nil {
				return err
			}
			return writeAccountResult(os.Stdout, map[string]any{
				"signedOut":       true,
				"serverSignedOut": serverSignedOut,
			}, [][2]string{
				{"signed out", "yes"},
				{"server signed out", yesNo(serverSignedOut)},
			})
		})
	},
}

var accountDevicesCmd = &cobra.Command{
	Use:   "devices",
	Short: "List, rename or sign out this account's devices",
	Args:  cobra.NoArgs,
}

var accountDevicesListCmd = &cobra.Command{
	Use:   "list",
	Short: "List this account's devices",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountDevices(svc, os.Stdout)
		})
	},
}

var accountDevicesSignOutCmd = &cobra.Command{
	Use:   "sign-out <device-id>",
	Short: "Sign another device of this account out",
	Long: `Sign another device out. It is wiped the next time it connects. Its keys
are removed from the account, and your backups get new access keys before the
command ends. The device id may be the short one 'account devices list' prints.
The command asks first; --yes skips the question. Use sign-out for this computer
instead.`,
	Args: cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountDeviceSignOut(svc, args[0], accountDeviceYes, os.Stdout)
		})
	},
}

var accountPasswordCmd = &cobra.Command{
	Use:   "password",
	Short: "Manage this account's password",
	Args:  cobra.NoArgs,
}

var accountPasswordChangeCmd = &cobra.Command{
	Use:   "change",
	Short: "Change this account's password",
	Long: `Change the account password. The current and the new password are asked for
on the terminal without echo, or read from stdin (current first, then new) with
--password-stdin. Other devices stay signed in.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountPasswordChange(svc, passwordChangePrompts{
				stdin:       os.Stdin,
				fromStdin:   accountChangeStdin,
				interactive: stdinIsTTY() && stderrIsTTY(),
				ask:         readTerminalSecret,
			}, os.Stdout)
		})
	},
}

var accountPasswordNotMeCmd = &cobra.Command{
	Use:   "set-after-not-me",
	Short: "Set a new password after This wasn't me, within 15 minutes",
	Long: `Set a new password on the device that answered "This wasn't me" for a key
handover. No current password is asked for: the reset replaced it. The window is
15 minutes and works once. The new password is asked for on the terminal without
echo, or read from stdin with --password-stdin. Nothing is printed but the result.`,
	Args: cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountPasswordSetAfterNotMe(svc, passwordChangePrompts{
				stdin:       os.Stdin,
				fromStdin:   accountNotMeStdin,
				interactive: stdinIsTTY() && stderrIsTTY(),
				ask:         readTerminalSecret,
			}, os.Stdout)
		})
	},
}

var accountAlertsCmd = &cobra.Command{
	Use:   "alerts",
	Short: "Security alerts for this account",
	Args:  cobra.NoArgs,
}

var accountAlertsListCmd = &cobra.Command{
	Use:   "list",
	Short: "List security alerts (the ones this computer did not cause)",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountAlerts(svc, os.Stdout)
		})
	},
}

var accountAlertsReadCmd = &cobra.Command{
	Use:   "read [alert-id...]",
	Short: "Mark alerts read on this computer (no ids: every listed alert)",
	Args:  cobra.ArbitraryArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountAlertsRead(svc, args, os.Stdout)
		})
	},
}

var accountNotMeCmd = &cobra.Command{
	Use:   "not-me <handover-id>",
	Short: `Answer "This wasn't me" for a key handover alert`,
	Long: `Answer "This wasn't me" for a key handover alert. The device that received the
keys is signed out. The id is the refId of the alert, shown by 'account alerts list'.`,
	Args: cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return accountCommand(func(svc *account.Service) error {
			return runAccountNotMe(svc, args[0], os.Stdout)
		})
	},
}

// accountCommand opens the vault and runs fn with the account service.
func accountCommand(fn func(*account.Service) error) error {
	if _, err := unlockVault(); err != nil {
		return err
	}
	return fn(engine.AccountService())
}

// runAccountSignIn signs this computer in. A password from stdin is never
// echoed or printed. Two-factor sign-in needs a terminal for the code.
func runAccountSignIn(c accountClient, opt signInOptions, p signInPrompts, out io.Writer) error {
	if opt.Email == "" {
		return errors.New("--email is required")
	}
	if p.stdin != nil {
		// One buffered reader, so the password line and the code line both survive.
		p.stdin = bufio.NewReader(p.stdin)
	}
	if p.status == nil {
		p.status = os.Stderr
	}
	if opt.Server == "" {
		opt.Server = defaultAccountServer
	}
	var password string
	if opt.PasswordStdin {
		line, err := readStdinLine(p.stdin)
		if err != nil {
			return err
		}
		password = line
	} else {
		if !p.interactive {
			return errors.New("the password needs a terminal: run in a terminal, or pass --password-stdin")
		}
		pw, err := p.password()
		if err != nil {
			return err
		}
		password = pw
	}
	if password == "" {
		return errors.New("no password given")
	}
	name := opt.DeviceName
	if name == "" {
		name = defaultDeviceName()
	}
	res, err := c.SignIn(account.SignInInput{
		Email:      opt.Email,
		Password:   password,
		DeviceName: name,
		ServerURL:  opt.Server,
	})
	if err != nil {
		return err
	}
	if res.Status == "mfa_required" {
		code := p.code
		if opt.CodeStdin {
			code = func() (string, error) {
				line, err := readStdinLine(p.stdin)
				return strings.TrimSpace(line), err
			}
		} else if !p.interactive {
			code = nil
		}
		res, err = runAccountSecondStep(c, opt.TwoStep, res.Methods, code, p.status)
		if err != nil {
			return err
		}
	}
	printSignInRecoveryKey(res)
	open := res.BundleOpen != nil && *res.BundleOpen
	return writeAccountResult(out, map[string]any{
		"signedIn":     res.Status == "signed_in",
		"bundleOpen":   open,
		"backupsMoved": res.BackupsMoved,
	}, [][2]string{
		{"signed in", yesNo(res.Status == "signed_in")},
		{"keys open", yesNo(open)},
		{"backups moved", strconv.Itoa(res.BackupsMoved)},
	})
}

// printSignInRecoveryKey shows the recovery key when this sign-in made the account's
// first keys. When the keys did not open, it says how to open them.
func printSignInRecoveryKey(res account.SignInResult) {
	if res.RecoveryKey != "" {
		printAccountRecoveryKey(res.RecoveryKey)
	} else if res.BundleOpen != nil && !*res.BundleOpen {
		fmt.Fprintln(os.Stderr, "Your keys are not open on this computer yet. Open them with: syncter account unlock --with device")
	}
}

// browserSignInClient is the part of account.Service the browser sign-in uses.
type browserSignInClient interface {
	BrowserSignInStart(account.BrowserSignInInput) (account.BrowserSignInStarted, error)
	BrowserSignInFinish(code, errorCode string) (account.BrowserSignInResult, error)
	BrowserSignInCancel()
	SignInMFA(code, method string) (account.SignInResult, error)
}

// browserSignInOptions are the browser sign-in flags. Method is one of the
// social providers, or Company is set and Email names the account.
type browserSignInOptions struct {
	Server, Method, Email, DeviceName string
	Company                           bool
	// NoBrowser shows the sign-in address instead of opening a browser here.
	NoBrowser bool
	// Timeout bounds the wait for the browser. Zero uses the server's flow time.
	Timeout time.Duration
}

// browserCallbackPath is the path the browser returns to on this computer.
const browserCallbackPath = "/callback"

// browserDoneText is the page the browser shows after its answer.
const browserDoneText = "You can close this window."

// browserAnswer is the one answer the browser brings back. state is what a
// storage provider returns with it.
type browserAnswer struct {
	code, errorCode, state string
}

// browserCallback takes exactly one answer from the browser. Requests on other
// paths, and answers with neither a code nor an error, are ignored; so is any
// answer after the first.
type browserCallback struct {
	path    string
	answers chan browserAnswer
	once    sync.Once
}

func newBrowserCallback(path string) *browserCallback {
	return &browserCallback{path: path, answers: make(chan browserAnswer, 1)}
}

func (b *browserCallback) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if r.URL.Path != b.path {
		http.NotFound(w, r)
		return
	}
	if r.Method != http.MethodGet {
		http.Error(w, "method not allowed", http.StatusMethodNotAllowed)
		return
	}
	q := r.URL.Query()
	code, errorCode := q.Get("code"), q.Get("error")
	if code == "" && errorCode == "" {
		http.Error(w, "no answer", http.StatusBadRequest)
		return
	}
	b.once.Do(func() { b.answers <- browserAnswer{code: code, errorCode: errorCode, state: q.Get("state")} })
	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.Header().Set("Referrer-Policy", "no-referrer")
	_, _ = io.WriteString(w, "<!doctype html><meta charset=\"utf-8\"><title>Syncter</title><p>"+browserDoneText+"</p>")
}

// openBrowser opens target in this computer's default browser. The address is
// passed as an argument, never through a shell.
func openBrowser(target string) error {
	var cmd *exec.Cmd
	switch runtime.GOOS {
	case "darwin":
		cmd = exec.Command("open", target)
	case "windows":
		cmd = exec.Command("rundll32", "url.dll,FileProtocolHandler", target)
	default:
		cmd = exec.Command("xdg-open", target)
	}
	if err := cmd.Start(); err != nil {
		return err
	}
	// On a computer without a screen the opener starts, then fails at once.
	exited := make(chan error, 1)
	go func() { exited <- cmd.Wait() }()
	select {
	case err := <-exited:
		return err
	case <-time.After(2 * time.Second):
		return nil
	}
}

// readLines passes the lines of in on, and closes the channel at its end.
func readLines(in io.Reader) <-chan string {
	lines := make(chan string)
	go func() {
		defer close(lines)
		scanner := bufio.NewScanner(in)
		for scanner.Scan() {
			lines <- strings.TrimSpace(scanner.Text())
		}
	}()
	return lines
}

// pastedAnswer reads the answer from the address a browser on another computer
// ended on.
func pastedAnswer(line string) (browserAnswer, bool) {
	page, err := url.Parse(line)
	if err != nil {
		return browserAnswer{}, false
	}
	q := page.Query()
	ans := browserAnswer{code: q.Get("code"), errorCode: q.Get("error"), state: q.Get("state")}
	return ans, ans.code != "" || ans.errorCode != ""
}

// waitForBrowser waits for the browser's answer, or for the address a person
// pastes, until the timeout or Ctrl+C.
func waitForBrowser(answers <-chan browserAnswer, pasted <-chan string, timeout time.Duration, status io.Writer) (browserAnswer, error) {
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt)
	defer stop()
	timer := time.NewTimer(timeout)
	defer timer.Stop()
	for {
		select {
		case ans := <-answers:
			return ans, nil
		case line, ok := <-pasted:
			if !ok {
				pasted = nil
			} else if got, found := pastedAnswer(line); found {
				return got, nil
			} else if line != "" {
				fmt.Fprintln(status, "That address holds no sign-in answer. Paste the whole address of the last page.")
			}
		case <-timer.C:
			return browserAnswer{}, errors.New("the sign-in expired before the browser answered. Start again")
		case <-ctx.Done():
			return browserAnswer{}, errors.New("sign-in stopped")
		}
	}
}

// runAccountBrowserSignIn signs this computer in through the browser. It
// listens on this computer for the browser's answer, opens the sign-in page,
// and stops when the answer comes, the flow's time runs out, or Ctrl+C. Without
// a browser here it shows the sign-in address, and the person pastes back the
// address the other browser ended on. The address alone signs nobody in: the
// answer comes only to the browser that finished the sign-in.
func runAccountBrowserSignIn(c browserSignInClient, opt browserSignInOptions, p signInPrompts, out, status io.Writer) error {
	method := strings.ToLower(strings.TrimSpace(opt.Method))
	switch {
	case opt.Company && method != "":
		return errors.New("use --with or --company, not both")
	case opt.Company:
		if strings.TrimSpace(opt.Email) == "" {
			return errors.New("--email is required for company sign-in")
		}
		method = "company"
	case method == "google" || method == "apple" || method == "microsoft" || method == "github":
	default:
		return errors.New("--with must be google, apple, microsoft or github")
	}
	if opt.Server == "" {
		opt.Server = defaultAccountServer
	}
	name := opt.DeviceName
	if name == "" {
		name = defaultDeviceName()
	}

	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return fmt.Errorf("listen on this computer: %w", err)
	}
	cb := newBrowserCallback(browserCallbackPath)
	srv := &http.Server{Handler: cb, ReadHeaderTimeout: 10 * time.Second}
	go func() { _ = srv.Serve(ln) }()
	defer func() {
		ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
		defer cancel()
		_ = srv.Shutdown(ctx)
	}()
	returnTo := "http://" + ln.Addr().String() + browserCallbackPath

	started, err := c.BrowserSignInStart(account.BrowserSignInInput{
		Method:     method,
		Email:      opt.Email,
		ReturnTo:   returnTo,
		DeviceName: name,
		ServerURL:  opt.Server,
	})
	if err != nil {
		return err
	}
	readCode := p.code
	var pasted <-chan string
	if opt.NoBrowser || openBrowser(started.AuthorizationURL) != nil {
		fmt.Fprintf(status, "Open this address in a browser to sign in:\n\n%s\n\n", started.AuthorizationURL)
		if p.interactive {
			fmt.Fprintln(status, "On another computer, the last page will not load. Copy its address and paste it here.")
			// The two-factor code comes from the same reader, which holds the input.
			pasted = readLines(p.stdin)
			readCode = func() (string, error) {
				fmt.Fprint(status, "Two-factor code: ")
				code, ok := <-pasted
				if !ok {
					return "", errors.New("no code was entered")
				}
				return code, nil
			}
		}
	} else {
		fmt.Fprintf(status, "Finish signing in in the browser window. Waiting for it on %s.\n", returnTo)
	}

	timeout := opt.Timeout
	if timeout <= 0 {
		timeout = time.Duration(started.ExpiresIn) * time.Second
	}
	if timeout <= 0 {
		timeout = 10 * time.Minute
	}
	ans, err := waitForBrowser(cb.answers, pasted, timeout, status)
	if err != nil {
		c.BrowserSignInCancel()
		return err
	}

	done, err := c.BrowserSignInFinish(ans.code, ans.errorCode)
	if err != nil {
		return err
	}
	signed := done.SignInResult
	if signed.Status == "mfa_required" {
		if !p.interactive {
			return errors.New("this account uses two-factor sign-in: run sign-in in a terminal to enter the code")
		}
		code, err := readCode()
		if err != nil {
			return err
		}
		signed, err = c.SignInMFA(code, "")
		if err != nil {
			return err
		}
	}
	printSignInRecoveryKey(signed)
	open := signed.BundleOpen != nil && *signed.BundleOpen
	return writeAccountResult(out, map[string]any{
		"signedIn":     signed.Status == "signed_in",
		"bundleOpen":   open,
		"backupsMoved": signed.BackupsMoved,
		"autoJoin":     done.AutoJoin,
	}, [][2]string{
		{"signed in", yesNo(signed.Status == "signed_in")},
		{"keys open", yesNo(open)},
		{"backups moved", strconv.Itoa(signed.BackupsMoved)},
	})
}

// defaultDeviceName names this computer in the account's device list: its host
// name, so the Devices page shows which computer it is.
func defaultDeviceName() string {
	h, err := os.Hostname()
	if err != nil || strings.TrimSpace(h) == "" {
		return "Syncter daemon"
	}
	if len(h) > 64 {
		h = h[:64]
	}
	return h
}

// readStdinLine reads one line for --password-stdin. Only the line break is
// removed; spaces are part of the password.
func readStdinLine(r io.Reader) (string, error) {
	lines, err := readStdinLines(r, 1)
	if err != nil {
		return "", err
	}
	return lines[0], nil
}

// readStdinLines reads n lines from one reader, so a second line is not lost to
// the buffer of the first read. Lines past the end of the input are empty.
func readStdinLines(r io.Reader, n int) ([]string, error) {
	br := bufio.NewReader(r)
	out := make([]string, 0, n)
	for len(out) < n {
		line, err := br.ReadString('\n')
		if err != nil && err != io.EOF {
			return nil, err
		}
		out = append(out, strings.TrimSuffix(strings.TrimSuffix(line, "\n"), "\r"))
		if err == io.EOF {
			break
		}
	}
	for len(out) < n {
		out = append(out, "")
	}
	return out, nil
}

// readTerminalSecret asks for a secret on the terminal without echo.
func readTerminalSecret(label string) (string, error) {
	fmt.Fprint(os.Stderr, label)
	raw, err := term.ReadPassword(int(os.Stdin.Fd()))
	fmt.Fprintln(os.Stderr)
	if err != nil {
		return "", err
	}
	return string(raw), nil
}

// readTerminalPassword asks for the account password on the terminal.
func readTerminalPassword() (string, error) {
	return readTerminalSecret("Syncter account password: ")
}

// readTerminalCode asks for a two-factor code on the terminal.
func readTerminalCode() (string, error) {
	fmt.Fprint(os.Stderr, "Two-factor code: ")
	line, err := bufio.NewReader(os.Stdin).ReadString('\n')
	if err != nil && err != io.EOF {
		return "", err
	}
	return strings.TrimSpace(line), nil
}

// passwordChangePrompts supply the current and the new password.
type passwordChangePrompts struct {
	stdin       io.Reader
	fromStdin   bool
	interactive bool
	ask         func(label string) (string, error)
}

// runAccountPasswordChange changes the password. Passwords never come from a
// flag, and no output repeats them.
func runAccountPasswordChange(c accountClient, p passwordChangePrompts, out io.Writer) error {
	var current, next string
	if p.fromStdin {
		lines, err := readStdinLines(p.stdin, 2)
		if err != nil {
			return err
		}
		current, next = lines[0], lines[1]
	} else {
		if !p.interactive {
			return errors.New("the passwords need a terminal: run in a terminal, or pass --password-stdin")
		}
		var err error
		if current, err = p.ask("Current account password: "); err != nil {
			return err
		}
		if next, err = p.ask("New account password: "); err != nil {
			return err
		}
	}
	if current == "" || next == "" {
		return errors.New("no password given")
	}
	if err := c.ChangePassword(current, next); err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"passwordChanged": true}, [][2]string{
		{"password changed", "yes"},
	})
}

// runAccountPasswordSetAfterNotMe sets the new password with the one-time
// grant. The password comes from the terminal or one stdin line.
func runAccountPasswordSetAfterNotMe(c accountClient, p passwordChangePrompts, out io.Writer) error {
	var next string
	if p.fromStdin {
		line, err := readStdinLine(p.stdin)
		if err != nil {
			return err
		}
		next = line
	} else {
		if !p.interactive {
			return errors.New("the new password needs a terminal: run in a terminal, or pass --password-stdin")
		}
		var err error
		if next, err = p.ask("New account password: "); err != nil {
			return err
		}
	}
	if next == "" {
		return errors.New("no password given")
	}
	if err := c.SetPasswordAfterNotMe(next); err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"passwordSet": true}, [][2]string{
		{"password set", "yes"},
	})
}

// runAccountDevices lists the account's devices. The list has no keys.
func runAccountDevices(c accountClient, out io.Writer) error {
	devices, err := c.ListDevices()
	if err != nil {
		return err
	}
	if jsonFlag {
		return writeAccountResult(out, map[string]any{"devices": devices}, nil)
	}
	for _, d := range devices {
		current := ""
		if d.Current {
			current = "  (this device)"
		}
		city := d.City
		if city == "" {
			city = "unknown"
		}
		if _, err := fmt.Fprintf(out, "%-10s %-28s %-9s %-16s %s%s\n", shortID(d.ID), d.Name, d.Platform, city, d.LastSeenAt, current); err != nil {
			return err
		}
	}
	return nil
}

// confirmSignOutHere asks before this computer loses its keys, and says how many
// of its backups stop. Nothing is asked when it is not signed in, or when the
// sign-out will be refused because keys are still only here.
func confirmSignOutHere(yes bool) error {
	if yes {
		return nil
	}
	data, err := parseEnvelope(engine.AccountSignOutCheck("{}"))
	if err != nil {
		return err
	}
	var check struct {
		SignedIn        bool `json:"signedIn"`
		BackupsStopping int  `json:"backupsStopping"`
		KeysNotMoved    int  `json:"keysNotMoved"`
	}
	if err := json.Unmarshal(data, &check); err != nil {
		return err
	}
	if !check.SignedIn || check.KeysNotMoved > 0 {
		return nil
	}
	return confirmLoss(false, fmt.Sprintf(
		"signing out removes this computer's keys, and %d backup(s) here stop until you sign in again",
		check.BackupsStopping), "")
}

// runAccountDeviceSignOut signs another device out and waits until the backups
// have the new access keys the sign-out asks for.
func runAccountDeviceSignOut(c accountClient, ref string, yes bool, out io.Writer) error {
	devices, err := c.ListDevices()
	if err != nil {
		return err
	}
	ids, byID := make([]string, 0, len(devices)), map[string]account.Device{}
	for _, d := range devices {
		ids = append(ids, d.ID)
		byID[d.ID] = d
	}
	id, err := matchID("device", ref, ids)
	if err != nil {
		return err
	}
	if byID[id].Current {
		return errors.New("that is this computer; use: syncter account sign-out")
	}
	if err := confirmLoss(yes, fmt.Sprintf(
		"%s is wiped the next time it connects, and your backups get new access keys", byID[id].Name), ""); err != nil {
		return err
	}
	signedOut, err := c.SignOutDevice(id)
	if err != nil {
		return err
	}
	passErr := waitForPass(c)
	if passErr != nil && !accountPassQuiet(passErr) {
		fmt.Fprintf(os.Stderr, "The device is signed out, but not every backup has a new access key yet: %v\n", passErr)
	}
	st, err := c.Status()
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{
		"success": true, "deviceId": signedOut, "accessKeysPending": st.AccessKeysPending,
	}, [][2]string{
		{"signed out", shortID(signedOut)},
		{"backups waiting for new keys", strconv.Itoa(st.AccessKeysPending)},
	})
}

// waitForPass runs one account pass to its end. The sign-out of a device starts
// one in the background; a pass that is already running is waited for.
func waitForPass(c interface {
	Pass() (account.PassResult, error)
}) error {
	for {
		res, err := c.Pass()
		if err != nil || !res.Skipped {
			return err
		}
		time.Sleep(200 * time.Millisecond)
	}
}

// runAccountAlerts lists the alerts this computer has not caused.
func runAccountAlerts(c accountClient, out io.Writer) error {
	list, err := c.Alerts()
	if err != nil {
		return err
	}
	if jsonFlag {
		return writeAccountResult(out, list, nil)
	}
	for _, a := range list.Alerts {
		read := "unread"
		if a.Read {
			read = "read"
		}
		device := a.DeviceName
		if device == "" {
			device = "unknown device"
		}
		city := a.City
		if city == "" {
			city = "unknown"
		}
		ref := ""
		if a.RefID != "" {
			ref = "  ref " + a.RefID
		}
		if _, err := fmt.Fprintf(out, "%s  %-22s %-24s %-14s %s  %s%s\n", a.ID, a.Kind, device, city, a.CreatedAt, read, ref); err != nil {
			return err
		}
	}
	return nil
}

// runAccountAlertsRead marks alerts read. No ids marks every listed alert.
func runAccountAlertsRead(c accountClient, ids []string, out io.Writer) error {
	marked, err := c.MarkAlertsRead(ids)
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"success": true, "marked": marked}, [][2]string{
		{"marked read", fmt.Sprint(marked)},
	})
}

// runAccountNotMe answers "This wasn't me" for a key handover alert.
func runAccountNotMe(c accountClient, handoverID string, out io.Writer) error {
	deviceID, err := c.HandoverNotMe(handoverID)
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"success": true, "deviceId": deviceID}, [][2]string{
		{"signed out", shortID(deviceID)},
	})
}

// writeAccountStatus prints the account state. Plain-http addresses get a
// warning line in text mode.
func writeAccountStatus(out io.Writer, st account.Status) error {
	lines := [][2]string{
		{"signed in", yesNo(st.SignedIn)},
		{"email", st.Email},
		{"device", shortID(st.DeviceID)},
		{"server", st.ServerURL},
		{"keys open", yesNo(st.BundleOpen)},
		{"recovery key unconfirmed", yesNo(st.RecoveryKeyUnconfirmed)},
	}
	if st.WaitingForDevices {
		lines = append(lines, [2]string{"waiting for your other devices", "yes"})
		if st.WaitingUntil > 0 {
			lines = append(lines, [2]string{"waiting until", time.Unix(st.WaitingUntil, 0).UTC().Format(time.RFC3339)})
		}
	}
	if st.AccessKeysPending > 0 {
		lines = append(lines, [2]string{"backups waiting for new keys", strconv.Itoa(st.AccessKeysPending)})
	}
	if st.InsecureTransport {
		lines = append(lines, [2]string{"warning", "this server address uses http://; use https:// outside this network"})
	}
	return writeAccountResult(out, st, lines)
}

// writeAccountResult prints v as JSON with --json, else the key lines.
func writeAccountResult(out io.Writer, v any, lines [][2]string) error {
	if jsonFlag {
		enc := json.NewEncoder(out)
		enc.SetIndent("", "  ")
		return enc.Encode(v)
	}
	for _, kv := range lines {
		if _, err := fmt.Fprintf(out, "%-26s %s\n", kv[0], kv[1]); err != nil {
			return err
		}
	}
	return nil
}

// refreshAccountSession rotates the session of a signed-in computer. Failures
// go to logf; their text never includes a key or token.
func refreshAccountSession(c accountClient, logf func(string, ...any)) {
	defer crash.Guard("account session")
	st, err := c.Status()
	if err != nil {
		logf("account: %v", err)
		return
	}
	if !st.SignedIn {
		return
	}
	if _, err := c.RefreshSession(); err != nil {
		logf("account session: %v", err)
	}
}

// accountPassDue reports whether the account pass is due at now. It is the
// daemon's clock seam: the loop asks, and tests pass the times.
func accountPassDue(last, now time.Time) bool {
	return now.Sub(last) >= accountTeamSyncEvery
}

// syncAccountPass runs the account pass for a signed-in headless daemon, which
// stays up as an always-on device. The pass opens keys from the vault's cached
// key or from a device copy, and it sends keys to waiting devices. A device that
// has no keys yet is not an error, so its waiting is not logged each minute.
func syncAccountPass(c accountClient, logf func(string, ...any)) {
	defer crash.Guard("team sync")
	st, err := c.Status()
	if err != nil {
		logf("account: %v", err)
		return
	}
	if !st.SignedIn {
		return
	}
	res, err := c.Pass()
	if err != nil {
		if !accountPassQuiet(err) {
			logf("account pass: %v", err)
		}
		return
	}
	// An interrupted removal of the local recovery key resumes here, as in the app.
	if err := engine.RetireLocalRecoveryKey(); err != nil {
		logf("account pass: local recovery key: %v", err)
	}
	if n := res.HandedOver + len(res.Team.Opened) + len(res.Team.Rotated) + len(res.Team.Removed) + res.Team.HandedOut; n > 0 {
		logf("account pass: handed over %d, opened %d, handed out %d, rotated %d, removed %d",
			res.HandedOver, len(res.Team.Opened), res.Team.HandedOut, len(res.Team.Rotated), len(res.Team.Removed))
	}
}

// accountPassQuiet reports the pass failures that just mean "not yet": keys
// are not open here, or the account is not signed in.
func accountPassQuiet(err error) bool {
	var ae *account.Error
	if !errors.As(err, &ae) {
		return false
	}
	switch ae.Code {
	case "bundle_locked", "not_signed_in", "vault_not_open":
		return true
	}
	return false
}

func init() {
	accountSignInCmd.Flags().StringVar(&accountServer, "server", defaultAccountServer, "Syncter server address (https://, or http:// on this computer or a private network)")
	accountSignInCmd.Flags().StringVar(&accountEmail, "email", "", "account email (needed with a password or --company)")
	accountSignInCmd.Flags().StringVar(&accountDeviceName, "device-name", "", "name for this computer in the account's device list (default: this computer's host name)")
	accountSignInCmd.Flags().BoolVar(&accountPasswordStdin, "password-stdin", false, "read the password from stdin instead of the terminal")
	accountSignInCmd.Flags().StringVar(&accountTwoStep, "two-step", "", "second step to use: app, email, device or backup-code (default: the first one offered)")
	accountSignInCmd.Flags().BoolVar(&accountCodeStdin, "code-stdin", false, "read the second-step code from stdin after the password line")
	accountSignInCmd.Flags().StringVar(&accountWith, "with", "", "sign in through the browser with google, apple, microsoft or github")
	accountSignInCmd.Flags().BoolVar(&accountNoBrowser, "no-browser", false, "show the sign-in address to open on any computer (with --with or --company)")
	accountSignInCmd.Flags().BoolVar(&accountCompany, "company", false, "sign in through the browser with your company account (needs --email)")
	accountSignOutCmd.Flags().BoolVar(&accountSignOutYes, "yes", false, "sign out without asking")
	accountDevicesSignOutCmd.Flags().BoolVar(&accountDeviceYes, "yes", false, "sign the device out without asking")
	accountPasswordChangeCmd.Flags().BoolVar(&accountChangeStdin, "password-stdin", false, "read the current and the new password from stdin, one per line")
	accountDevicesCmd.AddCommand(accountDevicesListCmd, accountDevicesSignOutCmd)
	accountPasswordNotMeCmd.Flags().BoolVar(&accountNotMeStdin, "password-stdin", false, "read the new password from stdin, one line")
	accountPasswordCmd.AddCommand(accountPasswordChangeCmd, accountPasswordNotMeCmd)
	accountAlertsCmd.AddCommand(accountAlertsListCmd, accountAlertsReadCmd)
	accountCmd.AddCommand(accountSignInCmd, accountStatusCmd, accountSignOutCmd,
		accountDevicesCmd, accountPasswordCmd, accountAlertsCmd, accountNotMeCmd)
}
