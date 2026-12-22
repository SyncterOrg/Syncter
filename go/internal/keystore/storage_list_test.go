package keystore

import (
	"encoding/json"
	"strings"
	"testing"
)

// A backup's storage type and name, written by the app in its settings, come
// back in the backups list beside the connection token.
func TestBackupsListReturnsStorageTypeAndName(t *testing.T) {
	s := NewMemory()
	if err := s.PutSettings("backup-s3", BackupSettings{
		Name:        "Photos",
		Connection:  "conn-token",
		StorageType: "s3",
		StorageName: "Home bucket",
	}); err != nil {
		t.Fatal(err)
	}
	list, err := s.ListBackups(nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 1 {
		t.Fatalf("list = %v, want 1 row", list)
	}
	row := list[0]
	if row.Storage != "conn-token" || row.StorageType != "s3" || row.StorageName != "Home bucket" {
		t.Fatalf("row = %+v", row)
	}
	raw, err := json.Marshal(list)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"storageType":"s3"`) || !strings.Contains(string(raw), `"storageName":"Home bucket"`) {
		t.Fatalf("json = %s", raw)
	}
}
