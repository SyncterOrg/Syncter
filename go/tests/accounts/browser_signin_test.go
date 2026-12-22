package accounts

import (
	"encoding/json"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// TestBrowserGoogleAccountGetsKeysWithoutPasswordAgainstRealServer signs a new
// Google account in through the browser. The account gets its keys and a
// recovery key with no password copy. A second device opens with the recovery
// key, and a third one with an approval from the first.
func TestBrowserGoogleAccountGetsKeysWithoutPasswordAgainstRealServer(t *testing.T) {
	idp := newBrowserIdP(t)
	root, _ := startBrowserServer(t, buildServer(t), idp)

	a := newDevice(t)
	providers, err := a.svc.BrowserProviders(root)
	must(t, err)
	if !containsAll(providers, "company") {
		t.Fatalf("providers = %v, want company among them", providers)
	}
	_, err = a.svc.BrowserSignInFinish("unused-code", "")
	wantCode(t, err, "no_sign_in")

	res := browserSignIn(t, a, root, idp)
	if res.Status != "signed_in" || !opened(res.SignInResult) || res.RecoveryKey == "" {
		t.Fatalf("new Google account = %+v, want signed in, keys open and a recovery key", res)
	}
	if string(res.AutoJoin) != "null" {
		t.Fatalf("autoJoin = %s, want null for a social sign-in", res.AutoJoin)
	}
	st := status(t, a)
	if st.HasPassword || !st.BundleOpen || !st.RecoveryKeyUnconfirmed || !st.EmailVerified {
		t.Fatalf("status after new account = %+v", st)
	}
	wantNoPassword(t, a)

	// The device copy opens the keys again after a lock, with no password.
	a.svc.Lock()
	must(t, a.svc.Unlock())
	must(t, a.svc.ConfirmRecoveryKeySaved())

	// A workspace made from the account works with no password copy.
	ws, err := a.svc.CreateWorkspace("Browser team")
	must(t, err)
	if ws.ID == "" {
		t.Fatal("workspace was not made")
	}

	// Second device: it has no device copy, so the recovery key opens it.
	b := newDevice(t)
	resB := browserSignIn(t, b, root, idp)
	if resB.Status != "signed_in" || opened(resB.SignInResult) {
		t.Fatalf("second device = %+v, want signed in with the keys closed", resB)
	}
	must(t, b.svc.UnlockWithRecoveryKey(res.RecoveryKey))
	if !status(t, b).BundleOpen {
		t.Fatal("second device keys still closed after the recovery key")
	}

	// Third device: approval by the first device.
	c := newDevice(t)
	browserSignIn(t, c, root, idp)
	req, err := c.svc.RequestApproval()
	must(t, err)
	findApproval(t, a, req.ApprovalID)
	if _, err := a.svc.ApprovalRespond(req.ApprovalID, req.Number, false); err != nil {
		t.Fatalf("approve third device: %v", err)
	}
	ans, err := c.svc.ApprovalStatus(req.ApprovalID)
	must(t, err)
	if ans.Status != "approved" || !ans.BundleOpen {
		t.Fatalf("approval status = %+v, want approved with keys open", ans)
	}
}

// TestBrowserSignInTwoStepAfterProviderAgainstRealServer asks for the account's
// authenticator code after the provider answers.
func TestBrowserSignInTwoStepAfterProviderAgainstRealServer(t *testing.T) {
	idp := newBrowserIdP(t)
	root, _ := startBrowserServer(t, buildServer(t), idp)

	a := newDevice(t)
	browserSignIn(t, a, root, idp)
	token, _ := a.accessToken(t)
	var setup struct {
		Secret string `json:"secret"`
	}
	must(t, json.Unmarshal(postJSON(t, root+"/api/v1/auth/mfa/totp/setup", token, nil), &setup))
	postJSON(t, root+"/api/v1/auth/mfa/totp/enable", token, map[string]string{"code": totpNow(t, setup.Secret)})

	b := newDevice(t)
	started := browserStart(t, b, root, idp)
	code, errCode := browserReturn(t, started.AuthorizationURL, false)
	if code == "" || errCode != "" {
		t.Fatalf("browser answered code=%q error=%q", code, errCode)
	}
	res, err := b.svc.BrowserSignInFinish(code, "")
	must(t, err)
	if res.Status != "mfa_required" || !containsAll(res.Methods, "totp") {
		t.Fatalf("after provider = %+v, want mfa_required with totp", res)
	}
	done, err := b.svc.SignInMFA(totpNow(t, setup.Secret), "totp")
	must(t, err)
	if done.Status != "signed_in" {
		t.Fatalf("two-step = %+v, want signed in", done)
	}
}

// TestBrowserUnverifiedEmailNeedsCodeThenGetsKeysAgainstRealServer: the provider
// does not verify the email, so the account has no keys until its code is
// confirmed.
func TestBrowserUnverifiedEmailNeedsCodeThenGetsKeysAgainstRealServer(t *testing.T) {
	const email = "unverified-browser@example.com"
	idp := newBrowserIdP(t)
	idp.set(email, "subject-unverified", false)
	root, logs := startBrowserServer(t, buildServer(t), idp)

	u := newDevice(t)
	res := browserSignIn(t, u, root, idp)
	if res.Status != "signed_in" || opened(res.SignInResult) || res.RecoveryKey != "" {
		t.Fatalf("unverified sign-in = %+v, want signed in with no keys yet", res)
	}
	st := status(t, u)
	if st.EmailVerified || st.HasPassword || st.BundleOpen {
		t.Fatalf("status before the code = %+v", st)
	}

	conf, err := u.svc.ConfirmEmail(waitCode(t, logs, email, "signup_verify"))
	must(t, err)
	if !conf.EmailVerified || !conf.SetupDone || conf.RecoveryKey == "" {
		t.Fatalf("confirm = %+v, want setup done with a recovery key", conf)
	}
	if st := status(t, u); !st.BundleOpen || st.HasPassword {
		t.Fatalf("status after confirm = %+v", st)
	}
}

// TestBrowserSignInRefusalsAndStateAgainstRealServer covers the refusals: no
// sign-in in progress, a provider refusal, an existing account with the same
// email, and a code from another sign-in.
func TestBrowserSignInRefusalsAndStateAgainstRealServer(t *testing.T) {
	idp := newBrowserIdP(t)
	root, logs := startBrowserServer(t, buildServer(t), idp)

	// No sign-in in progress: nothing is sent and the call says so.
	none := newDevice(t)
	_, err := none.svc.BrowserSignInFinish("code", "")
	wantCode(t, err, "no_sign_in")

	// Cancelled at the provider: the app gets the error and no sign-in stays open.
	cancelled := newDevice(t)
	started := browserStart(t, cancelled, root, idp)
	code, errCode := browserReturn(t, started.AuthorizationURL, true)
	if code != "" || errCode != "social_denied" {
		t.Fatalf("provider refusal answered code=%q error=%q", code, errCode)
	}
	_, err = cancelled.svc.BrowserSignInFinish("", errCode)
	wantCode(t, err, "social_denied")
	_, err = cancelled.svc.BrowserSignInFinish("code", "")
	wantCode(t, err, "no_sign_in")

	// An account with this email exists: a social sign-in never joins it.
	const existing = "existing-browser@example.com"
	signedUp(t, root, logs, existing)
	idp.set(existing, "subject-existing", true)
	taken := newDevice(t)
	started = browserStart(t, taken, root, idp)
	code, errCode = browserReturn(t, started.AuthorizationURL, false)
	if code == "" || errCode != "" {
		t.Fatalf("browser answered code=%q error=%q", code, errCode)
	}
	_, err = taken.svc.BrowserSignInFinish(code, "")
	wantCode(t, err, "account_exists")

	// A code from an earlier sign-in is refused, and the current sign-in still
	// finishes with its own code.
	idp.set("browser-state@example.com", "subject-state", true)
	e := newDevice(t)
	first := browserStart(t, e, root, idp)
	firstCode, _ := browserReturn(t, first.AuthorizationURL, false)
	second := browserStart(t, e, root, idp)
	_, err = e.svc.BrowserSignInFinish(firstCode, "")
	wantCode(t, err, "social_state_invalid")
	secondCode, _ := browserReturn(t, second.AuthorizationURL, false)
	res, err := e.svc.BrowserSignInFinish(secondCode, "")
	must(t, err)
	if res.Status != "signed_in" || !opened(res.SignInResult) {
		t.Fatalf("current sign-in = %+v, want signed in with the keys open", res)
	}
}

// TestBrowserSignedOutDeviceStartOverAndRenewAgainstRealServer: once the keys
// have no open way on a device, start over makes new keys; renewing the
// recovery key then retires the key made before.
func TestBrowserSignedOutDeviceStartOverAndRenewAgainstRealServer(t *testing.T) {
	idp := newBrowserIdP(t)
	root, logs := startBrowserServer(t, buildServer(t), idp)

	a := newDevice(t)
	first := browserSignIn(t, a, root, idp)
	if first.RecoveryKey == "" {
		t.Fatal("first device got no recovery key")
	}
	if _, err := a.svc.SignOutThisDevice(); err != nil {
		t.Fatalf("sign out: %v", err)
	}

	// A new device with no way to open the keys starts over.
	b := newDevice(t)
	browserSignIn(t, b, root, idp)
	if _, err := b.svc.StartOverCode(); err != nil {
		t.Fatalf("start over code: %v", err)
	}
	started, err := b.svc.StartOver(account.StartOverInput{Code: waitCode(t, logs, browserDefaultEmail, "start_over")})
	must(t, err)
	if started.RecoveryKey == "" || !started.RecoveryKeyUnconfirmed {
		t.Fatalf("start over = %+v, want a recovery key to confirm", started)
	}
	wantNoPassword(t, b)

	// Renew: the key made by start over stops working.
	renewed, err := b.svc.RenewRecoveryKey()
	must(t, err)
	if renewed == "" || renewed == started.RecoveryKey {
		t.Fatal("renewed recovery key is missing or the same as before")
	}
	c := newDevice(t)
	browserSignIn(t, c, root, idp)
	wantCode(t, c.svc.UnlockWithRecoveryKey(started.RecoveryKey), "recovery_key_wrong")
	must(t, c.svc.UnlockWithRecoveryKey(renewed))
	if !status(t, c).BundleOpen {
		t.Fatal("renewed recovery key did not open the keys")
	}
}
