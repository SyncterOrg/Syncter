package foldersync

import (
	"errors"
	"fmt"
	"net/http"
	"net/http/httptest"
	"path/filepath"
	"reflect"
	"strings"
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
	insertConnection(t, raw, "conn_share", session.MustJSON(map[string]string{
		"type": "local", "loginToken": storeLogin(t, "conn_share", map[string]string{"type": "local"}),
	}))
	insertPair(t, raw, "pair-share", folderPair(src, "conn_share", dst, nil))

	// The app asks the engine for the encryption remote.
	if _, err := session.ParseEnvelope(engine.FolderSyncCryptRemote(session.MustJSON(map[string]any{
		"pairId": "pair-share", "index": 0, "remote": "conn_share", "path": dst, "firstRun": true,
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

// A pair that ran has its key somewhere, so a device without it stops: a second key
// would leave files that the first one cannot open. Nothing is stored or uploaded.
func TestPairThatRanNeverGetsASecondKey(t *testing.T) {
	v := openTestVault(t)
	st, raw := newTestStore(t)
	src, dst := t.TempDir(), t.TempDir()
	writeFile(t, filepath.Join(src, "a.txt"), "alpha")
	insertConnection(t, raw, "conn_nokey", session.MustJSON(map[string]string{
		"type": "local", "loginToken": storeLogin(t, "conn_nokey", map[string]string{"type": "local"}),
	}))
	insertPair(t, raw, "pair-nokey", folderPair(src, "conn_nokey", dst, nil))
	if _, err := raw.Exec(`UPDATE sync_pairs SET last_run_id = 'run-elsewhere' WHERE id = 'pair-nokey'`); err != nil {
		t.Fatal(err)
	}
	r := engineRunner(t, st, v)
	for range 2 { // the first refusal must not make the key for the next run
		_, err := r.Run(t.Context(), "pair-nokey", Options{})
		var failure *Error
		if !errors.As(err, &failure) || failure.Code != "PAIR_KEY_MISSING" {
			t.Fatalf("run without the key: %v, want PAIR_KEY_MISSING", err)
		}
	}
	if got := filesBelow(t, dst); len(got) != 0 {
		t.Fatalf("the run uploaded %v", got)
	}
	// The app asks the same way and gets the same code.
	_, err := session.ParseEnvelope(engine.FolderSyncCryptRemote(session.MustJSON(map[string]any{
		"pairId": "pair-nokey", "index": 0, "remote": "conn_nokey", "path": dst,
	})))
	if err == nil || !strings.Contains(fmt.Sprintf("%+v", err), "Sign in to your account") {
		t.Fatalf("app without the key: %v", err)
	}
}

// The encryption remote follows the pair to a new destination.
func TestPairKeyFollowsAChangedDestination(t *testing.T) {
	v := openTestVault(t)
	first, err := engine.PairCryptRemote(v, "pair-dest", 0, "conn_dest", "one", true)
	if err != nil {
		t.Fatal(err)
	}
	key := cryptPassword(t, first)
	if _, err := engine.PairCryptRemote(v, "pair-dest", 0, "conn_dest", "two", false); err != nil {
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
// opened the connection.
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
	forgetRemote("conn_dav") // a restart
	_, _ = r.Run(t.Context(), "pair-dav", Options{})
	if signedIn.Load() == 0 || anonymous.Load() != 0 {
		t.Errorf("%d requests with the login, %d without", signedIn.Load(), anonymous.Load())
	}
}

// A folder kept from Files names its storage, without a connection row.
func TestRunUsesALoginWithoutAConnectionRow(t *testing.T) {
	v := openTestVault(t)
	st, raw := newTestStore(t)
	from, to := t.TempDir(), t.TempDir()
	writeFile(t, filepath.Join(from, "a.txt"), "alpha")
	storeLogin(t, "kept_remote", map[string]string{"type": "local"})
	insertPair(t, raw, "pair-kept", map[string]any{
		"include_source_folder": 0,
		"sources_json":          session.MustJSON([]map[string]string{{"kind": "remote", "remoteName": "kept_remote", "path": from}}),
		"destinations_json":     session.MustJSON([]map[string]string{{"kind": "local", "localPath": to}}),
	})
	forgetRemote("kept_remote")
	mustRun(t, engineRunner(t, st, v), "pair-kept", Options{})
	if got := filesBelow(t, to); !reflect.DeepEqual(got, []string{"a.txt"}) {
		t.Fatalf("copied %v", got)
	}
}
