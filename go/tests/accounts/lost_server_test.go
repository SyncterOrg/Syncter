package accounts

import (
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"sync/atomic"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// The server's database is gone, and the server starts with an empty one at the same
// address. A device that was signed in keeps its keys, and they go into the account that
// the person makes again with the same address.
func TestKeysReturnToAServerThatLostItsDatabase(t *testing.T) {
	const email = "lost-database@example.test"
	const secret = "JWT_SECRET=000102030405060708090a0b0c0d0e0f101112131415161718191a1b1c1d1e1f"
	bin := buildServer(t)
	var server atomic.Pointer[httputil.ReverseProxy]
	front := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		server.Load().ServeHTTP(w, r)
	}))
	t.Cleanup(front.Close)
	// Each start has a database of its own.
	start := func() *syncBuffer {
		root, logs := startServerWithEnv(t, bin, secret)
		target, err := url.Parse(root)
		must(t, err)
		server.Store(httputil.NewSingleHostReverseProxy(target))
		return logs
	}
	signUp := func(d device, logs *syncBuffer) {
		_, err := d.svc.SignUp(account.SignUpInput{Email: email, Password: accountPassword, DeviceName: "Phone", Platform: "android", ServerURL: front.URL})
		must(t, err)
		_, err = d.svc.ConfirmEmail(waitCode(t, logs, email, "signup_verify"))
		must(t, err)
	}
	keysOf := func(d device) *keystore.Store {
		return keystore.NewWithSource(func() *vault.Vault { return d.v }, account.KeySource(d.svc))
	}
	signIn := account.SignInInput{Email: email, Password: accountPassword, DeviceName: "Phone", Platform: "android", ServerURL: front.URL}

	a := newDevice(t)
	signUp(a, start())
	must(t, keysOf(a).PutPassword("backup-1", "only-key"))

	logs := start()
	_, err := a.svc.ListDevices()
	wantCode(t, err, "session_ended")
	if got, err := keysOf(a).Password("backup-1"); err != nil || got != "only-key" {
		t.Fatalf("key of the backup after the server lost its data = %v, want it kept", err)
	}

	b := newDevice(t)
	signUp(b, logs)
	res, err := a.svc.SignIn(signIn)
	must(t, err)
	if res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatalf("sign-in result = %+v, want open keys", res)
	}
	if got, err := keysOf(b).Password("backup-1"); err != nil || got != "only-key" {
		t.Fatalf("key of the backup on another device = %v, want it in the account", err)
	}
}
