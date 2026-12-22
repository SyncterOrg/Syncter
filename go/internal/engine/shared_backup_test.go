//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"io/fs"
	"maps"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	rclonefs "github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/configmap"
	"github.com/restic/restic/pkg/client_adapter"
)

// sharedBackup is a backup that this device and others use, with one source
// folder.
type sharedBackup struct {
	t      *testing.T
	remote string
	dir    string
	src    string
}

const sharedPassword = "password-a"

func newSharedBackup(t *testing.T, remote string) *sharedBackup {
	t.Helper()
	forgetConnections(t)
	old := client_adapter.RepositoryLockRetry
	client_adapter.RepositoryLockRetry = 50 * time.Millisecond
	t.Cleanup(func() { client_adapter.RepositoryLockRetry = old; forgetConnections(t) })
	b := &sharedBackup{t: t, remote: remote, dir: t.TempDir(), src: t.TempDir()}
	be, err := backend.NewRcloneBackend(context.Background(), remote, b.dir)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(context.Background(), be, sharedPassword); err != nil {
		t.Fatal(err)
	}
	return b
}

// forgetConnections is a restart of the app.
func forgetConnections(t *testing.T) {
	t.Helper()
	repoStateMu.Lock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	setCurrentLocked("", "", parkedRepo{})
	repoStateMu.Unlock()
	clearBrowseCaches()
}

// call runs an export on this backup and decodes its answer.
func (b *sharedBackup) call(export func(string) string, fields map[string]any) restoreTestResult {
	b.t.Helper()
	req := map[string]any{"remote": b.remote, "path": b.dir, "password": sharedPassword}
	maps.Copy(req, fields)
	return decodeRestoreResult(b.t, export(mustJSON(req)))
}

func (b *sharedBackup) mustCall(export func(string) string, fields map[string]any) restoreTestResult {
	b.t.Helper()
	res := b.call(export, fields)
	if !res.Success {
		b.t.Fatalf("answer = %+v", res)
	}
	return res
}

func backupExport(req string) string {
	return RcloneBackupAdvancedContext(context.Background(), req)
}

// backup saves a version on this device and returns its ID.
func (b *sharedBackup) backup() string {
	b.t.Helper()
	res := b.mustCall(backupExport, map[string]any{"sources": []string{b.src}})
	id, _ := res.Data["snapshot_id"].(string)
	return id
}

func (b *sharedBackup) prune() restoreTestResult {
	b.t.Helper()
	return b.call(ResticPruneAdvanced, map[string]any{"unused_percent": "0"})
}

func (b *sharedBackup) restore(id, dst, overwrite string) restoreTestResult {
	b.t.Helper()
	return b.call(RcloneRestoreAdvanced, map[string]any{"snapshot_id": id, "destination": dst, "overwrite": overwrite})
}

// otherDevice opens the backup on a connection of its own.
func (b *sharedBackup) otherDevice() *client_adapter.Repository {
	b.t.Helper()
	be, err := backend.NewRcloneBackend(context.Background(), b.remote, b.dir)
	if err != nil {
		b.t.Fatal(err)
	}
	repo, err := resticops.OpenRepository(context.Background(), be, sharedPassword, resticops.OpenOptions{})
	if err != nil {
		b.t.Fatal(err)
	}
	return repo
}

// saveFrom saves a version of the source folder from another device.
func (b *sharedBackup) saveFrom(repo *client_adapter.Repository) string {
	b.t.Helper()
	unlock, ctx, err := resticops.LockForBackup(context.Background(), repo)
	if err != nil {
		b.t.Fatal(err)
	}
	defer unlock()
	archiver := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	_, id, _, err := archiver.Snapshot(ctx, []string{b.src}, client_adapter.SnapshotOptions{
		Time: time.Now(), BackupStart: time.Now(), Hostname: "other-device",
	})
	if err != nil {
		b.t.Fatal(err)
	}
	return id.String()
}

func (b *sharedBackup) write(name, content string) {
	b.t.Helper()
	writeTestFile(b.t, filepath.Join(b.src, name), content)
}

func writeTestFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

// files lists the stored files of one kind ("data", "locks", ...).
func (b *sharedBackup) files(kind string) []string {
	b.t.Helper()
	return filesBelow(b.t, filepath.Join(b.dir, kind))
}

func filesBelow(t *testing.T, root string) []string {
	t.Helper()
	var out []string
	_ = filepath.WalkDir(root, func(p string, entry fs.DirEntry, err error) error {
		if err == nil && !entry.IsDir() {
			out = append(out, p)
		}
		return nil
	})
	return out
}

// bigPacks lists the data files with more than min bytes, so without the ones
// that hold only folders.
func (b *sharedBackup) bigPacks(min int64) []string {
	b.t.Helper()
	var out []string
	for _, p := range b.files("data") {
		if info, err := os.Stat(p); err == nil && info.Size() > min {
			out = append(out, p)
		}
	}
	return out
}

// flakyRemote is a remote on the local disk whose folder listings can fail.
const flakyRemote = "flakydisk"

var flakyListing atomic.Pointer[func(dir string) error]

type flakyFs struct{ rclonefs.Fs }

func (f *flakyFs) List(ctx context.Context, dir string) (rclonefs.DirEntries, error) {
	if fail := flakyListing.Load(); fail != nil {
		if err := (*fail)(dir); err != nil {
			return nil, err
		}
	}
	return f.Fs.List(ctx, dir)
}

func init() {
	rclonefs.Register(&rclonefs.RegInfo{Name: flakyRemote, Description: "local disk with failing listings",
		NewFs: func(ctx context.Context, _, root string, _ configmap.Mapper) (rclonefs.Fs, error) {
			inner, err := rclonefs.NewFs(ctx, ":local:"+root)
			if err != nil {
				return nil, err
			}
			return &flakyFs{inner}, nil
		}})
}

// newFlakyBackup is a shared backup on the flaky remote.
func newFlakyBackup(t *testing.T) *sharedBackup {
	t.Helper()
	fsconfig.FileSetValue(flakyRemote, "type", flakyRemote)
	t.Cleanup(func() { flakyListing.Store(nil); fsconfig.FileDeleteKey(flakyRemote, "type") })
	return newSharedBackup(t, flakyRemote)
}

// noNetwork is what Go reports while a laptop wakes up or changes its Wi-Fi.
func noNetwork() error {
	return &net.OpError{Op: "dial", Net: "tcp", Err: &net.DNSError{Err: "no such host", Name: "bucket.example.invalid", IsNotFound: true}}
}

// failListingOnce makes the next listing of one kind fail.
func failListingOnce(kind string) (failed *atomic.Bool) {
	failed = &atomic.Bool{}
	fail := func(dir string) error {
		if strings.HasSuffix(strings.TrimSuffix(dir, "/"), kind) && failed.CompareAndSwap(false, true) {
			return noNetwork()
		}
		return nil
	}
	flakyListing.Store(&fail)
	return failed
}

func (r restoreTestResult) list(field string) []map[string]any {
	raw, _ := json.Marshal(r.Data[field])
	var out []map[string]any
	_ = json.Unmarshal(raw, &out)
	return out
}
