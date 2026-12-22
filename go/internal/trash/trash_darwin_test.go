//go:build darwin && cgo

package trash

import (
	"context"
	"os"
	"path/filepath"
	"testing"
)

// TestDarwinTrashRealItem moves a temp file into the real Trash. It runs only
// when SYNCTER_TRASH_TEST=1, because it changes the person's Trash.
func TestDarwinTrashRealItem(t *testing.T) {
	if os.Getenv("SYNCTER_TRASH_TEST") != "1" {
		t.Skip("set SYNCTER_TRASH_TEST=1 to move a temp file into the real Trash")
	}
	src := filepath.Join(t.TempDir(), "syncter-trash-test.txt")
	if err := os.WriteFile(src, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := MoveToTrash(context.Background(), src); err != nil {
		t.Fatalf("MoveToTrash: %v", err)
	}
	if _, err := os.Lstat(src); !os.IsNotExist(err) {
		t.Fatalf("source still there: %v", err)
	}
}
