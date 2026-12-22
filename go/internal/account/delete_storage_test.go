package account

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// The backup's files are gone, but taking the backup out of the account failed. The next
// try goes on. A place that this device never emptied, for example a disk that is not
// connected, is an error.
func TestDeletedFilesCountAsDeletedOnARetry(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "delete-retry@example.com")
	ctx := context.Background()
	remove := func(id, dir, pw string) error {
		t.Helper()
		be, err := backend.NewRcloneBackend(ctx, "local", dir)
		mustOK(t, err)
		return a.DeleteBackupFiles(ctx, id, be, pw)
	}

	dir := makeRepo(t, "k1")
	if err := remove("backup-1", dir, "wrong"); err == nil {
		t.Fatal("a wrong access key deleted the backup")
	}
	if _, err := os.Stat(filepath.Join(dir, "config")); err != nil {
		t.Fatal("the backup was touched")
	}
	mustOK(t, remove("backup-1", dir, "k1"))
	if _, err := os.Stat(filepath.Join(dir, "config")); !os.IsNotExist(err) {
		t.Fatalf("the config file is still there: %v", err)
	}
	mustOK(t, remove("backup-1", dir, "k1"))

	if err := remove("backup-2", t.TempDir(), "k2"); !errors.Is(err, resticops.ErrRepositoryNotInitialized) {
		t.Fatalf("an empty place this device never emptied = %v, want an error", err)
	}
}
