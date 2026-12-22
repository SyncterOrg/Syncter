package foldersync

import (
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"reflect"
	"sync/atomic"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// The app and the background use one key for a pair: files uploaded by the one
// are the other's own files, and nothing is uploaded twice.
func TestAppAndBackgroundShareThePairKey(t *testing.T) {
	v := openTestVault(t)
	st, raw := newTestStore(t)
	src, dst := t.TempDir(), t.TempDir()
	writeFile(t, filepath.Join(src, "a.txt"), "alpha")
	writeFile(t, filepath.Join(src, "b.txt"), "beta")
	insertConnection(t, raw, "conn_share", `{"type":"local"}`)
	insertPair(t, raw, "pair-share", folderPair(src, "conn_share", dst, nil))

	// The app asks the engine for the encryption remote.
	if _, err := session.ParseEnvelope(engine.FolderSyncCryptRemote(session.MustJSON(map[string]any{
		"pairId": "pair-share", "index": 0, "remote": "conn_share", "path": dst,
	}))); err != nil {
		t.Fatal(err)
	}
	const remote = "syncter_pair_share_0_crypt"
	key := cryptPassword(t, remote)
	r := engineRunner(t, st, v)
	mustRun(t, r, "pair-share", Options{})
	forgetRemote(remote) // a restart
	mustRun(t, r, "pair-share", Options{Trigger: "scheduled"})
	if got := cryptPassword(t, remote); got != key {
		t.Fatal("the background used another key than the app")
	}
	if got := filesBelow(t, dst); len(got) != 2 {
		t.Fatalf("destination holds %d files for 2 source files", len(got))
	}
}

// The encryption remote follows the pair to a new destination.
func TestPairKeyFollowsAChangedDestination(t *testing.T) {
	v := openTestVault(t)
	first, err := engine.PairCryptRemote(v, "pair-dest", 0, "conn_dest", "one")
	if err != nil {
		t.Fatal(err)
	}
	key := cryptPassword(t, first)
	if _, err := engine.PairCryptRemote(v, "pair-dest", 0, "conn_dest", "two"); err != nil {
		t.Fatal(err)
	}
	if got := fsconfig.GetValue(first, "remote"); got != "conn_dest:two" {
		t.Errorf("remote = %q, want conn_dest:two", got)
	}
	if cryptPassword(t, first) != key {
		t.Error("a new destination changed the key")
	}
}

// The database row of a connection holds the login token and display fields
// only. A run signs in with the stored login, also in a process that never
// opened the connection, and also after a section without the secret was left
// behind.
func TestRunUsesTheStoredLogin(t *testing.T) {
	v := openTestVault(t)
	st, raw := newTestStore(t)
	var signedIn, anonymous atomic.Int32
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, pass, ok := r.BasicAuth(); ok && pass == "not a real one!" {
			signedIn.Add(1)
		} else {
			anonymous.Add(1)
		}
		w.WriteHeader(http.StatusForbidden)
	}))
	defer srv.Close()
	token := storeLogin(t, "conn_dav", map[string]string{
		"type": "webdav", "url": srv.URL, "vendor": "other", "user": "someone", "pass": "not a real one!",
	})
	insertConnection(t, raw, "conn_dav", session.MustJSON(map[string]string{
		"type": "webdav", "url": srv.URL, "user": "someone", "loginToken": token,
	}))
	src := t.TempDir()
	writeFile(t, filepath.Join(src, "a.txt"), "alpha")
	insertPair(t, raw, "pair-dav", folderPair(src, "conn_dav", "Docs", map[string]any{"encryption_mode": "none", "mode": "copy"}))

	r := engineRunner(t, st, v)
	for _, state := range []string{"restart", "left without its secret"} {
		forgetRemote("conn_dav")
		if state != "restart" {
			if err := session.RegisterRemote("conn_dav", map[string]string{"type": "webdav", "url": srv.URL}); err != nil {
				t.Fatal(err)
			}
		}
		signedIn.Store(0)
		anonymous.Store(0)
		_, _ = r.Run(t.Context(), "pair-dav", Options{})
		if signedIn.Load() == 0 || anonymous.Load() != 0 {
			t.Errorf("%s: %d requests with the login, %d without", state, signedIn.Load(), anonymous.Load())
		}
	}
}

// A folder kept from Files names its connection by the login token, without a
// connection row.
func TestRunUsesALoginWithoutAConnectionRow(t *testing.T) {
	v := openTestVault(t)
	st, raw := newTestStore(t)
	from, to := t.TempDir(), t.TempDir()
	writeFile(t, filepath.Join(from, "a.txt"), "alpha")
	token := storeLogin(t, "kept_remote", map[string]string{"type": "local"})
	insertPair(t, raw, "pair-kept", map[string]any{
		"include_source_folder": 0,
		"sources_json":          session.MustJSON([]map[string]string{{"kind": "remote", "connectionId": token, "remoteName": "kept_remote", "path": from}}),
		"destinations_json":     session.MustJSON([]map[string]string{{"kind": "local", "localPath": to}}),
	})
	forgetRemote("kept_remote")
	mustRun(t, engineRunner(t, st, v), "pair-kept", Options{})
	if got := filesBelow(t, to); !reflect.DeepEqual(got, []string{"a.txt"}) {
		t.Fatalf("copied %v", got)
	}
}
