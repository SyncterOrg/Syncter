package drive

import (
	"context"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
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

// Status counts the backup versions that the drive has to leave out.
func TestStatusCountsUnreadableVersions(t *testing.T) {
	path := filepath.Join(t.TempDir(), "app.sqlite")
	if err := store.Create(path, ""); err != nil {
		t.Fatal(err)
	}
	st, err := store.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	repo := store.Repository{ID: "b1", Name: "Laptop", Path: "/backups/laptop", Type: "local"}
	if err := st.UpsertRepository(repo); err != nil {
		t.Fatal(err)
	}
	st.Close()
	v, _, err := vault.Create(filepath.Join(t.TempDir(), "vault.json"), "vault password for test", false, vault.TestKDF)
	if err != nil {
		t.Fatal(err)
	}
	if err := v.SetBackupKey(repo.ID, "pw"); err != nil {
		t.Fatal(err)
	}
	d := New(Options{
		DataDir: t.TempDir(),
		Open:    func() (*store.Store, error) { return store.Open(path) },
		Vault:   func() *vault.Vault { return v },
		List: func(context.Context, store.Repository, string) ([]Snapshot, int, error) {
			return []Snapshot{{ID: "a"}}, 2, nil
		},
	})
	for range 2 { // a second listing does not count twice
		if _, err := d.cat.Snapshots(context.Background(), RepositoryKey(repo)); err != nil {
			t.Fatal(err)
		}
	}
	if status, err := d.Status(); err != nil || status.UnreadableCount != 2 {
		t.Errorf("unreadable = %d, %v", status.UnreadableCount, err)
	}
}
