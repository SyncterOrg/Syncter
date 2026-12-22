package account

import (
	"bytes"
	"errors"
	"io"
	"net/http"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// line is a network that a test can cut, put behind a broken proxy, or cut for single
// requests.
type line struct {
	mu     sync.Mutex
	down   bool
	status int // when set, every request gets this status with an HTML body
	drop   func(req *http.Request) bool
	calls  int
}

func (l *line) set(fn func(*line)) { l.mu.Lock(); defer l.mu.Unlock(); fn(l) }

func (l *line) RoundTrip(req *http.Request) (*http.Response, error) {
	l.mu.Lock()
	l.calls++
	down, status, drop := l.down, l.status, l.drop
	l.mu.Unlock()
	if down || (drop != nil && drop(req)) {
		return nil, errors.New("network is down")
	}
	if status != 0 {
		return &http.Response{StatusCode: status, Header: http.Header{"Content-Type": {"text/html"}},
			Body: io.NopCloser(bytes.NewBufferString("<html>Bad gateway</html>")), Request: req}, nil
	}
	return http.DefaultTransport.RoundTrip(req)
}

// putOn connects s through a line.
func putOn(s *Service) *line {
	l := &line{}
	s.http = &http.Client{Transport: l, Timeout: clientTimeout}
	return l
}

// backOnline lifts the cut, some time after the last failed contact.
func (l *line) backOnline(s *Service) {
	l.set(func(l *line) { l.down, l.status, l.drop = false, 0, nil })
	s.lastFailedContact = time.Time{}
}

func addKey(t *testing.T, s *Service, id, pw string) {
	t.Helper()
	mustOK(t, KeySource(s).Change("", func(k *keystore.Keys) error {
		setKey(k.BackupKeys, id, pw)
		return nil
	}))
}

// addKeyOffline makes a key while s has no connection and returns the cut line.
func addKeyOffline(t *testing.T, s *Service, id, pw string) *line {
	t.Helper()
	l := putOn(s)
	l.set(func(l *line) { l.down = true })
	addKey(t, s, id, pw)
	return l
}

// endSessions ends every session on the server without a wipe order.
func (f *fakeServer) endSessions() {
	f.mu.Lock()
	defer f.mu.Unlock()
	for _, d := range f.devices {
		d.ended = true
	}
}

// pendingCopy reports whether s keeps a copy with unsent changes.
func pendingCopy(t *testing.T, s *Service) bool {
	t.Helper()
	cp, err := s.copyLoad()
	mustOK(t, err)
	return cp != nil && cp.Pending
}
