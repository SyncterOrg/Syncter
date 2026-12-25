//go:build js && wasm

package main

import (
	"context"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// signInAsBrowser makes this tab the device id of an account with these devices.
func signInAsBrowser(t *testing.T, id string, devices func() ([]account.Device, error)) {
	list, own := accountDevices, accountDeviceID
	t.Cleanup(func() { accountDevices, accountDeviceID = list, own; clear(uploadHostnames) })
	accountDevices, accountDeviceID = devices, func() string { return id }
}

// A browser gets a new device id at every sign-in. Its versions keep one host name, so
// that they stay one group, and another browser with the same name has its own.
func TestUploadsOfOneBrowserKeepTheirHostname(t *testing.T) {
	list := []account.Device{
		{ID: "a1", Name: "Web browser", CreatedAt: "2026-12-01T10:00:00.123456Z"},
		{ID: "b1", Name: "Web browser", CreatedAt: "2026-12-01T10:00:00.223457Z"},
		{ID: "c1", Name: " Kim's\nlaptop ", CreatedAt: "2026-12-02T10:00:00.5Z"},
		{ID: "d1", Name: "", CreatedAt: "2026-12-03T10:00:00.5Z"},
	}
	var failed error
	signInAsBrowser(t, "", func() ([]account.Device, error) { return list, failed })
	nameOf := func(id string) string {
		accountDeviceID = func() string { return id }
		return uploadHostname()
	}
	if got := nameOf(""); got != "browser-upload" {
		t.Errorf("host name without an account = %q", got)
	}

	first, other := nameOf("a1"), nameOf("b1")
	if !strings.HasPrefix(first, "Web browser-") || first == other {
		t.Fatalf("host names of two browsers = %q and %q", first, other)
	}
	if got := nameOf("c1"); !strings.HasPrefix(got, "Kim'slaptop-") {
		t.Errorf("host name = %q, want the name from the device list", got)
	}
	if got := nameOf("d1"); !strings.HasPrefix(got, "Web browser-") {
		t.Errorf("host name of a browser without a name = %q", got)
	}
	// The next sign-in, in another time zone of the server.
	list[0].ID, list[0].CreatedAt = "a2", "2026-12-01T12:00:00.123456+02:00"
	if got := nameOf("a2"); got != first {
		t.Errorf("host name after the next sign-in = %q, want %q", got, first)
	}
	failed = errors.New("server away")
	if got := nameOf("a2"); got != first {
		t.Errorf("host name while the server is away = %q, want %q", got, first)
	}
}

func TestVersionCarriesTheUploadHostname(t *testing.T) {
	signInAsBrowser(t, "a1", func() ([]account.Device, error) {
		return []account.Device{{ID: "a1", Name: "Kim's laptop", CreatedAt: "2026-12-01T10:00:00.123456Z"}}, nil
	})
	ctx := context.Background()
	const password = "test-password"
	connectTestRepository(t, password)

	payload, _ := json.Marshal(map[string]any{"files": []map[string]any{{
		"name": "a.txt", "relativePath": "docs/a.txt", "size": 1,
		"bytesBase64": base64.StdEncoding.EncodeToString([]byte("a")),
	}}})
	var staged struct {
		Data struct {
			SessionID string `json:"session_id"`
		} `json:"data"`
	}
	if err := json.Unmarshal([]byte(stageBackupUploadSessionFromJSON(string(payload))), &staged); err != nil {
		t.Fatal(err)
	}
	session, ok := loadBrowserUploadSession(staged.Data.SessionID)
	if !ok {
		t.Fatal("no session")
	}
	defer removeBrowserUploadSession(staged.Data.SessionID)
	var done struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Data    struct {
			SnapshotID string `json:"snapshot_id"`
		} `json:"data"`
	}
	reply := runBrowserBackup(backupRequest{Password: password, Sources: session.Sources}, session)
	if err := json.Unmarshal([]byte(reply), &done); err != nil || !done.Success {
		t.Fatalf("backup: %v %s", err, done.Error)
	}
	repo, err := initRepo(ctx, password)
	if err != nil {
		t.Fatal(err)
	}
	list, _, err := resticops.SnapshotSummaries(ctx, repo, []string{done.Data.SnapshotID})
	if err != nil || len(list) != 1 {
		t.Fatalf("read the version: %v", err)
	}
	if got := fmt.Sprint(list[0]["hostname"]); got != uploadHostname() || !strings.HasPrefix(got, "Kim's laptop-") {
		t.Fatalf("host name of the version = %q, want the browser's name", got)
	}
}

// connectTestRepository connects the module to a new backup.
func connectTestRepository(t *testing.T, password string) {
	t.Helper()
	ctx := context.Background()
	be, err := backend.NewRcloneBackend(ctx, "", t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	if _, err := resticops.InitRepository(ctx, be, password); err != nil {
		t.Fatal(err)
	}
	repoStateMu.Lock()
	currentRcloneBackend = be
	repoStateMu.Unlock()
	t.Cleanup(func() {
		invalidateConnectedRepositoryState()
		repoStateMu.Lock()
		currentRcloneBackend = nil
		repoStateMu.Unlock()
	})
}
