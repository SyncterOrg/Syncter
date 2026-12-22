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

// The point of the standard layout: the restic CLI itself can open Syncter
// repositories.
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

	root := t.TempDir()
	repo, err := InitRepository(context.Background(), newBackend(t, root), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	backup(t, repo, writeSource(t))

	run := func(args ...string) []byte {
		cmd := exec.Command(resticBin, append([]string{"--repo", root, "--no-cache"}, args...)...)
		cmd.Env = append(os.Environ(), "RESTIC_PASSWORD="+testPassword)
		out, err := cmd.CombinedOutput()
		if err != nil {
			t.Fatalf("restic %v: %v\n%s", args, err, out)
		}
		return out
	}
	run("check", "--read-data")
	var snapshots []map[string]any
	if err := json.Unmarshal(run("snapshots", "--json"), &snapshots); err != nil || len(snapshots) != 1 {
		t.Fatalf("restic snapshots = %v, %v", snapshots, err)
	}
	if out := string(run("ls", "latest")); !strings.Contains(out, "d.txt") {
		t.Fatalf("restic ls missing files:\n%s", out)
	}
}
