package drive

import (
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// fakeDesktop records the mount steps instead of touching the desktop.
type fakeDesktop struct {
	mounts     []string
	unmounts   int
	unmountErr error
	// letter is set while the desktop still has the last mount.
	letter string
	asked  int
}

func withFakeDesktop(d *Drive) *fakeDesktop {
	f := &fakeDesktop{}
	d.mountOS = mountFuncs{
		mount: func(_, _ string, port int, name string) (MountResult, error) {
			f.mounts = append(f.mounts, name)
			return MountResult{Method: "fake", Address: plainAddress(port)}, nil
		},
		unmount: func(string) error {
			f.unmounts++
			return f.unmountErr
		},
		mounted: func(mountState, int) (MountResult, bool) {
			f.asked++
			return MountResult{Method: "fake", DriveLetter: f.letter}, f.letter != ""
		},
	}
	return f
}

func codeOf(err error) string {
	var de *Error
	if errors.As(err, &de) {
		return de.Code
	}
	return ""
}

func TestValidateNameAcceptsUsableNames(t *testing.T) {
	for _, name := range []string{"Syncter", "My drive 2", "a.b", "Work (old)", strings.Repeat("é", 64)} {
		if err := ValidateName(name); err != nil {
			t.Errorf("ValidateName(%q) = %v", name, err)
		}
	}
}

func TestValidateNameRejectsLengthAndEdges(t *testing.T) {
	cases := map[string]string{
		"":                      "DRIVE_NAME_LENGTH",
		strings.Repeat("a", 65): "DRIVE_NAME_LENGTH",
		strings.Repeat("é", 65): "DRIVE_NAME_LENGTH",
		" Work":                 "DRIVE_NAME_EDGE",
		"Work ":                 "DRIVE_NAME_EDGE",
		".hidden":               "DRIVE_NAME_EDGE",
		"Work.":                 "DRIVE_NAME_EDGE",
		"Connections":           "DRIVE_NAME_RESERVED",
		"sync pairs":            "DRIVE_NAME_RESERVED",
		"BACKUPS":               "DRIVE_NAME_RESERVED",
	}
	for name, want := range cases {
		if got := codeOf(ValidateName(name)); got != want {
			t.Errorf("ValidateName(%q) code %q, want %q", name, got, want)
		}
	}
}

func TestValidateNameRejectsEachForbiddenCharacter(t *testing.T) {
	for _, r := range `/\:*?"<>|` + "\x01\x7f\t" {
		name := "Work" + string(r) + "x"
		if got := codeOf(ValidateName(name)); got != "DRIVE_NAME_CHARACTER" {
			t.Errorf("ValidateName(%q) code %q, want DRIVE_NAME_CHARACTER", name, got)
		}
	}
}

func TestDriveNameDefaultsAndRenames(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	status, err := d.Status()
	if err != nil || status.Name != DefaultName {
		t.Fatalf("default status name %q, %v", status.Name, err)
	}
	status, err = d.Rename("Work")
	if err != nil || status.Name != "Work" {
		t.Fatalf("Rename = %q, %v", status.Name, err)
	}
	if _, err := d.Rename("Work/old"); codeOf(err) != "DRIVE_NAME_CHARACTER" {
		t.Fatalf("bad rename = %v", err)
	}
	if status, _ := d.Status(); status.Name != "Work" {
		t.Fatalf("refused rename changed the name to %q", status.Name)
	}
}

func TestRenameWhileServingKeepsServerUp(t *testing.T) {
	d, secrets, _ := newTestDrive(t, testCatalog(), newMemFiles())
	withFakeDesktop(d)
	mustStart(t, d)
	d.SetLease(true)
	before, _ := d.Status()
	secret := mustSecret(t, secrets)

	if _, err := d.Rename("Work"); err != nil {
		t.Fatal(err)
	}
	after, _ := d.Status()
	if !after.Serving || after.Port != before.Port {
		t.Fatalf("rename stopped the server: serving %v, port %d -> %d", after.Serving, before.Port, after.Port)
	}
	if resp := davRequest(t, after.Port, "PROPFIND", "/", "", basicAuth(secret)); resp.StatusCode != http.StatusMultiStatus {
		t.Errorf("root after rename: %d", resp.StatusCode)
	}
	if resp := davRequest(t, after.Port, "PROPFIND", "/Work/", "", basicAuth(secret)); resp.StatusCode != http.StatusMultiStatus {
		t.Errorf("new name folder: %d", resp.StatusCode)
	}
	if resp := davRequest(t, after.Port, "PROPFIND", "/"+secret+"/Work/Connections/", "", nil); resp.StatusCode != http.StatusMultiStatus {
		t.Errorf("secret path with new name: %d", resp.StatusCode)
	}
}

func TestMountNamesTheMountAndMovesItOnRename(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	desktop := withFakeDesktop(d)
	mustStart(t, d)
	d.SetLease(true)
	status, _ := d.Status()

	if _, err := d.Mount(); err != nil {
		t.Fatal(err)
	}
	if strings.Join(desktop.mounts, ",") != "Syncter" || desktop.unmounts != 0 {
		t.Fatalf("first mount: mounts %v, unmounts %d", desktop.mounts, desktop.unmounts)
	}

	// The mount made under the old name keeps working until the next mount.
	if _, err := d.Rename("Work"); err != nil {
		t.Fatal(err)
	}
	if desktop.unmounts != 0 {
		t.Fatalf("rename touched the desktop: unmounts %d", desktop.unmounts)
	}
	if resp := davRequest(t, status.Port, "PROPFIND", "/Syncter/", "", basicAuth(mustSecretOf(t, d))); resp.StatusCode != http.StatusMultiStatus {
		t.Fatalf("old name before next mount: %d", resp.StatusCode)
	}

	if _, err := d.Mount(); err != nil {
		t.Fatal(err)
	}
	if desktop.unmounts != 1 || strings.Join(desktop.mounts, ",") != "Syncter,Work" {
		t.Fatalf("rename mount: mounts %v, unmounts %d", desktop.mounts, desktop.unmounts)
	}
	if resp := davRequest(t, status.Port, "PROPFIND", "/Syncter/", "", basicAuth(mustSecretOf(t, d))); resp.StatusCode == http.StatusMultiStatus {
		t.Fatal("old name still served after the next mount")
	}

	if _, err := d.Mount(); err != nil {
		t.Fatal(err)
	}
	if desktop.unmounts != 1 {
		t.Fatalf("mount under the same name removed the desktop mount: unmounts %d", desktop.unmounts)
	}
}

func TestStopRemovesMountRecordOnlyWhenUnmountWorks(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	desktop := withFakeDesktop(d)
	mustStart(t, d)
	d.SetLease(true)
	if _, err := d.Mount(); err != nil {
		t.Fatal(err)
	}
	dir := d.opts.DataDir

	desktop.unmountErr = errors.New("busy")
	status, err := d.Stop()
	if err != nil {
		t.Fatal(err)
	}
	if _, ok, _ := loadMountState(dir); !ok {
		t.Fatal("mount record removed although the unmount failed")
	}
	if !strings.Contains(status.LastError, "busy") {
		t.Fatalf("last_error = %q", status.LastError)
	}

	desktop.unmountErr = nil
	if _, err := d.Stop(); err != nil {
		t.Fatal(err)
	}
	if _, ok, _ := loadMountState(dir); ok {
		t.Fatal("mount record kept after a clean stop")
	}
}

func TestMountNameRecordSurvivesRestartAsOldName(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	withFakeDesktop(d)
	if err := saveMountState(d.opts.DataDir, mountState{Name: "Old"}); err != nil {
		t.Fatal(err)
	}
	mustStart(t, d)
	if _, err := d.Rename("Work"); err != nil {
		t.Fatal(err)
	}
	if got := d.servedNames(); strings.Join(got, ",") != "Work,Old" {
		t.Fatalf("served names = %v", got)
	}
}

func TestOldBookmarksAreReplacedByTheNewName(t *testing.T) {
	path := filepath.Join(t.TempDir(), "bookmarks")
	if err := editGtkBookmarks(path, gtkBookmarkLine("s", 49231, "Syncter")); err != nil {
		t.Fatal(err)
	}
	if err := editGtkBookmarks(path, gtkBookmarkLine("s", 49231, "Work")); err != nil {
		t.Fatal(err)
	}
	got, _ := os.ReadFile(path)
	if string(got) != "dav://syncter:s@127.0.0.1:49231/Work/ Work\n" {
		t.Fatalf("gtk after rename: %q", got)
	}

	xbel := filepath.Join(t.TempDir(), "user-places.xbel")
	if err := editXbel(xbel, xbelBookmark("s", 49231, "Syncter")); err != nil {
		t.Fatal(err)
	}
	if err := editXbel(xbel, xbelBookmark("s", 49231, "A&B")); err != nil {
		t.Fatal(err)
	}
	got, _ = os.ReadFile(xbel)
	if strings.Count(string(got), "<bookmark ") != 1 || !strings.Contains(string(got), "<title>A&amp;B</title>") {
		t.Fatalf("xbel after rename: %s", got)
	}
}

func TestMountURLsCarryTheNameAsAFolder(t *testing.T) {
	if got := windowsMountURL("s3cret", 49231, "My drive"); got != "http://127.0.0.1:49231/s3cret/My%20drive/" {
		t.Fatalf("windowsMountURL = %q", got)
	}
	if got := davURL("dav", "s3cret", 49231, "My drive"); got != "dav://syncter:s3cret@127.0.0.1:49231/My%20drive/" {
		t.Fatalf("davURL = %q", got)
	}
	if got := davURL("dav", "s3cret", 49231, "A#B"); got != "dav://syncter:s3cret@127.0.0.1:49231/A%23B/" {
		t.Fatalf("davURL with # = %q", got)
	}
}

func TestStripNamePath(t *testing.T) {
	names := []string{"Work", "Old"}
	cases := map[string]string{
		"/Work":              "/",
		"/Work/":             "/",
		"/Work/Connections/": "/Connections/",
		"/Old/Backups":       "/Backups",
		"/Workx/":            "/Workx/",
		"/":                  "/",
		"/Connections/Work":  "/Connections/Work",
	}
	for in, want := range cases {
		if got := stripNamePath(in, names); got != want {
			t.Errorf("stripNamePath(%q) = %q, want %q", in, got, want)
		}
	}
}

// mustSecretOf reads the secret of a drive built by newTestDrive.
func mustSecretOf(t *testing.T, d *Drive) string {
	t.Helper()
	secret, ok, err := d.opts.Secrets.Load()
	if err != nil || !ok {
		t.Fatalf("no secret: %v", err)
	}
	return secret
}
