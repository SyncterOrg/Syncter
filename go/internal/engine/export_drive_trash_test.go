//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/trash"
)

// trashRecord is the fake trash: it records the paths and removes them, as a
// real move would.
type trashRecord struct{ paths []string }

// fakeTrash replaces the Files trash for one test. A non-nil err is returned
// instead of moving anything.
func fakeTrash(t *testing.T, err error) *trashRecord {
	t.Helper()
	rec := &trashRecord{}
	prev := locations.TrashFunc
	locations.TrashFunc = func(_ context.Context, p string) error {
		rec.paths = append(rec.paths, p)
		if err != nil {
			return err
		}
		return os.RemoveAll(p)
	}
	t.Cleanup(func() { locations.TrashFunc = prev })
	return rec
}

func TestDriveDeleteWithoutSystemTrashIsRefusedAndKeepsFile(t *testing.T) {
	setupDrive(t)
	src := t.TempDir()
	insertPair(t, "pair-nt", src, t.TempDir())
	keep := filepath.Join(src, "keep.txt")
	if err := os.WriteFile(keep, []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	fakeTrash(t, trash.ErrUnsupported)
	side := locations.ID{Kind: locations.KindPair, Head: "pair-nt", Side: "a0"}.Format()
	err := driveFiles{}.Remove(context.Background(), side+"/keep.txt", false)
	if de, ok := err.(*drive.Error); !ok || de.Code != "CAPABILITY_DENIED" {
		t.Fatalf("delete without trash = %v, want CAPABILITY_DENIED", err)
	}
	if _, err := os.Stat(keep); err != nil {
		t.Fatalf("file removed although trash is unsupported: %v", err)
	}
}

func TestDriveDeleteMissingLocalItemIsNotFound(t *testing.T) {
	setupDrive(t)
	insertPair(t, "pair-missing", t.TempDir(), t.TempDir())
	rec := fakeTrash(t, nil)
	side := locations.ID{Kind: locations.KindPair, Head: "pair-missing", Side: "a0"}.Format()
	err := driveFiles{}.Remove(context.Background(), side+"/none.txt", false)
	if de, ok := err.(*drive.Error); !ok || de.Code != "NOT_FOUND" {
		t.Fatalf("delete of missing item = %v, want NOT_FOUND", err)
	}
	if len(rec.paths) != 0 {
		t.Fatalf("trash called for a missing item: %v", rec.paths)
	}
}

// insertPairSides adds a local pair with several sources and destinations.
func insertPairSides(t *testing.T, id string, sources, dests []map[string]string) {
	t.Helper()
	s, _ := json.Marshal(sources)
	d, _ := json.Marshal(dests)
	insertRow(t, `INSERT INTO sync_pairs (id, repository_id, name, sources_json, destinations_json, created_at, updated_at)
		VALUES (?, 'repo-none', ?, ?, ?, 1, 1)`, id, "Pair "+id, string(s), string(d))
}

func TestDriveSecondSourceIsItsOwnFolder(t *testing.T) {
	setupDrive(t)
	first, second, dst := t.TempDir(), t.TempDir(), t.TempDir()
	insertPairSides(t, "pair-two",
		[]map[string]string{{"kind": "local", "localPath": first}, {"kind": "local", "localPath": second}},
		[]map[string]string{{"kind": "local", "localPath": dst}})
	ctx := context.Background()
	side := locations.ID{Kind: locations.KindPair, Head: "pair-two", Side: "a1"}.Format()
	if err := (driveFiles{}).Create(ctx, side+"/x.txt", strings.NewReader("two")); err != nil {
		t.Fatalf("write to second source: %v", err)
	}
	if data, _ := os.ReadFile(filepath.Join(second, "x.txt")); string(data) != "two" {
		t.Fatalf("second source not written: %q", data)
	}
	if _, err := os.Stat(filepath.Join(first, "x.txt")); !os.IsNotExist(err) {
		t.Fatalf("first source changed: %v", err)
	}
}

func TestDrivePairSideKeysAreBoundedByTheList(t *testing.T) {
	p := store.SyncPair{
		Sources:      json.RawMessage(`[{"kind":"local","localPath":"/a"},{"kind":"local","localPath":"/b"}]`),
		Destinations: json.RawMessage(`[{"kind":"local","localPath":"/c"}]`),
	}
	for _, key := range []string{"a0", "a1", "b0"} {
		if _, ok := drive.PairSide(p, key); !ok {
			t.Fatalf("side %s missing", key)
		}
	}
	for _, key := range []string{"a2", "b1", "c0", "a", "a-1"} {
		if _, ok := drive.PairSide(p, key); ok {
			t.Fatalf("side %s should not exist", key)
		}
	}
}

func TestParseDriveIDKeepsSideKey(t *testing.T) {
	id, err := parseDriveID("pair:pair-x/a1/docs/a.txt")
	if err != nil {
		t.Fatal(err)
	}
	if id.Side != "a1" || id.Head != "pair-x" || id.Rel != "docs/a.txt" {
		t.Fatalf("parsed = %+v", id)
	}
	if _, err := parseDriveID("pair:pair-x/c1"); err == nil {
		t.Fatal("side letter c accepted")
	}
	if id, err := parseDriveID("pair:pair-x/b/x"); err != nil || id.Side != "b0" {
		t.Fatalf("plain side b = %+v %v", id, err)
	}
}
