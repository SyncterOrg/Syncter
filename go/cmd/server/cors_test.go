package main

import (
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

func TestAPICORSMiddlewareHandlesPreflightBeforeMethodRouter(t *testing.T) {
	mux := http.NewServeMux()
	mux.HandleFunc("POST /api/v1/accounts/signup", func(w http.ResponseWriter, _ *http.Request) {
		w.WriteHeader(http.StatusCreated)
	})

	request := httptest.NewRequest(http.MethodOptions, "/api/v1/accounts/signup", nil)
	request.Header.Set("Origin", "http://localhost:12345")
	request.Header.Set("Access-Control-Request-Method", http.MethodPost)
	request.Header.Set("Access-Control-Request-Headers", "content-type")
	response := httptest.NewRecorder()

	(&SyncServer{}).apiCORSMiddleware(mux).ServeHTTP(response, request)

	if response.Code != http.StatusNoContent {
		t.Fatalf("preflight status = %d, want %d", response.Code, http.StatusNoContent)
	}
	if got := response.Header().Get("Access-Control-Allow-Origin"); got != "*" {
		t.Fatalf("Access-Control-Allow-Origin = %q, want *", got)
	}
	if got := response.Header().Get("Access-Control-Allow-Methods"); got == "" {
		t.Fatal("Access-Control-Allow-Methods is missing")
	}
}

func TestAPICORSMiddlewareLeavesNonAPIRoutesUntouched(t *testing.T) {
	next := http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		w.Header().Set("Content-Type", "text/html")
		w.WriteHeader(http.StatusOK)
	})
	response := httptest.NewRecorder()

	(&SyncServer{}).apiCORSMiddleware(next).ServeHTTP(
		response,
		httptest.NewRequest(http.MethodGet, "/", nil),
	)

	if got := response.Header().Get("Content-Type"); got != "text/html" {
		t.Fatalf("Content-Type = %q, want text/html", got)
	}
}

func TestAPIRequestBodiesAreCapped(t *testing.T) {
	server := &SyncServer{}
	var readErr error
	handler := server.apiCORSMiddleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, readErr = io.Copy(io.Discard, r.Body)
	}))

	big := strings.NewReader(strings.Repeat("x", maxAPIRequestBodyBytes+1))
	handler.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest(http.MethodPost, "/api/v1/accounts/login", big))
	var maxErr *http.MaxBytesError
	if !errors.As(readErr, &maxErr) {
		t.Fatalf("oversized API body: err = %v, want MaxBytesError", readErr)
	}

	upload := strings.NewReader(strings.Repeat("x", maxAPIRequestBodyBytes+1))
	handler.ServeHTTP(httptest.NewRecorder(), httptest.NewRequest(http.MethodPut, "/api/v1/shares/abc/content", upload))
	if readErr != nil {
		t.Fatalf("share upload was capped: %v", readErr)
	}
}
