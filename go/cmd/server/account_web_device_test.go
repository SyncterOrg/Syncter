package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
)

// browserLogin signs a browser in and names the device it kept, if any.
func (a passwordTestAccount) browserLogin(t *testing.T, deviceID string) *httptest.ResponseRecorder {
	t.Helper()
	a.fresh()
	browser := newSessionTestDevice(t, "Browser")
	browser.reg.Platform = "web"
	return accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": a.email, "signInKey": a.key, "device": browser.reg, "deviceId": deviceID,
	}, "")
}

func (a passwordTestAccount) browserSession(t *testing.T, deviceID string) (string, string) {
	t.Helper()
	recorder := a.browserLogin(t, deviceID)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	session := accountTestMap(t, recorder)["session"].(map[string]any)
	return sessionString(t, session, "accessToken"), sessionDeviceID(t, session)
}

func (a passwordTestAccount) activeDevices(t *testing.T) []Device {
	t.Helper()
	var devices []Device
	if err := a.s.db.Joins("JOIN users ON users.id = devices.user_id").
		Where("users.email = ? AND devices.revoked = ?", a.email, false).Find(&devices).Error; err != nil {
		t.Fatalf("read devices: %v", err)
	}
	return devices
}

// deviceCreatedAt is the time of a device's first sign-in, as the device list has it.
func (a passwordTestAccount) deviceCreatedAt(t *testing.T, token, id string) string {
	t.Helper()
	list := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, token)
	accountTestExpectStatus(t, list, http.StatusOK)
	for _, d := range accountTestMap(t, list)["devices"].([]any) {
		if d := d.(map[string]any); d["id"] == id {
			return d["createdAt"].(string)
		}
	}
	return ""
}

func TestReturningBrowserStaysOneDevice(t *testing.T) {
	a := newPasswordTestAccount(t, "browser@example.com")
	oldToken, oldID := a.browserSession(t, "")
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPatch, "/api/v1/accounts/devices/"+oldID,
		map[string]any{"name": "Library computer"}, a.phoneToken), http.StatusOK)
	accountTestExpectStatus(t, a.s.putCopyForTest(t, oldToken, map[string]any{"kind": keyCopyDevice, "subject": oldID}), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/alerts/read", map[string]any{}, oldToken), http.StatusOK)
	alerts := a.s.mailer.Count("alert:" + alertNewDeviceSignIn)
	var listed int64
	a.s.db.Model(&AccountAlertRead{}).Where("device_id = ?", oldID).Count(&listed)
	// The web app marks its versions with the time of the first sign-in.
	firstSignIn := a.deviceCreatedAt(t, oldToken, oldID)

	newToken, newID := a.browserSession(t, oldID)
	if got := a.deviceCreatedAt(t, newToken, newID); got == "" || got != firstSignIn {
		t.Fatalf("first sign-in of the returning browser = %q, want %q", got, firstSignIn)
	}

	devices := a.activeDevices(t)
	if len(devices) != 2 {
		t.Fatalf("active devices = %d, want the phone and one browser", len(devices))
	}
	for _, d := range devices {
		if d.ID == newID && d.DisplayName != "Library computer" {
			t.Fatalf("browser name = %q, want the name the person gave it", d.DisplayName)
		}
	}
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, newToken), http.StatusOK)
	old := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, oldToken)
	accountTestExpectStatus(t, old, http.StatusUnauthorized)
	var copies int64
	a.s.db.Model(&KeyCopy{}).Where("kind = ? AND subject = ?", keyCopyDevice, oldID).Count(&copies)
	if copies != 0 {
		t.Fatal("the key copy sealed to the old browser session is still stored")
	}
	if got := a.s.mailer.Count("alert:" + alertNewDeviceSignIn); got != alerts {
		t.Fatalf("a returning browser sent %d new-device alerts", got-alerts)
	}
	var kept int64
	a.s.db.Model(&AccountAlertRead{}).Where("device_id = ?", newID).Count(&kept)
	if kept != listed {
		t.Fatalf("read alerts kept = %d, want %d", kept, listed)
	}
}

func TestReturningBrowserAfterTwoFactor(t *testing.T) {
	a := newPasswordTestAccount(t, "browser-mfa@example.com")
	_, oldID := a.browserSession(t, "")
	user, err := a.s.accountFindUserByEmail(a.email)
	if err != nil {
		t.Fatalf("find user: %v", err)
	}
	if err := a.s.db.Create(&MFAFactor{ID: "factor-" + user.ID, UserID: user.ID, EmailEnabled: true}).Error; err != nil {
		t.Fatalf("enable email MFA: %v", err)
	}
	challenge := a.browserLogin(t, oldID)
	accountTestExpectStatus(t, challenge, http.StatusOK)
	code, err := a.s.accountCreateOTP(user.ID, accountOTPPurposeMFAEmail)
	if err != nil {
		t.Fatalf("create MFA code: %v", err)
	}
	if len(a.activeDevices(t)) != 2 {
		t.Fatal("the old browser entry ended before the second step")
	}
	browser := newSessionTestDevice(t, "Browser")
	browser.reg.Platform = "web"
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login/mfa", map[string]any{
		"challengeToken": accountTestMap(t, challenge)["challengeToken"], "code": code, "method": "email",
		"device": browser.reg, "deviceId": oldID,
	}, ""), http.StatusOK)
	if got := len(a.activeDevices(t)); got != 2 {
		t.Fatalf("active devices = %d, want 2", got)
	}
}

// The device id is not a secret, so it must never end anything but the account's
// own browser entry.
func TestNamedDeviceIsReplacedOnlyWhenItIsTheAccountsBrowser(t *testing.T) {
	a := newPasswordTestAccount(t, "victim@example.com")
	victimToken, victimID := a.browserSession(t, "")

	other := a
	other.email = "other@example.com"
	other.key = sessionTestSignInKey(t)
	a.fresh()
	session := a.s.signUpForTest(t, other.email, newSessionTestDevice(t, "Other"), other.key)
	a.s.confirmEmailForTest(t, sessionString(t, session, "accessToken"))
	other.browserSession(t, victimID)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, victimToken), http.StatusOK)

	a.browserSession(t, a.phoneID)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, a.phoneToken), http.StatusOK)

	a.fresh()
	laptop := newSessionTestDevice(t, "Laptop")
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/login", map[string]any{
		"email": a.email, "signInKey": a.key, "device": laptop.reg, "deviceId": victimID,
	}, ""), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, victimToken), http.StatusOK)

	// A browser signed out from another device counts as new when it returns.
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/devices/"+victimID+"/sign-out", nil, a.phoneToken), http.StatusOK)
	alerts := a.s.mailer.Count("alert:" + alertNewDeviceSignIn)
	a.browserSession(t, victimID)
	if got := a.s.mailer.Count("alert:" + alertNewDeviceSignIn); got != alerts+1 {
		t.Fatalf("a signed-out browser sent %d alerts, want 1", got-alerts)
	}
}

func TestUnconfirmedBrowserCanComeBackToConfirm(t *testing.T) {
	s := newAccountTestServer(t)
	browser := newSessionTestDevice(t, "Browser")
	browser.reg.Platform = "web"
	a := passwordTestAccount{s: s, email: "closed-tab@example.com", key: sessionTestSignInKey(t)}
	id := sessionDeviceID(t, s.signUpForTest(t, a.email, browser, a.key))

	accountTestExpectStatus(t, a.browserLogin(t, ""), http.StatusForbidden)
	token, _ := a.browserSession(t, id)
	s.confirmEmailForTest(t, token)
}

func TestReturningBrowserFitsTheDeviceLimit(t *testing.T) {
	s := newAccountTestServer(t)
	owner := s.workspaceTestUser(t, "limit-owner@example.com")
	member := s.workspaceTestUser(t, "limit-member@example.com")
	id := s.createWorkspaceForTest(t, owner, "Limit")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	s.setPolicyForTest(t, owner, id, func(p map[string]any) {
		p["devices"] = map[string]any{"limit": 2, "adminApproval": false, "signInDays": 0}
	})
	a := passwordTestAccount{s: s, email: member.email, key: member.key}
	_, browserID := a.browserSession(t, "")
	accountTestExpectStatus(t, a.browserLogin(t, ""), http.StatusForbidden)
	a.browserSession(t, browserID)
}
