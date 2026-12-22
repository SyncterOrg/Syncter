package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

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
