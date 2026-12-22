package resticops

import (
	"context"
	"encoding/json"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/restic/restic/pkg/client_adapter"
)

const testPassword = "layout-test-password"

func newBackend(t *testing.T, dir string) *backend.RcloneBackend {
	t.Helper()
	be, err := backend.NewRcloneBackend(context.Background(), "", dir)
	if err != nil {
		t.Fatal(err)
	}
	return be
}

func writeSource(t *testing.T) string {
	t.Helper()
	src := t.TempDir()
	for name, content := range map[string]string{
		"a.txt":       "alpha",
		"dir/b.txt":   "bravo",
		"dir/c/d.txt": strings.Repeat("delta", 1000),
	} {
		p := filepath.Join(src, filepath.FromSlash(name))
		if err := os.MkdirAll(filepath.Dir(p), 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(content), 0o644); err != nil {
			t.Fatal(err)
		}
	}
	return src
}

func backup(t *testing.T, repo *client_adapter.Repository, src string) client_adapter.ID {
	t.Helper()
	arch := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	_, id, _, err := arch.Snapshot(context.Background(), []string{src}, client_adapter.SnapshotOptions{Time: time.Now(), Hostname: "layout-test"})
	if err != nil {
		t.Fatal(err)
	}
	return id
}

// files returns every file below root, relative and slash-separated.
func files(t *testing.T, root string) []string {
	t.Helper()
	var out []string
	err := filepath.WalkDir(root, func(p string, d os.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if !d.IsDir() {
			rel, _ := filepath.Rel(root, p)
			out = append(out, filepath.ToSlash(rel))
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	return out
}

// assertStandardLayout checks paths against restic's DefaultLayout.
func assertStandardLayout(t *testing.T, root string) {
	t.Helper()
	counts := map[string]int{}
	for _, f := range files(t, root) {
		parts := strings.Split(f, "/")
		switch {
		case f == "config":
			counts["config"]++
		case len(parts) == 2 && (parts[0] == "keys" || parts[0] == "snapshots" || parts[0] == "index" || parts[0] == "locks"):
			counts[parts[0]]++
		case len(parts) == 3 && parts[0] == "data" && strings.HasPrefix(parts[2], parts[1]) && len(parts[1]) == 2:
			counts["data"]++
		default:
			t.Errorf("file %q is not in restic's standard layout", f)
		}
	}
	for _, kind := range []string{"config", "keys", "snapshots", "index", "data"} {
		if counts[kind] == 0 {
			t.Errorf("no %s files in standard layout (files: %v)", kind, files(t, root))
		}
	}
	for _, legacy := range []string{"key", "snapshot", "lock"} {
		if _, err := os.Stat(filepath.Join(root, legacy)); err == nil {
			t.Errorf("legacy directory %s/ still exists", legacy)
		}
	}
}

// createLegacyRepository creates a repository the way Syncter did before it
// adopted the standard layout.
func createLegacyRepository(t *testing.T, root string) client_adapter.ID {
	t.Helper()
	for _, dir := range []string{"data", "snapshot", "index", "lock", "key"} {
		if err := os.MkdirAll(filepath.Join(root, dir), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	be := newBackend(t, root)
	repo, err := InitRepository(context.Background(), be, testPassword)
	if err != nil {
		t.Fatal(err)
	}
	if layout, _ := be.RepositoryLayout(context.Background()); layout != backend.LayoutLegacy {
		t.Fatalf("layout = %v, want legacy", layout)
	}
	id := backup(t, repo, writeSource(t))
	for _, f := range files(t, root) {
		if strings.HasPrefix(f, "keys/") || strings.HasPrefix(f, "snapshots/") || strings.Count(f, "/") > 1 {
			t.Fatalf("legacy repository wrote standard-layout file %q", f)
		}
	}
	return id
}

func openAndCheck(t *testing.T, root string) *client_adapter.Repository {
	t.Helper()
	ctx := context.Background()
	repo, err := OpenRepository(ctx, newBackend(t, root), testPassword, OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	result, err := Check(ctx, repo, true)
	if err != nil {
		t.Fatal(err)
	}
	if !result.Healthy {
		t.Fatalf("check errors: %v", result.Errors)
	}
	return repo
}

func TestNewRepositoryUsesStandardLayout(t *testing.T) {
	root := t.TempDir()
	repo, err := InitRepository(context.Background(), newBackend(t, root), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	backup(t, repo, writeSource(t))
	assertStandardLayout(t, root)
	openAndCheck(t, root)
}

func TestLegacyRepositoryUpgrade(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	snapshotID := createLegacyRepository(t, root)

	be := newBackend(t, root)
	repo, err := OpenRepository(ctx, be, testPassword, OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	status, err := RepositoryLayout(ctx, be)
	if err != nil {
		t.Fatal(err)
	}
	if status.Layout != "legacy" || !status.UpgradeAvailable {
		t.Fatalf("status before upgrade = %+v", status)
	}

	var reported []backend.MigrationProgress
	progress, err := UpgradeLayout(ctx, be, repo, func(p backend.MigrationProgress) { reported = append(reported, p) })
	if err != nil {
		t.Fatal(err)
	}
	if progress.Total == 0 || progress.Moved != progress.Total || len(reported) == 0 {
		t.Fatalf("progress = %+v (reported %d updates)", progress, len(reported))
	}
	assertStandardLayout(t, root)

	status, err = RepositoryLayout(ctx, be)
	if err != nil {
		t.Fatal(err)
	}
	if status.Layout != "standard" || status.UpgradeAvailable {
		t.Fatalf("status after upgrade = %+v", status)
	}

	// The same process keeps working, and a fresh device can open it.
	backup(t, repo, writeSource(t))
	reopened := openAndCheck(t, root)
	if _, err := client_adapter.LoadSnapshot(ctx, reopened, snapshotID); err != nil {
		t.Fatalf("original snapshot lost: %v", err)
	}
	assertStandardLayout(t, root)

	// Running the upgrade again is a no-op.
	if again, err := UpgradeLayout(ctx, be, reopened, nil); err != nil || again.Total != 0 {
		t.Fatalf("second upgrade = %+v, %v", again, err)
	}
}

// An upgrade interrupted half way (some files moved, keys not yet) must
// leave a fully readable repository that the next run completes.
func TestInterruptedUpgradeIsReadableAndResumable(t *testing.T) {
	ctx := context.Background()
	root := t.TempDir()
	createLegacyRepository(t, root)

	moveHalf := func(srcDir string, dst func(name string) string) {
		entries, err := os.ReadDir(filepath.Join(root, srcDir))
		if err != nil {
			t.Fatal(err)
		}
		for i, entry := range entries {
			if entry.IsDir() || i%2 == 1 {
				continue
			}
			target := filepath.Join(root, filepath.FromSlash(dst(entry.Name())))
			if err := os.MkdirAll(filepath.Dir(target), 0o755); err != nil {
				t.Fatal(err)
			}
			if err := os.Rename(filepath.Join(root, srcDir, entry.Name()), target); err != nil {
				t.Fatal(err)
			}
		}
	}
	moveHalf("data", func(n string) string { return "data/" + n[:2] + "/" + n })
	moveHalf("snapshot", func(n string) string { return "snapshots/" + n })

	be := newBackend(t, root)
	repo := openAndCheck(t, root)
	ids, err := be.ListSnapshots(ctx)
	if err != nil || len(ids) != 1 {
		t.Fatalf("snapshots during interrupted upgrade = %v, %v", ids, err)
	}
	if _, err := UpgradeLayout(ctx, be, repo, nil); err != nil {
		t.Fatal(err)
	}
	assertStandardLayout(t, root)
	openAndCheck(t, root)
}

// The point of the standard layout: the restic CLI itself can open Syncter
// repositories, both new and upgraded ones.
func TestResticCLICanOpenRepositories(t *testing.T) {
	if testing.Short() {
		t.Skip("builds the restic CLI")
	}
	goTool, err := exec.LookPath("go")
	if err != nil {
		t.Skip("go toolchain not available")
	}
	_, thisFile, _, _ := runtime.Caller(0)
	forkDir := filepath.Join(filepath.Dir(thisFile), "..", "..", "..", "restic-fork")
	resticBin := filepath.Join(t.TempDir(), "restic")
	if runtime.GOOS == "windows" {
		// exec.Command cannot launch an extension-less file on Windows.
		resticBin += ".exe"
	}
	build := exec.Command(goTool, "build", "-o", resticBin, "./cmd/restic")
	build.Dir = forkDir
	if out, err := build.CombinedOutput(); err != nil {
		t.Fatalf("build restic: %v\n%s", err, out)
	}

	newRepo := t.TempDir()
	repo, err := InitRepository(context.Background(), newBackend(t, newRepo), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	backup(t, repo, writeSource(t))

	upgraded := t.TempDir()
	createLegacyRepository(t, upgraded)
	be := newBackend(t, upgraded)
	legacyRepo, err := OpenRepository(context.Background(), be, testPassword, OpenOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := UpgradeLayout(context.Background(), be, legacyRepo, nil); err != nil {
		t.Fatal(err)
	}

	for name, root := range map[string]string{"new": newRepo, "upgraded": upgraded} {
		run := func(args ...string) []byte {
			cmd := exec.Command(resticBin, append([]string{"--repo", root, "--no-cache"}, args...)...)
			cmd.Env = append(os.Environ(), "RESTIC_PASSWORD="+testPassword)
			out, err := cmd.CombinedOutput()
			if err != nil {
				t.Fatalf("%s repository: restic %v: %v\n%s", name, args, err, out)
			}
			return out
		}
		run("check", "--read-data")
		var snapshots []map[string]any
		if err := json.Unmarshal(run("snapshots", "--json"), &snapshots); err != nil || len(snapshots) != 1 {
			t.Fatalf("%s repository: restic snapshots = %v, %v", name, snapshots, err)
		}
		if out := string(run("ls", "latest")); !strings.Contains(out, "d.txt") {
			t.Fatalf("%s repository: restic ls missing files:\n%s", name, out)
		}
	}
}
