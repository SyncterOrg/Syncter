package locations

import (
	"context"
	"os"
	"path/filepath"
	"testing"
)

// makeRepo creates a folder with the restic repository layout under dir.
func makeRepo(t *testing.T, dir string) {
	t.Helper()
	for _, sub := range []string{"data", "index", "keys", "snapshots", "locks"} {
		if err := os.MkdirAll(filepath.Join(dir, sub), 0o755); err != nil {
			t.Fatal(err)
		}
	}
	if err := os.WriteFile(filepath.Join(dir, "config"), []byte("{}"), 0o600); err != nil {
		t.Fatal(err)
	}
}

func TestIsRepositoryLayout(t *testing.T) {
	full := []Entry{
		{Name: "config"}, {Name: "data", IsDir: true}, {Name: "index", IsDir: true},
		{Name: "keys", IsDir: true}, {Name: "snapshots", IsDir: true},
	}
	if !IsRepositoryLayout(full) {
		t.Error("full layout not detected")
	}
	noConfig := full[1:]
	if IsRepositoryLayout(noConfig) {
		t.Error("layout without config detected")
	}
	configIsDir := append([]Entry{{Name: "config", IsDir: true}}, full[1:]...)
	if IsRepositoryLayout(configIsDir) {
		t.Error("config folder counted as the config file")
	}
	missingKeys := []Entry{{Name: "config"}, {Name: "data", IsDir: true}, {Name: "index", IsDir: true}, {Name: "snapshots", IsDir: true}}
	if IsRepositoryLayout(missingKeys) {
		t.Error("layout without keys detected")
	}
}

func TestGuardWriteRepositoryLocalFolder(t *testing.T) {
	home := t.TempDir()
	repoDir := filepath.Join(home, "backups", "restic")
	makeRepo(t, repoDir)
	if err := os.MkdirAll(filepath.Join(home, "other"), 0o755); err != nil {
		t.Fatal(err)
	}
	src := fakeSources{
		places: map[string]string{"home": home},
		// Known repository too, so the "contains" check has something to see.
		repos: []Repository{{Remote: "local", Path: repoDir}},
	}
	ctx := context.Background()

	cases := []struct {
		name    string
		raw     string
		op      Action
		blocked bool
	}{
		{"inside repository data folder", "local:home/backups/restic/data/x", ActionWrite, true},
		{"repository root itself", "local:home/backups/restic", ActionWrite, true},
		{"delete the repository root", "local:home/backups/restic", ActionDelete, true},
		{"move a file inside the repository", "local:home/backups/restic/config", ActionMove, true},
		{"delete a folder that contains the repository", "local:home/backups", ActionDelete, true},
		{"move a folder that contains the repository", "local:home/backups", ActionMove, true},
		{"upload into a folder above the repository", "local:home/backups", ActionWrite, false},
		{"folder beside the repository", "local:home/other", ActionWrite, false},
		{"file beside the repository", "local:home/other/notes.txt", ActionDelete, false},
	}
	for _, c := range cases {
		r, err := Resolve(c.raw, src)
		if err != nil {
			t.Fatalf("%s: resolve: %v", c.name, err)
		}
		err = GuardWrite(ctx, src, c.op, r)
		got := codeOf(err) == "REPOSITORY_WRITE_BLOCKED"
		if err != nil && !got {
			t.Errorf("%s: unexpected error %v", c.name, err)
		}
		if got != c.blocked {
			t.Errorf("%s: blocked = %v, want %v", c.name, got, c.blocked)
		}
	}
}

func TestGuardWriteFindsRepositoryByLayoutWithoutKnownRepos(t *testing.T) {
	home := t.TempDir()
	makeRepo(t, filepath.Join(home, "backups", "restic"))
	src := fakeSources{places: map[string]string{"home": home}}
	ctx := context.Background()

	r, err := Resolve("local:home/backups/restic/snapshots", src)
	if err != nil {
		t.Fatal(err)
	}
	if codeOf(GuardWrite(ctx, src, ActionWrite, r)) != "REPOSITORY_WRITE_BLOCKED" {
		t.Error("write inside an unseen repository was allowed")
	}
	// A folder above the repository is not a repository, so an upload there
	// is allowed when the engine has not connected the repository.
	up, err := Resolve("local:home/backups", src)
	if err != nil {
		t.Fatal(err)
	}
	if err := GuardWrite(ctx, src, ActionWrite, up); err != nil {
		t.Errorf("write above an unseen repository: %v", err)
	}
}

func TestGuardWriteCheckedForEveryTarget(t *testing.T) {
	home := t.TempDir()
	makeRepo(t, filepath.Join(home, "r"))
	src := fakeSources{places: map[string]string{"home": home}}
	ok, err := Resolve("local:home/free.txt", src)
	if err != nil {
		t.Fatal(err)
	}
	bad, err := Resolve("local:home/r/data", src)
	if err != nil {
		t.Fatal(err)
	}
	if codeOf(GuardWrite(context.Background(), src, ActionMove, ok, bad)) != "REPOSITORY_WRITE_BLOCKED" {
		t.Error("second target inside a repository was not checked")
	}
}
