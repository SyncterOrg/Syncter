package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

func TestCallRefusesWorkThatWouldStopWithTheCommand(t *testing.T) {
	newSandboxDB(t)
	for name, want := range map[string]string{
		"SyncStart":                   "syncter pair run",
		"FilesPin":                    "syncter files pin",
		"AccountBrowserSignInStart":   "syncter account sign-in --with",
		"TransfersAdd":                "syncter files copy",
		"TransfersAddRestore":         "syncter files restore",
		"TransfersStart":              "syncter files transfers",
		"WebDAVStartByBackup":         "syncter webdav",
		"DriveMount":                  "the Syncter app",
		"AccountPasskeyRegisterBegin": "the Syncter app",
	} {
		if _, ok := methods[name]; !ok {
			t.Errorf("%s is not a method", name)
		}
		out, _, err := runCLICapture(t, "call", name)
		if err == nil || !strings.Contains(err.Error(), want) || out != "" {
			t.Errorf("call %s: output %q, err = %v, want %q named", name, out, err, want)
		}
	}
}

func TestCallListsAFolderToItsEnd(t *testing.T) {
	newLocalRepo(t, 0)
	mustRunCLI(t, "call", "LocationsList")
	dir := t.TempDir()
	for _, name := range []string{"a.txt", "b.txt"} {
		if err := os.WriteFile(filepath.Join(dir, name), nil, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	var resolved struct {
		Data struct {
			ID string `json:"id"`
		} `json:"data"`
	}
	out := mustRunCLI(t, "call", "LocationsAddLocal", mustJSON(map[string]string{"path": dir, "name": "docs"}))
	if err := json.Unmarshal([]byte(out), &resolved); err != nil || resolved.Data.ID == "" {
		t.Fatalf("LocationsAddLocal = %s (%v)", out, err)
	}
	list := mustRunCLI(t, "call", "LocationsListStart", mustJSON(map[string]string{"id": resolved.Data.ID}))
	if !strings.Contains(list, "a.txt") || !strings.Contains(list, "b.txt") || !strings.Contains(list, `"done":true`) {
		t.Fatalf("listing = %s", list)
	}
}

// Every command is a new process, so a method that reads keys has to open the
// vault without -r as well.
func TestCallOpensTheVaultForMethodsThatReadKeys(t *testing.T) {
	repoDir, _ := newLocalRepo(t, 1)
	id := storedRepo(t, "r").ID
	for name, params := range map[string]string{
		"KeyStoreBackupSettingsGet":  mustJSON(map[string]string{"backupId": id}),
		"KeyStoreBackupsList":        "{}",
		"ResticListKeysByBackup":     mustJSON(map[string]string{"backupId": id, "remote": "local", "path": repoDir}),
		"RcloneGetRepoStatsByBackup": mustJSON(map[string]string{"backupId": id, "remote": "local", "path": repoDir}),
	} {
		if !callNeedsVault(name) {
			t.Errorf("%s runs with the vault closed", name)
		}
		mustRunCLI(t, "call", name, params)
	}
	for _, name := range []string{"VaultStatus", "AccountOpenVault", "RcloneListSnapshots", "SyncPoll"} {
		if callNeedsVault(name) {
			t.Errorf("%s asks for the vault", name)
		}
	}
}

func TestCallAsksForTheRestoreApproval(t *testing.T) {
	_, _ = newLocalRepo(t, 1)
	id, snap := storedRepo(t, "r").ID, snapshotIDs(t)[0]
	dest := t.TempDir()
	acc := &fakeRestoreAccount{workspace: "ws-1", count: 1, required: true}
	useApprovals(t, acc)
	restore := mustJSON(map[string]any{"snapshot_id": snap, "destination": dest})

	_, _, err := runCLICapture(t, "call", "RcloneRestoreAdvancedByBackup", restore, "-r", "r")
	if err == nil || !strings.Contains(err.Error(), "needs approval") {
		t.Fatalf("err = %v, want the approval asked for", err)
	}
	if left, _ := os.ReadDir(dest); len(left) != 0 {
		t.Fatalf("files were restored without approval: %v", left)
	}
	acc.req = approvedRequest(id, "restore")
	mustRunCLI(t, "call", "RcloneRestoreAdvancedByBackup", restore, "-r", "r", "--approval", "req-1")
	if left, _ := os.ReadDir(dest); len(left) == 0 || acc.useCalls != 1 {
		t.Fatalf("approved restore: files %v, approval used %d times", left, acc.useCalls)
	}
}

// A mistake in the parameters does not use up the approval, which works once.
func TestCallChecksARestoreBeforeItUsesTheApproval(t *testing.T) {
	repoDir, _ := newLocalRepo(t, 1)
	id, snap := storedRepo(t, "r").ID, snapshotIDs(t)[0]
	dest := t.TempDir()
	acc := &fakeRestoreAccount{workspace: "ws-1", count: 1, required: true}
	useApprovals(t, acc)
	noSnap := strings.Repeat("0", 64)
	for _, c := range []struct {
		method, kind string
		params       any
	}{
		{"RcloneRestoreAdvancedByBackup", "restore", map[string]any{"snapshot_id": noSnap, "destination": dest}},
		{"RcloneRestoreAdvancedByBackup", "restore", map[string]any{"snapshot_id": snap, "destination": dest, "overwrite": "perhaps"}},
		{"RcloneRestoreAdvancedByBackup", "restore", map[string]any{"snapshot_id": snap, "destination": 7}},
		{"RcloneRestoreAdvancedByBackup", scopeItems, map[string]any{"snapshot_id": snap, "destination": dest, "include_paths": []string{"/nowhere"}}},
		{"RcloneRestoreByBackup", "restore", []string{noSnap, dest, id}},
		{"RcloneExtractFileByBackup", scopeCopyOut, []string{snap, "/nowhere", id}},
		{"RcloneExtractFileWithProgressByBackup", scopeCopyOut, map[string]any{"snapshot_id": snap, "file_path": "/nowhere"}},
		{"RcloneExtractSelectionByBackup", scopeCopyOut, map[string]any{"snapshot_id": snap, "paths": []string{"/nowhere"}, "dest_path": dest}},
		{"RcloneExportSnapshotArchiveByBackup", scopeBulkDownload, map[string]any{"snapshot_id": snap}},
		{"ResticCopyByBackups", scopeCopyOut, map[string]any{
			"sourceBackupId": id, "source_remote": "local", "source_path": repoDir,
			"destinationBackupId": "unknown", "destination_remote": "local", "destination_path": dest,
		}},
		{"ResticAddKeyByBackup", "password_key", map[string]any{"username": "me"}},
	} {
		acc.req = approvedRequest(id, c.kind)
		_, _, err := runCLICapture(t, "call", c.method, mustJSON(c.params), "-r", "r", "--approval", "req-1")
		if err == nil || acc.useCalls != 0 {
			t.Errorf("%s %s: err = %v, approval used %d times", c.method, mustJSON(c.params), err, acc.useCalls)
		}
	}
	acc.req = approvedRequest(id, scopeCopyOut)
	list := mustRunCLI(t, "call", "RcloneListDirByBackup", mustJSON([]string{snap, "/", id}), "-r", "r")
	var root struct {
		Data struct {
			Entries []struct{ Name string } `json:"entries"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(list), &root); err != nil || len(root.Data.Entries) == 0 {
		t.Fatalf("listing = %s", list)
	}
	mustRunCLI(t, "call", "RcloneExtractSelectionByBackup", mustJSON(map[string]any{
		"snapshot_id": snap, "paths": []string{"/" + root.Data.Entries[0].Name}, "dest_path": dest,
	}), "-r", "r", "--approval", "req-1")
	if left, _ := os.ReadDir(dest); len(left) == 0 || acc.useCalls != 1 {
		t.Fatalf("approved copy: files %v, approval used %d times", left, acc.useCalls)
	}
}

func TestCallRestoreScopes(t *testing.T) {
	for _, c := range []struct{ name, params, id, scope string }{
		{"RcloneRestoreAdvancedByBackup", `{"backupId":"b"}`, "b", scopeWholeBackup},
		{"RcloneRestoreAdvancedByBackup", `{"backupId":"b","include_paths":[" "]}`, "b", scopeWholeBackup},
		{"RcloneRestoreAdvancedByBackup", `{"backupId":"b","include_paths":["/a"]}`, "b", scopeItems},
		{"RcloneRestoreAdvancedByBackup", `{"backupId":"b","dry_run":true}`, "", ""},
		{"RcloneRestoreByBackup", `["s","/dest","b"]`, "b", scopeWholeBackup},
		{"RcloneExtractFileByBackup", `["s","/file","b"]`, "b", scopeCopyOut},
		{"RcloneExtractSelectionByBackup", `{"backupId":"b"}`, "b", scopeCopyOut},
		{"RcloneExtractFileWithProgressByBackup", `{"backupId":"b"}`, "b", scopeCopyOut},
		{"RcloneExportSnapshotArchiveByBackup", `{"backupId":"b"}`, "b", scopeBulkDownload},
		{"ResticCopyByBackups", `{"sourceBackupId":"b","destinationBackupId":"c"}`, "b", scopeCopyOut},
		{"ResticAddKeyByBackup", `{"backupId":"b"}`, "b", scopePasswordKey},
		{"ResticCheckByBackup", `{"backupId":"b"}`, "", ""},
	} {
		if _, ok := methods[c.name]; !ok {
			t.Errorf("%s is not a method", c.name)
		}
		if id, scope := callRestoreScope(c.name, c.params); id != c.id || scope != c.scope {
			t.Errorf("%s %s = %q, %q; want %q, %q", c.name, c.params, id, scope, c.id, c.scope)
		}
	}
}
