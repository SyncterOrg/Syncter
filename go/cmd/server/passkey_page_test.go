package main

import (
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// The page handles the output that opens backups: only its own script may run, no
// other page may show it, and it loads nothing.
func TestPasskeyPageRunsOnlyItsOwnScript(t *testing.T) {
	mux := http.NewServeMux()
	registerPasskeyPage(mux)
	(&SyncServer{}).registerEmbeddedWebHandlers(mux)
	recorder := httptest.NewRecorder()
	mux.ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, "/passkey", nil))
	accountTestExpectStatus(t, recorder, http.StatusOK)

	policy := recorder.Header().Get("Content-Security-Policy")
	for _, part := range []string{"default-src 'none'", "script-src 'sha256-", "frame-ancestors 'none'", "form-action 'none'"} {
		if !strings.Contains(policy, part) {
			t.Errorf("policy lacks %s: %s", part, policy)
		}
	}
	page := recorder.Body.String()
	if strings.Count(page, "<script") != 1 || strings.Contains(page, "src=") || strings.Contains(page, "href=") {
		t.Error("the page loads something, or has a script the policy does not name")
	}
	if recorder.Header().Get("Referrer-Policy") != "no-referrer" || recorder.Header().Get("X-Frame-Options") != "DENY" {
		t.Errorf("headers = %v", recorder.Header())
	}
}
