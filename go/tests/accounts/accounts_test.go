package accounts

import (
	"bytes"
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

const (
	vaultPassword   = "integration vault password"
	accountPassword = "integration password 2026"
	refreshContext  = "syncter-session-refresh-v1"
)

// device is one computer or phone: its own vault and its own engine service.
type device struct {
	svc *account.Service
	v   *vault.Vault
}

func newDevice(t *testing.T) device {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter-vault.json")
	v, _, err := vault.Create(path, vaultPassword, false, vault.TestKDF)
	if err != nil {
		t.Fatalf("create vault: %v", err)
	}
	return device{svc: account.NewService(v), v: v}
}

// lossyProxy sits between a device and the server. For the next few refresh
// calls it lets the server rotate the token and then replaces the reply with a
// 502, as a dropped connection would. The engine must retry inside the 30 s
// reuse window.
type lossyProxy struct {
	srv     *httptest.Server
	mu      sync.Mutex
	lose    int
	dropped int
}

func newLossyProxy(t *testing.T, target string) *lossyProxy {
	t.Helper()
	u, err := url.Parse(target)
	if err != nil {
		t.Fatalf("parse server address: %v", err)
	}
	p := &lossyProxy{}
	rp := httputil.NewSingleHostReverseProxy(u)
	rp.ModifyResponse = func(resp *http.Response) error {
		if resp.Request.URL.Path != "/api/v1/accounts/session/refresh" {
			return nil
		}
		p.mu.Lock()
		drop := p.lose > 0
		if drop {
			p.lose--
			p.dropped++
		}
		p.mu.Unlock()
		if !drop {
			return nil
		}
		_ = resp.Body.Close()
		body := `{"error":"The reply was lost.","code":"reply_lost"}`
		resp.StatusCode = http.StatusBadGateway
		resp.Status = "502 Bad Gateway"
		resp.Body = io.NopCloser(strings.NewReader(body))
		resp.ContentLength = int64(len(body))
		resp.Header.Set("Content-Type", "application/json")
		return nil
	}
	p.srv = httptest.NewServer(rp)
	t.Cleanup(p.srv.Close)
	return p
}

// droppedReplies counts refresh replies the proxy replaced with a 502.
func (p *lossyProxy) droppedReplies() int {
	p.mu.Lock()
	defer p.mu.Unlock()
	return p.dropped
}

func (p *lossyProxy) loseRefreshReplies(n int) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.lose = n
}

// unissuedRecoveryKey is a key in the recovery key shape that no account ever
// got. It is random, so it never matches a key the test issued.
func unissuedRecoveryKey(t *testing.T) string {
	t.Helper()
	const alphabet = "23456789ABCDEFGHJKMNPQRSTVWXYZ"
	raw := make([]byte, 32)
	if _, err := rand.Read(raw); err != nil {
		t.Fatalf("random key: %v", err)
	}
	out := make([]byte, 0, 39)
	for i, b := range raw {
		if i > 0 && i%4 == 0 {
			out = append(out, '-')
		}
		out = append(out, alphabet[int(b)%len(alphabet)])
	}
	return string(out)
}

func must(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
}

// wantCode checks the stable code of an engine error.
func wantCode(t *testing.T, err error, code string) {
	t.Helper()
	var ae *account.Error
	if !errors.As(err, &ae) || ae.Code != code {
		t.Fatalf("error = %v, want code %q", err, code)
	}
}

func status(t *testing.T, d device) account.Status {
	t.Helper()
	st, err := d.svc.Status()
	must(t, err)
	return st
}

// accessToken rotates this device's refresh token from the test side and
// writes the new one back to the vault, so the engine stays in step. It is used
// only for server calls the engine has no export for.
func (d device) accessToken(t *testing.T) (token, root string) {
	t.Helper()
	raw, ok := d.v.Setting("account")
	if !ok {
		t.Fatal("no account setting in the vault")
	}
	encoded, err := json.Marshal(raw)
	must(t, err)
	var st map[string]any
	must(t, json.Unmarshal(encoded, &st))
	root, _ = st["serverUrl"].(string)
	deviceID, _ := st["deviceId"].(string)
	refresh, _ := st["refreshToken"].(string)
	signingKey, _ := st["signingPrivateKey"].(string)
	priv, err := base64.StdEncoding.DecodeString(signingKey)
	must(t, err)

	var ch struct {
		Challenge string `json:"challenge"`
	}
	status, body := call(t, http.MethodPost, root+"/api/v1/accounts/session/challenge", "", map[string]string{"deviceId": deviceID})
	if status != http.StatusOK {
		t.Fatalf("challenge: status %d", status)
	}
	must(t, json.Unmarshal(body, &ch))
	sig := ed25519.Sign(ed25519.PrivateKey(priv), []byte(refreshContext+"\n"+deviceID+"\n"+ch.Challenge))
	status, body = call(t, http.MethodPost, root+"/api/v1/accounts/session/refresh", "", map[string]string{
		"deviceId":     deviceID,
		"refreshToken": refresh,
		"challenge":    ch.Challenge,
		"signature":    base64.StdEncoding.EncodeToString(sig),
	})
	if status != http.StatusOK {
		t.Fatalf("refresh: status %d", status)
	}
	var out struct {
		AccessToken           string `json:"accessToken"`
		RefreshToken          string `json:"refreshToken"`
		RefreshTokenExpiresAt int64  `json:"refreshTokenExpiresAt"`
	}
	must(t, json.Unmarshal(body, &out))
	st["refreshToken"] = out.RefreshToken
	st["refreshTokenExpiresAt"] = out.RefreshTokenExpiresAt
	must(t, d.v.SetSetting("account", st))
	return out.AccessToken, root
}

// call sends one JSON request and returns the status and raw body.
func call(t *testing.T, method, target, bearer string, in any) (int, []byte) {
	t.Helper()
	var body io.Reader
	if in != nil {
		raw, err := json.Marshal(in)
		must(t, err)
		body = bytes.NewReader(raw)
	}
	req, err := http.NewRequest(method, target, body)
	must(t, err)
	if in != nil {
		req.Header.Set("Content-Type", "application/json")
	}
	if bearer != "" {
		req.Header.Set("Authorization", "Bearer "+bearer)
	}
	resp, err := http.DefaultClient.Do(req)
	must(t, err)
	defer resp.Body.Close()
	raw, err := io.ReadAll(resp.Body)
	must(t, err)
	return resp.StatusCode, raw
}

// deleteCopy removes one locked copy on the server, as a password change
// elsewhere would. The engine has no export for this, so the test calls the
// server directly with the device's own session.
func deleteCopy(t *testing.T, d device, kind string) {
	t.Helper()
	token, root := d.accessToken(t)
	status, body := call(t, http.MethodDelete, root+"/api/v1/accounts/keys/copies/"+kind, token, nil)
	if status != http.StatusOK {
		t.Fatalf("delete %s copy: status %d: %s", kind, status, body)
	}
}

// findApproval returns the pending request with id from the approver's list.
func findApproval(t *testing.T, approver device, id string) account.Approval {
	t.Helper()
	list, err := approver.svc.ApprovalList()
	must(t, err)
	for _, a := range list {
		if a.ID == id {
			return a
		}
	}
	t.Fatalf("approval %s is not in the approver's list", id)
	return account.Approval{}
}

// TestAccountEngineAgainstRealServer builds cmd/server, starts it on a free
// port with a temporary database and the test mail mode, and runs the account
// engine on several devices against it.
func TestAccountEngineAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	proxy := newLossyProxy(t, root)
	email := "engine-test@example.test"

	// Sign-up on the first device, then the email code and setup.
	a := newDevice(t)
	signUp, err := a.svc.SignUp(account.SignUpInput{Email: email, Password: accountPassword, DeviceName: "First Mac", Platform: "macos", ServerURL: root})
	must(t, err)
	if signUp.Email != email || signUp.EmailVerified {
		t.Fatalf("sign-up result = %+v", signUp)
	}
	conf, err := a.svc.ConfirmEmail(waitCode(t, logs, email, "signup_verify"))
	must(t, err)
	if !conf.EmailVerified || !conf.SetupDone || conf.RecoveryKey == "" {
		t.Fatalf("confirm result = %+v", conf)
	}
	recoveryFirst := conf.RecoveryKey
	st := status(t, a)
	if !st.SignedIn || !st.EmailVerified || !st.BundleOpen || !st.RecoveryKeyUnconfirmed || st.SetupPending {
		t.Fatalf("status after setup = %+v", st)
	}

	// Renew before the key is confirmed: the first key stops working.
	recovery, err := a.svc.RenewRecoveryKey()
	must(t, err)
	if recovery == recoveryFirst {
		t.Fatal("renew returned the same recovery key")
	}
	must(t, a.svc.ConfirmRecoveryKeySaved())
	if status(t, a).RecoveryKeyUnconfirmed {
		t.Fatal("recovery key still unconfirmed after the person saved it")
	}

	// Sign-in by password on a second device, through the lossy proxy.
	b := newDevice(t)
	signIn, err := b.svc.SignIn(account.SignInInput{Email: email, Password: accountPassword, DeviceName: "Second Phone", Platform: "android", ServerURL: proxy.srv.URL})
	must(t, err)
	if signIn.Status != "signed_in" || signIn.BundleOpen == nil || !*signIn.BundleOpen {
		t.Fatalf("second device sign-in = %+v, want the bundle open", signIn)
	}
	bDevice := status(t, b).DeviceID

	// The reply to a refresh is lost after the server rotates the token. The
	// engine retries with the old token inside the 30 s window and succeeds.
	proxy.loseRefreshReplies(1)
	exp, err := b.svc.RefreshSession()
	must(t, err)
	if exp <= time.Now().Unix() {
		t.Fatalf("access token expiry %d is not in the future", exp)
	}
	if proxy.droppedReplies() != 1 {
		t.Fatalf("proxy dropped %d refresh replies, want 1: the retry path did not run", proxy.droppedReplies())
	}
	_, err = b.svc.RefreshSession()
	must(t, err)

	// The password copy goes, so a third device cannot open the keys by password.
	deleteCopy(t, a, "password")
	c := newDevice(t)
	signIn, err = c.svc.SignIn(account.SignInInput{Email: email, Password: accountPassword, DeviceName: "Third Tablet", Platform: "android", ServerURL: root})
	must(t, err)
	if signIn.BundleOpen == nil || *signIn.BundleOpen {
		t.Fatalf("third device opened the bundle without a password copy: %+v", signIn)
	}

	// Approval, wrong number first: the approver denies it.
	wrongReq, err := c.svc.RequestApproval()
	must(t, err)
	item := findApproval(t, a, wrongReq.ApprovalID)
	wrong := ""
	for _, n := range item.Numbers {
		if n != wrongReq.Number {
			wrong = n
			break
		}
	}
	_, err = a.svc.ApprovalRespond(item.ID, "7", false)
	wantCode(t, err, "number_invalid")
	got, err := a.svc.ApprovalRespond(item.ID, wrong, false)
	must(t, err)
	if got != "denied" {
		t.Fatalf("wrong number answered %q, want denied", got)
	}
	denied, err := c.svc.ApprovalStatus(wrongReq.ApprovalID)
	must(t, err)
	if denied.Status != "denied" || denied.BundleOpen {
		t.Fatalf("status after wrong number = %+v", denied)
	}

	// Approval, right number on a new request: the approver seals the device copy.
	rightReq, err := c.svc.RequestApproval()
	must(t, err)
	item = findApproval(t, a, rightReq.ApprovalID)
	got, err = a.svc.ApprovalRespond(item.ID, rightReq.Number, false)
	must(t, err)
	if got != "approved" {
		t.Fatalf("right number answered %q, want approved", got)
	}
	approved, err := c.svc.ApprovalStatus(rightReq.ApprovalID)
	must(t, err)
	if approved.Status != "approved" || !approved.BundleOpen {
		t.Fatalf("status after right number = %+v", approved)
	}

	// The approval let the third device make the password copy again. Without one, the
	// recovery key opens a fourth device. The first key no longer opens.
	deleteCopy(t, a, "password")
	d := newDevice(t)
	signIn, err = d.svc.SignIn(account.SignInInput{Email: email, Password: accountPassword, DeviceName: "Old Laptop", Platform: "linux", ServerURL: root})
	must(t, err)
	if signIn.BundleOpen == nil || *signIn.BundleOpen {
		t.Fatalf("fourth device opened the bundle without a password copy: %+v", signIn)
	}
	wantCode(t, d.svc.UnlockWithRecoveryKey(recoveryFirst), "recovery_key_wrong")
	must(t, d.svc.UnlockWithRecoveryKey(strings.ToLower(recovery)))
	if !status(t, d).BundleOpen {
		t.Fatal("recovery key did not open the bundle")
	}

	// Devices: list, rename, sign another device out. Its next connect wipes it.
	devices, err := a.svc.ListDevices()
	must(t, err)
	if len(devices) < 4 {
		t.Fatalf("device list has %d devices, want at least 4", len(devices))
	}
	renamed, err := a.svc.RenameDevice(bDevice, "Second Phone renamed")
	must(t, err)
	if renamed.Name != "Second Phone renamed" {
		t.Fatalf("renamed device = %+v", renamed)
	}
	signedOut, err := a.svc.SignOutDevice(bDevice)
	must(t, err)
	if signedOut != bDevice {
		t.Fatalf("signed out %q, want %q", signedOut, bDevice)
	}
	_, err = b.svc.RefreshSession()
	wantCode(t, err, "device_wipe_required")
	if status(t, b).SignedIn {
		t.Fatal("the signed-out device still holds its session")
	}

	// Self sign-out on the fourth device.
	serverSignedOut, err := d.svc.SignOutThisDevice()
	must(t, err)
	if !serverSignedOut || status(t, d).SignedIn {
		t.Fatalf("self sign-out: server=%v status=%+v", serverSignedOut, status(t, d))
	}

	// Start over on a fifth device. Its own copies are gone, and the other
	// devices holding copies are signed out first.
	deleteCopy(t, a, "password")
	e := newDevice(t)
	signIn, err = e.svc.SignIn(account.SignInInput{Email: email, Password: accountPassword, DeviceName: "Spare Phone", Platform: "android", ServerURL: root})
	must(t, err)
	if signIn.BundleOpen == nil || *signIn.BundleOpen {
		t.Fatalf("fifth device opened the bundle: %+v", signIn)
	}
	aDevice := status(t, a).DeviceID
	cDevice := status(t, c).DeviceID
	_, err = e.svc.SignOutDevice(aDevice)
	must(t, err)
	_, err = e.svc.SignOutDevice(cDevice)
	must(t, err)

	_, err = e.svc.StartOverCode()
	must(t, err)
	startOverCode := waitCode(t, logs, email, "start_over")
	_, err = e.svc.StartOver(account.StartOverInput{Code: "00000000"})
	wantCode(t, err, "invalid_code")
	fresh, err := e.svc.StartOver(account.StartOverInput{Code: startOverCode})
	must(t, err)
	if fresh.RecoveryKey == "" || fresh.RecoveryKey == recovery || !fresh.RecoveryKeyUnconfirmed {
		t.Fatalf("start over result = %+v", fresh)
	}
	est := status(t, e)
	if !est.BundleOpen || !est.RecoveryKeyUnconfirmed {
		t.Fatalf("status after start over = %+v", est)
	}

	// The key from before Start over opens the archived bundle. The new key
	// does not open an earlier one, and neither does a key never issued.
	previous, err := e.svc.TryPreviousRecoveryKey(recovery)
	must(t, err)
	if previous.ArchiveID == "" || previous.ArchivedAt == "" {
		t.Fatalf("previous keys = %+v", previous)
	}
	_, err = e.svc.TryPreviousRecoveryKey(fresh.RecoveryKey)
	wantCode(t, err, "previous_keys_not_found")
	_, err = e.svc.TryPreviousRecoveryKey(unissuedRecoveryKey(t))
	wantCode(t, err, "previous_keys_not_found")

	// The device keeps working from its cached key after a lock.
	e.svc.Lock()
	must(t, e.svc.Unlock())
	if !status(t, e).BundleOpen {
		t.Fatal("unlock with the cached key did not open the bundle")
	}
	serverSignedOut, err = e.svc.SignOutThisDevice()
	must(t, err)
	if !serverSignedOut {
		t.Fatal("server did not confirm the last sign-out")
	}
}
