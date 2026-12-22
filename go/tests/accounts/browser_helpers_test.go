package accounts

import (
	"crypto/rand"
	"crypto/rsa"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"math/big"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/golang-jwt/jwt/v4"
)

// browserReturnTo is the address the app asks the server to send the browser
// back to. The server only redirects to it, so nothing has to listen there.
const browserReturnTo = "http://127.0.0.1:9/callback"

// browserDefaultEmail is the address the fake provider states by default.
const browserDefaultEmail = "browser@example.com"

// browserIdP is a fake Google-style OpenID Connect provider. The identity in
// its next ID token is set with set and bound to the flow's nonce with
// expectNonce, which the test reads from the sign-in address.
type browserIdP struct {
	srv *httptest.Server
	key *rsa.PrivateKey
	mu  sync.Mutex

	nonce, email, subject string
	verified              bool
}

func newBrowserIdP(t *testing.T) *browserIdP {
	t.Helper()
	key, err := rsa.GenerateKey(rand.Reader, 2048)
	must(t, err)
	p := &browserIdP{key: key, email: browserDefaultEmail, subject: "google-subject-1", verified: true}
	p.srv = httptest.NewServer(http.HandlerFunc(p.handle))
	t.Cleanup(p.srv.Close)
	return p
}

// set changes the identity the next ID token carries.
func (p *browserIdP) set(email, subject string, verified bool) {
	p.mu.Lock()
	defer p.mu.Unlock()
	p.email, p.subject, p.verified = email, subject, verified
}

// bindNonce makes the next ID token carry the nonce of a sign-in address.
func (p *browserIdP) bindNonce(authURL string) {
	p.mu.Lock()
	defer p.mu.Unlock()
	if u, err := url.Parse(authURL); err == nil {
		p.nonce = u.Query().Get("nonce")
	}
}

func (p *browserIdP) handle(w http.ResponseWriter, r *http.Request) {
	switch r.URL.Path {
	case "/.well-known/openid-configuration":
		writeBrowserJSON(w, map[string]any{
			"issuer":                 p.srv.URL,
			"authorization_endpoint": p.srv.URL + "/authorize",
			"token_endpoint":         p.srv.URL + "/token",
			"jwks_uri":               p.srv.URL + "/jwks",
		})
	case "/jwks":
		writeBrowserJSON(w, map[string]any{"keys": []map[string]any{{
			"kty": "RSA",
			"kid": "browser-test-key",
			"n":   base64.RawURLEncoding.EncodeToString(p.key.PublicKey.N.Bytes()),
			"e":   base64.RawURLEncoding.EncodeToString(big.NewInt(int64(p.key.PublicKey.E)).Bytes()),
		}}})
	case "/token":
		if err := r.ParseForm(); err != nil || r.Method != http.MethodPost {
			http.Error(w, "form", http.StatusBadRequest)
			return
		}
		if r.Form.Get("code") != "test-code" || r.Form.Get("code_verifier") == "" ||
			r.Form.Get("client_id") != "test-client" || r.Form.Get("client_secret") != "test-secret" {
			http.Error(w, "invalid token request", http.StatusBadRequest)
			return
		}
		p.mu.Lock()
		claims := jwt.MapClaims{
			"iss":            p.srv.URL,
			"aud":            "test-client",
			"sub":            p.subject,
			"email":          p.email,
			"email_verified": p.verified,
			"nonce":          p.nonce,
			"exp":            time.Now().Add(5 * time.Minute).Unix(),
			"iat":            time.Now().Unix(),
		}
		p.mu.Unlock()
		token := jwt.NewWithClaims(jwt.SigningMethodRS256, claims)
		token.Header["kid"] = "browser-test-key"
		signed, err := token.SignedString(p.key)
		if err != nil {
			http.Error(w, "sign", http.StatusInternalServerError)
			return
		}
		writeBrowserJSON(w, map[string]any{"access_token": "idp-access", "id_token": signed, "token_type": "Bearer"})
	default:
		http.NotFound(w, r)
	}
}

func writeBrowserJSON(w http.ResponseWriter, payload any) {
	w.Header().Set("Content-Type", "application/json")
	_ = json.NewEncoder(w).Encode(payload)
}

// startBrowserServer runs the built server with the fake Google provider. The
// server's public address is its own, so sign-in addresses point back to it.
func startBrowserServer(t *testing.T, bin string, idp *browserIdP) (root string, logs *syncBuffer) {
	t.Helper()
	port := freePort(t)
	root = fmt.Sprintf("http://127.0.0.1:%d", port)
	secret := make([]byte, 32)
	_, err := rand.Read(secret)
	must(t, err)
	logs = &syncBuffer{}
	cmd := exec.Command(bin)
	cmd.Env = []string{
		"PATH=" + os.Getenv("PATH"),
		fmt.Sprintf("PORT=%d", port),
		"DB_PATH=" + filepath.Join(t.TempDir(), "sync.db"),
		"JWT_SECRET=" + hex.EncodeToString(secret),
		"APP_ENV=test",
		"SYNC_SERVER_KEY_WRITE_LIMIT=1000",
		"SYNC_SERVER_PUBLIC_URL=" + root,
		"GOOGLE_CLIENT_ID=test-client",
		"GOOGLE_CLIENT_SECRET=test-secret",
		"GOOGLE_OIDC_ISSUER=" + idp.srv.URL,
	}
	cmd.Stdout = logs
	cmd.Stderr = logs
	must(t, cmd.Start())
	t.Cleanup(func() {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
	})
	deadline := time.Now().Add(30 * time.Second)
	client := &http.Client{Timeout: time.Second}
	for {
		resp, err := client.Get(root + "/api/v1/health")
		if err == nil {
			resp.Body.Close()
			if resp.StatusCode == http.StatusOK {
				return root, logs
			}
		}
		if time.Now().After(deadline) {
			t.Fatalf("server did not become healthy; output:\n%s", logs.String())
		}
		time.Sleep(100 * time.Millisecond)
	}
}

// browserStart opens a Google sign-in on d and binds the provider's nonce to it.
func browserStart(t *testing.T, d device, root string, idp *browserIdP) account.BrowserSignInStarted {
	t.Helper()
	started, err := d.svc.BrowserSignInStart(account.BrowserSignInInput{
		Method: "google", ReturnTo: browserReturnTo, DeviceName: "Browser test", Platform: "linux", ServerURL: root,
	})
	must(t, err)
	idp.bindNonce(started.AuthorizationURL)
	return started
}

// browserReturn plays the browser: it follows the provider's address to the
// server's callback, and reads the code or error the server sends back to the
// app. providerError makes the provider refuse the sign-in.
func browserReturn(t *testing.T, authURL string, providerError bool) (code, errorCode string) {
	t.Helper()
	u, err := url.Parse(authURL)
	must(t, err)
	callback := u.Query().Get("redirect_uri")
	vals := url.Values{"state": {u.Query().Get("state")}}
	if providerError {
		vals.Set("error", "access_denied")
	} else {
		vals.Set("code", "test-code")
	}
	client := &http.Client{
		Timeout:       20 * time.Second,
		CheckRedirect: func(*http.Request, []*http.Request) error { return http.ErrUseLastResponse },
	}
	resp, err := client.Get(callback + "?" + vals.Encode())
	must(t, err)
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusSeeOther {
		t.Fatalf("callback status %d, want 303", resp.StatusCode)
	}
	loc, err := url.Parse(resp.Header.Get("Location"))
	must(t, err)
	if !strings.HasPrefix(loc.String(), browserReturnTo) {
		t.Fatalf("callback went to %q, want the app address", loc.String())
	}
	return loc.Query().Get("code"), loc.Query().Get("error")
}

// browserSignIn runs a whole Google sign-in on d and finishes it with the
// code the browser brought back.
func browserSignIn(t *testing.T, d device, root string, idp *browserIdP) account.BrowserSignInResult {
	t.Helper()
	started := browserStart(t, d, root, idp)
	code, errCode := browserReturn(t, started.AuthorizationURL, false)
	if code == "" || errCode != "" {
		t.Fatalf("browser answered code=%q error=%q", code, errCode)
	}
	res, err := d.svc.BrowserSignInFinish(code, "")
	must(t, err)
	return res
}

// wantNoPassword checks that a no-password account refuses every password
// function with no_password.
func wantNoPassword(t *testing.T, d device) {
	t.Helper()
	wantCode(t, d.svc.UnlockWithPassword(accountPassword), "no_password")
	wantCode(t, d.svc.ChangePassword(accountPassword, accountPassword+" changed"), "no_password")
	wantCode(t, d.svc.SetPasswordCopy(accountPassword), "no_password")
}
