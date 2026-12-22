package main

import (
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// browserCallbackFixture serves the callback on a local test server and returns
// the answers it passes on.
func browserCallbackFixture(t *testing.T) (*httptest.Server, *browserCallback) {
	t.Helper()
	cb := newBrowserCallback(browserCallbackPath)
	srv := httptest.NewServer(cb)
	t.Cleanup(srv.Close)
	return srv, cb
}

func getStatus(t *testing.T, url string) (int, string) {
	t.Helper()
	resp, err := http.Get(url)
	if err != nil {
		t.Fatal(err)
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(resp.Body)
	return resp.StatusCode, string(body)
}

// noAnswer reports that the listener has not passed on an answer.
func noAnswer(cb *browserCallback) bool {
	select {
	case <-cb.answers:
		return false
	case <-time.After(20 * time.Millisecond):
		return true
	}
}

// TestBrowserListenerIgnoresOtherPathsAndTakesOneAnswer: requests on other
// paths and answers without a code or error are not taken; the first answer on
// the callback path is taken, and later answers are not.
func TestBrowserListenerIgnoresOtherPathsAndTakesOneAnswer(t *testing.T) {
	srv, cb := browserCallbackFixture(t)

	if code, _ := getStatus(t, srv.URL+"/other?code=abc"); code != http.StatusNotFound {
		t.Fatalf("other path status = %d, want 404", code)
	}
	if code, _ := getStatus(t, srv.URL+"/callback"); code != http.StatusBadRequest {
		t.Fatalf("callback with no answer status = %d, want 400", code)
	}
	if !noAnswer(cb) {
		t.Fatal("a request that is not an answer was taken")
	}

	code, body := getStatus(t, srv.URL+"/callback?code=first-code")
	if code != http.StatusOK || !strings.Contains(body, "You can close this window.") {
		t.Fatalf("answer status = %d, body %q", code, body)
	}
	got := <-cb.answers
	if got.code != "first-code" || got.errorCode != "" {
		t.Fatalf("answer = %+v, want the first code", got)
	}

	// A second answer is answered with the same page but not taken.
	if code, _ := getStatus(t, srv.URL+"/callback?error=social_denied"); code != http.StatusOK {
		t.Fatalf("second answer status = %d", code)
	}
	if !noAnswer(cb) {
		t.Fatal("a second answer was taken")
	}
}

// TestBrowserListenerRefusesOtherMethods: only GET answers on the callback.
func TestBrowserListenerRefusesOtherMethods(t *testing.T) {
	srv, cb := browserCallbackFixture(t)
	resp, err := http.Post(srv.URL+"/callback?code=abc", "text/plain", strings.NewReader(""))
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode != http.StatusMethodNotAllowed || !noAnswer(cb) {
		t.Fatalf("POST status = %d, answer taken", resp.StatusCode)
	}
}

// TestBrowserSignInValidatesFlags: bad flag combinations are refused before a
// listener starts or the server is called.
func TestBrowserSignInValidatesFlags(t *testing.T) {
	cases := map[string]browserSignInOptions{
		"unknown provider": {Method: "myspace"},
		"both flags":       {Method: "google", Company: true, Email: "a@example.com"},
		"company no email": {Company: true},
	}
	for name, opt := range cases {
		if err := runAccountBrowserSignIn(nil, opt, signInPrompts{}, io.Discard, io.Discard); err == nil {
			t.Fatalf("%s: no error", name)
		}
	}
}

// pastedSignIn is a sign-in client that asks for a two-factor code.
type pastedSignIn struct {
	code, mfa string
}

func (p *pastedSignIn) BrowserSignInStart(account.BrowserSignInInput) (account.BrowserSignInStarted, error) {
	return account.BrowserSignInStarted{AuthorizationURL: "https://provider.example/authorize", ExpiresIn: 60}, nil
}

func (p *pastedSignIn) BrowserSignInFinish(code, errorCode string) (account.BrowserSignInResult, error) {
	p.code = code
	return account.BrowserSignInResult{SignInResult: account.SignInResult{Status: "mfa_required"}}, nil
}

func (p *pastedSignIn) BrowserSignInCancel() {}

func (p *pastedSignIn) SignInMFA(code, method string) (account.SignInResult, error) {
	p.mfa = code
	return account.SignInResult{Status: "signed_in"}, nil
}

// TestBrowserSignInWithoutABrowserTakesThePastedAddress: --no-browser shows the
// address, takes the last page's address typed back, and then the two-factor code
// from the same input.
func TestBrowserSignInWithoutABrowserTakesThePastedAddress(t *testing.T) {
	client := &pastedSignIn{}
	var status strings.Builder
	err := runAccountBrowserSignIn(client, browserSignInOptions{Method: "google", NoBrowser: true}, signInPrompts{
		stdin:       strings.NewReader("\nnot an answer\nhttp://127.0.0.1:5000/callback?code=one-time\n123456\n"),
		interactive: true,
	}, io.Discard, &status)
	if err != nil {
		t.Fatal(err)
	}
	if client.code != "one-time" || client.mfa != "123456" {
		t.Fatalf("finish got code %q, two-factor got %q", client.code, client.mfa)
	}
	for _, want := range []string{"https://provider.example/authorize", "That address holds no sign-in answer."} {
		if !strings.Contains(status.String(), want) {
			t.Fatalf("status lacks %q:\n%s", want, status.String())
		}
	}
}
