//go:build !js

package engine

import (
	"context"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// The Files exports never print a repository password, a connection password
// or a storage address, in any output, including the errors.
func TestFilesExportsPrintNoSecret(t *testing.T) {
	filesEnv(t)
	const (
		repoPass = "repo-pass-s15-7731"
		connPass = "conn-pass-s15-5519"
		host     = "storage-s15.example.test"
	)
	root := t.TempDir()
	ctx := context.Background()
	be, err := backend.NewRcloneBackend(ctx, "", root)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, repoPass); err != nil {
		t.Fatal(err)
	}
	repoStateMu.Lock()
	setCurrentLocked("local", root, parkedRepo{backend: be, pwd: repoPass})
	repoStateMu.Unlock()
	t.Cleanup(func() {
		repoStateMu.Lock()
		setCurrentLocked("", "", parkedRepo{})
		repoStateMu.Unlock()
	})
	src := filepath.Join(t.TempDir(), "docs")
	if err := os.Mkdir(src, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(src, "a.txt"), []byte("one"), 0o644); err != nil {
		t.Fatal(err)
	}
	if env := decodeLocations(t, RcloneBackup(src, repoPass)); !env.Success {
		t.Fatalf("backup: %s", env.Error)
	}
	repo, err := initRepo(repoTarget{Remote: "local", Path: root}.context(ctx), repoPass)
	if err != nil {
		t.Fatal(err)
	}
	snaps, _, err := repositorySnapshots(repoTarget{Remote: "local", Path: root}.context(ctx), repo)
	if err != nil {
		t.Fatal(err)
	}
	snap := snaps[0].id.String()

	base := memoryConnection(t, "syncter-s15-secret", "keep/note.txt", "hello")
	fsconfig.FileSetValue("syncter-s15-secret", "pass", connPass)
	fsconfig.FileSetValue("syncter-s15-secret", "endpoint", "https://"+host)

	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatalf("start: %s", env.Error)
	}
	defer TransfersStop()

	repoPlace := "snap:" + strings.SplitN(strings.TrimPrefix(snap, "snap:"), "/", 2)[0]
	snapItem := b7SnapLocation(root, snap, b7SnapPath(src, "a.txt"))
	outputs := []string{
		FilesVersions(filesJSON(t, map[string]any{"id": snapItem, "request_id": "s15-v"})),
		FilesVersionsProgress(),
		FilesVersionsCancel("s15-v"),
		FilesPins(),
		FilesPin(filesJSON(t, map[string]any{"id": base + "/keep/note.txt"})),
		FilesSetPinLimit(filesJSON(t, map[string]any{"limit_bytes": 1 << 30})),
		FilesIndexOn(filesJSON(t, map[string]any{"id": base})),
		FilesIndexRebuild(filesJSON(t, map[string]any{"id": base, "request_id": "s15-r"})),
		FilesIndexPlaces(),
		FilesSearch(filesJSON(t, map[string]any{"query": "note"})),
		FilesIndexOn(filesJSON(t, map[string]any{"id": repoPlace})),
		FilesSearch(filesJSON(t, map[string]any{"query": "a"})),
		TransfersAddRestore(filesJSON(t, map[string]any{"id": snapItem, "dest": "local:" + t.TempDir()})),
		TransfersList(),
		FilesIndexOff(filesJSON(t, map[string]any{"id": base})),
		FilesIndexOff(filesJSON(t, map[string]any{"id": base})),
		TransfersAddRestore(filesJSON(t, map[string]any{"id": base + "/keep/note.txt", "dest": "local:" + t.TempDir()})),
	}
	for i, out := range outputs {
		for _, secret := range []string{repoPass, connPass, host, root} {
			if strings.Contains(out, secret) {
				t.Fatalf("output %d contains a secret or storage address: %s", i, out)
			}
		}
	}
}
