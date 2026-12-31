package main

import (
	"context"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// listAlerts returns the alerts one device lists.
func (a passwordTestAccount) listAlerts(t *testing.T, token string) []map[string]any {
	t.Helper()
	a.fresh()
	recorder := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/alerts", nil, token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return mapList(t, accountTestMap(t, recorder), "alerts")
}

// alertKinds returns the kinds one device lists.
func (a passwordTestAccount) alertKinds(t *testing.T, token string) map[string]bool {
	t.Helper()
	kinds := map[string]bool{}
	for _, alert := range a.listAlerts(t, token) {
		kinds[alert["kind"].(string)] = true
	}
	return kinds
}

// shareFromDevice creates a public share as the account on the given device.
func (a passwordTestAccount) shareFromDevice(t *testing.T, deviceID string) {
	t.Helper()
	if err := a.s.db.AutoMigrate(&Share{}); err != nil {
		t.Fatalf("migrate shares: %v", err)
	}
	user, err := a.s.accountFindUserByEmail(a.email)
	if err != nil {
		t.Fatalf("find account: %v", err)
	}
	if err := a.s.db.Model(user).Update("share_terms_at", time.Now()).Error; err != nil {
		t.Fatalf("agree to the terms: %v", err)
	}
	req := httptest.NewRequest(http.MethodPost, "/api/v1/shares", strings.NewReader(`{"kind":"public"}`))
	ctx := context.WithValue(req.Context(), "userID", user.ID)
	ctx = context.WithValue(ctx, "deviceID", deviceID)
	recorder := httptest.NewRecorder()
	a.s.handleCreateShare(recorder, req.WithContext(ctx))
	accountTestExpectStatus(t, recorder, http.StatusCreated)
}

func TestEachAlertIsEmailedAndListedOnTheOtherDevices(t *testing.T) {
	a := newPasswordTestAccount(t, "alerts@example.com")
	_, laptopSession := a.signIn(t, "Laptop", a.key)
	laptopToken := sessionString(t, laptopSession, "accessToken")

	a.enableTOTP(t)
	a.fresh()
	accountTestExpectStatus(t, accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/alerts/backup-key-export",
		map[string]any{}, a.phoneToken), http.StatusOK)
	a.shareFromDevice(t, a.phoneID)
	a.requestResetCode(t)

	laptopKinds := a.alertKinds(t, laptopToken)
	for _, kind := range []string{alertTwoFactorChanged, alertBackupKeyExported, alertNewShare, alertRecoveryStarted} {
		if !laptopKinds[kind] {
			t.Fatalf("laptop does not list %s", kind)
		}
	}
	phoneKinds := a.alertKinds(t, a.phoneToken)
	for _, kind := range []string{alertNewDeviceSignIn, alertRecoveryStarted} {
		if !phoneKinds[kind] {
			t.Fatalf("phone does not list %s", kind)
		}
	}
	for _, kind := range []string{alertTwoFactorChanged, alertBackupKeyExported, alertNewShare} {
		if phoneKinds[kind] {
			t.Fatalf("phone lists %s, which it caused itself", kind)
		}
	}
	if laptopKinds[alertNewDeviceSignIn] {
		t.Fatal("laptop lists its own sign-in")
	}

	for _, kind := range []string{alertNewDeviceSignIn, alertTwoFactorChanged, alertBackupKeyExported, alertNewShare, alertRecoveryStarted} {
		mail := a.s.mailer.LastAlert(kind)
		if mail == nil {
			t.Fatalf("no mail for %s", kind)
		}
		if mail.Subject == "" || mail.Body == "" {
			t.Fatalf("mail for %s has no text", kind)
		}
		if strings.Contains(mail.Body, "{") {
			t.Fatalf("mail for %s has an unfilled placeholder: %s", kind, mail.Body)
		}
	}
}

func TestAlertsCanBeMarkedReadPerDevice(t *testing.T) {
	a := newPasswordTestAccount(t, "read-alerts@example.com")
	_, laptopSession := a.signIn(t, "Laptop", a.key)
	laptopToken := sessionString(t, laptopSession, "accessToken")
	a.enableTOTP(t)

	if got := a.unreadCount(t, laptopToken); got != 1 {
		t.Fatalf("laptop unread before reading = %d, want 1", got)
	}
	a.fresh()
	recorder := accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/alerts/read", map[string]any{}, laptopToken)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if marked := accountTestMap(t, recorder)["marked"]; marked != float64(1) {
		t.Fatalf("marked = %v, want 1", marked)
	}
	if got := a.unreadCount(t, laptopToken); got != 0 {
		t.Fatalf("laptop unread after reading = %d, want 0", got)
	}
	// The phone sees the laptop's sign-in, and not the two-factor change it made.
	if got := a.unreadCount(t, a.phoneToken); got != 1 {
		t.Fatalf("phone unread = %d, want 1 (the laptop sign-in)", got)
	}

	a.fresh()
	recorder = accountTestDo(t, a.s.mux, http.MethodPost, "/api/v1/accounts/alerts/read", map[string]any{"ids": []string{}}, laptopToken)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	if marked := accountTestMap(t, recorder)["marked"]; marked != float64(0) {
		t.Fatalf("second read marked = %v, want 0", marked)
	}
}

// unreadCount returns the unread count one device sees.
func (a passwordTestAccount) unreadCount(t *testing.T, token string) int {
	t.Helper()
	a.fresh()
	recorder := accountTestDo(t, a.s.mux, http.MethodGet, "/api/v1/accounts/alerts", nil, token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	count, _ := accountTestMap(t, recorder)["unreadCount"].(float64)
	return int(count)
}

func TestFailedSignInsAlertOnTheFifthWrongKey(t *testing.T) {
	a := newPasswordTestAccount(t, "failures@example.com")
	wrong := func() {
		t.Helper()
		if got := a.signInStatus(t, sessionTestSignInKey(t)); got != http.StatusUnauthorized {
			t.Fatalf("wrong key status = %d, want 401", got)
		}
	}
	alerts := func() int { return a.s.mailer.Count("alert:" + alertFailedSignIns) }

	for i := 0; i < 4; i++ {
		wrong()
	}
	if alerts() != 0 {
		t.Fatal("alert sent before the fifth failure")
	}
	wrong()
	if alerts() != 1 {
		t.Fatalf("alerts at the fifth failure = %d, want 1", alerts())
	}
	wrong()
	if alerts() != 1 {
		t.Fatalf("alerts after the sixth failure = %d, want still 1", alerts())
	}

	// A correct sign-in starts the count again.
	a.signIn(t, "Laptop", a.key)
	for i := 0; i < 4; i++ {
		wrong()
	}
	if alerts() != 1 {
		t.Fatalf("alerts after a correct sign-in and four failures = %d, want 1", alerts())
	}
}

func TestAlertsStayWithinTheirAccount(t *testing.T) {
	a := newPasswordTestAccount(t, "mine-alerts@example.com")
	a.enableTOTP(t)

	_, _, otherSession := a.s.keysTestAccount(t, "other-alerts@example.com")
	otherToken := sessionString(t, otherSession, "accessToken")
	if kinds := a.alertKinds(t, otherToken); len(kinds) != 0 {
		t.Fatalf("other account lists alerts: %v", kinds)
	}
	if kinds := a.alertKinds(t, a.phoneToken); len(kinds) != 0 {
		t.Fatalf("phone lists the two-factor alert it caused: %v", kinds)
	}
}
