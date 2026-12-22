//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

// keptPin is a pin as the app reads it (KeptPin in location_models.dart).
type keptPin struct {
	ID       string `json:"id"`
	Location string `json:"location"`
	Kind     string `json:"kind"`
	State    string `json:"state"`
	Bytes    int64  `json:"bytes"`
}

// pinIn returns the pin of a FilesPin answer.
func pinIn(t *testing.T, env locationsEnvelope) keptPin {
	t.Helper()
	var data struct {
		Pin keptPin `json:"pin"`
	}
	if err := json.Unmarshal(env.Data, &data); err != nil || data.Pin.ID == "" {
		t.Fatalf("no pin in %s (%s: %s)", env.Data, env.Code, env.Error)
	}
	return data.Pin
}

func pinsNow(t *testing.T) (pins []keptPin, limit int64) {
	t.Helper()
	var out struct {
		Pins  []keptPin `json:"pins"`
		Limit int64     `json:"limit_bytes"`
	}
	if err := json.Unmarshal(decodeLocations(t, FilesPins()).Data, &out); err != nil {
		t.Fatal(err)
	}
	return out.Pins, out.Limit
}

func startQueue(t *testing.T) {
	t.Helper()
	if env := decodeLocations(t, TransfersStart()); !env.Success {
		t.Fatal(env.Error)
	}
	t.Cleanup(func() { TransfersStop() })
}

func pinItem(t *testing.T, id string) keptPin {
	t.Helper()
	return pinIn(t, decodeLocations(t, FilesPin(filesJSON(t, map[string]any{"id": id}))))
}

func unpinItem(t *testing.T, id string) locationsEnvelope {
	t.Helper()
	return decodeLocations(t, FilesUnpin(filesJSON(t, map[string]any{"id": id})))
}

// webdavConnection is a storage that the test can switch off. root holds its files.
func webdavConnection(t *testing.T, remote string) (base, root string, off func()) {
	t.Helper()
	root = t.TempDir()
	srv := httptest.NewServer(&webdav.Handler{FileSystem: webdav.Dir(root), LockSystem: webdav.NewMemLS()})
	t.Cleanup(srv.Close)
	fsconfig.FileSetValue(remote, "type", "webdav")
	fsconfig.FileSetValue(remote, "url", srv.URL)
	fsconfig.FileSetValue(remote, "vendor", "other")
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(remote) })
	wait, rest := storageWait, storageRest
	storageWait, storageRest = 500*time.Millisecond, 0
	t.Cleanup(func() { storageWait, storageRest = wait, rest })
	return "conn:" + locations.ConnectionToken(remote), root, srv.Close
}

func writeTestFile(t *testing.T, name, body string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(name), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(name, []byte(body), 0o644); err != nil {
		t.Fatal(err)
	}
}

// openLocal opens an item as the app does and returns the text of the copy.
func openLocal(t *testing.T, id string) (body string, env locationsEnvelope) {
	t.Helper()
	env = decodeLocations(t, LocationsLocalCopy(filesJSON(t, map[string]any{"id": id})))
	if !env.Success {
		return "", env
	}
	var got locations.LocalCopy
	if err := json.Unmarshal(env.Data, &got); err != nil {
		t.Fatal(err)
	}
	b, err := os.ReadFile(got.Path)
	if err != nil {
		t.Fatal(err)
	}
	if strings.HasPrefix(got.Path, pinRoot()) {
		t.Errorf("the app got the kept copy itself, which another app could change: %s", got.Path)
	}
	return string(b), env
}

func TestPinLimitNeedsTheField(t *testing.T) {
	filesEnv(t)
	if env := decodeLocations(t, FilesSetPinLimit(`{"limit_bytes":20000000000}`)); !env.Success {
		t.Fatal(env.Error)
	}
	if env := decodeLocations(t, FilesSetPinLimit(`{"bytes":5}`)); env.Code != "INVALID_INPUT" {
		t.Errorf("a limit without limit_bytes: %q, want INVALID_INPUT", env.Code)
	}
	if _, limit := pinsNow(t); limit != 20000000000 {
		t.Fatalf("limit = %d, want the 20 GB that were set", limit)
	}
}

// The app keeps the pin's ID and stops keeping the item with it.
func TestUnpinTakesThePinID(t *testing.T) {
	filesEnv(t)
	base := memoryConnection(t, "syncter-pin-id", "keep/note.txt", "hello")
	pin := pinItem(t, base+"/keep/note.txt")
	if pin.Location != base+"/keep/note.txt" || pin.Kind != "file" || pin.State != "pending" || pin.Bytes != 5 {
		t.Errorf("pin = %+v", pin)
	}
	env := unpinItem(t, pin.ID)
	if !env.Success || !strings.Contains(string(env.Data), `"removed":true`) {
		t.Fatalf("unpin by ID: %s %s (%s)", env.Data, env.Error, env.Code)
	}
	if pins, _ := pinsNow(t); len(pins) != 0 {
		t.Fatalf("still kept: %+v", pins)
	}
	if env := unpinItem(t, pin.ID); env.Code != "NOT_FOUND" {
		t.Errorf("second unpin: %q, want NOT_FOUND", env.Code)
	}
}

func TestUnpinInsideKeptFolderNamesTheFolder(t *testing.T) {
	filesEnv(t)
	base := memoryConnection(t, "syncter-pin-child", "trips/rome/map.txt", "map")
	pinItem(t, base+"/trips/rome")
	env := unpinItem(t, base+"/trips/rome/map.txt")
	if env.Code != "KEPT_WITH_FOLDER" || !strings.Contains(env.Error, `"rome"`) {
		t.Fatalf("unpin of an item in a kept folder: %q %q", env.Code, env.Error)
	}
	if pins, _ := pinsNow(t); len(pins) != 1 {
		t.Fatalf("the folder is not kept any more: %+v", pins)
	}
}

// Stop keeping while the copy runs: the pin and its files stay gone.
func TestUnpinWhileTheCopyRuns(t *testing.T) {
	filesEnv(t)
	started := make(chan struct{}, 1)
	prev := folderSyncRun
	SetFolderSyncRunner(func(ctx context.Context, st *store.Store, pairID string, dryRun bool) (store.SyncRun, error) {
		started <- struct{}{}
		<-ctx.Done()
		time.Sleep(100 * time.Millisecond) // a real copy needs a moment to stop
		return store.SyncRun{}, ctx.Err()
	})
	t.Cleanup(func() { folderSyncRun = prev })
	base := memoryConnection(t, "syncter-pin-stop", "docs/one.txt", "one")
	startQueue(t)
	pin := pinItem(t, base+"/docs")
	<-started
	if env := unpinItem(t, pin.ID); !env.Success {
		t.Fatalf("unpin: %s", env.Error)
	}
	if pins, _ := pinsNow(t); len(pins) != 0 {
		t.Fatalf("the pin is back: %+v", pins)
	}
	if left, _ := os.ReadDir(pinRoot()); len(left) != 0 {
		t.Fatalf("copy left behind: %v", left)
	}
}

// A copy that failed is made again when the person keeps the item again.
func TestKeepAgainRetriesAFailedCopy(t *testing.T) {
	filesEnv(t)
	base, root, _ := webdavConnection(t, "syncter-pin-retry")
	note := filepath.Join(root, "note.txt")
	writeTestFile(t, note, "hello")
	pinItem(t, base+"/note.txt")
	if err := os.Remove(note); err != nil {
		t.Fatal(err)
	}
	startQueue(t)
	waitPinState(t, "failed")

	writeTestFile(t, note, "hello")
	if pin := pinItem(t, base+"/note.txt"); pin.State == "failed" {
		t.Fatal("keeping the item again did not start its copy")
	}
	waitPinState(t, "pinned")
	if pins, _ := pinsNow(t); len(pins) != 1 {
		t.Fatalf("pins = %+v, want one", pins)
	}
}

// A pin that waits for room starts when another one goes.
func TestUnpinMakesRoomForAWaitingPin(t *testing.T) {
	filesEnv(t)
	base := memoryConnection(t, "syncter-pin-room", "a.txt", "12345")
	memoryConnection(t, "syncter-pin-room", "b.txt", "12345")
	if env := decodeLocations(t, FilesSetPinLimit(`{"limit_bytes":6}`)); !env.Success {
		t.Fatal(env.Error)
	}
	startQueue(t)
	first := pinItem(t, base+"/a.txt")
	waitPinState(t, "pinned")
	second := pinItem(t, base+"/b.txt")
	if pins, _ := pinsNow(t); pins[1].State != "pending" {
		t.Fatalf("second pin = %+v, want it to wait for room", pins[1])
	}
	if env := unpinItem(t, first.ID); !env.Success {
		t.Fatal(env.Error)
	}
	waitPinState(t, "pinned")
	if pins, _ := pinsNow(t); pins[0].ID != second.ID {
		t.Fatalf("kept: %+v", pins)
	}
}

// A kept folder is a mirror on a timer, and its pair names the storage by its
// remote. A pair from before that is changed when the queue starts.
func TestKeptFolderPairIsAMirrorOnATimer(t *testing.T) {
	filesEnv(t)
	base := memoryConnection(t, "syncter-pin-pair", "docs/one.txt", "one")
	pin := pinItem(t, base+"/docs")
	check := func(when string) store.SyncPair {
		t.Helper()
		st, err := openDriveStore()
		if err != nil {
			t.Fatal(err)
		}
		defer st.Close()
		p, err := st.SyncPair("pin-" + pin.ID)
		if err != nil {
			t.Fatal(err)
		}
		src := pinPairSources(p)
		if p.Mode != "mirror" || p.ScheduleType != "interval" || p.IntervalMinutes != 60 || !p.TrashEnabled ||
			len(src) != 1 || src[0].ConnectionID != "" || src[0].RemoteName != "syncter-pin-pair" || src[0].Path != "docs" {
			t.Fatalf("%s: pair = %+v, sources %+v", when, p, src)
		}
		return p
	}
	pair := check("new pin")

	pair.Mode, pair.ScheduleType, pair.IntervalMinutes, pair.TrashEnabled = "copy", "manual", 0, false
	pair.Sources, _ = json.Marshal([]drive.PairEndpoint{{Kind: "remote", ConnectionID: "0123", RemoteName: "syncter-pin-pair", Path: "docs"}})
	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	if err := st.SaveSyncPair(pair); err != nil {
		t.Fatal(err)
	}
	st.Close()
	writeTestFile(t, filepath.Join(pinRoot(), "pgone", "old.txt"), "left by a stopped copy")
	readyPins()
	check("after the start")
	if _, err := os.Stat(filepath.Join(pinRoot(), "pgone")); !os.IsNotExist(err) {
		t.Errorf("a copy without a pin is still there: %v", err)
	}
}

// Without the storage, kept items open and list from their copies, in Files and
// on the drive. Other items report an error.
func TestKeptItemsWorkOffline(t *testing.T) {
	filesEnv(t)
	b7FakeSyncRunner(t)
	base, root, off := webdavConnection(t, "syncter-pin-offline")
	writeTestFile(t, filepath.Join(root, "work", "docs", "one.txt"), "one")
	writeTestFile(t, filepath.Join(root, "work", "docs", "sub", "two.txt"), "two")
	writeTestFile(t, filepath.Join(root, "work", "plan.txt"), "plan")
	writeTestFile(t, filepath.Join(root, "work", "other.txt"), "other")
	startQueue(t)
	pinItem(t, base+"/work/docs")
	pinItem(t, base+"/work/plan.txt")
	waitFor(t, "both copies", func() bool {
		pins, _ := pinsNow(t)
		return len(pins) == 2 && pins[0].State == "pinned" && pins[1].State == "pinned"
	})
	if items, offline := listAll(t, base+"/work"); offline || len(items) != 3 {
		t.Fatalf("online listing: %v, offline=%v", items, offline)
	}
	off()
	locations.Default.ForgetAll() // as after a restart

	if got, env := openLocal(t, base+"/work/docs/sub/two.txt"); got != "two" {
		t.Errorf("offline open in a kept folder = %q (%s)", got, env.Code)
	}
	if got, env := openLocal(t, base+"/work/plan.txt"); got != "plan" {
		t.Errorf("offline open of a kept file = %q (%s)", got, env.Code)
	}
	if _, env := openLocal(t, base+"/work/other.txt"); env.Success {
		t.Error("an item that is not kept opened without its storage")
	}
	for folder, want := range map[string]string{"": "work", "/work": "docs plan.txt", "/work/docs": "one.txt sub"} {
		names, offline := listAll(t, base+folder)
		if strings.Join(names, " ") != want || !offline {
			t.Errorf("offline listing of %q = %v (offline=%v), want %s", folder, names, offline, want)
		}
	}

	ctx := context.Background()
	entries, err := driveFiles{}.List(ctx, base+"/work/docs")
	if err != nil || len(entries) != 2 {
		t.Errorf("drive list = %v, %v", entries, err)
	}
	if e, err := (driveFiles{}).Stat(ctx, base+"/work/plan.txt"); err != nil || e.Size != 4 || e.IsDir {
		t.Errorf("drive stat = %+v, %v", e, err)
	}
	if e, err := (driveFiles{}).Stat(ctx, base+"/work"); err != nil || !e.IsDir {
		t.Errorf("drive stat of the folder above = %+v, %v", e, err)
	}
	rc, err := driveFiles{}.Open(ctx, base+"/work/plan.txt", 2)
	if err != nil {
		t.Fatalf("drive open: %v", err)
	}
	defer rc.Close()
	if b, _ := io.ReadAll(rc); string(b) != "an" {
		t.Errorf("drive read from byte 2 = %q", b)
	}
}

// listAll lists a folder and returns its names and whether the answer says that
// only kept items are in it.
func listAll(t *testing.T, id string) (names []string, offline bool) {
	t.Helper()
	env := decodeLocations(t, LocationsListStart(filesJSON(t, map[string]any{"id": id})))
	var start struct {
		ID string `json:"listing_id"`
	}
	if !env.Success || json.Unmarshal(env.Data, &start) != nil {
		t.Fatalf("list %s: %s", id, env.Error)
	}
	for {
		env := decodeLocations(t, LocationsListNext(start.ID))
		var out struct {
			Items   []locations.Item `json:"items"`
			Done    bool             `json:"done"`
			Offline bool             `json:"offline"`
		}
		if !env.Success || json.Unmarshal(env.Data, &out) != nil {
			t.Fatalf("list %s: %s", id, env.Error)
		}
		for _, it := range out.Items {
			names = append(names, it.Name)
		}
		if out.Done {
			return names, out.Offline
		}
	}
}

// A kept file that changed on the storage opens in its new form, and its copy is
// brought up to date.
func TestKeptFileThatChangedIsRefreshed(t *testing.T) {
	filesEnv(t)
	base, root, _ := webdavConnection(t, "syncter-pin-fresh")
	note := filepath.Join(root, "note.txt")
	writeTestFile(t, note, "old")
	startQueue(t)
	pin := pinItem(t, base+"/note.txt")
	waitPinState(t, "pinned")

	writeTestFile(t, note, "newer text")
	if got, env := openLocal(t, base+"/note.txt"); got != "newer text" {
		t.Fatalf("opened %q (%s), want the text on the storage", got, env.Code)
	}
	waitFor(t, "the copy to be refreshed", func() bool {
		b, _ := os.ReadFile(filepath.Join(pinRoot(), pin.ID, "note.txt"))
		return string(b) == "newer text"
	})
}

// A storage that takes the request and never answers counts as out of reach.
func TestKeptFileOpensWhenTheStorageHangs(t *testing.T) {
	filesEnv(t)
	base, root, _ := webdavConnection(t, "syncter-pin-hang")
	writeTestFile(t, filepath.Join(root, "note.txt"), "hello")
	startQueue(t)
	pinItem(t, base+"/note.txt")
	waitPinState(t, "pinned")

	release := make(chan struct{})
	hang := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) { <-release }))
	defer hang.Close()
	defer close(release)
	fsconfig.FileSetValue("syncter-pin-hang", "url", hang.URL)
	begin := time.Now()
	if got, env := openLocal(t, base+"/note.txt"); got != "hello" {
		t.Fatalf("opened %q (%s)", got, env.Code)
	}
	if d := time.Since(begin); d > 3*time.Second {
		t.Errorf("it took %v", d)
	}
}
