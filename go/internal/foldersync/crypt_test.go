package foldersync

import (
	"encoding/base64"
	"fmt"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"reflect"
	"slices"
	"strings"
	"sync/atomic"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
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

// A pair that ran only in the background has its key in the vault. The key
// stays the pair's key, so everything uploaded stays readable, and it goes to
// the key store, so the other devices get it.
func TestPairKeepsItsOldVaultKey(t *testing.T) {
	v := openTestVault(t)
	st, raw := newTestStore(t)
	src, dst := t.TempDir(), t.TempDir()
	writeFile(t, filepath.Join(src, "a.txt"), "alpha")
	insertConnection(t, raw, "conn_old", `{"type":"local"}`)
	insertPair(t, raw, "pair-old", folderPair(src, "conn_old", dst, nil))
	uploadWithOldKey(t, v, "pair-old", "conn_old:"+dst, map[string]string{"a.txt": "alpha"})
	if err := os.Chtimes(filepath.Join(src, "a.txt"), uploadTime, uploadTime); err != nil {
		t.Fatal(err)
	}
	before := filesBelow(t, dst)

	mustRun(t, engineRunner(t, st, v), "pair-old", Options{})
	if got := filesOn(t, "syncter_pair_old_0_crypt:"); !reflect.DeepEqual(got, []string{"a.txt"}) {
		t.Fatalf("the pair reads %v", got)
	}
	if got := filesBelow(t, dst); !reflect.DeepEqual(got, before) {
		t.Fatalf("destination changed from %v to %v", before, got)
	}
}

// A move pair ran under both keys: the old set holds the only copy of a file.
// The next run brings that file into the set of the present key, replaces
// nothing, and leaves the old set and the old key where they are.
func TestFilesUnderTheOldKeyAreTakenOver(t *testing.T) {
	v := openTestVault(t)
	st, raw := newTestStore(t)
	src, dst := t.TempDir(), t.TempDir()
	insertConnection(t, raw, "conn_two", `{"type":"local"}`)
	insertPair(t, raw, "pair-two", folderPair(src, "conn_two", dst, map[string]any{"mode": "move"}))

	// The app's key is in the key store, with one moved file under it.
	appKey := base64.URLEncoding.EncodeToString([]byte("0123456789abcdef0123456789abcdef"))
	storeLogin(t, "syncter_pair_two_0_crypt", map[string]string{
		"type": "crypt", "remote": "conn_two:" + dst, "password": appKey,
		"filename_encryption": "standard", "directory_name_encryption": "true",
		"filename_encoding": "base64", "suffix": "none",
	})
	fromApp := map[string]string{"both.txt": "from the app"}
	for i := range 600 {
		// Enough names that some decrypt to random bytes under the other key.
		fromApp[fmt.Sprintf("many/%03d.txt", i)] = "x"
	}
	uploadFiles(t, "syncter_pair_two_0_crypt", "conn_two", fromApp)
	uploadWithOldKey(t, v, "pair-two", "conn_two:"+dst, map[string]string{
		"both.txt": "from the background", "only/old.txt": "the only copy",
	})
	oldSet := filesBelow(t, dst)

	writeFile(t, filepath.Join(src, "new.txt"), "moved now")
	r := engineRunner(t, st, v)
	mustRun(t, r, "pair-two", Options{})

	const remote = "syncter_pair_two_0_crypt:"
	if got, want := without(filesOn(t, remote), "many/"), []string{"both.txt", "new.txt", "only/old.txt"}; !reflect.DeepEqual(got, want) {
		t.Fatalf("the pair reads %q, want %q", got, want)
	}
	for name, want := range map[string]string{"only/old.txt": "the only copy", "both.txt": "from the app"} {
		if got := readOn(t, remote, name); got != want {
			t.Errorf("%s = %q, want %q", name, got, want)
		}
	}
	now := map[string]bool{}
	for _, name := range filesBelow(t, dst) {
		now[name] = true
	}
	for _, name := range oldSet {
		if !now[name] {
			t.Errorf("a file of the two old sets is gone: %s", name)
		}
	}
	if _, ok := v.Setting("folder_sync_crypt_key::pair-two"); !ok {
		t.Error("the old key left the vault")
	}

	// Handled once: a file removed later does not come back from the old set.
	removeOn(t, remote, "only/old.txt")
	mustRun(t, r, "pair-two", Options{})
	if got, want := without(filesOn(t, remote), "many/"), []string{"both.txt", "new.txt"}; !reflect.DeepEqual(got, want) {
		t.Fatalf("after a second run the pair reads %q, want %q", got, want)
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

// uploadWithOldKey uploads files the way the background runner once did: with
// a key kept only in the vault.
func uploadWithOldKey(t *testing.T, v *vault.Vault, pairID, base string, files map[string]string) {
	t.Helper()
	key := vault.GenerateBackupKey()
	if err := v.SetSetting("folder_sync_crypt_key::"+pairID, key); err != nil {
		t.Fatal(err)
	}
	// That runner handed the key to rclone as if it were hidden already.
	if err := session.RegisterRemote("old_key_"+pairID, map[string]string{
		"type": "crypt", "remote": base, "password": key,
		"filename_encryption": "standard", "directory_name_encryption": "true",
		"filename_encoding": "base64", "suffix": "none",
	}); err != nil {
		t.Fatal(err)
	}
	uploadFiles(t, "old_key_"+pairID, "conn_"+map[string]string{"pair-old": "old", "pair-two": "two"}[pairID], files)
}

// without drops the names below prefix.
func without(names []string, prefix string) []string {
	return slices.DeleteFunc(names, func(n string) bool { return strings.HasPrefix(n, prefix) })
}
