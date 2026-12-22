package drive

import (
	"context"
	"errors"
	"io"
	"net/http"
	"strconv"
	"strings"
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

// servedDrive starts a drive over files and returns a way to send it requests.
func servedDrive(t *testing.T, files Files) (*Drive, func(method, path string, hdr map[string]string, body string) (int, string)) {
	t.Helper()
	d, secrets, _ := newTestDrive(t, testCatalog(), files)
	withFakeDesktop(d)
	mustStart(t, d)
	d.SetLease(true)
	st, _ := d.Status()
	base := "http://127.0.0.1:" + strconv.Itoa(st.Port)
	secret := mustSecret(t, secrets)
	return d, func(method, path string, hdr map[string]string, body string) (int, string) {
		t.Helper()
		req, err := http.NewRequest(method, base+path, strings.NewReader(body))
		if err != nil {
			t.Fatal(err)
		}
		req.SetBasicAuth(DriveUser, secret)
		for k, v := range hdr {
			if k == "Destination" {
				v = base + v
			}
			req.Header.Set(k, v)
		}
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		defer resp.Body.Close()
		b, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, string(b)
	}
}

// photos is the Location of the test connection.
func photos() string {
	return locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(testRemote)}.Format()
}

// failingFiles is a storage that does not answer while down is set.
type failingFiles struct {
	*memFiles
	mu   sync.Mutex
	down bool
}

func (f *failingFiles) err() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.down {
		return &Error{Code: "IO_ERROR", Message: "the storage did not complete the operation"}
	}
	return nil
}

func (f *failingFiles) Stat(ctx context.Context, id string) (Entry, error) {
	if err := f.err(); err != nil {
		return Entry{}, err
	}
	return f.memFiles.Stat(ctx, id)
}

func (f *failingFiles) List(ctx context.Context, id string) ([]Entry, error) {
	if err := f.err(); err != nil {
		return nil, err
	}
	return f.memFiles.List(ctx, id)
}

const lockBody = `<?xml version="1.0"?><D:lockinfo xmlns:D="DAV:"><D:lockscope><D:exclusive/></D:lockscope><D:locktype><D:write/></D:locktype></D:lockinfo>`

// While the storage does not answer, no request may take a file as missing.
func TestStorageThatDoesNotAnswerIs503(t *testing.T) {
	mem := newMemFiles()
	mem.files[photos()+"#report.docx"] = "the whole document"
	mem.files[photos()+"#b.docx"] = "another"
	files := &failingFiles{memFiles: mem, down: true}
	_, do := servedDrive(t, files)
	for _, c := range []struct {
		method string
		hdr    map[string]string
		body   string
	}{
		{"LOCK", nil, lockBody},
		{"PROPFIND", map[string]string{"Depth": "0"}, ""},
		{"GET", nil, ""},
		{"DELETE", nil, ""},
		{"MOVE", map[string]string{"Destination": "/Connections/Photos/b.docx", "Overwrite": "T"}, ""},
		{"COPY", map[string]string{"Destination": "/Connections/Photos/b.docx", "Overwrite": "T"}, ""},
	} {
		if code, _ := do(c.method, "/Connections/Photos/report.docx", c.hdr, c.body); code != http.StatusServiceUnavailable {
			t.Errorf("%s answered %d, want 503", c.method, code)
		}
	}
	if code, body := do("PROPFIND", "/Connections/Photos/", map[string]string{"Depth": "1"}, ""); code != http.StatusServiceUnavailable {
		t.Errorf("a folder that cannot be listed answered %d %s", code, body)
	}
	if mem.files[photos()+"#report.docx"] != "the whole document" || mem.files[photos()+"#b.docx"] != "another" {
		t.Fatalf("files changed: %v", mem.files)
	}
	files.mu.Lock()
	files.down = false
	files.mu.Unlock()
	if code, _ := do("LOCK", "/Connections/Photos/new.docx", nil, lockBody); code != http.StatusCreated {
		t.Errorf("LOCK of a new file answered %d, want 201", code)
	}
	if code, _ := do("LOCK", "/Connections/Photos/report.docx", nil, lockBody); code != http.StatusOK {
		t.Errorf("LOCK of a file answered %d, want 200", code)
	}
	if mem.files[photos()+"#report.docx"] != "the whole document" {
		t.Fatal("LOCK changed the file")
	}
}

func TestMoveOntoTheSameFileKeepsIt(t *testing.T) {
	mem := newMemFiles()
	mem.files[photos()+"#a.txt"] = "only copy"
	_, do := servedDrive(t, mem)
	for _, method := range []string{"MOVE", "COPY"} {
		code, _ := do(method, "/Connections/Photos/a.txt", map[string]string{"Destination": "/Connections/PHOTOS/a.txt", "Overwrite": "T"}, "")
		if code != http.StatusForbidden || mem.files[photos()+"#a.txt"] != "only copy" {
			t.Fatalf("%s answered %d; files %v", method, code, mem.files)
		}
	}
}

func TestMoveIntoItselfIsRefused(t *testing.T) {
	mem := newMemFiles()
	mem.dirs[photos()+"#box"] = true
	_, do := servedDrive(t, mem)
	for _, method := range []string{"MOVE", "COPY"} {
		if code, _ := do(method, "/Connections/Photos/box", map[string]string{"Destination": "/Connections/Photos/box/in"}, ""); code != http.StatusForbidden {
			t.Errorf("%s of a folder into itself answered %d", method, code)
		}
	}
}

// refusingFiles cannot replace an item.
type refusingFiles struct{ *memFiles }

func (r *refusingFiles) Replace(context.Context, string, string) error {
	return &Error{Code: "PROTECTED_FOLDER", Message: "no"}
}

func TestMoveThatFailsKeepsTheTarget(t *testing.T) {
	mem := newMemFiles()
	mem.files[photos()+"#a.txt"] = "a"
	mem.files[photos()+"#b.txt"] = "b"
	_, do := servedDrive(t, &refusingFiles{mem})
	code, _ := do("MOVE", "/Connections/Photos/a.txt", map[string]string{"Destination": "/Connections/Photos/b.txt", "Overwrite": "T"}, "")
	if code != http.StatusForbidden || mem.files[photos()+"#b.txt"] != "b" || mem.files[photos()+"#a.txt"] != "a" {
		t.Fatalf("MOVE answered %d; files %v", code, mem.files)
	}
}

func TestMoveReplacesTheTarget(t *testing.T) {
	mem := newMemFiles()
	mem.files[photos()+"#a.txt"] = "a"
	mem.files[photos()+"#b.txt"] = "b"
	_, do := servedDrive(t, mem)
	code, _ := do("MOVE", "/Connections/Photos/a.txt", map[string]string{"Destination": "/Connections/Photos/b.txt", "Overwrite": "T"}, "")
	if code != http.StatusNoContent || mem.files[photos()+"#b.txt"] != "a" || len(mem.files) != 1 {
		t.Fatalf("MOVE answered %d; files %v", code, mem.files)
	}
}

func TestRenameUnderADriveNameWithSpaces(t *testing.T) {
	mem := newMemFiles()
	mem.files[photos()+"#caf\u00e9 1.txt"] = "x"
	d, do := servedDrive(t, mem)
	if _, err := d.Rename("Work files"); err != nil {
		t.Fatal(err)
	}
	code, body := do("MOVE", "/Work%20files/Connections/Photos/caf%C3%A9%201.txt", map[string]string{
		"Destination": "/Work%20files/Connections/Photos/caf%C3%A9%202.txt"}, "")
	if code/100 != 2 || mem.files[photos()+"#caf\u00e9 2.txt"] != "x" {
		t.Fatalf("rename answered %d %s; files %v", code, body, mem.files)
	}
}

func TestCopyOutOfABackup(t *testing.T) {
	mem := newMemFiles()
	snap := locations.ID{Kind: locations.KindSnap, Head: testRepoKey, Snapshot: testSnapHexB}.Format()
	mem.files[snap+"#notes.txt"] = "from the backup"
	_, do := servedDrive(t, mem)
	code, body := do("COPY", "/Backups/Laptop/Latest/notes.txt", map[string]string{"Destination": "/Connections/Photos/notes.txt"}, "")
	if code/100 != 2 || mem.files[photos()+"#notes.txt"] != "from the backup" {
		t.Fatalf("COPY answered %d %s", code, body)
	}
	if code, _ := do("MOVE", "/Backups/Laptop/Latest/notes.txt", map[string]string{"Destination": "/Connections/Photos/n.txt"}, ""); code != http.StatusForbidden {
		t.Fatalf("MOVE out of a backup answered %d, want 403", code)
	}
	if code, _ := do("COPY", "/Connections/Photos/notes.txt", map[string]string{"Destination": "/Backups/Laptop/Latest/n.txt"}, ""); code != http.StatusForbidden {
		t.Fatalf("COPY into a backup answered %d, want 403", code)
	}
}

func TestAnswersCarryTheRequestedFolder(t *testing.T) {
	mem := newMemFiles()
	mem.files[photos()+"#a.txt"] = "x"
	d, do := servedDrive(t, mem)
	for _, base := range []string{"", "/Syncter", "/" + mustSecretOf(t, d) + "/Syncter"} {
		_, body := do("PROPFIND", base+"/Connections/Photos/", map[string]string{"Depth": "1"}, "")
		for _, href := range []string{base + "/Connections/Photos/", base + "/Connections/Photos/a.txt"} {
			if !strings.Contains(body, "<D:href>"+href+"</D:href>") {
				t.Errorf("listing under %q has no address %s", base, strings.ReplaceAll(href, mustSecretOf(t, d), "<secret>"))
			}
		}
	}
}

// countingFiles counts the calls that reach the storage.
type countingFiles struct {
	*memFiles
	mu                sync.Mutex
	stat, list, opens int
}

func (c *countingFiles) add(n *int) {
	c.mu.Lock()
	*n++
	c.mu.Unlock()
}

func (c *countingFiles) Stat(ctx context.Context, id string) (Entry, error) {
	c.add(&c.stat)
	return c.memFiles.Stat(ctx, id)
}

func (c *countingFiles) List(ctx context.Context, id string) ([]Entry, error) {
	c.add(&c.list)
	return c.memFiles.List(ctx, id)
}

func (c *countingFiles) Open(ctx context.Context, id string, off int64) (io.ReadCloser, error) {
	c.add(&c.opens)
	return c.memFiles.Open(ctx, id, off)
}

func TestFolderListingAsksTheStorageOnce(t *testing.T) {
	mem := newMemFiles()
	mem.dirs[photos()+"#dir"] = true
	for i := range 100 {
		mem.files[photos()+"#dir/file"+strconv.Itoa(i)+".data1"] = "x"
	}
	for i := range 10 {
		mem.dirs[photos()+"#dir/sub"+strconv.Itoa(i)] = true
	}
	files := &countingFiles{memFiles: mem}
	_, do := servedDrive(t, files)
	code, body := do("PROPFIND", "/Connections/Photos/dir/", map[string]string{"Depth": "1"}, "")
	if code != http.StatusMultiStatus || strings.Count(body, "<D:response>") != 111 {
		t.Fatalf("listing answered %d with %d entries", code, strings.Count(body, "<D:response>"))
	}
	if files.stat != 1 || files.list != 1 || files.opens != 0 {
		t.Fatalf("one listing made %d lookups, %d listings and %d reads", files.stat, files.list, files.opens)
	}
}

// countingCatalog counts how often a backup's snapshots are read.
type countingCatalog struct {
	*fakeCatalog
	reads int
}

func (c *countingCatalog) Snapshots(ctx context.Context, key string) ([]Snapshot, error) {
	c.reads++
	return c.fakeCatalog.Snapshots(ctx, key)
}

func TestSnapshotListIsReadOnceForAFewLookups(t *testing.T) {
	cat := &countingCatalog{fakeCatalog: testCatalog()}
	d, _, _ := newTestDrive(t, cat, newMemFiles())
	for range 5 {
		if _, err := d.place(context.Background(), []string{"Backups", "Laptop", "Latest"}); err != nil {
			t.Fatal(err)
		}
	}
	if cat.reads != 1 {
		t.Fatalf("5 lookups read the snapshots %d times", cat.reads)
	}
}

// brokenFiles stops in the middle of a file, as a dropped connection does.
type brokenFiles struct{ *memFiles }

func (b *brokenFiles) Open(context.Context, string, int64) (io.ReadCloser, error) {
	return io.NopCloser(io.MultiReader(strings.NewReader("first half "), brokenEnd{})), nil
}

type brokenEnd struct{}

func (brokenEnd) Read([]byte) (int, error) { return 0, io.ErrUnexpectedEOF }

func TestCopyWithABrokenSourceKeepsTheTarget(t *testing.T) {
	mem := newMemFiles()
	mem.files[photos()+"#a.txt"] = "first half second half"
	mem.files[photos()+"#b.txt"] = "the old b"
	_, do := servedDrive(t, &brokenFiles{mem})
	code, _ := do("COPY", "/Connections/Photos/a.txt", map[string]string{"Destination": "/Connections/Photos/b.txt", "Overwrite": "T"}, "")
	if code < 400 || mem.files[photos()+"#b.txt"] != "the old b" {
		t.Fatalf("COPY answered %d; b.txt now holds %q", code, mem.files[photos()+"#b.txt"])
	}
}

func TestMountIsUsedAgainWhileTheDesktopHasIt(t *testing.T) {
	d, secrets, _ := newTestDrive(t, testCatalog(), newMemFiles())
	desktop := withFakeDesktop(d)
	mustStart(t, d)
	d.SetLease(true)
	if _, err := d.Mount(); err != nil {
		t.Fatal(err)
	}
	desktop.letter = "Z:"
	res, err := d.Mount()
	if err != nil || res.DriveLetter != "Z:" || len(desktop.mounts) != 1 {
		t.Fatalf("second open mounted again: %+v %v, mounts %v", res, err, desktop.mounts)
	}

	// A new secret makes the old mount useless: it goes before the new one.
	d.SetLease(false)
	if err := secrets.Save(strings.Repeat("ab", 32)); err != nil {
		t.Fatal(err)
	}
	d.SetLease(true)
	if _, err := d.Mount(); err != nil {
		t.Fatal(err)
	}
	if desktop.unmounts != 1 || len(desktop.mounts) != 2 {
		t.Fatalf("mounts %v, unmounts %d", desktop.mounts, desktop.unmounts)
	}
}

func TestStopUnmountsWhileTheServerStillAnswers(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	withFakeDesktop(d)
	served := false
	d.mountOS.unmount = func(string) error {
		served = d.Serving()
		return errors.New("busy")
	}
	mustStart(t, d)
	d.SetLease(true)
	if _, err := d.Stop(); err != nil {
		t.Fatal(err)
	}
	if !served {
		t.Fatal("the server stopped before the desktop let go of the drive")
	}
	if d.Serving() {
		t.Fatal("the server still runs")
	}
}
