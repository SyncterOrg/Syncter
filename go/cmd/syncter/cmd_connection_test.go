package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs/config"
)

func storedConnections(t *testing.T) []store.Connection {
	t.Helper()
	st, err := openStore()
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	conns, err := st.Connections()
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range conns {
		t.Cleanup(func() { config.DeleteRemote(c.ID) })
	}
	return conns
}

func davLogin(address, pass string) string {
	return mustJSON(map[string]string{"url": address, "user": "u", "pass": pass})
}

func TestConnectionAddTestEditAndRemove(t *testing.T) {
	newFilesHome(t)
	address, dir := newDAVServer(t)
	writeTestFile(t, filepath.Join(dir, "a.txt"), "x")

	stdinFrom(t, davLogin(address, davPassword))
	out, stderr, err := runCLICapture(t, "connection", "add", "webdav")
	if err != nil || !strings.Contains(out, "connected WebDAV — 127.0.0.1") {
		t.Fatalf("add: %v, printed %q", err, out)
	}
	keepsSecrets(t, out+stderr, davPassword)
	conns := storedConnections(t)
	if len(conns) != 1 || conns[0].Provider != "webdav" || !strings.Contains(conns[0].RcloneConfig, loginTokenField) {
		t.Fatalf("saved %d connections", len(conns))
	}
	keepsSecrets(t, conns[0].RcloneConfig, davPassword)
	place := "conn:" + locations.ConnectionToken(conns[0].ID)
	if out := mustRunCLI(t, "files", "list", place); !strings.Contains(out, "a.txt") {
		t.Errorf("Files does not open the new connection: %q", out)
	}

	mustRunCLI(t, "connection", "edit", conns[0].ID, "--name", "Home")
	if out := mustRunCLI(t, "connection", "test", "Home"); !strings.Contains(out, "the login works: Home") {
		t.Errorf("test printed %q", out)
	}

	if _, _, err := runCLICapture(t, "connection", "edit", "Home", "--login", "--client-id", "x"); err == nil || !strings.Contains(err.Error(), "signs in in the browser") {
		t.Errorf("an own app for a storage without a browser sign-in: %v", err)
	}

	// A login that does not open is saved, and the command says so.
	stdinFrom(t, `{"pass":"wrong"}`)
	if _, _, err := runCLICapture(t, "connection", "edit", "Home", "--login"); err == nil || !strings.Contains(err.Error(), "the change is saved, but") {
		t.Errorf("edit with a wrong password: %v", err)
	}
	if _, _, err := runCLICapture(t, "connection", "test", "Home"); err == nil {
		t.Error("a wrong password passed the test")
	}
	stdinFrom(t, mustJSON(map[string]string{"pass": davPassword}))
	mustRunCLI(t, "connection", "edit", "Home", "--login")

	// Another server needs a yes, and nothing changes without it.
	stdinFrom(t, `{"url":"http://other.invalid"}`)
	if _, _, err := runCLICapture(t, "connection", "edit", "Home", "--login"); err == nil || !strings.Contains(err.Error(), "pass --yes to confirm") {
		t.Errorf("edit to another server: %v", err)
	}
	mustRunCLI(t, "connection", "test", "Home")

	if _, _, err := runCLICapture(t, "connection", "remove", "Home"); err == nil || !strings.Contains(err.Error(), "pass --yes to confirm") {
		t.Errorf("remove without --yes: %v", err)
	}
	mustRunCLI(t, "connection", "remove", "Home", "--yes")
	if conns := storedConnections(t); len(conns) != 0 {
		t.Errorf("%d connections after the remove", len(conns))
	}
	if saved, err := savedLogin(conns[0].ID); err != nil || saved != "" {
		t.Errorf("the login is still stored (%v)", err)
	}
}

func TestConnectionAddKeepsNothingWhenTheLoginFails(t *testing.T) {
	newFilesHome(t)
	address, _ := newDAVServer(t)
	stdinFrom(t, davLogin(address, "wrong"))
	if _, _, err := runCLICapture(t, "connection", "add", "webdav"); err == nil || !strings.Contains(err.Error(), "the storage was not connected") {
		t.Fatalf("add with a wrong password: %v", err)
	}
	if conns := storedConnections(t); len(conns) != 0 {
		t.Errorf("%d connections saved", len(conns))
	}
}

func TestBackupOnAConnection(t *testing.T) {
	newFilesHome(t)
	address, dir := newDAVServer(t)
	stdinFrom(t, davLogin(address, davPassword))
	mustRunCLI(t, "connection", "add", "webdav", "--name", "Home")
	id := storedConnections(t)[0].ID
	if _, _, err := runCLICapture(t, "repo", "add", "--name", "Photos", "--path", "photos", "--connection", "Home", "--type", "sftp", "--init"); err == nil || !strings.Contains(err.Error(), "without --type") {
		t.Errorf("--connection with --type: %v", err)
	}
	mustRunCLI(t, "repo", "add", "--name", "Photos", "--path", "photos", "--connection", "Home", "--init")
	if _, err := os.Stat(filepath.Join(dir, "photos", "config")); err != nil {
		t.Errorf("the repository is not on the connection: %v", err)
	}
	src := t.TempDir()
	writeTestFile(t, filepath.Join(src, "a.txt"), "x")
	mustRunCLI(t, "backup", src)
	st, err := openStore()
	if err != nil {
		t.Fatal(err)
	}
	repo, err := st.Repository("Photos")
	st.Close()
	if err != nil || repo.ConnectionID != id || repo.RemoteName != id || strings.Contains(repo.RcloneConfig, davPassword) {
		t.Errorf("the repository does not name its connection (%v)", err)
	}
	if _, _, err := runCLICapture(t, "connection", "remove", "Home", "--yes"); err == nil || !strings.Contains(err.Error(), `still used by the backup "Photos"`) {
		t.Errorf("remove of a used connection: %v", err)
	}
	if len(storedConnections(t)) != 1 {
		t.Error("the used connection is gone")
	}
}

func TestStorageLoginFields(t *testing.T) {
	cases := []struct {
		provider, login, want string // want is part of the error, or of the finished login
	}{
		{"s3", `{"endpoint":"https://s3.example.com","access_key_id":"a","secret_access_key":"b"}`, `"force_path_style":"true"`},
		{"s3", `{"provider":"AWS","region":"eu-west-1","access_key_id":"a","secret_access_key":"b"}`, `"provider":"AWS"`},
		{"s3", `{"access_key_id":"a","secret_access_key":"b"}`, `the login needs "endpoint"`},
		{"cloudflare", `{"endpoint":"https://x.r2.example.com/bucket","access_key_id":"a","secret_access_key":"b"}`, `"endpoint":"https://x.r2.example.com"`},
		{"sftp", `{"host":"h","user":"u"}`, `the login needs "key_file"`},
		{"sftp", `{"host":"h","user":"u","pass":"p"}`, `"shell_type":"none"`},
		{"webdav", `{"url":"ftp://h"}`, "must be an http or https address"},
	}
	for _, c := range cases {
		var cfg map[string]string
		if err := json.Unmarshal([]byte(c.login), &cfg); err != nil {
			t.Fatal(err)
		}
		s, err := findStorageType(c.provider)
		if err != nil {
			t.Fatal(err)
		}
		got := ""
		if err := s.complete(cfg); err != nil {
			got = err.Error()
		} else {
			got = mustJSON(cfg)
		}
		if !strings.Contains(got, c.want) {
			t.Errorf("%s %s: got %s, want %s", c.provider, c.login, got, c.want)
		}
	}
}

func TestStorageLoginQuestions(t *testing.T) {
	asked := answerQuestions(t, "typed")
	oldSecret := askSecret
	t.Cleanup(func() { askSecret = oldSecret })
	var secrets []string
	askSecret = func(label string) (string, error) {
		secrets = append(secrets, label)
		return " hidden ", nil
	}
	sftp, err := findStorageType("sftp")
	if err != nil {
		t.Fatal(err)
	}
	cfg, err := sftp.ask(nil)
	if err != nil || cfg["host"] != "typed" || cfg["pass"] != " hidden " {
		t.Fatalf("answers were not taken (%v)", err)
	}
	if len(secrets) != 1 || strings.Contains(strings.Join(*asked, ""), "Password") {
		t.Errorf("asked %q in the open and %q without echo", *asked, secrets)
	}
	// With a password, the key file the login had before is dropped.
	*asked = nil
	cfg, err = sftp.ask(map[string]string{"host": "nas"})
	if value, sent := cfg["key_file"]; err != nil || !sent || value != "" {
		t.Errorf("the old key file stays (%v)", err)
	}
	if !strings.Contains((*asked)[0], "[nas]") {
		t.Errorf("the question %q does not show what is there", (*asked)[0])
	}
}

// providerFixture is a Syncter server whose sign-in page answers at once, with
// the state that answer makes of the real one.
func providerFixture(t *testing.T, answer func(state string) string) *[]string {
	t.Helper()
	newFilesHome(t)
	if err := openFiles(); err != nil {
		t.Fatal(err)
	}
	var calls []string
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		body, _ := io.ReadAll(r.Body)
		calls = append(calls, r.Method+" "+r.URL.Path)
		var in map[string]any
		_ = json.Unmarshal(body, &in)
		switch r.URL.Path {
		case "/api/v1/oauth/start":
			redirect := in["redirectUri"].(string)
			_, _ = io.WriteString(w, `{"authorizationUrl":"https://provider.invalid/sign-in","state":"state-1"}`)
			go func() {
				resp, err := http.Get(redirect + "?code=code-1&state=" + url.QueryEscape(answer("state-1")))
				if err == nil {
					resp.Body.Close()
				}
			}()
		case "/api/v1/oauth/exchange":
			if in["code"] != "code-1" || in["state"] != "state-1" {
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			_, _ = io.WriteString(w, `{"accessToken":"access-secret","refreshToken":"refresh-secret","expiresAt":1900000000,"clientId":"app-1"}`)
		case "/me/drive":
			if r.Header.Get("Authorization") != "Bearer access-secret" {
				w.WriteHeader(http.StatusUnauthorized)
				return
			}
			_, _ = io.WriteString(w, `{"id":"drive-1","driveType":"business"}`)
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	t.Cleanup(srv.Close)
	t.Setenv("SYNCTER_SERVER_URL", srv.URL)
	oldAPI := oneDriveAPI
	oneDriveAPI = srv.URL
	resetNewFlags()
	connectionNoBrowser = true
	t.Cleanup(func() { oneDriveAPI = oldAPI; resetNewFlags() })
	return &calls
}

func TestProviderSignInMakesTheLogin(t *testing.T) {
	providerFixture(t, func(state string) string { return state })
	var status bytes.Buffer
	cfg, expires, err := signInAtProvider("onedrive", "", "", &status)
	if err != nil {
		t.Fatal(err)
	}
	var token map[string]string
	if err := json.Unmarshal([]byte(cfg["token"]), &token); err != nil {
		t.Fatal(err)
	}
	if cfg["type"] != "onedrive" || cfg["drive_id"] != "drive-1" || cfg["drive_type"] != "business" || cfg["client_id"] != "app-1" ||
		token["refresh_token"] != "refresh-secret" || token["expiry"] != time.Unix(1900000000, 0).UTC().Format(time.RFC3339) || expires != 1900000000000 {
		t.Error("the login misses what the provider gave")
	}
	if !strings.Contains(status.String(), "https://provider.invalid/sign-in") {
		t.Errorf("the address was not printed: %q", status.String())
	}
	keepsSecrets(t, status.String(), "access-secret", "refresh-secret", "code-1")
}

// answeringTerminal is the terminal of a sign-in whose person finishes at once: it opens the
// printed address and answers at the redirect address in it.
type answeringTerminal struct{ bytes.Buffer }

func (b *answeringTerminal) Write(p []byte) (int, error) {
	if at := bytes.Index(p, []byte("https://provider.invalid/")); at >= 0 {
		address, _ := url.Parse(strings.Fields(string(p[at:]))[0])
		query := address.Query()
		go func() {
			resp, err := http.Get(query.Get("redirect_uri") + "?code=code-1&state=" + url.QueryEscape(query.Get("state")))
			if err == nil {
				resp.Body.Close()
			}
		}()
	}
	return b.Buffer.Write(p)
}

// With --client-id this computer signs in at the provider itself. The app is kept for
// the next storage, and the Syncter server hears of neither.
func TestProviderSignInWithAnOwnApp(t *testing.T) {
	calls := providerFixture(t, nil)
	provider := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if r.FormValue("client_id") != "my-own-app-id" || r.FormValue("client_secret") != "app-secret" || r.FormValue("code") != "code-1" || r.FormValue("code_verifier") == "" {
			w.WriteHeader(http.StatusBadRequest)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"access_token":"access-secret","refresh_token":"refresh-secret","expires_in":3600}`)
	}))
	t.Cleanup(provider.Close)
	t.Setenv("DROPBOX_OAUTH_AUTH_ENDPOINT", "https://provider.invalid/sign-in")
	t.Setenv("DROPBOX_OAUTH_TOKEN_ENDPOINT", provider.URL)

	stdinFrom(t, "app-secret\n")
	connectionClientID, connectionSecretIn = "my-own-app-id", true
	for _, typed := range []bool{true, false} {
		if !typed {
			connectionClientID, connectionSecretIn = "", false
		}
		var status answeringTerminal
		cfg, _, err := signInAtProvider("dropbox", "", "", &status)
		if err != nil {
			t.Fatal(err)
		}
		if cfg["type"] != "dropbox" || cfg["client_id"] != "my-own-app-id" || cfg["client_secret"] != "app-secret" || cfg["ownApp"] == "" {
			t.Error("the login cannot be renewed with the own app")
		}
		if saved := strings.Contains(status.String(), "your own app (my-o...p-id)"); saved == typed {
			t.Errorf("typed %v, but the terminal says %q", typed, status.String())
		}
		keepsSecrets(t, status.String(), "access-secret", "refresh-secret", "app-secret", "code-1")
	}
	if len(*calls) != 0 {
		t.Errorf("the Syncter server was asked: %v", *calls)
	}
}

func TestProviderSignInRefusesAnotherAnswer(t *testing.T) {
	calls := providerFixture(t, func(string) string { return "forged" })
	if _, _, err := signInAtProvider("onedrive", "", "", io.Discard); err == nil || !strings.Contains(err.Error(), "belongs to another sign-in") {
		t.Fatalf("a forged answer: %v", err)
	}
	if len(*calls) != 1 {
		t.Errorf("the forged code went to the server: %v", *calls)
	}
}

func TestConnectionAddReadsALoginFile(t *testing.T) {
	newFilesHome(t)
	address, _ := newDAVServer(t)
	file := filepath.Join(t.TempDir(), "login.json")
	if err := os.WriteFile(file, []byte(`{"type":"webdav",`+davLogin(address, davPassword)[1:]), 0o600); err != nil {
		t.Fatal(err)
	}
	mustRunCLI(t, "connection", "add", "--rclone-config", file, "--name", "File")
	if conns := storedConnections(t); len(conns) != 1 || conns[0].DisplayName != "File" || conns[0].Provider != "webdav" {
		t.Errorf("saved %d connections", len(conns))
	}
}
