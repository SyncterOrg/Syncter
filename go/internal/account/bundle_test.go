package account

import (
	"encoding/json"
	"errors"
	"net/http"
	"sort"
	"sync/atomic"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// switchTransport fails every request while down is set, the way a dropped
// connection does. The client reports that as network_error.
type switchTransport struct {
	down atomic.Bool
}

func (s *switchTransport) RoundTrip(r *http.Request) (*http.Response, error) {
	if s.down.Load() {
		return nil, errors.New("connection refused by test")
	}
	return http.DefaultTransport.RoundTrip(r)
}

// goOffline makes every request from s fail until goOnline is called.
func goOffline(s *Service) *switchTransport {
	sw := &switchTransport{}
	s.http = &http.Client{Transport: sw, Timeout: clientTimeout}
	sw.down.Store(true)
	return sw
}

func setKey(e keystore.Entries, id, password string) {
	raw, _ := json.Marshal(password)
	e.Put(id, raw, time.Now().UnixMilli())
}

func liveIDs(k keystore.Keys) []string {
	var ids []string
	for id := range keystore.Live(k.BackupKeys) {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	return ids
}

func TestOfflineReadFromCopyAndWriteBackMerges(t *testing.T) {
	f := newFakeServer(t)
	const email = "offline@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	b, _ := newTestDevice(t, f)
	signInPassword(t, f, b, email)
	ka, kb := KeySource(a), KeySource(b)

	// Online: device A stores one key.
	mustOK(t, ka.Change("", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "backup-1", "k1")
		return nil
	}))

	// A goes offline: its read comes from the copy and its write waits as pending.
	sw := goOffline(a)
	got, err := ka.Read("", true)
	mustOK(t, err)
	if ids := liveIDs(got); len(ids) != 1 || ids[0] != "backup-1" {
		t.Fatalf("offline read = %v, want [backup-1] from the copy", ids)
	}
	mustOK(t, ka.Change("", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "backup-3", "k3")
		return nil
	}))
	cp, err := a.copyLoad()
	mustOK(t, err)
	if cp == nil || !cp.Pending {
		t.Fatalf("offline write not kept as pending: %+v", cp)
	}

	// B changes the server meanwhile: it adds backup-4 and deletes backup-1.
	time.Sleep(3 * time.Millisecond)
	mustOK(t, kb.Change("", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, "backup-4", "k4")
		return nil
	}))
	mustOK(t, kb.Change("", func(k *keystore.Keys) error {
		k.BackupKeys.Delete("backup-1", time.Now().UnixMilli())
		return nil
	}))

	// A comes back: its pending change is written back with a merge.
	sw.down.Store(false)
	a.lastFailedContact = time.Time{} // 45 seconds later
	got, err = ka.Read("", true)
	mustOK(t, err)
	want := []string{"backup-3", "backup-4"}
	if ids := liveIDs(got); len(ids) != 2 || ids[0] != want[0] || ids[1] != want[1] {
		t.Fatalf("A after write-back = %v, want %v (backup-1 stays deleted)", ids, want)
	}
	cp, err = a.copyLoad()
	mustOK(t, err)
	if cp == nil || cp.Pending {
		t.Fatalf("copy still pending after write-back: %+v", cp)
	}

	gotB, err := kb.Read("", true)
	mustOK(t, err)
	if ids := liveIDs(gotB); len(ids) != 2 || ids[0] != want[0] || ids[1] != want[1] {
		t.Fatalf("B after write-back = %v, want %v", ids, want)
	}
	if !gotB.BackupKeys["backup-1"].Deleted {
		t.Fatal("B lost the deletion marker for backup-1")
	}
}

func TestOfflineWithoutCopyReturnsNetworkError(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, "nocopy@example.com")
	setCopy(t, a, nil)
	goOffline(a)
	_, err := KeySource(a).Read("", true)
	if err == nil || !errors.Is(err, keystore.ErrOffline) {
		t.Fatalf("offline read without copy = %v, want keystore.ErrOffline", err)
	}
}
