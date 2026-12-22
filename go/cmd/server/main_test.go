package main

import (
	"context"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

// A stop signal lets the running request finish and takes no new one.
func TestServerFinishesRunningRequestsBeforeItStops(t *testing.T) {
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	started, finish := make(chan struct{}), make(chan struct{})
	server := &http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
		close(started)
		<-finish
		_, _ = io.WriteString(w, "all of it")
	})}
	ctx, stop := context.WithCancel(context.Background())
	s := &SyncServer{}
	mailSent := false
	served := make(chan error, 1)
	go func() { served <- s.serve(ctx, server, listener, 10*time.Second) }()

	answer := make(chan string, 1)
	go func() {
		response, err := http.Get("http://" + listener.Addr().String())
		if err != nil {
			answer <- err.Error()
			return
		}
		defer response.Body.Close()
		body, err := io.ReadAll(response.Body)
		if err != nil {
			answer <- err.Error()
			return
		}
		answer <- string(body)
	}()
	<-started
	s.inBackground(func() { time.Sleep(50 * time.Millisecond); mailSent = true })
	stop()
	select {
	case <-served:
		t.Fatal("the server stopped with a request running")
	case <-time.After(100 * time.Millisecond):
	}
	close(finish)
	if got := <-answer; got != "all of it" {
		t.Fatalf("answer of the running request = %q", got)
	}
	if err := <-served; err != nil {
		t.Fatalf("stop: %v", err)
	}
	if !mailSent {
		t.Fatal("the server stopped before a mail in the background was sent")
	}
}

func TestPreflightAllowsEveryMethodTheAPIUses(t *testing.T) {
	response := httptest.NewRecorder()
	(&SyncServer{}).apiCORSMiddleware(http.NotFoundHandler()).ServeHTTP(response,
		httptest.NewRequest(http.MethodOptions, "/api/v1/workspaces/a", nil))
	allowed := response.Header().Get("Access-Control-Allow-Methods")
	for _, method := range []string{"GET", "POST", "PUT", "PATCH", "DELETE"} {
		if !strings.Contains(allowed, method) {
			t.Errorf("%s is not among the allowed methods %q", method, allowed)
		}
	}
}

// A locked value that does not open is an error, never the value itself.
func TestStoredSecretWithAnotherKeyIsAnError(t *testing.T) {
	s := &SyncServer{}
	s.initDataEncryptionKey("one key")
	locked, err := s.encryptString("the secret")
	if err != nil {
		t.Fatal(err)
	}
	s.initDataEncryptionKey("another key")
	if got, err := s.decryptString(locked); err == nil || got != "" {
		t.Fatalf("opened with the wrong key: %q, %v", got, err)
	}
}
