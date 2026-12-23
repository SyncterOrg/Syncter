package main

import (
	"net/http/httptest"
	"strings"
	"testing"
)

func TestHealthReportsTheVersion(t *testing.T) {
	w := httptest.NewRecorder()
	(&SyncServer{}).handleHealth(w, httptest.NewRequest("GET", "/api/v1/health", nil))
	if !strings.Contains(w.Body.String(), `"version":"`+version+`"`) {
		t.Fatalf("no version in %s", w.Body.String())
	}
}
