package drive

import (
	"context"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// The drive lists personal backups only: a workspace backup is left out
// until the drive checks restore approval itself.
func TestDriveBackupsSkipWorkspaceBackups(t *testing.T) {
	dbPath := filepath.Join(t.TempDir(), "app.sqlite")
	if err := store.Create(dbPath, ""); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(dbPath)
	if err != nil {
		t.Fatal(err)
	}
	for _, r := range []store.Repository{
		{ID: "personal-1", Name: "Laptop", Path: "/backups/laptop", Type: "local", RemoteName: "local"},
		{ID: "team-1", Name: "Team docs", Path: "/backups/team", Type: "local", RemoteName: "local"},
	} {
		if err := st.UpsertRepository(r); err != nil {
			t.Fatal(err)
		}
	}
	st.Close()

	d := New(Options{
		Open:            func() (*store.Store, error) { return store.Open(dbPath) },
		WorkspaceBackup: func(id string) bool { return id == "team-1" },
	})
	got, err := (&storeCatalog{d: d}).Backups(context.Background())
	if err != nil {
		t.Fatal(err)
	}
	if len(got) != 1 || got[0].Name != "Laptop" {
		t.Fatalf("backups = %+v, want only the personal backup", got)
	}
}
