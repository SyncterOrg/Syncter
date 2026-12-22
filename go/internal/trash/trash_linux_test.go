//go:build linux

package trash

import (
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

func TestLinuxTrashWritesSpecInfoAndFile(t *testing.T) {
	data := t.TempDir()
	src := filepath.Join(t.TempDir(), "my notes.txt")
	if err := os.WriteFile(src, []byte("hi"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := moveToTrashIn(src, data); err != nil {
		t.Fatalf("moveToTrashIn: %v", err)
	}
	if _, err := os.Lstat(src); !os.IsNotExist(err) {
		t.Fatalf("source still there: %v", err)
	}
	got, err := os.ReadFile(filepath.Join(data, "Trash", "files", "my notes.txt"))
	if err != nil || string(got) != "hi" {
		t.Fatalf("trashed file: %q, %v", got, err)
	}
	info, err := os.ReadFile(filepath.Join(data, "Trash", "info", "my notes.txt.trashinfo"))
	if err != nil {
		t.Fatal(err)
	}
	text := string(info)
	if !strings.HasPrefix(text, "[Trash Info]\nPath="+escapePath(src)+"\nDeletionDate=") {
		t.Fatalf("trashinfo header: %q", text)
	}
	if !regexp.MustCompile(`DeletionDate=\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}\n$`).MatchString(text) {
		t.Fatalf("DeletionDate format: %q", text)
	}
}

func TestLinuxTrashNameClashGetsSuffix(t *testing.T) {
	data := t.TempDir()
	for i := 0; i < 2; i++ {
		dir := t.TempDir()
		src := filepath.Join(dir, "a.txt")
		if err := os.WriteFile(src, []byte{byte('0' + i)}, 0o600); err != nil {
			t.Fatal(err)
		}
		if err := moveToTrashIn(src, data); err != nil {
			t.Fatal(err)
		}
	}
	first, _ := os.ReadFile(filepath.Join(data, "Trash", "files", "a.txt"))
	second, _ := os.ReadFile(filepath.Join(data, "Trash", "files", "a.txt (2)"))
	if string(first) != "0" || string(second) != "1" {
		t.Fatalf("clash: first %q second %q", first, second)
	}
	if _, err := os.Stat(filepath.Join(data, "Trash", "info", "a.txt (2).trashinfo")); err != nil {
		t.Fatalf("second info: %v", err)
	}
}

func TestLinuxTrashFolderWithContents(t *testing.T) {
	data := t.TempDir()
	dir := filepath.Join(t.TempDir(), "docs")
	if err := os.MkdirAll(filepath.Join(dir, "sub"), 0o700); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(dir, "sub", "x"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := moveToTrashIn(dir, data); err != nil {
		t.Fatal(err)
	}
	if _, err := os.Stat(filepath.Join(data, "Trash", "files", "docs", "sub", "x")); err != nil {
		t.Fatalf("contents not moved: %v", err)
	}
}

func TestLinuxTrashWithoutDataFolderIsUnsupported(t *testing.T) {
	if err := moveToTrashIn(t.TempDir(), ""); err != ErrUnsupported {
		t.Fatalf("no data folder = %v, want ErrUnsupported", err)
	}
}
