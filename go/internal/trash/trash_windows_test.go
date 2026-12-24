//go:build windows

package trash

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"unicode/utf16"

	"golang.org/x/sys/windows"
)

// TestWindowsRecycleBin uses the real Recycle Bin. It runs only when
// SYNCTER_TRASH_TEST=1, because it changes the person's Recycle Bin.
func TestWindowsRecycleBin(t *testing.T) {
	if os.Getenv("SYNCTER_TRASH_TEST") != "1" {
		t.Skip("set SYNCTER_TRASH_TEST=1 to move temp files into the real Recycle Bin")
	}
	// The Recycle Bin keeps the long form of a path, TEMP can have the short one.
	dir, err := filepath.EvalSymlinks(t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	write := func(t *testing.T, name string) string {
		t.Helper()
		path := filepath.Join(dir, name)
		if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(path, []byte("x"), 0o600); err != nil {
			t.Fatal(err)
		}
		return path
	}
	ctx := context.Background()

	t.Run("a file", func(t *testing.T) {
		path := write(t, "Zoë's report.txt")
		if err := MoveToTrash(ctx, path); err != nil {
			t.Fatal(err)
		}
		wantRecycled(t, path)
	})

	t.Run("a folder with its files", func(t *testing.T) {
		folder := filepath.Dir(write(t, `folder\a.txt`))
		if err := MoveToTrash(ctx, folder); err != nil {
			t.Fatal(err)
		}
		wantRecycled(t, folder)
	})

	t.Run("a file that is gone", func(t *testing.T) {
		if err := MoveToTrash(ctx, filepath.Join(dir, "gone.txt")); err == nil {
			t.Fatal("no error")
		}
	})

	t.Run("a file that another program holds open", func(t *testing.T) {
		path := write(t, "open.txt")
		name, err := windows.UTF16PtrFromString(path)
		if err != nil {
			t.Fatal(err)
		}
		held, err := windows.CreateFile(name, windows.GENERIC_READ, 0, nil, windows.OPEN_EXISTING, 0, 0)
		if err != nil {
			t.Fatal(err)
		}
		defer func() { _ = windows.CloseHandle(held) }()
		if err := MoveToTrash(ctx, path); err == nil {
			t.Fatal("no error")
		}
		if _, err := os.Lstat(path); err != nil {
			t.Fatalf("the file is gone: %v", err)
		}
	})

	// A network share has no Recycle Bin.
	t.Run("a file that the Recycle Bin cannot take", func(t *testing.T) {
		path := write(t, "share.txt")
		share := `\\localhost\` + strings.Replace(path, ":", "$", 1)
		if _, err := os.Lstat(share); err != nil {
			t.Fatalf("this test needs the share of the drive: %v", err)
		}
		if err := MoveToTrash(ctx, share); !errors.Is(err, ErrUnsupported) {
			t.Errorf("err = %v, want ErrUnsupported", err)
		}
		if _, err := os.Lstat(path); err != nil {
			t.Fatalf("the file was deleted for good: %v", err)
		}
	})
}

// wantRecycled checks that path is gone and that the Recycle Bin holds it. The
// bin writes a file $I… with the old path next to each item.
func wantRecycled(t *testing.T, path string) {
	t.Helper()
	if _, err := os.Lstat(path); !os.IsNotExist(err) {
		t.Fatalf("%s is still there: %v", path, err)
	}
	var want []byte
	for _, unit := range utf16.Encode([]rune(path + "\x00")) {
		want = binary.LittleEndian.AppendUint16(want, unit)
	}
	records, err := filepath.Glob(filepath.VolumeName(path) + `\$Recycle.Bin\*\$I*`)
	if err != nil {
		t.Fatal(err)
	}
	for _, record := range records {
		if data, err := os.ReadFile(record); err == nil && bytes.Contains(data, want) {
			return
		}
	}
	t.Fatalf("%s is not among the %d items of the Recycle Bin", path, len(records))
}
