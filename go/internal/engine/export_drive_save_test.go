//go:build !js

package engine

import (
	"bufio"
	"context"
	"encoding/json"
	"fmt"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

// servedPairDrive serves the drive with one sync pair and returns the server's
// address, the WebDAV path of the pair's source folder, and that folder.
func servedPairDrive(t *testing.T) (host, side, folder string, auth func(*http.Request)) {
	t.Helper()
	secrets := setupDrive(t)
	driveEnvelope(t, DriveStart())
	DriveLeaseAcquired("", "", nil)
	t.Cleanup(DriveLeaseReleased)
	_, _, data := driveEnvelope(t, DriveStatus())
	var st struct {
		Address string `json:"address"`
	}
	if err := json.Unmarshal(data, &st); err != nil {
		t.Fatal(err)
	}
	u, err := url.Parse(st.Address)
	if err != nil {
		t.Fatal(err)
	}
	secret, _, _ := secrets.Load()
	folder = t.TempDir()
	insertPair(t, "pair-save", folder, t.TempDir())
	side = "/Sync%20pairs/Pair%20pair-save/" + url.PathEscape(filepath.Base(folder)+" (source)")
	return u.Host, side, folder, func(r *http.Request) { r.SetBasicAuth("syncter", secret) }
}

// A save whose connection drops keeps the file as it was.
func TestDriveInterruptedSaveKeepsTheFile(t *testing.T) {
	host, side, folder, auth := servedPairDrive(t)
	file := filepath.Join(folder, "report.txt")
	old := strings.Repeat("good content ", 1000)
	if err := os.WriteFile(file, []byte(old), 0o644); err != nil {
		t.Fatal(err)
	}
	req, _ := http.NewRequest("GET", "http://"+host+side+"/report.txt", nil)
	auth(req)
	for _, sent := range []int{10, 600 << 10} {
		conn, err := net.Dial("tcp", host)
		if err != nil {
			t.Fatal(err)
		}
		w := bufio.NewWriter(conn)
		fmt.Fprintf(w, "PUT %s/report.txt HTTP/1.1\r\nHost: %s\r\nAuthorization: %s\r\nContent-Length: %d\r\n\r\n", side, host, req.Header.Get("Authorization"), 5<<20)
		w.WriteString(strings.Repeat("n", sent))
		w.Flush()
		time.Sleep(200 * time.Millisecond)
		conn.Close()
		deadline := time.Now().Add(5 * time.Second)
		for {
			entries, _ := os.ReadDir(folder)
			if len(entries) == 1 || time.Now().After(deadline) {
				break
			}
			time.Sleep(20 * time.Millisecond)
		}
		time.Sleep(200 * time.Millisecond)
		got, err := os.ReadFile(file)
		entries, _ := os.ReadDir(folder)
		if string(got) != old || len(entries) != 1 {
			t.Fatalf("5 MB save dropped after %d bytes: the file has %d bytes (%v), it had %d; the folder holds %d entries", sent, len(got), err, len(old), len(entries))
		}
	}

	put, _ := http.NewRequest("PUT", "http://"+host+side+"/report.txt", strings.NewReader("the new text"))
	auth(put)
	resp, err := http.DefaultClient.Do(put)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if got, _ := os.ReadFile(file); resp.StatusCode/100 != 2 || string(got) != "the new text" {
		t.Fatalf("a whole save answered %d and the file holds %q", resp.StatusCode, got)
	}
}

// Changing only the letter case of a name on a disk that ignores it renames
// the file and trashes nothing.
func TestDriveCaseOnlyRename(t *testing.T) {
	host, side, folder, auth := servedPairDrive(t)
	trashed := 0
	prev := locations.TrashFunc
	locations.TrashFunc = func(_ context.Context, p string) error { trashed++; return os.Remove(p) }
	t.Cleanup(func() { locations.TrashFunc = prev })
	names := []string{"report.txt", "Report.txt", "REPORT.txt"}
	if err := os.WriteFile(filepath.Join(folder, names[0]), []byte("only copy"), 0o644); err != nil {
		t.Fatal(err)
	}
	for i, overwrite := range []string{"T", "F"} {
		req, _ := http.NewRequest("MOVE", "http://"+host+side+"/"+names[i], nil)
		auth(req)
		req.Header.Set("Destination", "http://"+host+side+"/"+names[i+1])
		req.Header.Set("Overwrite", overwrite)
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			t.Fatal(err)
		}
		resp.Body.Close()
		left, _ := os.ReadDir(folder)
		if resp.StatusCode/100 != 2 || len(left) != 1 || left[0].Name() != names[i+1] || trashed != 0 {
			t.Fatalf("Overwrite %s: rename answered %d; the folder holds %v, %d in the Trash", overwrite, resp.StatusCode, left, trashed)
		}
	}
}
