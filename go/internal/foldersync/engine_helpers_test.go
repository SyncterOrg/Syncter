package foldersync

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/obscure"
	"github.com/rclone/rclone/fs/object"
	"github.com/rclone/rclone/fs/walk"
)

// Helpers for tests that run pairs through the real engine: a vault of their
// own, plain folders as storage, and a look at what is there afterwards.

// sandboxDirs keeps every file the engine makes inside the test's folder.
func sandboxDirs(t *testing.T) {
	t.Helper()
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("XDG_CACHE_HOME", filepath.Join(home, "cache"))
	t.Setenv("LocalAppData", filepath.Join(home, "cache"))
	t.Setenv("SYNCTER_DATA_DIR", filepath.Join(home, "data"))
	if err := os.MkdirAll(filepath.Join(home, "data"), 0o700); err != nil {
		t.Fatal(err)
	}
}

// openTestVault opens a new vault and makes it the engine's key vault, as the
// first background job of a process without the app does. The engine is without
// an open vault again when the test ends.
func openTestVault(t *testing.T) *vault.Vault {
	t.Helper()
	sandboxDirs(t)
	path := filepath.Join(t.TempDir(), "vault.json")
	v, err := vault.CreateWithKey(path, bytes.Repeat([]byte{7}, 32), bytes.Repeat([]byte{8}, 32))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(v.Lock)
	_, _ = engine.BackupKey(v, "none")
	return v
}

// storeLogin keeps a storage login as the app does when a person enters it.
func storeLogin(t *testing.T, remote string, cfg map[string]string) string {
	t.Helper()
	raw, err := session.ParseEnvelope(engine.KeyStoreRegisterLogin(session.MustJSON(map[string]any{
		"remoteName": remote, "config": cfg,
	})))
	if err != nil {
		t.Fatal(err)
	}
	var out struct{ Token string }
	if err := json.Unmarshal(raw, &out); err != nil {
		t.Fatal(err)
	}
	return out.Token
}

// forgetRemote drops a remote from rclone, as a restart does.
func forgetRemote(name string) { fsconfig.LoadedData().DeleteSection(name) }

// cryptPassword is the key an encryption remote works with.
func cryptPassword(t *testing.T, remote string) string {
	t.Helper()
	plain, err := obscure.Reveal(fsconfig.GetValue(remote, "password"))
	if err != nil {
		t.Fatal(err)
	}
	return plain
}

func writeFile(t *testing.T, path, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
}

// filesBelow lists the files below a local folder, relative to it.
func filesBelow(t *testing.T, root string) []string {
	t.Helper()
	out := []string{}
	_ = filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err == nil && !d.IsDir() {
			rel, _ := filepath.Rel(root, p)
			out = append(out, filepath.ToSlash(rel))
		}
		return nil
	})
	sort.Strings(out)
	return out
}

// filesOn lists the files below a remote path, by the names its key gives them.
func filesOn(t *testing.T, remotePath string) []string {
	t.Helper()
	f, err := fs.NewFs(context.Background(), remotePath)
	if err != nil {
		t.Fatal(err)
	}
	out := []string{}
	_ = walk.ListR(context.Background(), f, "", true, -1, walk.ListObjects, func(entries fs.DirEntries) error {
		for _, e := range entries {
			out = append(out, e.Remote())
		}
		return nil
	})
	sort.Strings(out)
	return out
}

// folderPair is an encrypted pair from a local folder to dst on connection conn.
func folderPair(src, conn, dst string, cols map[string]any) map[string]any {
	enc := func(v any) string { b, _ := json.Marshal(v); return string(b) }
	out := map[string]any{
		"sources_json":          enc([]map[string]string{{"kind": "local", "localPath": src, "path": src}}),
		"destinations_json":     enc([]map[string]string{{"kind": "remote", "connectionId": conn, "path": dst}}),
		"encryption_mode":       "required",
		"mode":                  "mirror",
		"include_source_folder": 0,
	}
	for k, v := range cols {
		out[k] = v
	}
	return out
}

// engineRunner runs pairs through the real engine.
func engineRunner(t *testing.T, st *store.Store, v *vault.Vault) *Runner {
	t.Helper()
	return &Runner{Store: st, Vault: v, WorkDir: t.TempDir(), PollInterval: 20 * time.Millisecond}
}

func mustRun(t *testing.T, r *Runner, pairID string, opts Options) store.SyncRun {
	t.Helper()
	run, err := r.Run(context.Background(), pairID, opts)
	if err != nil {
		t.Fatalf("run %s: %v", pairID, err)
	}
	if run.Status != "success" {
		t.Fatalf("run %s: %s: %s", pairID, run.Status, run.ErrorMessage)
	}
	return run
}

// uploadTime is the modification time of everything uploadFiles writes.
var uploadTime = time.Now().Add(-time.Hour).Truncate(time.Second)

// uploadFiles writes files to an encryption remote over the local connection base.
func uploadFiles(t *testing.T, remote, base string, files map[string]string) {
	t.Helper()
	if err := session.RegisterRemote(base, map[string]string{"type": "local"}); err != nil {
		t.Fatal(err)
	}
	f, err := fs.NewFs(t.Context(), remote+":")
	if err != nil {
		t.Fatal(err)
	}
	for name, body := range files {
		info := object.NewStaticObjectInfo(name, uploadTime, int64(len(body)), true, nil, nil)
		if _, err := f.Put(t.Context(), strings.NewReader(body), info); err != nil {
			t.Fatal(err)
		}
	}
}

func readOn(t *testing.T, remotePath, name string) string {
	t.Helper()
	in, err := objectOn(t, remotePath, name).Open(t.Context())
	if err != nil {
		t.Fatal(err)
	}
	defer in.Close()
	body, err := io.ReadAll(in)
	if err != nil {
		t.Fatal(err)
	}
	return string(body)
}

func removeOn(t *testing.T, remotePath, name string) {
	t.Helper()
	if err := objectOn(t, remotePath, name).Remove(t.Context()); err != nil {
		t.Fatal(err)
	}
}

func objectOn(t *testing.T, remotePath, name string) fs.Object {
	t.Helper()
	f, err := fs.NewFs(t.Context(), remotePath)
	if err != nil {
		t.Fatal(err)
	}
	o, err := f.NewObject(t.Context(), name)
	if err != nil {
		t.Fatalf("%s: %v", name, err)
	}
	return o
}
