//go:build !js

package engine

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// lookupLive runs LocationsLiveItem for id and returns exists and the ID.
func lookupLive(t *testing.T, id string) (bool, string) {
	t.Helper()
	body, _ := json.Marshal(map[string]any{"id": id})
	env := decodeLocations(t, LocationsLiveItem(string(body)))
	if !env.Success {
		t.Fatalf("live item: %s (%s)", env.Error, env.Code)
	}
	var out struct {
		ID     string `json:"id"`
		Exists bool   `json:"exists"`
	}
	if err := json.Unmarshal(env.Data, &out); err != nil {
		t.Fatal(err)
	}
	return out.Exists, out.ID
}

// liveSetup backs up docs/a.txt from the home folder and returns the snapshot's
// Location ID for that file, the file's path and the repository root.
func liveSetup(t *testing.T) (snapID, file, root string) {
	t.Helper()
	home, _ := filesEnv(t)
	root = b7Repo(t)
	src := filepath.Join(home, "docs")
	if err := os.Mkdir(src, 0o755); err != nil {
		t.Fatal(err)
	}
	file = filepath.Join(src, "a.txt")
	if err := os.WriteFile(file, []byte("one"), 0o644); err != nil {
		t.Fatal(err)
	}
	b7Backup(t, src)
	snapID = b7Snapshots(t, root)[0].id.String()
	return snapID, file, root
}

// TestLocationsBackupTokenMatchesRepository checks the token is the one snap IDs use,
// and an unknown backup is NOT_FOUND.
func TestLocationsBackupTokenMatchesRepository(t *testing.T) {
	filesEnv(t)
	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	root := t.TempDir()
	if err := st.UpsertRepository(store.Repository{ID: "backup-live", Name: "live", Path: root, Type: "local"}); err != nil {
		t.Fatal(err)
	}
	st.Close()

	env := decodeLocations(t, LocationsBackupToken(`{"backup":"backup-live"}`))
	if !env.Success {
		t.Fatalf("token: %s (%s)", env.Error, env.Code)
	}
	var got struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(env.Data, &got); err != nil {
		t.Fatal(err)
	}
	if want := locations.RepositoryToken("local", root); got.Token != want {
		t.Fatalf("token = %q, want %q", got.Token, want)
	}
	if got.Token != drive.RepositoryKey(store.Repository{Path: root, Type: "local"}) {
		t.Fatal("token differs from the drive's repository key")
	}

	missing := decodeLocations(t, LocationsBackupToken(`{"backup":"no-such-backup"}`))
	if missing.Success || missing.Code != "NOT_FOUND" {
		t.Fatalf("unknown backup = %+v, want NOT_FOUND", missing)
	}
}

// TestLocationsLiveItemHit checks a file the snapshot made on this device maps to
// its local Location ID.
func TestLocationsLiveItemHit(t *testing.T) {
	snapID, file, root := liveSetup(t)
	ok, id := lookupLive(t, b7SnapLocation(root, snapID, b7SnapPath(filepath.Dir(file), "a.txt")))
	if !ok {
		t.Fatal("existing file not found")
	}
	want := locations.ID{Kind: locations.KindLocal, Head: "home", Rel: "docs/a.txt"}.Format()
	if id != want {
		t.Fatalf("id = %q, want %q", id, want)
	}
	body, _ := json.Marshal(map[string]any{"id": b7SnapLocation(root, snapID, b7SnapPath(filepath.Dir(file), "a.txt"))})
	var out struct {
		Size     int64  `json:"size"`
		Modified string `json:"modified"`
		IsFolder bool   `json:"is_folder"`
	}
	if err := json.Unmarshal(decodeLocations(t, LocationsLiveItem(string(body))).Data, &out); err != nil {
		t.Fatal(err)
	}
	info, err := os.Stat(file)
	if err != nil {
		t.Fatal(err)
	}
	if out.IsFolder || out.Size != info.Size() || out.Modified == "" {
		t.Fatalf("live item details = %+v, want size %d and a time", out, info.Size())
	}
}

// TestLocationsLiveItemDeletedFile checks a removed file answers exists false, with no ID.
func TestLocationsLiveItemDeletedFile(t *testing.T) {
	snapID, file, root := liveSetup(t)
	if err := os.Remove(file); err != nil {
		t.Fatal(err)
	}
	ok, id := lookupLive(t, b7SnapLocation(root, snapID, b7SnapPath(filepath.Dir(file), "a.txt")))
	if ok || id != "" {
		t.Fatalf("deleted file = %v %q, want false and no ID", ok, id)
	}
}

// TestLocationsLiveItemOtherHost checks a snapshot made on another host gives no live item.
func TestLocationsLiveItemOtherHost(t *testing.T) {
	snapID, file, root := liveSetup(t)
	old := deviceHostname
	deviceHostname = func() (string, error) { return "other-host", nil }
	t.Cleanup(func() { deviceHostname = old })
	ok, id := lookupLive(t, b7SnapLocation(root, snapID, b7SnapPath(filepath.Dir(file), "a.txt")))
	if ok || id != "" {
		t.Fatalf("other host = %v %q, want false and no ID", ok, id)
	}
}

// TestRestoreNameWithDateAndYear checks the restore name: day and short month,
// the year only for another year, then a counter.
func TestRestoreNameWithDateAndYear(t *testing.T) {
	home, _ := filesEnv(t)
	dst, err := locations.Resolve("local:home", engineSources{})
	if err != nil {
		t.Fatal(err)
	}
	ctx := t.Context()

	now := time.Now()
	got, err := datedName(ctx, dst, "a.txt", now)
	if err != nil {
		t.Fatal(err)
	}
	if want := "a (" + now.Format("2 Jan") + ").txt"; got != want {
		t.Fatalf("this year = %q, want %q", got, want)
	}

	old := time.Date(2020, time.November, 28, 12, 0, 0, 0, time.Local)
	got, err = datedName(ctx, dst, "a.txt", old)
	if err != nil {
		t.Fatal(err)
	}
	if want := "a (28 Nov 2020).txt"; got != want {
		t.Fatalf("other year = %q, want %q", got, want)
	}

	if err := os.WriteFile(filepath.Join(home, "a (28 Nov 2020).txt"), nil, 0o644); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(home, "a (28 Nov 2020 2).txt"), nil, 0o644); err != nil {
		t.Fatal(err)
	}
	got, err = datedName(ctx, dst, "a.txt", old)
	if err != nil {
		t.Fatal(err)
	}
	if want := "a (28 Nov 2020 3).txt"; got != want {
		t.Fatalf("with clashes = %q, want %q", got, want)
	}
}
