package drive

import (
	"errors"
	"net/http"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// twoProcesses returns two drives on one data folder, as the app and the
// headless daemon have them. The second one holds the lease.
func twoProcesses(t *testing.T) (app, daemon *Drive, secrets *memSecrets) {
	t.Helper()
	app, secrets, _ = newTestDrive(t, testCatalog(), newMemFiles())
	daemon = New(app.opts)
	daemon.followEvery = 10 * time.Millisecond
	withFakeDesktop(app)
	withFakeDesktop(daemon)
	t.Cleanup(func() { daemon.SetLease(false) })
	return app, daemon, secrets
}

func waitServing(t *testing.T, d *Drive, want bool) {
	t.Helper()
	for end := time.Now().Add(5 * time.Second); time.Now().Before(end); time.Sleep(5 * time.Millisecond) {
		if d.Serving() == want {
			return
		}
	}
	t.Fatalf("serving is still %v", !want)
}

func TestLockedKeyStoreNeverServesWithoutASecret(t *testing.T) {
	d, secrets, dbPath := newTestDrive(t, testCatalog(), newMemFiles())
	st := openTestStore(t, dbPath)
	if err := st.SetPreference(PrefEnabled, "true"); err != nil {
		t.Fatal(err)
	}
	st.Close()
	// The first read finds no secret; the key store locks after it.
	secrets.failLoads = 1
	d.SetLease(true)
	status, err := d.Status()
	if err != nil || !status.Serving {
		t.Fatalf("status = %+v, %v", status, err)
	}
	for name, auth := range map[string]func(*http.Request){"none": nil, "wrong": basicAuth(testWrongSecret)} {
		if resp := davRequest(t, status.Port, "PROPFIND", "/", "", auth); resp.StatusCode != http.StatusUnauthorized {
			t.Errorf("%s password: %d", name, resp.StatusCode)
		}
	}
}

func TestOffInOneProcessStopsTheServerOfAnother(t *testing.T) {
	app, daemon, secrets := twoProcesses(t)
	mustStart(t, app)
	daemon.SetLease(true)
	if !daemon.Serving() {
		t.Fatal("the process with the lease does not serve")
	}
	old := mustSecret(t, secrets)
	if _, err := app.Stop(); err != nil {
		t.Fatal(err)
	}
	waitServing(t, daemon, false)

	mustStart(t, app)
	waitServing(t, daemon, true)
	status, _ := daemon.Status()
	if resp := davRequest(t, status.Port, "PROPFIND", "/", "", basicAuth(old)); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("the old secret still works: %d", resp.StatusCode)
	}
	if resp := davRequest(t, status.Port, "PROPFIND", "/", "", basicAuth(mustSecret(t, secrets))); resp.StatusCode != http.StatusMultiStatus {
		t.Errorf("the new secret: %d", resp.StatusCode)
	}
}

// Off and on between two looks at the setting.
func TestOffAndOnAgainServesWithTheNewSecret(t *testing.T) {
	app, daemon, secrets := twoProcesses(t)
	daemon.followEvery = time.Hour
	mustStart(t, app)
	daemon.SetLease(true)
	old := mustSecret(t, secrets)
	if _, err := app.Stop(); err != nil {
		t.Fatal(err)
	}
	mustStart(t, app)
	now, err := daemon.readSetting()
	if err != nil {
		t.Fatal(err)
	}
	daemon.apply(now)
	status, _ := daemon.Status()
	if resp := davRequest(t, status.Port, "PROPFIND", "/", "", basicAuth(old)); resp.StatusCode != http.StatusUnauthorized {
		t.Errorf("the old secret still works: %d", resp.StatusCode)
	}
	if resp := davRequest(t, status.Port, "PROPFIND", "/", "", basicAuth(mustSecret(t, secrets))); resp.StatusCode != http.StatusMultiStatus {
		t.Errorf("the new secret: %d", resp.StatusCode)
	}
}

func TestUnreadableSettingIsNotOff(t *testing.T) {
	d, _, _ := newTestDrive(t, testCatalog(), newMemFiles())
	withFakeDesktop(d)
	mustStart(t, d)
	d.SetLease(true)
	d.opts.Open = func() (*store.Store, error) { return nil, errors.New("database is locked") }
	d.SetLease(true)
	if !d.Serving() {
		t.Error("a failed read of the setting stopped the drive")
	}
}
