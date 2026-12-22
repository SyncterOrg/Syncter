package drive

import (
	"io"
	"net"
	"net/http"
	"strconv"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
)

const testWrongSecret = "not-the-secret"

// davRequest sends a WebDAV request to the running drive.
func davRequest(t *testing.T, port int, method, path string, body string, auth func(*http.Request)) *http.Response {
	t.Helper()
	req, err := http.NewRequest(method, "http://127.0.0.1:"+strconv.Itoa(port)+path, strings.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	if auth != nil {
		auth(req)
	}
	resp, err := (&http.Client{Timeout: 10 * time.Second}).Do(req)
	if err != nil {
		t.Fatalf("%s %s: %v", method, path, err)
	}
	t.Cleanup(func() { resp.Body.Close() })
	return resp
}

func basicAuth(secret string) func(*http.Request) {
	return func(r *http.Request) { r.SetBasicAuth(DriveUser, secret) }
}

func mustSecret(t *testing.T, s *memSecrets) string {
	t.Helper()
	secret, ok, err := s.Load()
	if err != nil || !ok {
		t.Fatalf("no secret stored: %v", err)
	}
	return secret
}

func mustStart(t *testing.T, d *Drive) Status {
	t.Helper()
	status, err := d.Start()
	if err != nil {
		t.Fatalf("Start: %v", err)
	}
	return status
}

func TestAuthRequiresSecret(t *testing.T) {
	d, secrets, _ := newTestDrive(t, testCatalog(), newMemFiles())
	mustStart(t, d)
	d.SetLease(true)
	status, _ := d.Status()
	secret := mustSecret(t, secrets)

	if resp := davRequest(t, status.Port, "PROPFIND", "/", "", nil); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("no auth: %d", resp.StatusCode)
	} else if resp.Header.Get("WWW-Authenticate") == "" {
		t.Error("401 has no WWW-Authenticate challenge")
	}
	if resp := davRequest(t, status.Port, "PROPFIND", "/", "", basicAuth(testWrongSecret)); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("wrong secret: %d", resp.StatusCode)
	}
	if resp := davRequest(t, status.Port, "PROPFIND", "/", "", basicAuth(secret)); resp.StatusCode != http.StatusMultiStatus {
		t.Errorf("right secret: %d", resp.StatusCode)
	}
	if resp := davRequest(t, status.Port, "PROPFIND", "/"+secret+"/", "", nil); resp.StatusCode != http.StatusMultiStatus {
		t.Errorf("path secret: %d", resp.StatusCode)
	}
	if resp := davRequest(t, status.Port, "PROPFIND", "/"+testWrongSecret+"/", "", nil); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("wrong path secret: %d", resp.StatusCode)
	}
}

func TestPathSecretWorksForMoveDestination(t *testing.T) {
	files := newMemFiles()
	conn := locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(testRemote)}.Format()
	files.files[conn+"#a.txt"] = "x"
	d, secrets, _ := newTestDrive(t, testCatalog(), files)
	mustStart(t, d)
	d.SetLease(true)
	status, _ := d.Status()
	secret := mustSecret(t, secrets)

	req, _ := http.NewRequest("MOVE", "http://127.0.0.1:"+strconv.Itoa(status.Port)+"/"+secret+"/Connections/Photos/a.txt", nil)
	req.Header.Set("Destination", "http://127.0.0.1:"+strconv.Itoa(status.Port)+"/"+secret+"/Connections/Photos/b.txt")
	resp, err := http.DefaultClient.Do(req)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()
	if resp.StatusCode/100 != 2 {
		t.Fatalf("MOVE with path secret: %d", resp.StatusCode)
	}
	if files.files[conn+"#b.txt"] != "x" {
		t.Fatalf("destination not reached: %v", files.files)
	}
}

func TestWebDAVWriteThroughHTTP(t *testing.T) {
	files := newMemFiles()
	d, secrets, _ := newTestDrive(t, testCatalog(), files)
	mustStart(t, d)
	d.SetLease(true)
	status, _ := d.Status()
	auth := basicAuth(mustSecret(t, secrets))

	if resp := davRequest(t, status.Port, "MKCOL", "/Connections/Photos/Trips", "", auth); resp.StatusCode != http.StatusCreated {
		t.Fatalf("MKCOL: %d", resp.StatusCode)
	}
	if resp := davRequest(t, status.Port, "PUT", "/Connections/Photos/Trips/day1.txt", "hello", auth); resp.StatusCode/100 != 2 {
		t.Fatalf("PUT: %d", resp.StatusCode)
	}
	resp := davRequest(t, status.Port, "GET", "/Connections/Photos/Trips/day1.txt", "", auth)
	body, _ := io.ReadAll(resp.Body)
	if resp.StatusCode != http.StatusOK || string(body) != "hello" {
		t.Fatalf("GET: %d %q", resp.StatusCode, body)
	}
	if resp := davRequest(t, status.Port, "DELETE", "/Connections/Photos/Trips", "", auth); resp.StatusCode/100 != 2 {
		t.Fatalf("DELETE: %d", resp.StatusCode)
	}
	if resp := davRequest(t, status.Port, "PUT", "/Backups/Laptop/x.txt", "no", auth); resp.StatusCode != http.StatusForbidden {
		t.Fatalf("PUT into backups = %d, want 403", resp.StatusCode)
	}
}

func TestHostHeaderMustBeLoopback(t *testing.T) {
	d, secrets, _ := newTestDrive(t, testCatalog(), newMemFiles())
	mustStart(t, d)
	d.SetLease(true)
	status, _ := d.Status()
	secret := mustSecret(t, secrets)
	resp := davRequest(t, status.Port, "PROPFIND", "/", "", func(r *http.Request) {
		r.SetBasicAuth(DriveUser, secret)
		r.Host = "rebind.example.test"
	})
	if resp.StatusCode != http.StatusForbidden {
		t.Fatalf("foreign host = %d, want 403", resp.StatusCode)
	}
}

func TestSecretKeptUntilOffThenNew(t *testing.T) {
	d, secrets, _ := newTestDrive(t, testCatalog(), newMemFiles())
	mustStart(t, d)
	first := mustSecret(t, secrets)
	if len(first) != 64 {
		t.Fatalf("secret length %d, want 64 hex characters", len(first))
	}

	d.SetLease(true)
	d.SetLease(false)
	d.SetLease(true)
	if got := mustSecret(t, secrets); got != first {
		t.Fatal("secret changed while the drive stayed on")
	}

	if _, err := d.Stop(); err != nil {
		t.Fatal(err)
	}
	if _, ok, _ := secrets.Load(); ok {
		t.Fatal("secret kept after the drive turned off")
	}
	mustStart(t, d)
	if got := mustSecret(t, secrets); got == first {
		t.Fatal("turning on again reused the old secret")
	}
}

func TestStatusNeverHoldsTheSecret(t *testing.T) {
	d, secrets, _ := newTestDrive(t, testCatalog(), newMemFiles())
	mustStart(t, d)
	d.SetLease(true)
	status, _ := d.Status()
	secret := mustSecret(t, secrets)
	if strings.Contains(status.Address, secret) || strings.Contains(status.LastError, secret) {
		t.Fatal("status exposes the secret")
	}
}

func TestWaitingWithoutLease(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	status := mustStart(t, d)
	if status.Serving || !status.Waiting || !status.Enabled {
		t.Fatalf("status without lease = %+v", status)
	}
	d.SetLease(true)
	if status, _ := d.Status(); !status.Serving || status.Waiting {
		t.Fatalf("status with lease = %+v", status)
	}
	d.SetLease(false)
	if status, _ := d.Status(); status.Serving {
		t.Fatal("server still up after the lease was released")
	}
}

func TestOffDoesNotServe(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	d.SetLease(true)
	if d.Serving() {
		t.Fatal("served while the drive is off")
	}
}

func TestPortIsSavedAndReused(t *testing.T) {
	d, _, dbPath := newTestDrive(t, testCatalog(), newMemFiles())
	mustStart(t, d)
	d.SetLease(true)
	first, _ := d.Status()
	d.SetLease(false)
	d.SetLease(true)
	second, _ := d.Status()
	if first.Port == 0 || second.Port != first.Port {
		t.Fatalf("port %d then %d", first.Port, second.Port)
	}
	if second.PortChanged {
		t.Fatal("port reported as changed without a conflict")
	}
	if saved := savedPortFor(t, dbPath); saved != first.Port {
		t.Fatalf("saved port %d, want %d", saved, first.Port)
	}
}

func TestPortChangesWhenTaken(t *testing.T) {
	d, _, dbPath := newTestDrive(t, testCatalog(), newMemFiles())
	mustStart(t, d)
	d.SetLease(true)
	first, _ := d.Status()
	d.SetLease(false)

	// Another app takes the saved port.
	taken, err := net.Listen("tcp", net.JoinHostPort("127.0.0.1", strconv.Itoa(first.Port)))
	if err != nil {
		t.Fatalf("hold port: %v", err)
	}
	defer taken.Close()

	d.SetLease(true)
	status, _ := d.Status()
	if status.Port == first.Port || status.Port == 0 {
		t.Fatalf("port %d not changed from taken %d", status.Port, first.Port)
	}
	if !status.PortChanged {
		t.Fatal("port change not reported")
	}
	if saved := savedPortFor(t, dbPath); saved != status.Port {
		t.Fatalf("new port %d not saved (saved %d)", status.Port, saved)
	}
	if !strings.Contains(status.Address, strconv.Itoa(status.Port)) {
		t.Fatalf("address %q does not name the new port", status.Address)
	}
}

func TestStopClearsServingAndPortFlag(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	mustStart(t, d)
	d.SetLease(true)
	status, err := d.Stop()
	if err != nil {
		t.Fatal(err)
	}
	if status.Enabled || status.Serving || status.PortChanged {
		t.Fatalf("status after stop = %+v", status)
	}
}

func savedPortFor(t *testing.T, dbPath string) int {
	t.Helper()
	st := openTestStore(t, dbPath)
	defer st.Close()
	return savedPort(st)
}
