package main

import (
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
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

// A JSON body must arrive in time. The deadline ends with the request: the content of a
// share, sent on the same connection, may take longer.
func TestSlowRequestBodiesAreCutOff(t *testing.T) {
	previous := apiRequestBodyTime
	apiRequestBodyTime = 200 * time.Millisecond
	t.Cleanup(func() { apiRequestBodyTime = previous })
	server := httptest.NewServer((&SyncServer{}).apiCORSMiddleware(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, err := io.Copy(io.Discard, r.Body); err != nil {
			w.WriteHeader(http.StatusBadRequest)
		}
	})))
	defer server.Close()

	send := func(method, path string, pause time.Duration) int {
		t.Helper()
		body, writer := io.Pipe()
		go func() {
			_, _ = writer.Write([]byte("{"))
			time.Sleep(pause)
			_, _ = writer.Write([]byte("}"))
			_ = writer.Close()
		}()
		request, err := http.NewRequest(method, server.URL+path, body)
		if err != nil {
			t.Fatal(err)
		}
		response, err := server.Client().Do(request)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = io.Copy(io.Discard, response.Body)
		_ = response.Body.Close()
		return response.StatusCode
	}
	if got := send(http.MethodPost, "/api/v1/accounts/login", 0); got != http.StatusOK {
		t.Fatalf("a quick body = %d", got)
	}
	if got := send(http.MethodPut, "/api/v1/shares/abc/content", 600*time.Millisecond); got != http.StatusOK {
		t.Fatalf("a slow share upload = %d", got)
	}
	if got := send(http.MethodPost, "/api/v1/accounts/login", 600*time.Millisecond); got != http.StatusBadRequest {
		t.Fatalf("a slow body = %d, want 400", got)
	}
}
