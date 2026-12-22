package accounts

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"net/http/httputil"
	"net/url"
	"sort"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// blockingProxy sits between one device and the server. While blocked it drops
// each connection without an answer, as a lost network does. The device sees a
// transport error and reports network_error.
type blockingProxy struct {
	srv   *httptest.Server
	block atomic.Bool
}

func newBlockingProxy(t *testing.T, target string) *blockingProxy {
	t.Helper()
	u, err := url.Parse(target)
	if err != nil {
		t.Fatalf("parse server address: %v", err)
	}
	p := &blockingProxy{}
	rp := httputil.NewSingleHostReverseProxy(u)
	p.srv = httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if p.block.Load() {
			conn, _, err := w.(http.Hijacker).Hijack()
			if err == nil {
				_ = conn.Close()
			}
			return
		}
		rp.ServeHTTP(w, r)
	}))
	t.Cleanup(p.srv.Close)
	return p
}

// setBackupKey stores a backup key as a change made now.
func setBackupKey(k *keystore.Keys, id, password string) {
	raw, _ := json.Marshal(password)
	k.BackupKeys.Put(id, raw, time.Now().UnixMilli())
}

// liveBackupIDs returns the live backup IDs of a read, sorted.
func liveBackupIDs(t *testing.T, src interface {
	Read(string, bool) (keystore.Keys, error)
}) []string {
	t.Helper()
	k, err := src.Read("", true)
	must(t, err)
	var ids []string
	for id := range keystore.Live(k.BackupKeys) {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	return ids
}

// TestBundleOfflineEditMergesOnReturnAgainstRealServer runs two devices on one
// account. Device A edits offline; device B changes another entry and deletes a
// third. When A comes back its edit is written back with a merge. Both devices
// end with the same keys, and the deleted entry stays deleted.
func TestBundleOfflineEditMergesOnReturnAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	proxy := newBlockingProxy(t, root)
	email := "bundle-merge@example.test"

	a := newDevice(t)
	_, err := a.svc.SignUp(account.SignUpInput{Email: email, Password: accountPassword, DeviceName: "First Mac", Platform: "macos", ServerURL: proxy.srv.URL})
	must(t, err)
	_, err = a.svc.ConfirmEmail(waitCode(t, logs, email, "signup_verify"))
	must(t, err)

	b := newDevice(t)
	signIn, err := b.svc.SignIn(account.SignInInput{Email: email, Password: accountPassword, DeviceName: "Second Phone", Platform: "android", ServerURL: root})
	must(t, err)
	if signIn.Status != "signed_in" || signIn.BundleOpen == nil || !*signIn.BundleOpen {
		t.Fatalf("second device sign-in = %+v, want the bundle open", signIn)
	}

	ka := account.KeySource(a.svc)
	kb := account.KeySource(b.svc)

	// Online: A stores backup-1.
	must(t, ka.Change("", func(k *keystore.Keys) error {
		setBackupKey(k, "backup-1", "first key")
		return nil
	}))

	// A goes offline. Its read comes from the copy; its write waits as pending.
	proxy.block.Store(true)
	if ids := liveBackupIDs(t, ka); len(ids) != 1 || ids[0] != "backup-1" {
		t.Fatalf("offline read on A = %v, want [backup-1]", ids)
	}
	must(t, ka.Change("", func(k *keystore.Keys) error {
		setBackupKey(k, "backup-3", "offline key")
		return nil
	}))

	// B edits the server: it adds backup-4 and then deletes backup-1.
	time.Sleep(5 * time.Millisecond)
	must(t, kb.Change("", func(k *keystore.Keys) error {
		setBackupKey(k, "backup-4", "other device key")
		return nil
	}))
	must(t, kb.Change("", func(k *keystore.Keys) error {
		k.BackupKeys.Delete("backup-1", time.Now().UnixMilli())
		return nil
	}))

	// A comes back. Its pending edit is written back with the merge at the next read
	// after it reached the server.
	proxy.block.Store(false)
	_, err := a.svc.ListDevices()
	must(t, err)
	want := []string{"backup-3", "backup-4"}
	if got := liveBackupIDs(t, ka); !equalIDs(got, want) {
		t.Fatalf("device A after write-back = %v, want %v", got, want)
	}
	if got := liveBackupIDs(t, kb); !equalIDs(got, want) {
		t.Fatalf("device B after write-back = %v, want %v", got, want)
	}
	k, err := kb.Read("", true)
	must(t, err)
	if e, ok := k.BackupKeys["backup-1"]; !ok || !e.Deleted {
		t.Fatalf("backup-1 on device B = %+v, want a deletion marker", e)
	}
}

func equalIDs(got, want []string) bool {
	if len(got) != len(want) {
		return false
	}
	for i := range got {
		if got[i] != want[i] {
			return false
		}
	}
	return true
}
