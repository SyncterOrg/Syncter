//go:build js && wasm

package main

import (
	"context"
	"encoding/json"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/logins"
	"github.com/SyncterOrg/Syncter/go/internal/oauthrefresh"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// webLoginRemote is a remote registered from a login in the browser's key
// store. token is the login's key there; lastToken is the token last written
// back to it.
type webLoginRemote struct {
	token     string
	lastToken string
}

// webLoginRemotes holds the remotes this browser registered from a login. Their
// tokens are written back after each operation, as on the desktop.
var (
	webLoginRemotesMu sync.Mutex
	webLoginRemotes   = map[string]*webLoginRemote{}
)

// rememberWebLoginRemote records that remote was registered from the login under
// token, with the token it was registered with.
func rememberWebLoginRemote(remote, token string, cfg map[string]string) {
	webLoginRemotesMu.Lock()
	defer webLoginRemotesMu.Unlock()
	webLoginRemotes[remote] = &webLoginRemote{token: token, lastToken: cfg["token"]}
}

// webLoginRemoteFor returns the remote registered from the login under token,
// or "" when none is.
func webLoginRemoteFor(token string) string {
	webLoginRemotesMu.Lock()
	defer webLoginRemotesMu.Unlock()
	for name, r := range webLoginRemotes {
		if r.token == token {
			return name
		}
	}
	return ""
}

// persistWebLoginTokens writes a registered login's token to the key store when
// rclone refreshed it since the last write. It runs when each operation ends,
// failed and cancelled ones included. Without a session the change waits.
func persistWebLoginTokens() {
	webLoginRemotesMu.Lock()
	remotes := make(map[string]webLoginRemote, len(webLoginRemotes))
	for name, r := range webLoginRemotes {
		remotes[name] = *r
	}
	webLoginRemotesMu.Unlock()
	for name, r := range remotes {
		current := fsconfig.GetValue(name, "token")
		if current == "" || current == r.lastToken {
			continue
		}
		stored, err := browserKeys.RefreshLoginToken(r.token, current)
		if err != nil {
			continue
		}
		// A newer token another device stored wins; rclone takes it too.
		if stored != current {
			fsconfig.FileSetValue(name, "token", stored)
		}
		webLoginRemotesMu.Lock()
		if cur, ok := webLoginRemotes[name]; ok && cur.token == r.token {
			cur.lastToken = stored
		}
		webLoginRemotesMu.Unlock()
	}
}

// refreshWebLogin renews an expiring OAuth token of cfg and writes the new
// token into the login under token. A failed refresh is not fatal: the stored
// token is used as it is.
func refreshWebLogin(token string, cfg map[string]string) map[string]string {
	if !oauthrefresh.NeedsRefresh(cfg, time.Now()) {
		return cfg
	}
	server := accountServerURL("")
	if st, err := browserAccount.Status(); err == nil && st.ServerURL != "" {
		server = st.ServerURL
	}
	fresh, err := oauthrefresh.Refresh(context.Background(), nil, server, cfg)
	if err != nil {
		return cfg
	}
	if stored, err := browserKeys.RefreshLoginToken(token, fresh["token"]); err == nil {
		fresh["token"] = stored
	}
	if fresh["client_id"] != cfg["client_id"] {
		_ = browserKeys.UpdateLogin(token, map[string]string{"client_id": fresh["client_id"]})
	}
	return fresh
}

// registerWebLoginRemote registers remote from the login the key store holds for
// it, renewing an expiring OAuth token first.
func registerWebLoginRemote(remote string) error {
	token := locations.ConnectionToken(remote)
	cfg, err := browserKeys.Login(token)
	if err != nil {
		return err
	}
	return writeWebLoginRemote(remote, token, refreshWebLogin(token, cfg))
}

// writeWebLoginRemote makes the login cfg under token the rclone section remote.
// Nothing of an earlier login under this name stays.
func writeWebLoginRemote(remote, token string, cfg map[string]string) error {
	section, err := logins.Section(cfg)
	if err != nil {
		return err
	}
	fsconfig.LoadedData().DeleteSection(remote)
	for key, value := range section {
		fsconfig.FileSetValue(remote, key, value)
	}
	rememberWebLoginRemote(remote, token, cfg)
	return nil
}

// browserLoginRegister stores a login typed or sent once and registers its
// remote. A workspaceId keeps the login in that workspace's bundle. The
// passwords are as somebody typed them. A login for another server or person
// under the same name gives LOGIN_EXISTS unless reconnect is set.
// Input: {"remoteName", "config", "workspaceId"?, "reconnect"?}. Output: {"token"}.
func browserLoginRegister(payload string) string {
	var in struct {
		registerRemoteInput
		WorkspaceID string `json:"workspaceId"`
		Reconnect   bool   `json:"reconnect"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || strings.TrimSpace(in.RemoteName) == "" {
		return encodeResponseJSON(false, nil, "remoteName is required", "INVALID_INPUT")
	}
	if len(in.Config) == 0 {
		return encodeResponseJSON(false, nil, "config map must not be empty", "INVALID_INPUT")
	}
	if in.WorkspaceID != "" {
		if err := browserAccount.CheckWorkspaceStorage(in.WorkspaceID); err != nil {
			return browserKeyFail(err)
		}
	}
	token := locations.ConnectionToken(in.RemoteName)
	if old, err := browserKeys.Login(token); err == nil && !in.Reconnect && !logins.Same(old, in.Config) {
		return encodeResponseJSON(false, nil, logins.ExistsMessage, "LOGIN_EXISTS")
	}
	// The remote name is kept with the login, so another device can register
	// the remote from the token alone.
	cfg := keystore.MergeLogin(in.Config, map[string]string{keystore.LoginRemoteName: in.RemoteName})
	if err := browserKeys.PutLoginIn(token, cfg, in.WorkspaceID); err != nil {
		return browserKeyFail(err)
	}
	if err := writeWebLoginRemote(in.RemoteName, token, cfg); err != nil {
		return encodeResponseJSON(false, nil, err.Error(), "CONFIG_ERROR")
	}
	return encodeResponseJSON(true, map[string]any{"token": token}, "", "")
}

// browserRegisterRemoteByLogin registers a remote from the login the key store
// holds, renewing an expiring OAuth token first and writing the new one back.
// A workspaceId asks for a login kept in that workspace.
// Input: {"remoteName", "workspaceId"?}. Output: {"remote"}.
func browserRegisterRemoteByLogin(payload string) string {
	var in struct {
		RemoteName  string `json:"remoteName"`
		WorkspaceID string `json:"workspaceId"`
	}
	if err := json.Unmarshal([]byte(payload), &in); err != nil || strings.TrimSpace(in.RemoteName) == "" {
		return encodeResponseJSON(false, nil, "remoteName is required", "INVALID_INPUT")
	}
	if in.WorkspaceID != "" {
		space, err := browserKeys.LoginSpace(locations.ConnectionToken(in.RemoteName))
		if err != nil {
			return browserKeyFail(err)
		}
		if space != in.WorkspaceID {
			return browserKeyFail(keystore.ErrLoginOtherSpace)
		}
	}
	if err := registerWebLoginRemote(in.RemoteName); err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, map[string]string{"remote": in.RemoteName}, "", "")
}

// browserOwnApp, browserOwnAppStart and browserOwnAppFinish are StorageOwnApp,
// StorageOwnAppStart and StorageOwnAppFinish of the desktop engine.
func browserOwnApp(payload string) string {
	out, err := logins.OwnApp(browserKeys, payload)
	if err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, out, "", "")
}

func browserOwnAppStart(payload string) string {
	out, err := logins.StartOwnApp(browserKeys, browserAccount.CheckWorkspaceStorage, payload)
	if err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, out, "", "")
}

func browserOwnAppFinish(payload string) string {
	out, err := logins.FinishOwnApp(context.Background(), browserKeys, payload)
	if err != nil {
		return browserKeyFail(err)
	}
	return encodeResponseJSON(true, out, "", "")
}
