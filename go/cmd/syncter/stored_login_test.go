package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

// The app keeps a storage login in the key store and only its token in the
// database. The CLI signs in with the stored login, counts the key and forgets
// it on request.
func TestCLIUsesTheStoredLoginOfARow(t *testing.T) {
	_, dbPath := newSandboxDB(t)
	useDeviceKeyStore(t)
	t.Setenv("SYNCTER_VAULT_PASSWORD", "")
	stdinFrom(t, "")
	if _, _, err := runCLICapture(t, "vault", "init"); err != nil {
		t.Fatal(err)
	}
	if _, err := unlockVault(); err != nil {
		t.Fatal(err)
	}

	const password = "a storage password"
	dav := &webdav.Handler{FileSystem: webdav.Dir(t.TempDir()), LockSystem: webdav.NewMemLS()}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, pass, _ := r.BasicAuth(); pass != password {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		dav.ServeHTTP(w, r)
	}))
	defer srv.Close()
	const remote = "cli-stored-login"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	token, err := engine.StoreLogin(nil, remote, map[string]string{
		"type": "webdav", "url": srv.URL, "vendor": "other", "user": "u", "pass": password,
	}, "", false, false)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := parseEnvelope(engine.RcloneInitForBackup(remote, "repo", "repo-1")); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := st.UpsertRepository(store.Repository{
		ID: "repo-1", Name: "Photos", Path: "repo", Type: "webdav", RemoteName: remote,
		RcloneConfig: mustJSON(engine.LoginRow(token, map[string]string{"type": "webdav", "url": srv.URL, "user": "u", "pass": password})),
	}); err != nil {
		t.Fatal(err)
	}
	if row, _ := st.Repository("repo-1"); strings.Contains(row.RcloneConfig, password) {
		t.Fatal("the row holds the password")
	}

	fsconfig.DeleteRemote(remote) // the CLI is a new process
	if out, stderr, err := runCLICapture(t, "snapshots", "--repo", "Photos", "--json"); err != nil {
		t.Fatalf("snapshots: %v\n%s%s", err, out, stderr)
	}
	keys := func() int {
		out, _, err := runCLICapture(t, "vault", "check", "--json")
		if err != nil {
			t.Fatal(err)
		}
		var got struct {
			RepositoryKeys int `json:"repositoryKeys"`
		}
		if err := json.Unmarshal([]byte(out), &got); err != nil {
			t.Fatal(err)
		}
		return got.RepositoryKeys
	}
	if n := keys(); n != 1 {
		t.Errorf("vault check counts %d keys, want 1", n)
	}
	if _, stderr, err := runCLICapture(t, "repo", "remove", "Photos", "--yes", "--forget-key"); err != nil {
		t.Fatalf("repo remove: %v\n%s", err, stderr)
	}
	if n := keys(); n != 0 {
		t.Errorf("after --forget-key vault check counts %d keys", n)
	}
}
