//go:build !js

package engine

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/logins"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
)

func TestSourceThatIsWhollyExcludedIsNamed(t *testing.T) {
	setupSafetyRepo(t)
	kept, excluded := sourceDir(t), filepath.Join(sourceDir(t), "old", "photos")
	writeBackupTestFile(t, filepath.Join(kept, "a.txt"), "a")
	writeBackupTestFile(t, filepath.Join(excluded, "b.txt"), "b")
	rules, err := json.Marshal(ignore.Rules{Entries: []ignore.Entry{{Kind: ignore.KindPath, Value: filepath.Dir(excluded)}}})
	if err != nil {
		t.Fatal(err)
	}
	res := runSafetyBackup(t, backupRequest{Sources: []string{kept, excluded}, Password: "pw", ExcludeRules: rules})
	if !res.Success || res.Code != "INCOMPLETE_SOURCE_DATA" || res.Data["snapshot_id"] == "" {
		t.Fatalf("backup = %+v, want a saved version with a warning", res)
	}
	if !strings.Contains(fmt.Sprint(res.Data["warnings"]), excluded) {
		t.Fatalf("warnings = %v, want the empty source", res.Data["warnings"])
	}
}

func TestTreeEntriesOfAnAnswerAreLimited(t *testing.T) {
	folder := func(entries int) snapshotBrowserDirectoryData {
		return snapshotBrowserDirectoryData{Entries: make([]snapshotBrowserEntry, entries)}
	}
	tree := map[string]snapshotBrowserDirectoryData{"/": folder(2), "/a": folder(3), "/b": folder(1)}
	capTreeEntries(tree, 5)
	if len(tree) != 3 || len(tree["/"].Entries) != 2 || len(tree["/a"].Entries) != 3 || tree["/b"].Entries != nil {
		t.Fatalf("tree = %+v, want the entries of the last folder left out", tree)
	}
}

func TestDeletingExtraFilesInARootIsRefused(t *testing.T) {
	root := filepath.VolumeName(os.TempDir()) + string(filepath.Separator)
	for _, dst := range []string{root, root + ".", "."} {
		err := validateRestoreRequest(restoreRequest{SnapshotID: "x", Destination: dst, Delete: true, ConfirmDelete: true})
		if err == nil || restoreValidationCode(err) != "UNSAFE_DESTINATION" {
			t.Errorf("destination %q = %v, want UNSAFE_DESTINATION", dst, err)
		}
	}
	if err := validateRestoreRequest(restoreRequest{SnapshotID: "x", Destination: t.TempDir(), Delete: true, ConfirmDelete: true}); err != nil {
		t.Error(err)
	}
}

func TestDetectIgnoreFilesChecksPatterns(t *testing.T) {
	res := decodeRestoreResult(t, DetectIgnoreFiles(`{"paths":[],"patterns":["*.log","[a-"]}`))
	problems, _ := json.Marshal(res.Data["invalid_patterns"])
	if !res.Success || !strings.Contains(string(problems), `"pattern":"[a-"`) || strings.Contains(string(problems), "*.log") {
		t.Fatalf("answer = %+v, want only the pattern that cannot be read", res)
	}
}

// registerTestRemote makes config, with its passwords as typed, an rclone
// remote that no stored login stands behind.
func registerTestRemote(t *testing.T, remote string, config map[string]string) {
	t.Helper()
	hidden, err := logins.Section(config)
	if err != nil {
		t.Fatal(err)
	}
	if err := writeRemote(remote, hidden); err != nil {
		t.Fatal(err)
	}
}

// A new login replaces the open connection and removes what the old one had.
func TestNewLoginRenewsTheOpenConnection(t *testing.T) {
	b := newSharedBackup(t, "local")
	const remote = "renewed-login"
	register := func(config map[string]string) {
		t.Helper()
		registerTestRemote(t, remote, config)
	}
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(remote) })
	if _, err := fs.Find("alias"); err != nil {
		t.Skip(err)
	}
	register(map[string]string{"type": "alias", "remote": filepath.Dir(b.dir), "description": "old"})
	if raw := RcloneConnect(remote, filepath.Base(b.dir)); !envOK(raw) {
		t.Fatal(raw)
	}
	connection := func() any {
		repoStateMu.RLock()
		defer repoStateMu.RUnlock()
		return currentRcloneBackend
	}
	before := connection()
	register(map[string]string{"type": "alias", "remote": filepath.Dir(b.dir), "description": "old"})
	if connection() != before {
		t.Fatal("the same login replaced the connection")
	}
	register(map[string]string{"type": "alias", "remote": filepath.Dir(b.dir) + "/"})
	if after := connection(); after == before || after == nil {
		t.Fatal("the new login did not replace the connection")
	}
	if _, ok := fsconfig.LoadedData().GetValue(remote, "description"); ok {
		t.Fatal("a setting of the old login is still there")
	}
}

// A password is hidden differently each time, so the same login does not look
// the same.
func TestSameLoginWithAPassword(t *testing.T) {
	const remote = "same-login"
	t.Cleanup(func() { fsconfig.LoadedData().DeleteSection(remote) })
	login := map[string]string{"type": "sftp", "host": "nas.example.invalid", "pass": "a password"}
	registerTestRemote(t, remote, login)
	same := func() bool {
		t.Helper()
		config, err := logins.Section(login)
		if err != nil {
			t.Fatal(err)
		}
		return sameRemoteConfig(remote, config)
	}
	if !same() {
		t.Fatal("the same login counts as another one")
	}
	login["pass"] = "a new password"
	if same() {
		t.Fatal("a new password counts as the same login")
	}
	delete(login, "pass")
	if same() {
		t.Fatal("a login without the password counts as the same")
	}
}
