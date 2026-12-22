package keystore

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"
)

func TestLastStatusWrittenByOwnerOnly(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)
	mustOK := func(err error) {
		t.Helper()
		if err != nil {
			t.Fatal(err)
		}
	}
	mustOK(s.PutSettings("repo-1", BackupSettings{Name: "Docs", SourceFolders: []string{"/docs"}}))
	mustOK(s.RecordLastStatus("repo-1", LastStatus{At: 1000, Size: 42, Result: "ok"}))
	got, found, err := s.Settings("repo-1")
	mustOK(err)
	if !found || got.LastStatus == nil || got.LastStatus.Result != "ok" || got.LastStatus.Size != 42 {
		t.Fatalf("last status after the owner's run = %+v", got.LastStatus)
	}

	// Another device cannot change the status: the entry stays as it was.
	src.device = "device-b"
	if err := s.RecordLastStatus("repo-1", LastStatus{At: 2000, Result: "failed"}); !errors.Is(err, ErrNotOwner) {
		t.Fatalf("other device's status write error = %v, want ErrNotOwner", err)
	}
	got, _, err = s.Settings("repo-1")
	mustOK(err)
	if got.LastStatus.Result != "ok" {
		t.Fatalf("other device changed the status to %q", got.LastStatus.Result)
	}

	// A backup without a settings entry gets none from a run.
	src.device = "device-a"
	mustOK(s.RecordLastStatus("missing", LastStatus{At: 3000, Result: "ok"}))
	if _, found, _ := s.Settings("missing"); found {
		t.Fatal("a run created a settings entry")
	}
}

func TestForgetBackupLeavesMarkers(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)
	if err := s.PutSettings("repo-2", BackupSettings{Name: "Old"}); err != nil {
		t.Fatal(err)
	}
	if err := s.CreatePassword("repo-2"); err != nil {
		t.Fatal(err)
	}
	if err := s.ForgetBackup("repo-2", false); err != nil {
		t.Fatal(err)
	}
	if _, found, _ := s.Settings("repo-2"); found {
		t.Fatal("settings still found after delete")
	}
	entry, ok := src.scopes[""].BackupSettings["repo-2"]
	if !ok || !entry.Deleted || entry.At == 0 {
		t.Fatalf("personal bundle entry after delete = %+v, want a deletion marker", entry)
	}
	// Without forgetKey the access key stays, so the backup can be connected again.
	if !s.Has("repo-2") {
		t.Fatal("forgetKey false removed the access key")
	}
	// A marker still counts as found, so the backup is not found again elsewhere.
	if _, _, found, _ := locate(src, "repo-2"); !found {
		t.Fatal("deletion marker no longer counts as found")
	}

	// Another device may not remove an entry this device owns.
	if err := s.PutSettings("repo-3", BackupSettings{Name: "Keep"}); err != nil {
		t.Fatal(err)
	}
	src.device = "device-b"
	if err := s.ForgetBackup("repo-3", false); !errors.Is(err, ErrNotOwner) {
		t.Fatalf("other device delete error = %v, want ErrNotOwner", err)
	}
	if _, found, _ := s.Settings("repo-3"); !found {
		t.Fatal("refused delete removed the entry")
	}
}

func TestListBackupsMarksThisDeviceAndHoldsNoSecret(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)
	const password = "restic-secret-for-repo-a"
	if err := s.PutPassword("repo-a", password); err != nil {
		t.Fatal(err)
	}
	if err := s.PutSettings("repo-a", BackupSettings{Name: "Docs", Connection: "conn-a"}); err != nil {
		t.Fatal(err)
	}
	src.device = "device-b"
	if err := s.PutSettings("repo-b", BackupSettings{Name: "Photos"}); err != nil {
		t.Fatal(err)
	}
	src.device = "device-a"

	list, err := s.ListBackups(map[string]string{"device-b": "Work laptop"})
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 2 || list[0].ID != "repo-a" || list[1].ID != "repo-b" {
		t.Fatalf("list = %+v, want this device's repo-a first, then repo-b", list)
	}
	if !list[0].ThisDevice || list[0].Name != "Docs" || list[0].Storage != "conn-a" {
		t.Fatalf("this device's row = %+v", list[0])
	}
	other := list[1]
	if other.ThisDevice || other.OwnerDeviceName != "Work laptop" || other.Name != "Photos" {
		t.Fatalf("other device's row = %+v", other)
	}
	raw, err := json.Marshal(list)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), password) {
		t.Fatal("the backup list carries an access key")
	}
}

func TestListBackupsWithoutAccountReadsVault(t *testing.T) {
	s, _ := openTestStore(t)
	if err := s.PutSettings("repo-v", BackupSettings{Name: "Local"}); err != nil {
		t.Fatal(err)
	}
	list, err := s.ListBackups(nil)
	if err != nil {
		t.Fatal(err)
	}
	if len(list) != 1 || list[0].ID != "repo-v" || !list[0].ThisDevice || list[0].Name != "Local" {
		t.Fatalf("vault list = %+v", list)
	}
}

// copySource answers reads from a copy taken earlier, as a device does while
// its bundle copy is fresh. Fresh reads go to the server (the fake bundle).
type copySource struct {
	*fakeSource
	copy        map[string]Keys
	serverReads int
}

func (c *copySource) Read(scope string, fresh bool) (Keys, error) {
	if !fresh {
		if k, ok := c.copy[scope]; ok {
			k.Cached = true
			return k, nil
		}
	}
	c.serverReads++
	return c.fakeSource.Read(scope, fresh)
}

func TestMissFromCopyReadsServerOnce(t *testing.T) {
	src := newFakeSource("device-a")
	seed := newSourceStore(src)
	if err := seed.CreatePassword("repo-1"); err != nil {
		t.Fatal(err)
	}
	personal, err := src.Read("", true)
	if err != nil {
		t.Fatal(err)
	}
	cs := &copySource{fakeSource: src, copy: map[string]Keys{"": personal}}
	// A key added on the server after the copy was taken.
	if err := seed.CreatePassword("repo-2"); err != nil {
		t.Fatal(err)
	}

	s := newSourceStore(cs)
	if _, err := s.Password("repo-1"); err != nil {
		t.Fatalf("key in the copy: %v", err)
	}
	if cs.serverReads != 0 {
		t.Fatalf("hit in the copy made %d server reads, want 0", cs.serverReads)
	}
	if _, err := s.Password("repo-2"); err != nil {
		t.Fatalf("key missing from the copy: %v", err)
	}
	if cs.serverReads != 1 {
		t.Fatalf("miss in the copy made %d server reads, want 1", cs.serverReads)
	}
	if _, err := s.Password("nope"); !errors.Is(err, ErrNoKey) {
		t.Fatalf("missing key error = %v, want ErrNoKey", err)
	}
	if cs.serverReads != 2 {
		t.Fatalf("miss for an unknown key made %d server reads in total, want 2", cs.serverReads)
	}
}

// The paths of a storage come from the copy on this device while it is recent.
func TestBackupPathsReadTheCopy(t *testing.T) {
	src := newFakeSource("device-a")
	seed := newSourceStore(src)
	for id, storage := range map[string]string{"repo-1": "conn-a", "repo-2": "conn-b"} {
		if err := seed.PutSettings(id, BackupSettings{Connection: storage, Path: "path/" + id}); err != nil {
			t.Fatal(err)
		}
	}
	personal, err := src.Read("", true)
	if err != nil {
		t.Fatal(err)
	}
	cs := &copySource{fakeSource: src, copy: map[string]Keys{"": personal}}
	paths, err := newSourceStore(cs).BackupPaths("conn-b")
	if err != nil || len(paths) != 1 || paths[0] != "path/repo-2" {
		t.Fatalf("paths = %v, %v", paths, err)
	}
	if cs.serverReads != 0 {
		t.Fatalf("%d server reads, want 0", cs.serverReads)
	}
}

// forgetKey true also drops the access key, as a deletion marker in the bundle.
func TestForgetBackupWithKeyMarksKey(t *testing.T) {
	src := newFakeSource("device-a")
	s := newSourceStore(src)
	if err := s.CreatePassword("repo-4"); err != nil {
		t.Fatal(err)
	}
	if err := s.PutSettings("repo-4", BackupSettings{Name: "Gone"}); err != nil {
		t.Fatal(err)
	}
	if err := s.ForgetBackup("repo-4", true); err != nil {
		t.Fatal(err)
	}
	if s.Has("repo-4") {
		t.Fatal("forgetKey true left the access key usable")
	}
	if entry := src.scopes[""].BackupKeys["repo-4"]; !entry.Deleted || entry.At == 0 {
		t.Fatalf("access key entry = %+v, want a deletion marker", entry)
	}
	if _, found, _ := s.Settings("repo-4"); found {
		t.Fatal("settings still found after forget")
	}
}

// Without an account the vault holds the key and the settings; forgetKey drops both.
func TestForgetBackupWithoutAccountUsesVault(t *testing.T) {
	s, _ := openTestStore(t)
	if err := s.CreatePassword("repo-v"); err != nil {
		t.Fatal(err)
	}
	if err := s.PutSettings("repo-v", BackupSettings{Name: "Local"}); err != nil {
		t.Fatal(err)
	}
	if err := s.ForgetBackup("repo-v", false); err != nil {
		t.Fatal(err)
	}
	if !s.Has("repo-v") {
		t.Fatal("forgetKey false removed the vault's access key")
	}
	if err := s.ForgetBackup("repo-v", true); err != nil {
		t.Fatal(err)
	}
	if s.Has("repo-v") {
		t.Fatal("forgetKey true left the vault's access key")
	}
}

// TestDeletePlanAndForgetDeletedBackup: deleting the account reaches every
// personal backup at a storage and on this device's disk, counts the ones on
// another device's disk, and may forget another device's deleted backup.
func TestDeletePlanAndForgetDeletedBackup(t *testing.T) {
	src := newFakeSource("device-b")
	s := newSourceStore(src)
	put := func(id string, set BackupSettings) {
		t.Helper()
		if err := s.PutPassword(id, "key-"+id); err != nil {
			t.Fatal(err)
		}
		if err := s.PutSettings(id, set); err != nil {
			t.Fatal(err)
		}
	}
	put("theirs-drive", BackupSettings{Name: "Phone", Connection: "conn-g", StorageType: "drive", StorageName: "Google Drive"})
	put("theirs-disk", BackupSettings{Name: "Phone disk", StorageType: "local"})
	src.device = "device-a"
	put("mine-r2", BackupSettings{Name: "Docs", Connection: "conn-r", StorageType: "s3"})
	put("mine-disk", BackupSettings{Name: "Local"})

	targets, storages, otherDevices, err := s.DeletePlan()
	if err != nil {
		t.Fatal(err)
	}
	var ids []string
	for _, target := range targets {
		ids = append(ids, target.ID)
	}
	if got := strings.Join(ids, ","); got != "mine-disk,mine-r2,theirs-drive" {
		t.Fatalf("targets = %s", got)
	}
	if got := strings.Join(storages, ","); got != "Google Drive,This device,s3" {
		t.Fatalf("storages = %s", got)
	}
	if otherDevices != 1 {
		t.Fatalf("other devices = %d, want 1", otherDevices)
	}

	if err := s.ForgetBackup("theirs-drive", true); !errors.Is(err, ErrNotOwner) {
		t.Fatalf("forget another device's backup: %v, want ErrNotOwner", err)
	}
	if err := s.ForgetDeletedBackup("theirs-drive"); err != nil {
		t.Fatal(err)
	}
	if s.Has("theirs-drive") {
		t.Fatal("the deleted backup keeps its key")
	}
	if targets, _, _, _ = s.DeletePlan(); len(targets) != 2 {
		t.Fatalf("targets after one was forgotten = %+v", targets)
	}
}
