package main

import (
	"net/http"
	"net/http/httptest"
	"net/url"
	"testing"
)

func TestRunHealthcheck(t *testing.T) {
	status := http.StatusOK
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.URL.Path != "/api/v1/health" {
			http.NotFound(w, r)
			return
		}
		w.WriteHeader(status)
	}))
	defer srv.Close()
	u, _ := url.Parse(srv.URL)
	t.Setenv("PORT", u.Port())

	if code := runHealthcheck(); code != 0 {
		t.Fatalf("healthy server: got exit %d, want 0", code)
	}
	status = http.StatusServiceUnavailable
	if code := runHealthcheck(); code != 1 {
		t.Fatalf("unhealthy server: got exit %d, want 1", code)
	}
	srv.Close()
	if code := runHealthcheck(); code != 1 {
		t.Fatalf("no server: got exit %d, want 1", code)
	}
}
