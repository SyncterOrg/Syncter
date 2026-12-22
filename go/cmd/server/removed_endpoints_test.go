package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// TestRemovedEndpointsAnswer404 pins the removed routes against the real router:
// the password sign-in, its refresh and reset routes, social sign-in on /auth,
// settings and sync documents, and the server-side copies from earlier steps.
func TestRemovedEndpointsAnswer404(t *testing.T) {
	ts := newAccountTestServer(t)
	mux := http.NewServeMux()
	ts.registerRoutes(mux)
	_, token := ts.createUser(t, "removed@example.com")
	removed := []struct {
		method string
		path   string
	}{
		{http.MethodPost, "/api/v1/auth/signup"},
		{http.MethodPost, "/api/v1/auth/login"},
		{http.MethodPost, "/api/v1/auth/login/mfa"},
		{http.MethodGet, "/api/v1/auth/email"},
		{http.MethodPost, "/api/v1/auth/email/verify/send"},
		{http.MethodPost, "/api/v1/auth/email/verify"},
		{http.MethodPost, "/api/v1/auth/refresh"},
		{http.MethodPost, "/api/v1/auth/password/reset/request"},
		{http.MethodPost, "/api/v1/auth/password/reset"},
		{http.MethodGet, "/api/v1/auth/social/google/start"},
		{http.MethodGet, "/api/v1/auth/social/google/callback"},
		{http.MethodGet, "/api/v1/settings"},
		{http.MethodPut, "/api/v1/settings"},
		{http.MethodGet, "/api/v1/sync/documents/chat"},
		{http.MethodPut, "/api/v1/sync/documents/chat"},
		{http.MethodPost, "/api/v1/recovery/enroll"},
		{http.MethodDelete, "/api/v1/recovery/enrollment"},
		{http.MethodGet, "/api/v1/recovery/status"},
		{http.MethodGet, "/api/v1/recovery/kms/public-key"},
		{http.MethodPost, "/api/v1/recovery/request"},
		{http.MethodPost, "/api/v1/recovery/verify-otp"},
		{http.MethodPost, "/api/v1/recovery/cancel"},
		{http.MethodGet, "/api/v1/recovery/request/abc/status"},
		{http.MethodPost, "/api/v1/recovery/complete"},
		{http.MethodGet, "/api/v1/vault"},
		{http.MethodPut, "/api/v1/vault"},
		{http.MethodGet, "/api/v1/repositories"},
		{http.MethodPost, "/api/v1/repositories"},
		{http.MethodPut, "/api/v1/repositories/abc"},
		{http.MethodDelete, "/api/v1/repositories/abc"},
		{http.MethodPost, "/api/v1/repositories/credentials"},
		{http.MethodGet, "/api/v1/repositories/credentials"},
		{http.MethodDelete, "/api/v1/repositories/credentials/abc"},
		{http.MethodPost, "/api/v1/sync"},
		{http.MethodGet, "/api/v1/sync"},
		{http.MethodPost, "/api/v1/embedded/local-repository/initRepository"},
		{http.MethodPost, "/api/v1/embedded/local-repository/backup"},
		{http.MethodPost, "/api/v1/embedded/local-repository/extractSelection"},
	}
	for _, r := range removed {
		rec := accountTestDo(t, mux, r.method, r.path, nil, token)
		if rec.Code != http.StatusNotFound {
			t.Errorf("%s %s = %d, want 404", r.method, r.path, rec.Code)
		}
	}
}

// TestServerMachineNeedsASessionToo checks that a request from the server's own
// machine, such as one from a web page open there, gets no more than any other caller.
func TestServerMachineNeedsASessionToo(t *testing.T) {
	ts := newAccountTestServer(t)
	mux := http.NewServeMux()
	ts.registerRoutes(mux)
	for _, path := range []string{
		"/api/v1/embedded/local-repository/initRepository",
		"/api/v1/accounts/devices",
		"/api/v1/workspaces",
		"/api/v1/shares",
		"/api/v1/oauth/providers/google/custom-app",
	} {
		for _, method := range []string{http.MethodGet, http.MethodPost} {
			request := httptest.NewRequest(method, path, strings.NewReader("{}"))
			request.RemoteAddr = "127.0.0.1:5555"
			request.Header.Set("Origin", "https://page.example")
			recorder := httptest.NewRecorder()
			mux.ServeHTTP(recorder, request)
			if recorder.Code < 400 {
				t.Errorf("%s %s without a session = %d", method, path, recorder.Code)
			}
		}
	}
}

// TestKeptAuthRoutesStillAnswer checks the routes the app still calls remain
// registered: a call without a token gets 401, not 404.
func TestKeptAuthRoutesStillAnswer(t *testing.T) {
	ts := newAccountTestServer(t)
	mux := http.NewServeMux()
	ts.registerRoutes(mux)
	for _, path := range []string{"/api/v1/auth/mfa", "/api/v1/auth/mfa/email/send"} {
		method := http.MethodGet
		if path == "/api/v1/auth/mfa/email/send" {
			method = http.MethodPost
		}
		rec := accountTestDo(t, mux, method, path, map[string]any{}, "")
		if rec.Code == http.StatusNotFound {
			t.Errorf("%s %s is gone; the app still calls it", method, path)
		}
	}
	rec := accountTestDo(t, mux, http.MethodGet, "/api/v1/accounts/social/providers", nil, "")
	accountTestExpectStatus(t, rec, http.StatusOK)
}
