package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"
)

// handoverTestAccount is a phone and a laptop after a password reset. The reset has
// opened a key handover; newKey is the key the next sign-in uses.
type handoverTestAccount struct {
	passwordTestAccount
	laptopToken string
	newKey      string
}

func newHandoverTestAccount(t *testing.T, email string) handoverTestAccount {
	t.Helper()
	a := newPasswordTestAccount(t, email)
	_, laptopSession := a.signIn(t, "Laptop", a.key)
	code := a.requestResetCode(t)
	newKey := sessionTestSignInKey(t)
	accountTestExpectStatus(t, a.reset(t, a.resetBody(t, code, newKey)), http.StatusOK)
	return handoverTestAccount{
		passwordTestAccount: a,
		laptopToken:         sessionString(t, laptopSession, "accessToken"),
		newKey:              newKey,
	}
}

// signInTablet signs a new tablet in with the reset key. It returns the tablet's
// access token and device id.
func (h handoverTestAccount) signInTablet(t *testing.T) (string, string) {
	t.Helper()
	_, session := h.signIn(t, "Tablet", h.newKey)
	return sessionString(t, session, "accessToken"), sessionDeviceID(t, session)
}

func (h handoverTestAccount) listHandovers(t *testing.T, token string) []map[string]any {
	t.Helper()
	h.fresh()
	recorder := accountTestDo(t, h.s.mux, http.MethodGet, "/api/v1/accounts/key-handovers", nil, token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return mapList(t, accountTestMap(t, recorder), "handovers")
}

func (h handoverTestAccount) seal(t *testing.T, token, handoverID, wrapped string) *httptest.ResponseRecorder {
	t.Helper()
	h.fresh()
	return accountTestDo(t, h.s.mux, http.MethodPost,
		"/api/v1/accounts/key-handovers/"+handoverID+"/copy", map[string]any{"wrappedKey": wrapped}, token)
}

func (h handoverTestAccount) notMe(t *testing.T, token, handoverID string) *httptest.ResponseRecorder {
	t.Helper()
	h.fresh()
	return accountTestDo(t, h.s.mux, http.MethodPost,
		"/api/v1/accounts/key-handovers/"+handoverID+"/not-me", map[string]any{}, token)
}

// deviceCopyFor returns the device copy this device sees on GET /accounts/keys, or nil.
func (h handoverTestAccount) deviceCopyFor(t *testing.T, token string) map[string]any {
	t.Helper()
	h.fresh()
	recorder := accountTestDo(t, h.s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	copyView, _ := accountTestMap(t, recorder)["deviceCopy"].(map[string]any)
	return copyView
}

// mapList returns the items of a JSON array field as objects.
func mapList(t *testing.T, body map[string]any, field string) []map[string]any {
	t.Helper()
	raw, _ := body[field].([]any)
	out := make([]map[string]any, 0, len(raw))
	for _, item := range raw {
		value, ok := item.(map[string]any)
		if !ok {
			t.Fatalf("%s item is not an object: %v", field, item)
		}
		out = append(out, value)
	}
	return out
}

func TestHandoverGoesToTheSignInDeviceAndNowhereElse(t *testing.T) {
	h := newHandoverTestAccount(t, "handover@example.com")
	tabletToken, tabletID := h.signInTablet(t)

	handovers := h.listHandovers(t, h.phoneToken)
	if len(handovers) != 1 || handovers[0]["deviceId"] != tabletID {
		t.Fatalf("handovers for the phone = %v, want one for the tablet", handovers)
	}
	handoverID := handovers[0]["id"].(string)
	if got := h.listHandovers(t, tabletToken); len(got) != 0 {
		t.Fatalf("tablet lists its own handover: %v", got)
	}

	wrapped := keysTestBytes(t, 48)
	accountTestExpectStatus(t, h.seal(t, h.laptopToken, handoverID, wrapped), http.StatusOK)

	copyView := h.deviceCopyFor(t, tabletToken)
	if copyView == nil || copyView["wrappedKey"] != wrapped {
		t.Fatalf("tablet device copy = %v, want the sealed copy", copyView)
	}
	if got := h.deviceCopyFor(t, h.phoneToken); got != nil {
		t.Fatalf("phone got a device copy it was not sent: %v", got)
	}
	if got := h.deviceCopyFor(t, h.laptopToken); got != nil {
		t.Fatalf("laptop got a device copy it was not sent: %v", got)
	}

	accountTestExpectStatus(t, h.seal(t, h.phoneToken, handoverID, keysTestBytes(t, 48)), http.StatusConflict)
	accountTestExpectStatus(t, h.seal(t, tabletToken, handoverID, keysTestBytes(t, 48)), http.StatusForbidden)

	if h.s.mailer.LastAlert(alertKeysHandedOver) == nil {
		t.Fatal("no keys handed over mail was sent")
	}
	if !h.alertKinds(t, tabletToken)[alertKeysHandedOver] {
		t.Fatal("tablet does not list the keys handed over alert")
	}
	if !h.alertKinds(t, h.phoneToken)[alertKeysHandedOver] {
		t.Fatal("phone does not list the keys handed over alert")
	}
}

func TestHandoverWindowsCloseWhenTheyPass(t *testing.T) {
	h := newHandoverTestAccount(t, "window@example.com")

	// The reset window passes before any device signs in: the sign-in gets no keys.
	h.s.db.Model(&KeyHandover{}).Where("status = ?", keyHandoverAwaiting).
		Update("expires_at", time.Now().Add(-time.Minute))
	h.signInTablet(t)
	if got := h.listHandovers(t, h.phoneToken); len(got) != 0 {
		t.Fatalf("late sign-in got a handover: %v", got)
	}
	if h.s.mailer.LastAlert(alertKeysHandedOver) != nil {
		t.Fatal("late sign-in sent a keys handed over mail")
	}

	// A second reset, then the window passes after the new device signed in.
	code := h.requestResetCode(t)
	newKey := sessionTestSignInKey(t)
	accountTestExpectStatus(t, h.reset(t, h.resetBody(t, code, newKey)), http.StatusOK)
	h.signIn(t, "Tablet 2", newKey)
	handovers := h.listHandovers(t, h.phoneToken)
	if len(handovers) != 1 {
		t.Fatalf("handovers after second reset = %v, want one", handovers)
	}
	h.s.db.Model(&KeyHandover{}).Where("status = ?", keyHandoverPending).
		Update("expires_at", time.Now().Add(-time.Minute))
	accountTestExpectStatus(t, h.seal(t, h.phoneToken, handovers[0]["id"].(string), keysTestBytes(t, 48)), http.StatusGone)
}

func TestWasntMeSignsTheReceivingDeviceOut(t *testing.T) {
	h := newHandoverTestAccount(t, "wasnt-me@example.com")
	tabletToken, tabletID := h.signInTablet(t)
	handoverID := h.listHandovers(t, h.phoneToken)[0]["id"].(string)

	// The receiving device cannot cancel its own handover.
	accountTestExpectStatus(t, h.notMe(t, tabletToken, handoverID), http.StatusForbidden)

	// The laptop sends the keys; the phone then answers "This wasn't me".
	accountTestExpectStatus(t, h.seal(t, h.laptopToken, handoverID, keysTestBytes(t, 48)), http.StatusOK)
	accountTestExpectStatus(t, h.notMe(t, h.phoneToken, handoverID), http.StatusOK)

	h.fresh()
	recorder := accountTestDo(t, h.s.mux, http.MethodGet, "/api/v1/accounts/keys", nil, tabletToken)
	accountTestExpectStatus(t, recorder, http.StatusUnauthorized)
	if code := accountTestMap(t, recorder)["code"]; code != "device_wipe_required" {
		t.Fatalf("signed-out tablet code = %v, want device_wipe_required", code)
	}
	var copies int64
	h.s.db.Model(&KeyCopy{}).Where("kind = ? AND subject = ?", keyCopyDevice, tabletID).Count(&copies)
	if copies != 0 {
		t.Fatalf("tablet device copies after sign-out = %d, want 0", copies)
	}
	accountTestExpectStatus(t, h.notMe(t, h.laptopToken, handoverID), http.StatusConflict)

	if h.s.mailer.LastAlert(alertRecoveryCancelled) == nil {
		t.Fatal("no recovery cancelled mail was sent")
	}
	if !h.alertKinds(t, h.laptopToken)[alertRecoveryCancelled] {
		t.Fatal("laptop does not list the cancelled recovery alert")
	}
	if h.alertKinds(t, h.phoneToken)[alertRecoveryCancelled] {
		t.Fatal("phone lists the alert it caused itself")
	}

	// The reset alert carries the handover id, so "This wasn't me" can point at it.
	found := false
	for _, alert := range h.listAlerts(t, h.laptopToken) {
		if alert["kind"] == alertRecoveryFinished && alert["refId"] == handoverID {
			found = true
		}
	}
	if !found {
		t.Fatal("reset finished alert does not carry the handover id")
	}
}
