//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/oauthrefresh"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// loginRemote is a remote registered from a stored login. token is the login's
// key in the store; lastToken is the access token last written back to it.
type loginRemote struct {
	token     string
	lastToken string
}

// loginRemotes holds the remotes this process registered from a login, by
// rclone remote name. Their tokens are written back to the store after each
// engine operation, so a refresh made by rclone reaches every device.
var (
	loginRemotesMu sync.Mutex
	loginRemotes   = map[string]*loginRemote{}
)

// rememberLoginRemote records that remote was registered from the login under
// token, with the token it was registered with.
func rememberLoginRemote(remote, token string, cfg map[string]string) {
	loginRemotesMu.Lock()
	defer loginRemotesMu.Unlock()
	loginRemotes[remote] = &loginRemote{token: token, lastToken: cfg["token"]}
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

// loginServerURL is the server that renews OAuth tokens: the signed-in
// account's server, else the one the environment or the default names.
func loginServerURL() string {
	if st, err := accountService().Status(); err == nil && st.ServerURL != "" {
		return st.ServerURL
	}
	return accountServerURL("")
}

// refreshLogin renews an expiring OAuth token of cfg and writes the new token
// into the login under token. A failed refresh is logged and the stored token
// is used as it is, as the app does.
func refreshLogin(token string, cfg map[string]string) map[string]string {
	if !oauthrefresh.NeedsRefresh(cfg, time.Now()) {
		return cfg
	}
	fresh, err := oauthrefresh.Refresh(context.Background(), nil, loginServerURL(), cfg)
	if err != nil {
		debuglog.Printf("[KeyStoreLogin] token refresh failed: %v", err)
		return cfg
	}
	stored, err := keyStore().RefreshLoginToken(token, fresh["token"])
	if err != nil {
		debuglog.Printf("[KeyStoreLogin] refreshed token not saved: %v", err)
		return fresh
	}
	fresh["token"] = stored
	if fresh["client_id"] != cfg["client_id"] {
		if err := keyStore().UpdateLogin(token, map[string]string{"client_id": fresh["client_id"]}); err != nil {
			debuglog.Printf("[KeyStoreLogin] client id not saved: %v", err)
		}
	}
	return fresh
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
	if err := keyStore().UpdateLogin(in.Token, in.Config); err != nil {
		return keyFail(err)
	}
	// A remote this process registered from the login takes the new fields now.
	loginRemotesMu.Lock()
	var remote string
	for name, r := range loginRemotes {
		if r.token == in.Token {
			remote = name
		}
	}
	loginRemotesMu.Unlock()
	if remote != "" {
		if _, err := registerLoginRemoteAt(remote, in.Token); err != nil {
			debuglog.Printf("[KeyStoreLogin] updated login not registered: %v", err)
		}
	}
	return encodeResponse(true, map[string]bool{"updated": true}, "", "")
}

// registerLoginRemote registers remote from the login the key store holds for
// it, renewing an expiring OAuth token first. It returns the engine envelope.
func registerLoginRemote(remote string) (string, error) {
	return registerLoginRemoteAt(remote, locations.ConnectionToken(remote))
}

// registerLoginRemoteAt registers remote from the login stored under token. The
// token is the login's key; it differs from the hash of remote for a login saved
// without a remote name.
func registerLoginRemoteAt(remote, token string) (string, error) {
	cfg, err := keyStore().Login(token)
	if err != nil {
		return "", err
	}
	delete(cfg, keystore.LoginRemoteName)
	cfg = refreshLogin(token, cfg)
	req, err := json.Marshal(registerRemoteInput{RemoteName: remote, Config: cfg})
	if err != nil {
		return "", err
	}
	resp := RcloneRegisterRemote(string(req))
	if envelopeOK(resp) {
		rememberLoginRemote(remote, token, cfg)
	}
	return resp, nil
}

// errRemoteRegister means a login's remote could not be registered in rclone.
var errRemoteRegister = errors.New("engine: remote not registered from its login")

// loginRemoteName returns the rclone remote name of the login under token. A
// login saved without one gets a name derived from its token the first time it
// is used; the derived name is the same on every device and every run.
func loginRemoteName(token string, cfg map[string]string) string {
	if name := cfg[keystore.LoginRemoteName]; name != "" {
		return name
	}
	return "syncter-" + token
}

// connectLoginRemote registers the remote of the login under token, unless rclone
// already holds it. Another device, or this device after a restart, needs no
// secret from the app to reach the connection. It returns the remote name.
func connectLoginRemote(token string) (string, error) {
	cfg, err := keyStore().Login(token)
	if err != nil {
		return "", err
	}
	remote := loginRemoteName(token, cfg)
	if registered(remote) {
		return remote, nil
	}
	resp, err := registerLoginRemoteAt(remote, token)
	if err != nil {
		return "", err
	}
	if !envelopeOK(resp) {
		return "", errRemoteRegister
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
