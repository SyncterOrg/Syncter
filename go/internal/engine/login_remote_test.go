//go:build !js

package engine

import (
	"context"
	"crypto/ed25519"
	"crypto/rand"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/logins"
	syncterrclone "github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/crypto/ssh"
)

// loginTestVault opens a new vault as the key store and keeps every other file
// of the engine inside the test's folder.
func loginTestVault(t *testing.T) {
	t.Helper()
	keyTestAppDB(t)
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", home)
	t.Setenv("XDG_CACHE_HOME", filepath.Join(home, "cache"))
	t.Setenv("LocalAppData", filepath.Join(home, "cache"))
	VaultCreateLocal(`{"vaultPath":"` + filepath.ToSlash(filepath.Join(t.TempDir(), "vault.json")) + `","vaultKeyB64":"` + keyTestKey() + `"}`)
}

// passwordSeen starts a WebDAV server and returns its URL and the password of
// the last request.
func passwordSeen(t *testing.T) (string, func(remote string) string) {
	t.Helper()
	var last atomic.Value
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_, pass, _ := r.BasicAuth()
		last.Store(pass)
		w.WriteHeader(http.StatusUnauthorized)
	}))
	t.Cleanup(srv.Close)
	return srv.URL, func(remote string) string {
		last.Store("nothing sent")
		if f, err := syncterrclone.NewRcloneFS(context.Background(), remote, "x"); err == nil {
			_, _ = f.List(context.Background(), "")
		}
		return last.Load().(string)
	}
}

// A password a person typed reaches the server as typed, whatever it looks
// like, by every way a login gets into rclone.
func TestTypedPasswordReachesTheServer(t *testing.T) {
	loginTestVault(t)
	url, seen := passwordSeen(t)
	const remote = "typed-dav"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	// Letters and digits of these lengths also read as rclone's hidden form.
	for _, typed := range []string{"Zk4vT9sQ2mLx8RbN1cWd7HpY", "Zk4vT9sQ2mLx8RbN1cWd7H", "short one", strings.Repeat("aB3", 11)[:32]} {
		cfg := map[string]string{"type": "webdav", "url": url, "vendor": "other", "user": "u", "pass": typed}
		token := keyTestDataString(t, KeyStoreRegisterLogin(mustJSON(map[string]any{"remoteName": remote, "config": cfg})), "token")
		if got := seen(remote); got != typed {
			t.Errorf("stored: the server got %q, typed %q", got, typed)
		}
		fsconfig.DeleteRemote(remote) // a restart
		if out := RcloneRegisterRemoteByLogin(mustJSON(map[string]string{"remoteName": remote})); !envelopeOK(out) {
			t.Fatal(out)
		}
		if got := seen(remote); got != typed {
			t.Errorf("after a restart: the server got %q, typed %q", got, typed)
		}
		edited := typed + "Qq"
		if out := KeyStoreLoginUpdate(mustJSON(map[string]any{"token": token, "config": map[string]string{"pass": edited}})); !envelopeOK(out) {
			t.Fatal(out)
		}
		if got := seen(remote); got != edited {
			t.Errorf("edited: the server got %q, typed %q", got, edited)
		}
	}
	if fsconfig.GetValue(remote, keystore.LoginRemoteName) != "" {
		t.Error("rclone's section holds the engine's own field")
	}
}

// A second server connected under a name that is taken does not replace the
// first one's login, unless the person reconnects that connection.
func TestLoginOfAnotherServerIsNotReplaced(t *testing.T) {
	loginTestVault(t)
	const remote = "webdavremote"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	save := func(url string, reconnect bool, extra ...string) string {
		cfg := map[string]string{"type": "webdav", "url": url, "vendor": "other", "user": "u", "pass": "p"}
		for i := 0; i+1 < len(extra); i += 2 {
			cfg[extra[i]] = extra[i+1]
		}
		return KeyStoreRegisterLogin(mustJSON(map[string]any{"remoteName": remote, "config": cfg, "reconnect": reconnect}))
	}
	token := keyTestDataString(t, save("https://first.example.invalid", false, "bearer_token", "x"), "token")
	if out := save("https://second.example.invalid", false); keyTestEnvelope(t, out)["code"] != "LOGIN_EXISTS" {
		t.Fatalf("second server: %s", out)
	}
	cfg, err := keyStore().Login(token)
	if err != nil {
		t.Fatal(err)
	}
	if cfg["url"] != "https://first.example.invalid" || fsconfig.GetValue(remote, "url") != "https://first.example.invalid" {
		t.Fatal("the first login was replaced")
	}
	// The same server again, with a slash more, is the same login.
	if out := save("https://first.example.invalid/", false); !envelopeOK(out) {
		t.Fatalf("same server: %s", out)
	}
	if out := save("https://second.example.invalid", true); !envelopeOK(out) {
		t.Fatalf("reconnect: %s", out)
	}
	if got := fsconfig.GetValue(remote, "url"); got != "https://second.example.invalid" {
		t.Errorf("after the reconnect rclone uses %s", got)
	}
	if got := fsconfig.GetValue(remote, "bearer_token"); got != "" {
		t.Error("a field of the replaced login is still in rclone's section")
	}
}

// A section somebody registered without the secret never counts as ready.
func TestSectionWithoutItsSecretIsRegisteredAgain(t *testing.T) {
	loginTestVault(t)
	url, seen := passwordSeen(t)
	const remote = "bare-dav"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	token := keyTestDataString(t, KeyStoreRegisterLogin(mustJSON(map[string]any{"remoteName": remote, "config": map[string]string{
		"type": "webdav", "url": url, "vendor": "other", "user": "u", "pass": "the password",
	}})), "token")
	// The process holds the section, but not from a login, and without its secret.
	forgetLoginRemote(remote)
	registerTestRemote(t, remote, map[string]string{"type": "webdav", "url": url, "user": "u"})
	if _, err := connectLoginRemote(token); err != nil {
		t.Fatal(err)
	}
	if got := seen(remote); got != "the password" {
		t.Errorf("the server got %q", got)
	}
}

func driveToken(access string, left time.Duration) string {
	return mustJSON(map[string]string{
		"access_token": access, "refresh_token": "REFRESH", "token_type": "Bearer",
		"expiry": time.Now().Add(left).UTC().Format("2006-01-02T15:04:05.000Z"),
	})
}

// refreshServer renews cloud tokens; each answer has a new access token.
func refreshServer(t *testing.T) *atomic.Int32 {
	t.Helper()
	var calls atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		fmt.Fprintf(w, `{"accessToken":"NEW-%d","refreshToken":"REFRESH","expiresAt":%d}`, calls.Add(1), time.Now().Add(time.Hour).Unix())
	}))
	t.Cleanup(srv.Close)
	t.Setenv("SYNCTER_SERVER_URL", srv.URL)
	return &calls
}

// The first backup to a cloud drive can take longer than its sign-in lasts.
// The token is renewed while the operation runs, and a remote that was
// registered long ago gets a new one when it is used again.
func TestCloudLoginIsRenewedDuringAnOperation(t *testing.T) {
	loginTestVault(t)
	calls := refreshServer(t)
	defer func(old time.Duration) { loginRenewEvery = old }(loginRenewEvery)
	loginRenewEvery = 10 * time.Millisecond

	const remote = "long-drive"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	token := keyTestDataString(t, KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "drive", "client_id": "own", "token": driveToken("FIRST", time.Hour)},
	})), "token")

	_, done := operation("test")
	time.Sleep(50 * time.Millisecond)
	if n := calls.Load(); n != 0 {
		t.Fatalf("a token with an hour left was renewed %d times", n)
	}
	// An hour later.
	late := driveToken("FIRST", time.Minute)
	if err := keyStore().UpdateLogin(token, map[string]string{"token": late}); err != nil {
		t.Fatal(err)
	}
	fsconfig.FileSetValue(remote, "token", late)
	deadline := time.Now().Add(5 * time.Second)
	for !strings.Contains(fsconfig.GetValue(remote, "token"), "NEW-1") {
		if time.Now().After(deadline) {
			t.Fatal("the token was not renewed while the operation ran")
		}
		time.Sleep(5 * time.Millisecond)
	}
	if out := done(encodeResponse(true, nil, "", "")); !envelopeOK(out) {
		t.Fatal(out)
	}
	cfg, err := keyStore().Login(token)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(cfg["token"], "NEW-1") {
		t.Error("the renewed token is not in the stored login")
	}

	fsconfig.FileSetValue(remote, "token", driveToken("OLD", -time.Minute))
	if err := keyStore().UpdateLogin(token, map[string]string{"token": driveToken("OLD", -time.Minute)}); err != nil {
		t.Fatal(err)
	}
	if _, err := connectLoginRemote(token); err != nil {
		t.Fatal(err)
	}
	if got := fsconfig.GetValue(remote, "token"); !strings.Contains(got, "NEW-2") {
		t.Error("a registered remote was used again with its expired token")
	}
}

// A storage that refused the token gets a new one, or the person hears that
// the sign-in is over.
func TestRenewAfterTheStorageRefusedTheLogin(t *testing.T) {
	loginTestVault(t)
	calls := refreshServer(t)
	const remote = "refused-drive"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	token := keyTestDataString(t, KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote, "config": map[string]string{"type": "drive", "token": driveToken("FIRST", time.Hour)},
	})), "token")
	if _, err := StoredLoginRemote(nil, remote, token, true); err != nil || calls.Load() != 1 {
		t.Fatalf("renew: %v after %d calls", err, calls.Load())
	}
	t.Setenv("SYNCTER_SERVER_URL", "http://127.0.0.1:1")
	var ae *AccessError
	if _, err := StoredLoginRemote(nil, remote, token, true); !errors.As(err, &ae) || ae.Code != "REMOTE_AUTH_EXPIRED" {
		t.Fatalf("renew without a server: %v", err)
	}
}

// sshServer answers SSH handshakes with the key that setKey gave it last. It
// counts the passwords it is sent and lets nobody in.
type sshServer struct {
	addr      string
	mu        sync.Mutex
	config    *ssh.ServerConfig
	passwords atomic.Int32
}

func startSSHServer(t *testing.T) *sshServer {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { l.Close() })
	s := &sshServer{addr: l.Addr().String()}
	s.newKey(t)
	go func() {
		for {
			c, err := l.Accept()
			if err != nil {
				return
			}
			s.mu.Lock()
			config := s.config
			s.mu.Unlock()
			go func() {
				defer c.Close()
				_, _, _, _ = ssh.NewServerConn(c, config)
			}()
		}
	}()
	return s
}

func (s *sshServer) newKey(t *testing.T) {
	t.Helper()
	_, private, err := ed25519.GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	signer, err := ssh.NewSignerFromKey(private)
	if err != nil {
		t.Fatal(err)
	}
	config := &ssh.ServerConfig{PasswordCallback: func(ssh.ConnMetadata, []byte) (*ssh.Permissions, error) {
		s.passwords.Add(1)
		return nil, errors.New("nobody comes in")
	}}
	config.AddHostKey(signer)
	s.mu.Lock()
	s.config = config
	s.mu.Unlock()
}

// The key of an SFTP server is taken at the first connection. Another key stops
// the connection before the password is sent, until the person enters the login
// again.
func TestChangedServerKeyStopsTheConnection(t *testing.T) {
	loginTestVault(t)
	srv := startSSHServer(t)
	host, port, _ := net.SplitHostPort(srv.addr)
	const remote = "sftp-key"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	token := keyTestDataString(t, KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "sftp", "host": host, "port": port, "user": "u", "pass": "the password"},
	})), "token")
	if srv.passwords.Load() != 0 {
		t.Fatal("reading the server's key sent the password")
	}
	cfg, err := keyStore().Login(token)
	if err != nil || !strings.Contains(cfg[logins.HostKey], "ssh-ed25519") {
		t.Fatalf("stored server key = %q, %v", cfg[logins.HostKey], err)
	}

	connect := func() string {
		out := RcloneConnect(remote, "repo")
		code, _ := keyTestEnvelope(t, out)["code"].(string)
		return code
	}
	if code := connect(); code == "HOST_KEY_CHANGED" || srv.passwords.Load() == 0 {
		t.Fatalf("the known server was not asked to sign in: %s", code)
	}

	srv.newKey(t)
	srv.passwords.Store(0)
	fsconfig.DeleteRemote(remote) // a restart
	if out := RcloneRegisterRemoteByLogin(mustJSON(map[string]string{"remoteName": remote})); !envelopeOK(out) {
		t.Fatal(out)
	}
	if code := connect(); code != "HOST_KEY_CHANGED" {
		t.Errorf("another key gave %q", code)
	}
	if n := srv.passwords.Load(); n != 0 {
		t.Errorf("the password went to the unknown server %d times", n)
	}

	if out := KeyStoreLoginUpdate(mustJSON(map[string]any{"token": token, "config": map[string]string{"pass": "the password"}})); !envelopeOK(out) {
		t.Fatal(out)
	}
	if code := connect(); code == "HOST_KEY_CHANGED" || srv.passwords.Load() == 0 {
		t.Errorf("after entering the login again: %q", code)
	}
}

// A login that knows no server key yet takes it at its next use. While the
// server is away the login is refused, so that no password goes to a server
// nobody checked, and the use after that tries again.
func TestSFTPLoginWaitsForTheServerKey(t *testing.T) {
	loginTestVault(t)
	srv := startSSHServer(t)
	host, port, _ := net.SplitHostPort(srv.addr)
	const remote = "sftp-later"
	token := locations.ConnectionToken(remote)
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	cfg := map[string]string{"type": "sftp", "host": host, "port": "1", "user": "u", "pass": "p", keystore.LoginRemoteName: remote}
	if err := keyStore().PutLogin(token, cfg); err != nil {
		t.Fatal(err)
	}
	out := LocationsResolve(mustJSON(map[string]string{"id": "conn:" + token}))
	code, _ := keyTestEnvelope(t, out)["code"].(string)
	if code != "HOST_KEY_NOT_READ" || !resticops.Retryable(code, out) {
		t.Fatalf("server away: %s", out)
	}
	if registered(remote) {
		t.Fatal("rclone holds a server that nobody checked")
	}
	if _, wait, err := resolveOrWait("conn:" + token); err == nil || !wait {
		t.Errorf("a transfer to a server that is away does not wait: %v", err)
	}

	if err := keyStore().UpdateLogin(token, map[string]string{"port": port}); err != nil {
		t.Fatal(err)
	}
	if _, err := connectLoginRemote(token); err != nil {
		t.Fatal(err)
	}
	stored, _ := keyStore().Login(token)
	if stored[logins.HostKey] == "" || fsconfig.GetValue(remote, "known_hosts_file") == "" {
		t.Error("the server's key was not kept")
	}
}

// A proxy between this device and the server changes nothing about the check.
func TestServerKeyIsReadThroughAProxy(t *testing.T) {
	srv := startSSHServer(t)
	host, port, _ := net.SplitHostPort(srv.addr)
	var asked atomic.Int32
	proxy := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		asked.Add(1)
		up, err := net.Dial("tcp", r.Host)
		if err != nil {
			w.WriteHeader(http.StatusBadGateway)
			return
		}
		defer up.Close()
		w.WriteHeader(http.StatusOK)
		// The server may already hold the client's first bytes.
		down, early, err := w.(http.Hijacker).Hijack()
		if err != nil {
			return
		}
		defer down.Close()
		go io.Copy(up, early)
		io.Copy(down, up)
	}))
	defer proxy.Close()
	cfg := map[string]string{"type": "sftp", "host": host, "port": port, "user": "u", "http_proxy": proxy.URL}
	if !hostKeyMissing(cfg) {
		t.Fatal("a login behind a proxy is not checked")
	}
	// Now and then the server's first bytes come together with the proxy's answer.
	for i := int32(1); i <= 20; i++ {
		line, err := readHostKey(cfg)
		if err != nil || !strings.Contains(line, "ssh-ed25519") || asked.Load() != i {
			t.Fatalf("try %d: key %q, %v, %d connections through the proxy", i, line, err, asked.Load())
		}
	}
}
