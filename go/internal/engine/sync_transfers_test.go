//go:build !js

package engine

import (
	"path/filepath"
	"runtime"
	"testing"

	fsconfig "github.com/rclone/rclone/fs/config"
)

func TestSyncTransfersPerRemoteType(t *testing.T) {
	if runtime.GOOS == "android" || runtime.GOOS == "ios" {
		t.Skip("desktop numbers")
	}
	old := fsconfig.GetConfigPath()
	if err := fsconfig.SetConfigPath(filepath.Join(t.TempDir(), "rclone.conf")); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = fsconfig.SetConfigPath(old) })
	for name, kind := range map[string]string{"t_drive": "drive", "t_sftp": "sftp", "t_s3": "s3", "t_dav": "webdav"} {
		if err := fsconfig.SetValueAndSave(name, "type", kind); err != nil {
			t.Fatal(err)
		}
	}
	// Encrypted folder sync wraps the destination in a crypt remote; the
	// storage behind it sets the tier.
	for name, inner := range map[string]string{"t_drive_crypt": "t_drive:folder", "t_s3_crypt": "t_s3:bucket/dir", "t_crypt_crypt": "t_drive_crypt:"} {
		fsconfig.FileSetValue(name, "type", "crypt")
		fsconfig.FileSetValue(name, "remote", inner)
	}
	for _, tc := range []struct {
		dest                string
		transfers, checkers int
	}{
		{"t_drive", 4, 8},
		{"t_sftp", 16, 8},
		{"t_s3", 64, 64},
		{"t_dav", 16, 32},
		{"t_drive_crypt", 4, 8},
		{"t_s3_crypt", 64, 64},
		{"t_crypt_crypt", 4, 8},
		{"", 16, 32}, // local to local
	} {
		req := &syncStartRequest{
			Sources:      []syncEndpoint{{Path: "/src"}},
			Destinations: []syncEndpoint{{Remote: tc.dest, Path: "dst"}},
		}
		transfers, checkers := syncTransfers(req)
		if transfers != tc.transfers || checkers != tc.checkers {
			t.Errorf("%q: got %d/%d, want %d/%d", tc.dest, transfers, checkers, tc.transfers, tc.checkers)
		}
	}
}

// Encrypted folder sync sends the crypt remote the app registers around the
// chosen destination folder, with an empty path: its root is that folder.
func TestEncryptedSyncDestinationIsCryptRoot(t *testing.T) {
	old := fsconfig.GetConfigPath()
	if err := fsconfig.SetConfigPath(filepath.Join(t.TempDir(), "rclone.conf")); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = fsconfig.SetConfigPath(old) })
	for name, kind := range map[string]string{"t_crypt": "crypt", "t_drive": "drive"} {
		if err := fsconfig.SetValueAndSave(name, "type", kind); err != nil {
			t.Fatal(err)
		}
	}
	request := func(remote string) string {
		return validSyncRequestJSON(t, func(r map[string]interface{}) {
			r["destinations"] = []map[string]string{{"remote": remote, "path": ""}}
		})
	}
	if _, err := parseSyncStartRequest(request("t_crypt")); err != nil {
		t.Fatalf("crypt root rejected: %v", err)
	}
	_, err := parseSyncStartRequest(request("t_drive"))
	if got := syncErrorCode(err); got != syncCodeEmptyDestinationPath {
		t.Fatalf("drive root: code %q (%v), want %q", got, err, syncCodeEmptyDestinationPath)
	}
}
