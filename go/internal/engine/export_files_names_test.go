//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/operations"
)

// Two folders go to one backup, one after the other. A file is marked as gone
// only when the newest backup of its own folder does not have it.
func TestDeletedMarkComparesTheSameFolders(t *testing.T) {
	filesEnv(t)
	root := b7Repo(t)
	docs, photos := filepath.Join(t.TempDir(), "docs"), filepath.Join(t.TempDir(), "photos")
	writeLocal(t, filepath.Join(docs, "stays.txt"), "a")
	writeLocal(t, filepath.Join(docs, "goes.txt"), "a")
	writeLocal(t, filepath.Join(photos, "p.jpg"), "p")
	b7Backup(t, docs)
	first := b7Snapshots(t, root)[0].id.String()
	b7Backup(t, photos)
	marked := func() []string {
		var out []string
		for _, it := range b7Items(t, b7SnapLocation(root, first, b7SnapPath(docs, "")), true) {
			if it.DeletedSince {
				out = append(out, it.Name)
			}
		}
		return out
	}
	if got := marked(); len(got) != 0 {
		t.Errorf("a backup of another folder marked %v as deleted", got)
	}
	if err := os.Remove(filepath.Join(docs, "goes.txt")); err != nil {
		t.Fatal(err)
	}
	b7Backup(t, docs)
	b7Backup(t, photos)
	if got := marked(); len(got) != 1 || got[0] != "goes.txt" {
		t.Errorf("marked = %v, want goes.txt", got)
	}
}

// Two searches run at once: the progress is of the one that started last.
func TestVersionsProgressIsOfTheNewestSearch(t *testing.T) {
	running := func() string {
		var out struct {
			Active  bool   `json:"active"`
			Request string `json:"request_id"`
			Total   int    `json:"total"`
		}
		if err := json.Unmarshal(decodeLocations(t, FilesVersionsProgress()).Data, &out); err != nil {
			t.Fatal(err)
		}
		return fmt.Sprint(out.Active, out.Request, out.Total)
	}
	if got := running(); got != "false0" {
		t.Errorf("no search: %s", got)
	}
	versionScans.running = []*versionScan{{request: "old", want: 9}, {request: "new", want: 4}}
	t.Cleanup(func() { versionScans.running = nil })
	if got := running(); got != "truenew4" {
		t.Errorf("two searches: %s", got)
	}
}

// Names of the person's files leave this device with the backup, and all of
// them at sign-out. Items kept on this device stay.
func TestForgetRemovesRememberedNames(t *testing.T) {
	filesEnv(t)
	root := b7Repo(t)
	place := "snap:" + locations.RepositoryToken("local", root)
	src := filepath.Join(t.TempDir(), "docs")
	writeLocal(t, filepath.Join(src, "secret-name.txt"), "1")
	remember := func() {
		t.Helper()
		b7Backup(t, src)
		snap := b7Snapshots(t, root)[0].id.String()
		b7Items(t, b7SnapLocation(root, snap, b7SnapPath(src, "")), true)
		if env := decodeLocations(t, FilesVersions(filesJSON(t, map[string]any{"id": b7SnapLocation(root, snap, b7SnapPath(src, "secret-name.txt"))}))); !env.Success {
			t.Fatal(env.Error)
		}
		if env := indexCall(t, FilesIndexOn, place); !env.Success {
			t.Fatal(env.Error)
		}
	}
	found := func() (files []string) {
		for _, dir := range []string{"backup-trees", "versions", "files", "pins"} {
			_ = filepath.WalkDir(filepath.Join(appdirs.CacheDir(), dir), func(p string, e os.DirEntry, err error) error {
				if err == nil && !e.IsDir() {
					files = append(files, dir)
				}
				return nil
			})
		}
		return files
	}
	remember()
	if got := strings.Join(found(), " "); !strings.Contains(got, "backup-trees") || !strings.Contains(got, "versions") {
		t.Fatalf("nothing was remembered: %q", got)
	}
	if env := decodeLocations(t, FilesForget(filesJSON(t, map[string]any{"place": place}))); !env.Success {
		t.Fatal(env.Error)
	}
	if got := found(); len(got) != 0 || len(indexedPlaces(t)) != 0 {
		t.Errorf("after forgetting the backup: %v, index %v", got, indexedPlaces(t))
	}

	remember()
	writeLocal(t, filepath.Join(appdirs.CacheDir(), "files", "k", "opened.txt"), "x")
	writeLocal(t, filepath.Join(pinRoot(), "p1", "kept.txt"), "x")
	t.Setenv("TMPDIR", t.TempDir())
	shared := t.TempDir()
	oldRoot := decryptedRoot
	decryptedRoot = func() string { return shared }
	t.Cleanup(func() { decryptedRoot = oldRoot })
	writeLocal(t, filepath.Join(shared, "a", "shared.txt"), "x")
	writeLocal(t, filepath.Join(decryptedFallback(), "a", "shared.txt"), "x")
	if env := decodeLocations(t, FilesForget(`{"all":true}`)); !env.Success {
		t.Fatal(env.Error)
	}
	if got := strings.Join(found(), " "); got != "pins" || len(indexedPlaces(t)) != 0 {
		t.Errorf("after sign-out: %q, index %v", got, indexedPlaces(t))
	}
	for _, dir := range []string{shared, decryptedFallback()} {
		if _, err := os.Stat(dir); !os.IsNotExist(err) {
			t.Errorf("opened files after sign-out: %v, want them gone", err)
		}
	}
	for _, in := range []string{`{}`, `{"place":"local:home"}`, `{"place":"snap:aa","all":true}`} {
		if env := decodeLocations(t, FilesForget(in)); env.Code != "INVALID_INPUT" {
			t.Errorf("%s: %q, want INVALID_INPUT", in, env.Code)
		}
	}
}

// An object storage lists the time of the upload. A file in sync has the time of
// the person's file in its metadata, which costs one request; it is asked for
// once, and only for files that can be in sync.
func TestPairStatusReadsExactTimesOnlyWhereNeeded(t *testing.T) {
	t.Run("plain", func(t *testing.T) { testPairExactTimes(t, false) })
	t.Run("encrypted", func(t *testing.T) { testPairExactTimes(t, true) })
}

func testPairExactTimes(t *testing.T, encrypted bool) {
	filesEnv(t)
	header := 0 // what encryption adds to a small file
	if encrypted {
		header = 48
	}
	changed := time.Date(2026, 5, 1, 10, 0, 0, 0, time.UTC)
	const uploaded = "2026-06-01T12:00:00.000Z"
	var headsMu sync.Mutex // several files are asked at the same time
	heads := map[string]int{}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		key := strings.TrimPrefix(r.URL.Path, "/bkt/")
		switch {
		case r.Method == http.MethodHead && strings.HasSuffix(key, ".txt"):
			headsMu.Lock()
			heads[key]++
			headsMu.Unlock()
			mtime := changed
			if key == "edited.txt" {
				mtime = changed.Add(time.Hour)
			}
			w.Header().Set("X-Amz-Meta-Mtime", fmt.Sprint(mtime.Unix()))
			w.Header().Set("Content-Length", fmt.Sprint(4+header))
			w.Header().Set("Last-Modified", "Mon, 01 Jun 2026 12:00:00 GMT")
		case r.Method == http.MethodGet:
			var b strings.Builder
			for name, size := range map[string]int{"same.txt": 4, "edited.txt": 4, "longer.txt": 9} {
				fmt.Fprintf(&b, `<Contents><Key>%s</Key><LastModified>%s</LastModified><ETag>"x"</ETag><Size>%d</Size></Contents>`, name, uploaded, size+header)
			}
			fmt.Fprintf(w, `<ListBucketResult><Name>bkt</Name><IsTruncated>false</IsTruncated>%s</ListBucketResult>`, b.String())
		default:
			w.WriteHeader(http.StatusNotFound)
		}
	}))
	t.Cleanup(srv.Close)
	remote := "syncter-pair-times-" + fmt.Sprint(encrypted)
	for k, v := range map[string]string{
		"type": "s3", "provider": "Other", "endpoint": srv.URL, "access_key_id": "a", "secret_access_key": "b",
		"region": "us-east-1", "force_path_style": "true", "no_check_bucket": "true",
	} {
		fsconfig.FileSetValue(remote, k, v)
	}
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(remote) })
	mode, crypt := "none", ""
	if encrypted {
		mode, crypt = "required", registerPairCrypt(t, "pairtimes", remote+":bkt", "off")
	}

	local := t.TempDir()
	for _, name := range []string{"same.txt", "edited.txt", "longer.txt"} {
		writeLocal(t, filepath.Join(local, name), "text")
		if err := os.Chtimes(filepath.Join(local, name), changed, changed); err != nil {
			t.Fatal(err)
		}
	}
	src, _ := json.Marshal([]drive.PairEndpoint{{Kind: "local", LocalPath: local}})
	dst, _ := json.Marshal([]drive.PairEndpoint{{Kind: "remote", RemoteName: remote, Path: "bkt"}})
	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	if err := st.SaveSyncPair(store.SyncPair{ID: "pairtimes", Name: "p", Mode: "mirror", Enabled: true, Sources: src, Destinations: dst, EncryptionMode: mode, UpdatedAt: 1}); err != nil {
		t.Fatal(err)
	}
	st.Close()

	for range 2 {
		got := map[string]string{}
		for _, it := range b7Items(t, "pair:pairtimes/a", true) {
			got[it.Name] = it.Status
		}
		if got["same.txt"] != "synced" || got["edited.txt"] != "pending" || got["longer.txt"] != "pending" {
			t.Fatalf("status = %v", got)
		}
	}
	headsMu.Lock()
	asked := maps.Clone(heads)
	headsMu.Unlock()
	if asked["same.txt"] != 1 || asked["edited.txt"] != 1 || asked["longer.txt"] != 0 {
		t.Errorf("requests per file = %v, want one for each file of the same size", asked)
	}
	if !encrypted {
		return
	}
	// A run that opens the encrypted side after the listing reads the files' own times.
	rfs, err := rclone.NewRcloneFS(context.Background(), crypt, "")
	if err != nil {
		t.Fatal(err)
	}
	o, err := rfs.Fs.NewObject(rfs.Context(), "same.txt")
	if err != nil {
		t.Fatal(err)
	}
	if got := o.ModTime(rfs.Context()); !got.Equal(changed) {
		t.Errorf("a run sees the time %v, want the file's own %v", got.UTC(), changed)
	}
}

// registerPairCrypt registers what a sync run registers for the first
// destination of an encrypted pair.
func registerPairCrypt(t *testing.T, pairID, spec, names string) string {
	t.Helper()
	VaultCreateLocal(filesJSON(t, map[string]any{"vaultPath": filepath.Join(t.TempDir(), "vault.json"), "vaultKeyB64": keyTestKey()}))
	name := "syncter_" + pairRemoteID(pairID) + "_0_crypt"
	if err := keyStore().PutLogin(locations.ConnectionToken(name), map[string]string{
		"type": "crypt", "remote": spec, "password": "key", "filename_encryption": names,
		"directory_name_encryption": fmt.Sprint(names != "off"), "filename_encoding": "base64", "suffix": "none",
		keystore.LoginRemoteName: name,
	}); err != nil {
		t.Fatal(err)
	}
	remote, folder, _ := strings.Cut(spec, ":")
	got, err := PairCryptRemote(nil, pairID, 0, remote, folder, false)
	if err != nil || got != name {
		t.Fatalf("encryption remote = %q, %v", got, err)
	}
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(name) })
	return name
}

// The destination of a pair opens as a run fills it: decrypted, and in the
// folder of its source when the pair keeps that level.
func TestPairDestinationOpensWhereTheRunPutsTheFiles(t *testing.T) {
	filesEnv(t)
	home := t.TempDir()
	src, dst := filepath.Join(home, "Photos"), filepath.Join(home, "store")
	writeLocal(t, filepath.Join(src, "a.txt"), "hello")
	if err := os.MkdirAll(dst, 0o755); err != nil {
		t.Fatal(err)
	}
	const base = "syncter-pair-enc"
	fsconfig.FileSetValue(base, "type", "local")
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(base) })
	sources, _ := json.Marshal([]drive.PairEndpoint{{Kind: "local", LocalPath: src}})
	dests, _ := json.Marshal([]drive.PairEndpoint{{Kind: "remote", RemoteName: base, Path: dst}})
	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	pair := store.SyncPair{ID: "pair-enc", Name: "p", Mode: "mirror", Enabled: true, Sources: sources, Destinations: dests,
		EncryptionMode: "required", IncludeSourceFolder: true}
	if err := st.SaveSyncPair(pair); err != nil {
		t.Fatal(err)
	}

	// Without the key the side is reported closed, and not shown as scrambled names.
	if env := decodeLocations(t, LocationsListStart(`{"id":"pair:pair-enc/a","refresh":true}`)); env.Code != "VAULT_LOCKED" {
		t.Fatalf("locked side: code = %q", env.Code)
	}

	crypt := registerPairCrypt(t, "pair-enc", base+":"+dst, "standard")
	rfs, err := rclone.NewRcloneFS(context.Background(), crypt, "Photos")
	if err != nil {
		t.Fatal(err)
	}
	info, _ := os.Stat(filepath.Join(src, "a.txt"))
	if _, err := operations.Rcat(rfs.Context(), rfs.Fs, "a.txt", io.NopCloser(strings.NewReader("hello")), info.ModTime(), nil); err != nil {
		t.Fatal(err)
	}
	items := b7Items(t, "pair:pair-enc/a", true)
	if len(items) != 1 || items[0].Name != "a.txt" || items[0].Status != "synced" {
		t.Fatalf("pair view = %+v", items)
	}
	side := locations.ID{Kind: locations.KindPair, Head: "pair-enc", Side: "b"}.Format()
	r, err := driveFiles{}.Open(context.Background(), side+"/Photos/a.txt", 0)
	if err != nil {
		t.Fatalf("the drive opens the encrypted side: %v", err)
	}
	defer r.Close()
	if body, _ := io.ReadAll(r); string(body) != "hello" {
		t.Errorf("content = %q", body)
	}

	// An action on a row of the pair view goes the same way. The encrypted side
	// can be read only.
	if env := decodeLocations(t, LocationsLocalCopy(`{"id":"pair:pair-enc/b/a.txt"}`)); !env.Success {
		t.Errorf("open from the encrypted side: %s (%s)", env.Error, env.Code)
	}
	if env := decodeLocations(t, FilesRename(`{"id":"pair:pair-enc/b/a.txt","name":"b.txt"}`)); env.Code != "CAPABILITY_DENIED" {
		t.Errorf("rename on the encrypted side: code = %q", env.Code)
	}
	if env := decodeLocations(t, FilesRename(`{"id":"pair:pair-enc/a/a.txt","name":"b.txt"}`)); !env.Success {
		t.Errorf("rename on the local side: %s (%s)", env.Error, env.Code)
	}
	if _, err := os.Stat(filepath.Join(src, "b.txt")); err != nil {
		t.Errorf("source not renamed: %v", err)
	}

	for _, it := range listedPlaces(t) {
		if it == locations.ConnectionToken(crypt) {
			t.Error("the encryption remote of a pair is listed as a connection")
		}
	}
}

// listedPlaces returns the heads of the connections that LocationsList gives.
func listedPlaces(t *testing.T) []string {
	t.Helper()
	var out struct {
		Locations []struct{ ID string } `json:"locations"`
	}
	if err := json.Unmarshal(decodeLocations(t, LocationsList()).Data, &out); err != nil {
		t.Fatal(err)
	}
	var heads []string
	for _, l := range out.Locations {
		if id, err := locations.Parse(l.ID); err == nil {
			heads = append(heads, id.Head)
		}
	}
	return heads
}

// A folder that is opened again after a change shows the change, also without
// asking for a refresh.
func TestChangesDropTheStoredListing(t *testing.T) {
	home, _ := filesEnv(t)
	writeLocal(t, filepath.Join(home, "work", "sub", "a.txt"), "a")
	writeLocal(t, filepath.Join(home, "from", "b.txt"), "b")
	names := func(id string) string {
		var out []string
		for _, it := range b7Items(t, id, false) {
			out = append(out, it.Name)
		}
		return strings.Join(out, " ")
	}
	call := func(env locationsEnvelope) {
		t.Helper()
		if !env.Success {
			t.Fatalf("%s (%s)", env.Error, env.Code)
		}
	}
	const work = "local:home/work"
	names(work)
	names(work + "/sub")
	call(decodeLocations(t, FilesNewFolder(filesJSON(t, map[string]any{"parent": work, "name": "new"}))))
	if got := names(work); got != "new sub" {
		t.Errorf("after New folder: %q", got)
	}
	call(decodeLocations(t, FilesRename(filesJSON(t, map[string]any{"id": work + "/sub", "name": "old"}))))
	call(decodeLocations(t, FilesNewFolder(filesJSON(t, map[string]any{"parent": work, "name": "sub"}))))
	if got := names(work + "/sub"); got != "" {
		t.Errorf("a new folder shows the items of the one that had its name: %q", got)
	}

	names("local:home/from")
	names(work)
	startQueue(t)
	call(decodeLocations(t, TransfersAdd(filesJSON(t, map[string]any{"kind": "move", "source": "local:home/from/b.txt", "dest": work}))))
	waitQueueDone(t, 1)
	if got := names(work); got != "b.txt new old sub" {
		t.Errorf("after a move into it: %q", got)
	}
	if got := names("local:home/from"); got != "" {
		t.Errorf("after a move out of it: %q", got)
	}
}

// A version that cannot be read is left out, and the answer says how many are.
func TestUnreadableVersionsAreCounted(t *testing.T) {
	filesEnv(t)
	root := b7Repo(t)
	docs := filepath.Join(t.TempDir(), "docs")
	writeLocal(t, filepath.Join(docs, "a.txt"), "one")
	b7Backup(t, docs)
	writeLocal(t, filepath.Join(docs, "a.txt"), "second")
	b7Backup(t, docs)
	snaps := b7Snapshots(t, root)
	damaged := filepath.Join(root, "snapshots", snaps[1].id.String())
	if err := os.Chmod(damaged, 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(damaged, []byte("damaged"), 0o600); err != nil {
		t.Fatal(err)
	}
	item := b7SnapLocation(root, snaps[0].id.String(), b7SnapPath(docs, "a.txt"))
	env := decodeLocations(t, FilesVersions(filesJSON(t, map[string]any{"id": item, "request_id": "u"})))
	var out struct {
		Versions   []locations.Version `json:"versions"`
		Unreadable int                 `json:"unreadable_count"`
	}
	if err := json.Unmarshal(env.Data, &out); err != nil {
		t.Fatalf("%s (%s): %v", env.Error, env.Code, err)
	}
	if len(out.Versions) != 1 || out.Unreadable != 1 {
		t.Errorf("versions = %+v, unreadable = %d", out.Versions, out.Unreadable)
	}
	listed, unreadable, err := driveSnapshotList(context.Background(), store.Repository{Path: root, Type: "local"}, "pw")
	if err != nil || len(listed) != 1 || unreadable != 1 {
		t.Errorf("drive: %d versions, %d unreadable, %v", len(listed), unreadable, err)
	}
}

// Sharing by a public link uploads the file first. A backup repository takes
// no such file.
func TestPublicLinkDoesNotWriteIntoABackup(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("the test uses a folder as its storage, and a storage has no drive letter")
	}
	home, _ := filesEnv(t)
	root := b7Repo(t)
	const remote = "syncter-link"
	fsconfig.FileSetValue(remote, "type", "local")
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(remote) })
	file := filepath.Join(home, "a.txt")
	writeLocal(t, file, "a")
	env := decodeLocations(t, RclonePublicShareLink(filesJSON(t, map[string]any{
		"remote": remote, "path": filepath.ToSlash(filepath.Join(root, "data", "a.txt")), "local_path": file})))
	if env.Code != "REPOSITORY_WRITE_BLOCKED" {
		t.Errorf("code = %q (%s)", env.Code, env.Error)
	}
	if _, err := os.Stat(filepath.Join(root, "data", "a.txt")); !os.IsNotExist(err) {
		t.Errorf("the file is in the repository: %v", err)
	}
}
