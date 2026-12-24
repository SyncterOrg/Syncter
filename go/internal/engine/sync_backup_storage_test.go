//go:build !js

package engine

import (
	"context"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

var syncModes = []string{syncModeCopy, syncModeMirror, syncModeMove, syncModeTwoWay}

// davStorage is a WebDAV storage named remote with its files in root. It writes
// down every request; answer may take one over.
type davStorage struct {
	root   string
	mu     sync.Mutex
	asked  []string
	answer func(w http.ResponseWriter, r *http.Request) bool
}

func newDavStorage(t *testing.T, remote string) *davStorage {
	t.Helper()
	d := &davStorage{root: t.TempDir()}
	files := &webdav.Handler{FileSystem: webdav.Dir(d.root), LockSystem: webdav.NewMemLS()}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		d.mu.Lock()
		d.asked = append(d.asked, r.Method+" "+r.URL.Path)
		answer := d.answer
		d.mu.Unlock()
		if answer == nil || !answer(w, r) {
			files.ServeHTTP(w, r)
		}
	}))
	t.Cleanup(srv.Close)
	registerTestRemote(t, remote, map[string]string{"type": "webdav", "url": srv.URL, "vendor": "other"})
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	return d
}

// wrapInPairCrypt registers the encryption of a pair around folder.
func wrapInPairCrypt(t *testing.T, folder string) string {
	t.Helper()
	const remote = "syncter_guarded_0_crypt"
	registerTestRemote(t, remote, map[string]string{
		"type": "crypt", "remote": folder, "password": "some password value",
		"filename_encryption": "standard", "directory_name_encryption": "true",
		"filename_encoding": "base64", "suffix": "none",
	})
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	return remote
}

// writeBackup makes the files of a small backup in dir.
func writeBackup(t *testing.T, dir string) {
	t.Helper()
	writeSyncFiles(t, dir, "config", "keys/"+strings.Repeat("a1", 32), "data/00/"+strings.Repeat("b2", 32))
}

func runGuarded(t *testing.T, mode string, source, destination syncEndpoint) error {
	t.Helper()
	req := &syncStartRequest{
		RunID: "guarded", Mode: mode, StateDir: t.TempDir(), Workdir: t.TempDir(),
		Sources: []syncEndpoint{source}, Destinations: []syncEndpoint{destination},
	}
	if mode == syncModeTwoWay {
		req.Resync, req.ResyncMode = true, "newer"
	}
	return (&rcloneSyncRunner{}).Run(context.Background(), req, syncTestReporter{})
}

// wantBackupKept runs the pair and expects the refusal and no change in roots.
func wantBackupKept(t *testing.T, mode string, source, destination syncEndpoint, roots ...string) {
	t.Helper()
	files := func() (all []string) {
		for _, root := range roots {
			all = append(all, dirEntries(t, root)...)
		}
		return all
	}
	before := files()
	err := runGuarded(t, mode, source, destination)
	if syncErrorCode(err) != syncCodeBackupStorage {
		t.Errorf("%s: %v, want %s", mode, err, syncCodeBackupStorage)
	}
	if after := files(); !slices.Equal(before, after) {
		t.Errorf("%s changed the files: %v, want %v", mode, after, before)
	}
}

// Nobody on this device knows the backup: its files on the storage are enough.
func TestSyncRefusesAnUnknownBackup(t *testing.T) {
	const remote = "guard-unknown"
	dav := newDavStorage(t, remote)
	writeBackup(t, filepath.Join(dav.root, "backups", "repo"))
	left := t.TempDir()
	writeSyncFiles(t, left, "a.txt")
	for _, mode := range syncModes {
		for _, folder := range []string{"backups/repo", "/backups/repo/", "backups/repo/data"} {
			wantBackupKept(t, mode, syncEndpoint{Path: left}, syncEndpoint{Remote: remote, Path: folder}, left, dav.root)
			crypt := syncEndpoint{Remote: wrapInPairCrypt(t, remote+":"+folder)}
			wantBackupKept(t, mode, syncEndpoint{Path: left}, crypt, left, dav.root)
		}
	}
	// The rules of the pair do not hide the backup, and the folder that the run
	// makes for the source counts.
	named := filepath.Join(t.TempDir(), "repo")
	writeSyncFiles(t, named, "a.txt")
	for folder, include := range map[string]bool{"backups/repo": false, "backups": true} {
		req := &syncStartRequest{
			RunID: "guarded", Mode: syncModeMirror, StateDir: t.TempDir(), Filters: []string{"+ *.txt", "- *"},
			Sources: []syncEndpoint{{Path: named}}, Destinations: []syncEndpoint{{Remote: remote, Path: folder}},
			IncludeSourceFolder: include,
		}
		if err := runSync(t, req); syncErrorCode(err) != syncCodeBackupStorage {
			t.Errorf("into %s: %v, want %s", folder, err, syncCodeBackupStorage)
		}
	}
	// The folder above it holds the backup, which a listing shows.
	for _, mode := range []string{syncModeMirror, syncModeMove, syncModeTwoWay} {
		wantBackupKept(t, mode, syncEndpoint{Path: left}, syncEndpoint{Remote: remote, Path: "backups"}, left, dav.root)
	}
	// A move takes the files out of the source, and a two-way sync deletes there.
	right := t.TempDir()
	for _, mode := range []string{syncModeMove, syncModeTwoWay} {
		for _, folder := range []string{"backups", "backups/repo", "backups/repo/data"} {
			wantBackupKept(t, mode, syncEndpoint{Remote: remote, Path: folder}, syncEndpoint{Path: right}, right, dav.root)
		}
	}
}

// A saved backup is known without its files, at any depth and in both spellings
// of its path.
func TestSyncRefusesASavedBackup(t *testing.T) {
	const remote = "guard-saved"
	dav := newDavStorage(t, remote)
	st, err := store.Open(keyTestAppDB(t))
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := st.UpsertRepository(store.Repository{
		ID: "repo-1", Name: "Laptop", Path: "/srv/backups/repo", Type: "webdav", RemoteName: remote,
	}); err != nil {
		t.Fatal(err)
	}
	left := t.TempDir()
	writeSyncFiles(t, left, "a.txt")
	for _, mode := range syncModes {
		for _, folder := range []string{"", "/", "srv", "/srv/backups", "srv/backups/repo", "srv/backups/repo/a/b/c"} {
			wantBackupKept(t, mode, syncEndpoint{Path: left}, syncEndpoint{Remote: remote, Path: folder}, left, dav.root)
			crypt := syncEndpoint{Remote: wrapInPairCrypt(t, remote+":"+folder)}
			wantBackupKept(t, mode, syncEndpoint{Path: left}, crypt, left, dav.root)
		}
	}
	drive := t.TempDir()
	if err := st.UpsertRepository(store.Repository{ID: "repo-2", Name: "Drive", Path: filepath.Join(drive, "x", "repo"), Type: "local"}); err != nil {
		t.Fatal(err)
	}
	for _, folder := range []string{"x", "x/repo", "x/repo/data"} {
		wantBackupKept(t, syncModeMirror, syncEndpoint{Path: left}, syncEndpoint{Path: filepath.Join(drive, folder)}, left, drive)
	}
	for _, mode := range syncModes {
		if err := runGuarded(t, mode, syncEndpoint{Path: left}, syncEndpoint{Remote: remote, Path: "srv/" + mode}); err != nil {
			t.Errorf("%s beside the backup: %v", mode, err)
		}
		writeSyncFiles(t, left, "a.txt")
	}
}

// A backup of another device is known from its settings in the key store.
func TestSyncRefusesABackupOfAnotherDevice(t *testing.T) {
	const remote = "guard-other-device"
	dav := newDavStorage(t, remote)
	keyTestAppDB(t)
	VaultCreateLocal(`{"vaultPath":"` + filepath.ToSlash(filepath.Join(t.TempDir(), "vault.json")) + `","vaultKeyB64":"` + keyTestKey() + `"}`)
	if err := keyStore().PutSettings("repo-2", keystore.BackupSettings{
		Name: "Desktop", OwnerDeviceID: "other-device", Connection: locations.ConnectionToken(remote), Path: "deep/er/repo", StorageType: "webdav",
	}); err != nil {
		t.Fatal(err)
	}
	left := t.TempDir()
	writeSyncFiles(t, left, "a.txt")
	for _, folder := range []string{"deep", "deep/er/repo/a/b/c"} {
		wantBackupKept(t, syncModeMirror, syncEndpoint{Path: left}, syncEndpoint{Remote: remote, Path: folder}, left, dav.root)
	}
}

// An encrypted sync above a backup that nobody here knows does not see it and
// leaves it whole.
func TestEncryptedSyncLeavesAnUnknownBackupBelow(t *testing.T) {
	const remote = "guard-below"
	dav := newDavStorage(t, remote)
	backup := filepath.Join(dav.root, "all", "repo")
	writeBackup(t, backup)
	before := dirEntries(t, backup)
	left := t.TempDir()
	to := syncEndpoint{Remote: wrapInPairCrypt(t, remote+":all")}
	for _, mode := range syncModes {
		writeSyncFiles(t, left, mode+".txt")
		if err := runGuarded(t, mode, syncEndpoint{Path: left}, to); err != nil {
			t.Fatalf("%s: %v", mode, err)
		}
		if after := dirEntries(t, backup); !slices.Equal(before, after) {
			t.Fatalf("%s changed the backup: %v", mode, after)
		}
	}
}

// The check costs two requests, and a storage that does not answer stops the
// run before anything is written.
func TestSyncAsksTheStorageBeforeItWrites(t *testing.T) {
	const remote = "guard-asks"
	dav := newDavStorage(t, remote)
	writeSyncFiles(t, dav.root, "a/b/c/old.txt")
	left := t.TempDir()
	writeSyncFiles(t, left, "a.txt")
	to := syncEndpoint{Remote: remote, Path: "a/b/c"}
	req := &syncStartRequest{Mode: syncModeMirror, Sources: []syncEndpoint{{Path: left}}, Destinations: []syncEndpoint{to}}
	if err := guardBackupStorage(context.Background(), req); err != nil {
		t.Fatal(err)
	}
	if want := []string{"PROPFIND /a/b/c/config", "PROPFIND /a/b/config"}; !slices.Equal(dav.asked, want) {
		t.Errorf("asked %q, want %q", dav.asked, want)
	}

	dav.asked = nil
	dav.answer = func(w http.ResponseWriter, r *http.Request) bool {
		if !strings.HasSuffix(r.URL.Path, "/config") {
			return false
		}
		http.Error(w, "out of order", http.StatusBadRequest)
		return true
	}
	for _, mode := range syncModes {
		if err := runGuarded(t, mode, syncEndpoint{Path: left}, to); syncErrorCode(err) != syncCodeDestinationListError {
			t.Errorf("%s: %v, want %s", mode, err, syncCodeDestinationListError)
		}
	}
	if got := dirEntries(t, dav.root); !slices.Equal(got, []string{"a/b/c/old.txt"}) {
		t.Errorf("the storage holds %v", got)
	}
}

// A mirror of a folder with a backup in it makes a copy of the backup, and the
// next run may change that copy.
func TestSyncUpdatesTheCopyOfABackup(t *testing.T) {
	const remote = "guard-copy"
	dav := newDavStorage(t, remote)
	left := t.TempDir()
	writeSyncFiles(t, left, "a.txt")
	writeBackup(t, filepath.Join(left, "repo"))
	for _, to := range []syncEndpoint{{Remote: remote, Path: "plain"}, {Remote: wrapInPairCrypt(t, remote+":hidden")}} {
		for range 2 {
			if err := runGuarded(t, syncModeMirror, syncEndpoint{Path: left}, to); err != nil {
				t.Fatal(err)
			}
		}
	}
	if got := dirEntries(t, filepath.Join(dav.root, "plain")); len(got) != 4 {
		t.Errorf("the copy holds %v", got)
	}

	// A kept folder is a copy as well, also when it is a backup itself.
	t.Setenv("HOME", t.TempDir())
	t.Setenv("USERPROFILE", os.Getenv("HOME"))
	t.Setenv("XDG_CACHE_HOME", t.TempDir())
	kept := filepath.Join(pinRoot(), "p1")
	for range 2 {
		if err := runGuarded(t, syncModeMirror, syncEndpoint{Path: filepath.Join(left, "repo")}, syncEndpoint{Path: kept}); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.RemoveAll(filepath.Join(left, "repo")); err != nil {
		t.Fatal(err)
	}
	keptAll := filepath.Join(pinRoot(), "p2")
	writeBackup(t, filepath.Join(keptAll, "repo"))
	if err := runGuarded(t, syncModeMirror, syncEndpoint{Path: left}, syncEndpoint{Path: keptAll}); err != nil {
		t.Fatal(err)
	}
}
