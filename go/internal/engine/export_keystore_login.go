//go:build !js

package engine

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"os"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/logins"
	"github.com/SyncterOrg/Syncter/go/internal/oauthrefresh"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// loginRemote is a remote registered from a stored login. token is the login's
// key in the store; lastToken is the access token last written back to it;
// print identifies the other fields it was registered with.
type loginRemote struct {
	token     string
	lastToken string
	print     string
}

// loginRemotes holds the remotes this process registered from a login, by
// rclone remote name. Their tokens are written back to the store after each
// engine operation, so a refresh made by rclone reaches every device.
// loginLocks keeps two registrations of one remote apart.
var (
	loginRemotesMu sync.Mutex
	loginRemotes   = map[string]*loginRemote{}
	loginLocks     = map[string]*sync.Mutex{}
)

// rememberLoginRemote records that remote was registered from the login cfg
// under token.
func rememberLoginRemote(remote, token string, cfg map[string]string) {
	loginRemotesMu.Lock()
	defer loginRemotesMu.Unlock()
	loginRemotes[remote] = &loginRemote{token: token, lastToken: cfg["token"], print: loginPrint(cfg)}
}

// forgetLoginRemote records that remote no longer comes from a login.
func forgetLoginRemote(remote string) {
	loginRemotesMu.Lock()
	defer loginRemotesMu.Unlock()
	delete(loginRemotes, remote)
}

// lockLoginRemote waits for another registration of remote and returns the
// function that ends this one.
func lockLoginRemote(remote string) func() {
	loginRemotesMu.Lock()
	lock := loginLocks[remote]
	if lock == nil {
		lock = &sync.Mutex{}
		loginLocks[remote] = lock
	}
	loginRemotesMu.Unlock()
	lock.Lock()
	return lock.Unlock
}

// loginPrint identifies the fields of a login that decide where and how it
// signs in. The access token is left out: it changes every hour.
func loginPrint(cfg map[string]string) string {
	fields := make(map[string]string, len(cfg))
	for key, value := range cfg {
		if key != "token" && key != keystore.LoginRemoteName {
			fields[key] = value
		}
	}
	raw, _ := json.Marshal(fields) // sorted keys
	sum := sha256.Sum256(raw)
	return hex.EncodeToString(sum[:])
}

// persistLoginTokens writes a registered login's token to the store when rclone
// has refreshed it since the last write. Without a vault or an account there
// is nowhere to write, so the change waits for the next operation.
func persistLoginTokens() {
	loginRemotesMu.Lock()
	remotes := make(map[string]loginRemote, len(loginRemotes))
	for name, r := range loginRemotes {
		remotes[name] = *r
	}
	loginRemotesMu.Unlock()

	for name, r := range remotes {
		current := fsconfig.GetValue(name, "token")
		if current == "" || current == r.lastToken {
			continue
		}
		stored, err := keyStore().RefreshLoginToken(r.token, current)
		if err != nil {
			debuglog.Printf("[KeyStoreLogin] token not saved: %v", err)
			continue
		}
		// A newer token another device stored wins; rclone takes it too.
		if stored != current {
			fsconfig.FileSetValue(name, "token", stored)
		}
		loginRemotesMu.Lock()
		if cur, ok := loginRemotes[name]; ok && cur.token == r.token {
			cur.lastToken = stored
		}
		loginRemotesMu.Unlock()
	}
}

// OAuthServer returns the server that signs people in to cloud storages with its own
// app, and the account's access token for it. Signed out, or when the account cannot be
// reached, the token is empty: the server needs no account for this.
func OAuthServer() (serverURL, accessToken string) {
	if tok, err := accountService().AccessToken(); err == nil && tok.ServerURL != "" {
		return tok.ServerURL, tok.AccessToken
	}
	return oauthServerURL(), ""
}

// oauthServerURL is the server of OAuthServer, without a call to it. Without an account
// it is the server saved on this device.
func oauthServerURL() string {
	if st, err := accountService().Status(); err == nil && st.ServerURL != "" {
		return st.ServerURL
	}
	if strings.TrimSpace(os.Getenv("SYNCTER_SERVER_URL")) == "" {
		if saved := savedServerURL(); saved != "" {
			return saved
		}
	}
	return accountServerURL("")
}

// savedServerURL is the server in the app's database, or "" without one.
func savedServerURL() string {
	st, err := openDriveStore()
	if err != nil {
		return ""
	}
	defer st.Close()
	saved, err := st.ServerURL()
	if err != nil {
		return ""
	}
	return strings.TrimSpace(saved)
}

// refreshLogin gets a new cloud token for cfg and writes it into the login under token.
func refreshLogin(token string, cfg map[string]string) (map[string]string, error) {
	fresh, err := oauthrefresh.Refresh(context.Background(), nil, oauthServerURL(), cfg)
	if err != nil {
		return cfg, err
	}
	stored, err := keyStore().RefreshLoginToken(token, fresh["token"])
	if err != nil {
		debuglog.Printf("[KeyStoreLogin] refreshed token not saved: %v", err)
		return fresh, nil
	}
	fresh["token"] = stored
	if fresh["client_id"] != cfg["client_id"] {
		if err := keyStore().UpdateLogin(token, map[string]string{"client_id": fresh["client_id"]}); err != nil {
			debuglog.Printf("[KeyStoreLogin] client id not saved: %v", err)
		}
	}
	return fresh, nil
}

// loginRenewEvery is how often a running operation looks for cloud tokens that
// are about to expire. It is well inside oauthrefresh.Threshold.
var loginRenewEvery = time.Minute

// keepLoginsFresh renews expiring cloud tokens of the registered logins now and
// then again and again until stop is called. rclone cannot renew a login of Syncter's
// app itself: that takes a client secret, which only the server has. rclone reads the
// new token from the remote's section when its own runs out.
func keepLoginsFresh() (stop func()) {
	renewExpiringLogins()
	done := make(chan struct{})
	go func() {
		tick := time.NewTicker(loginRenewEvery)
		defer tick.Stop()
		for {
			select {
			case <-done:
				return
			case <-tick.C:
				renewExpiringLogins()
			}
		}
	}()
	return sync.OnceFunc(func() { close(done) })
}

func renewExpiringLogins() {
	defer crash.Guard("login renewal")
	loginRemotesMu.Lock()
	tokens := make(map[string]string, len(loginRemotes))
	for name, r := range loginRemotes {
		tokens[name] = r.token
	}
	loginRemotesMu.Unlock()
	for name, token := range tokens {
		live := map[string]string{
			"type":  fsconfig.GetValue(name, "type"),
			"token": fsconfig.GetValue(name, "token"),
		}
		if !oauthrefresh.NeedsRefresh(live, time.Now()) {
			continue
		}
		cfg, err := keyStore().Login(token)
		if err == nil {
			err = ensureLoginRemote(name, token, cfg, false)
		}
		if err != nil {
			debuglog.Printf("[KeyStoreLogin] login not renewed: %v", err)
		}
	}
}

// KeyStoreLoginDisplay returns the non-secret parts of a login for display and
// editing. Input: {"token"}. Output: {"login": {type, account, bucket, ...}}.
// No key, password or token is returned.
func KeyStoreLoginDisplay(inputJSON string) string {
	var in struct {
		Token string `json:"token"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.Token == "" {
		return encodeResponse(false, nil, "token is required", "INVALID_INPUT")
	}
	cfg, err := keyStore().Login(in.Token)
	if err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"login": keystore.DisplayFields(cfg)}, "", "")
}

// KeyStoreLoginUpdate changes the fields of a login the app edited. The app
// sends only changed fields: an empty value removes a field, and a field not
// sent keeps its stored secret. Input: {"token", "config"}. Output: {"updated": true}.
func KeyStoreLoginUpdate(inputJSON string) string {
	var in struct {
		Token  string            `json:"token"`
		Config map[string]string `json:"config"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.Token == "" || len(in.Config) == 0 {
		return encodeResponse(false, nil, "token and config are required", "INVALID_INPUT")
	}
	if err := checkLoginRight(in.Token); err != nil {
		return keyFail(err)
	}
	// Whoever enters the login again accepts the server that answers now.
	in.Config[logins.HostKey] = ""
	if err := keyStore().UpdateLogin(in.Token, in.Config); err != nil {
		return keyFail(err)
	}
	// The remotes this process registered from the login take the new fields now.
	loginRemotesMu.Lock()
	var remotes []string
	for name, r := range loginRemotes {
		if r.token == in.Token {
			remotes = append(remotes, name)
		}
	}
	loginRemotesMu.Unlock()
	for _, remote := range remotes {
		cfg, err := keyStore().Login(in.Token)
		if err == nil {
			err = ensureLoginRemote(remote, in.Token, cfg, false)
		}
		if err != nil {
			debuglog.Printf("[KeyStoreLogin] updated login not registered: %v", err)
		}
	}
	return encodeResponse(true, map[string]bool{"updated": true}, "", "")
}

// ensureLoginRemote makes the rclone section remote match the login cfg stored
// under token. A section that already does is left alone, with its open
// connections; one that came from anywhere else, or whose login changed since,
// is written again. An expiring cloud token is renewed first; when that fails
// the stored token is used as it is. renew asks for a new token in any case and
// reports a failure to get one.
func ensureLoginRemote(remote, token string, cfg map[string]string, renew bool) error {
	defer lockLoginRemote(remote)()
	loginRemotesMu.Lock()
	var last loginRemote
	if r := loginRemotes[remote]; r != nil {
		last = *r
	}
	loginRemotesMu.Unlock()

	ready := last.token == token && last.print == loginPrint(cfg) &&
		registered(remote) && !hostKeyMissing(cfg) && knownHostsReady(token, cfg)
	if ready && cfg["token"] != last.lastToken {
		ready = false // another device, or a new sign-in, stored another token
	} else if live := fsconfig.GetValue(remote, "token"); ready && live != "" && live != cfg["token"] {
		// Until an operation ends, rclone may hold a newer token than the store.
		newer, err := keyStore().RefreshLoginToken(token, live)
		if err != nil {
			newer = live
		}
		cfg["token"], ready = newer, newer == live
	}
	if renew && !oauthrefresh.CanRefresh(cfg) {
		return &AccessError{Code: "REMOTE_AUTH_EXPIRED", Message: "This storage's sign-in has expired. Reconnect the storage."}
	}
	if oauthrefresh.CanRefresh(cfg) && (renew || oauthrefresh.NeedsRefresh(cfg, time.Now())) {
		fresh, err := refreshLogin(token, cfg)
		switch {
		case err == nil:
			cfg, ready = fresh, false
		case renew:
			return &AccessError{Code: "REMOTE_AUTH_EXPIRED",
				Message: "cloud sign-in expired and could not be refreshed: " + err.Error()}
		default:
			debuglog.Printf("[KeyStoreLogin] token refresh failed: %v", err)
		}
	}
	if ready {
		return nil
	}
	cfg, learned, err := registerLogin(remote, token, cfg)
	if err != nil {
		return err
	}
	if learned {
		if err := keyStore().UpdateLogin(token, map[string]string{logins.HostKey: cfg[logins.HostKey]}); err != nil {
			debuglog.Printf("[KeyStoreLogin] host key not saved: %v", err)
		}
	}
	return nil
}

// registerLogin writes the login cfg into the rclone section remote. An SFTP
// login that knows no server yet takes the key of the one that answers: learned
// says that the returned login has it and must be stored. Without a key it is not
// registered: rclone would send the password to whatever server answers.
func registerLogin(remote, token string, cfg map[string]string) (out map[string]string, learned bool, err error) {
	if hostKeyMissing(cfg) {
		line, err := readHostKey(cfg)
		if err != nil {
			return nil, false, &AccessError{Code: "HOST_KEY_NOT_READ", Message: hostKeyNotReadMessage + err.Error()}
		}
		cfg = keystore.MergeLogin(cfg, map[string]string{logins.HostKey: line})
		learned = true
	}
	section, err := logins.Section(cfg)
	if err != nil {
		return nil, false, &AccessError{Code: "CONFIG_ERROR", Message: err.Error()}
	}
	if err := pinHostKey(token, cfg[logins.HostKey], section); err != nil {
		return nil, false, &AccessError{Code: "CONFIG_ERROR", Message: err.Error()}
	}
	if err := writeRemote(remote, section); err != nil {
		return nil, false, &AccessError{Code: "CONFIG_ERROR", Message: err.Error()}
	}
	rememberLoginRemote(remote, token, cfg)
	return cfg, learned, nil
}

// StoreLogin keeps cfg as the login of remote in the key store, in the bundle
// of workspaceID or else the personal one, and registers the remote. It returns
// the login's token. The passwords are as somebody typed them. Another server's
// or person's login under this name is replaced only when reconnect says so:
// backups that use it would go to the wrong place.
func StoreLogin(v *vault.Vault, remote string, cfg map[string]string, workspaceID string, reconnect bool) (string, error) {
	adoptVault(v)
	if remote == "" || len(cfg) == 0 {
		return "", &AccessError{Code: "INVALID_INPUT", Message: "remoteName and config are required"}
	}
	token := locations.ConnectionToken(remote)
	defer lockLoginRemote(remote)()
	if old, err := keyStore().Login(token); err == nil && !reconnect && !logins.Same(old, cfg) {
		return "", &AccessError{Code: "LOGIN_EXISTS", Message: logins.ExistsMessage}
	}
	// The remote name is kept with the login, so another device can register
	// the remote from the token alone.
	own := map[string]string{keystore.LoginRemoteName: remote, logins.HostKey: ""}
	stored, _, err := registerLogin(remote, token, keystore.MergeLogin(cfg, own))
	if err != nil {
		return "", err
	}
	if err := keyStore().PutLoginIn(token, stored, workspaceID); err != nil {
		forgetLoginRemote(remote)
		return "", accessError(err)
	}
	return token, nil
}

// LoginRow is what a database row keeps of the login under token: the fields
// that are no secret, and the token to find the login by.
func LoginRow(token string, cfg map[string]string) map[string]string {
	row := keystore.DisplayFields(cfg)
	row["loginToken"] = token
	return row
}

// connectLoginRemote registers the remote of the login under token. Another
// device, or this device after a restart, needs no secret from the app to reach
// the connection. It returns the remote name.
func connectLoginRemote(token string) (string, error) {
	cfg, err := keyStore().Login(token)
	if err != nil {
		return "", err
	}
	remote, err := savedRemoteName(token, cfg)
	if err != nil {
		return "", err
	}
	return remote, ensureLoginRemote(remote, token, cfg, false)
}

// savedRemoteName returns the remote name kept with the login cfg under token. The token
// is made from that name, so a login that names the remote of another one is refused: a
// workspace's login must not take the place of a person's own.
func savedRemoteName(token string, cfg map[string]string) (string, error) {
	remote := cfg[keystore.LoginRemoteName]
	if remote == "" || locations.ConnectionToken(remote) != token {
		return "", keystore.ErrNoLogin
	}
	return remote, nil
}

// registered reports whether rclone holds a remote named remote.
func registered(remote string) bool {
	for _, name := range fsconfig.FileSections() {
		if name == remote {
			return true
		}
	}
	return false
}
