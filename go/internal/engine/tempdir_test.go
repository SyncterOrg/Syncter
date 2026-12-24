//go:build !js

package engine

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

func TestLeftoversOfACrashAreRemoved(t *testing.T) {
	parent, cache := t.TempDir(), t.TempDir()
	t.Setenv("TMPDIR", parent) // restored after the test
	t.Setenv("TMP", parent)
	old := ownTempDir.Load()
	t.Cleanup(func() { ownTempDir.Store(old) })
	if err := useTempDir(parent); err != nil {
		t.Fatal(err)
	}
	temp := TempDir()
	if filepath.Dir(temp) != parent || os.TempDir() != temp {
		t.Fatalf("temporary folder %s, os.TempDir %s", temp, os.TempDir())
	}
	now := time.Now()
	pack := strings.Repeat("ab", 32)
	for path, gone := range map[string]bool{
		filepath.Join(temp, "rclone-spool1"):                       true,
		filepath.Join(temp, "rclone-spool2", "photo.jpg"):          true,
		filepath.Join(temp, "restic-temp-pack-1"):                  true,
		filepath.Join(temp, "scoped_dir1", "socket"):               false, // a browser we opened
		filepath.Join(parent, "rclone-spool3"):                     false, // not in our folder
		filepath.Join(cache, pack, "data", "ab", "tmp-1"):          true,
		filepath.Join(cache, pack, "data", "ab", pack):             false,
		filepath.Join(cache, pack, "index", "tmp-2", "not-a-file"): false,
	} {
		for _, age := range []time.Duration{leftoverAge + time.Hour, time.Hour} {
			if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
				t.Fatal(err)
			}
			if err := os.WriteFile(path, []byte("x"), 0o600); err != nil {
				t.Fatal(err)
			}
			at := now.Add(-age)
			for _, p := range []string{path, filepath.Dir(path)} {
				if err := os.Chtimes(p, at, at); err != nil {
					t.Fatal(err)
				}
			}
			removeLeftovers(temp, cache, now)
			_, err := os.Stat(path)
			if want := gone && age > leftoverAge; os.IsNotExist(err) != want {
				t.Errorf("%s, %s old: removed = %v, want %v", path, age, os.IsNotExist(err), want)
			}
		}
	}
}
