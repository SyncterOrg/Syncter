package engine

import (
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"strings"
	"testing"

	fsconfig "github.com/rclone/rclone/fs/config"
)

// A person's own Google app signs in, is kept for next time and renews the login, all
// between this device and Google.
func TestOwnAppSignsInAndRenewsWithoutTheServer(t *testing.T) {
	VaultCreateLocal(`{"vaultPath":"` + filepath.ToSlash(filepath.Join(t.TempDir(), "vault.json")) + `","vaultKeyB64":"` + keyTestKey() + `"}`)
	access, status := "FIRST-ACCESS", http.StatusOK
	google := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		if status != http.StatusOK || r.FormValue("client_id") != "my-own-app-id" || r.FormValue("client_secret") != "own-secret" {
			_, _ = io.WriteString(w, `{"error":"invalid_client","error_description":"Unauthorized"}`)
			return
		}
		// The token ends at once, so its next use renews it.
		_, _ = io.WriteString(w, `{"access_token":"`+access+`","refresh_token":"REFRESH","expires_in":1}`)
	}))
	defer google.Close()
	server := httptest.NewServer(http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
		t.Errorf("the Syncter server was asked for %s", r.URL.Path)
	}))
	defer server.Close()
	t.Setenv("GOOGLE_OAUTH_TOKEN_ENDPOINT", google.URL)
	t.Setenv("SYNCTER_SERVER_URL", server.URL)

	code := func(out string) string {
		var env struct{ Code string }
		_ = json.Unmarshal([]byte(out), &env)
		return env.Code
	}
	call := func(fn func(string) string, in map[string]any) map[string]any {
		t.Helper()
		in["provider"], in["redirectUri"] = "google", "http://localhost:8080/oauth/callback"
		out := fn(mustJSON(in))
		if !envelopeOK(out) {
			t.Fatalf("failed with %s", code(out))
		}
		var env struct{ Data map[string]any }
		if err := json.Unmarshal([]byte(out), &env); err != nil {
			t.Fatal(err)
		}
		return env.Data
	}
	started := call(StorageOwnAppStart, map[string]any{"clientId": "my-own-app-id", "clientSecret": "own-secret"})
	finished := call(StorageOwnAppFinish, map[string]any{"code": "c", "verifier": started["verifier"]})
	if finished["accessToken"] != "FIRST-ACCESS" {
		t.Fatal("no token")
	}

	const remote = "own-app-test"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	config := map[string]any{"type": "drive", "token": `{"access_token":"FIRST-ACCESS","refresh_token":"REFRESH","token_type":"Bearer","expiry":"2000-01-01T00:00:00Z"}`}
	for key, value := range finished["app"].(map[string]any) {
		config[key] = value
	}
	token := keyTestDataString(t, KeyStoreRegisterLogin(mustJSON(map[string]any{"remoteName": remote, "config": config})), "token")
	if fsconfig.GetValue(remote, "client_secret") != "own-secret" || fsconfig.GetValue(remote, "ownApp") != "" {
		t.Error("rclone did not get what it needs to renew the login itself")
	}

	access = "SECOND-ACCESS"
	if out := RcloneRegisterRemoteByLogin(mustJSON(map[string]string{"remoteName": remote})); !envelopeOK(out) {
		t.Fatalf("not registered: %s", code(out))
	}
	if cfg, err := keyStore().Login(token); err != nil || !strings.Contains(cfg["token"], "SECOND-ACCESS") || cfg["ownApp"] == "" {
		t.Errorf("the renewed login was not kept (%v)", err)
	}

	if info := call(StorageOwnApp, map[string]any{"login": token}); info["used"] != true || info["clientId"] != "my-o...p-id" {
		t.Errorf("the app shows as %v", info)
	}
	status = http.StatusUnauthorized
	if out := StorageOwnAppFinish(`{"provider":"google","code":"c"}`); code(out) != "OWN_APP_REFUSED" {
		t.Errorf("a refused app answers %s", code(out))
	}
}
