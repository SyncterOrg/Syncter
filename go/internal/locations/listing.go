package locations

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"errors"
	"io/fs"
	"net"
	"runtime"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	fsx "github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
)

// Item is one entry in a folder listing. The app reads this JSON shape.
type Item struct {
	ID       string `json:"id"`
	Name     string `json:"name"`
	Path     string `json:"path"`
	IsFolder bool   `json:"is_folder"`
	Size     int64  `json:"size"`
	Modified string `json:"modified,omitempty"`
	MIME     string `json:"mime,omitempty"`
	Hash     string `json:"hash,omitempty"`
	// Backup versions: the entry is not in the latest snapshot.
	DeletedSince bool `json:"deleted_since,omitempty"`
	// Connections: the entry is kept on this device, and whether that copy is there.
	Pinned  bool `json:"pinned,omitempty"`
	Present bool `json:"present,omitempty"`
	// Sync pairs: synced, syncing, conflict, error or pending. Error is the short
	// text of an error status: the error class the storage gave.
	Status string `json:"status,omitempty"`
	Error  string `json:"error,omitempty"`
}

// NewItem builds the listing entry for name inside folder r at rel.
func NewItem(r Resolved, rel, name string, isFolder bool, size int64, modified time.Time, mime string) Item {
	childRel := JoinRel(rel, name)
	it := Item{
		ID:       r.ID.WithRel(childRel).Format(),
		Name:     name,
		Path:     childRel,
		IsFolder: isFolder,
		Size:     size,
		MIME:     mime,
	}
	if isFolder {
		it.Size = 0
	}
	it.Modified = formatTime(modified)
	return it
}

// Producer feeds one listing: it calls emit for each entry and returns when
// the folder is done or ctx is cancelled.
type Producer func(ctx context.Context, emit func(Item)) error

const (
	// BatchMax caps the items one LocationsListNext call returns.
	BatchMax = 500
	// BatchWait is how long a call waits for a full batch before it returns
	// what it has.
	BatchWait = 100 * time.Millisecond
	// IdleTimeout drops a listing that nobody has pulled for this long.
	IdleTimeout = time.Minute
	// cacheMaxFolders bounds the folder cache; the oldest listing is evicted.
	cacheMaxFolders = 64
)

var (
	errListingNotFound = &Error{Code: "LISTING_NOT_FOUND", Message: "listing not found or already finished"}
	errCancelled       = &Error{Code: "CANCELLED", Message: "listing cancelled"}

	// ErrKeptOnly ends a listing that could only give what this device keeps of
	// the folder, because its storage is out of reach. It is no failure: the
	// items count, and the listing is not reused.
	ErrKeptOnly = errors.New("the storage is out of reach; only the kept items are listed")
)

// StartOptions says how a listing is cached.
type StartOptions struct {
	Key     string // canonical folder Location ID
	Cache   bool   // keep the full listing for reuse
	Refresh bool   // ignore a cached listing; the new one replaces it
}

// StartResult is what a new listing reports to the app.
type StartResult struct {
	ListingID string
	ListedAt  time.Time
	Cached    bool
}

type cachedFolder struct {
	items    []Item
	listedAt time.Time
}

// Listings runs streamed folder listings and keeps their folder cache.
type Listings struct {
	// Now and Idle are for tests; zero values mean time.Now and IdleTimeout.
	Now  func() time.Time
	Idle time.Duration

	mu       sync.Mutex
	sessions map[string]*listing
	cache    map[string]cachedFolder
}

// Default is the engine's listing table.
var Default = &Listings{}

func (m *Listings) now() time.Time {
	if m.Now != nil {
		return m.Now()
	}
	return time.Now()
}

func (m *Listings) idle() time.Duration {
	if m.Idle > 0 {
		return m.Idle
	}
	return IdleTimeout
}

type listing struct {
	cancel context.CancelFunc
	notify chan struct{}

	// lastPull is read and written under Listings.mu only.
	lastPull time.Time

	mu        sync.Mutex
	pending   []Item
	collected []Item // filled only when the listing is cached
	cacheable bool
	done      bool
	err       error
	cancelled bool
	listedAt  time.Time
	cached    bool
}

func newListingID() string {
	var b [8]byte
	if _, err := rand.Read(b[:]); err != nil {
		panic(err) // no entropy: nothing a listing could do
	}
	return "l" + hex.EncodeToString(b[:])
}

// Start begins a listing. A cache hit is served from memory and needs no
// producer call. Otherwise produce runs in the background.
func (m *Listings) Start(opts StartOptions, produce Producer) (StartResult, error) {
	m.mu.Lock()
	if m.sessions == nil {
		m.sessions = map[string]*listing{}
		m.cache = map[string]cachedFolder{}
	}
	now := m.now()
	m.sweepLocked(now)

	id := newListingID()
	l := &listing{notify: make(chan struct{}, 1), lastPull: now}

	if opts.Cache && !opts.Refresh {
		if c, ok := m.cache[opts.Key]; ok {
			l.pending = append([]Item(nil), c.items...)
			l.done, l.cached, l.listedAt = true, true, c.listedAt
			l.cancel = func() {} // nothing runs in the background
			m.sessions[id] = l
			m.mu.Unlock()
			return StartResult{ListingID: id, ListedAt: c.listedAt, Cached: true}, nil
		}
	}

	ctx, cancel := context.WithCancel(context.Background())
	l.cancel = cancel
	l.cacheable = opts.Cache
	l.listedAt = now
	m.sessions[id] = l
	m.mu.Unlock()

	go m.run(ctx, l, opts, produce)
	return StartResult{ListingID: id, ListedAt: now}, nil
}

func (m *Listings) run(ctx context.Context, l *listing, opts StartOptions, produce Producer) {
	err := func() (err error) {
		defer crash.Catch("folder listing", &err)
		return produce(ctx, l.push)
	}()

	// Store the cache before done is seen, so a caller that sees the last
	// batch can start a cached listing straight away.
	l.mu.Lock()
	cacheable := l.cacheable && err == nil
	items, listedAt := l.collected, l.listedAt
	l.collected = nil
	l.mu.Unlock()
	if cacheable {
		m.putCache(opts.Key, items, listedAt)
	}

	l.mu.Lock()
	l.done = true
	l.err = err
	l.mu.Unlock()
	l.signal()
}

func (l *listing) push(it Item) {
	l.mu.Lock()
	l.pending = append(l.pending, it)
	if l.cacheable {
		l.collected = append(l.collected, it)
	}
	l.mu.Unlock()
	l.signal()
}

func (l *listing) signal() {
	select {
	case l.notify <- struct{}{}:
	default:
	}
}

// takeLocked removes up to BatchMax items. Callers hold l.mu.
func (l *listing) takeLocked() (out []Item, done bool, err error) {
	n := min(len(l.pending), BatchMax)
	out = append([]Item{}, l.pending[:n]...)
	l.pending = l.pending[n:]
	done = l.done && len(l.pending) == 0
	return out, done, l.err
}

// Next returns the next batch of a listing and whether it is the last one.
// It waits up to BatchWait for a full batch. The last batch of a listing that
// ended with ErrKeptOnly comes with that error.
func (m *Listings) Next(id string) ([]Item, bool, error) {
	m.mu.Lock()
	now := m.now()
	m.sweepLocked(now)
	l, ok := m.sessions[id]
	if !ok {
		m.mu.Unlock()
		return nil, false, errListingNotFound
	}
	l.lastPull = now
	m.mu.Unlock()

	deadline := time.NewTimer(BatchWait)
	defer deadline.Stop()
	for {
		l.mu.Lock()
		if l.cancelled {
			l.mu.Unlock()
			return nil, false, errCancelled
		}
		if len(l.pending) >= BatchMax || l.done {
			out, done, err := l.takeLocked()
			l.mu.Unlock()
			return m.finishBatch(id, out, done, err)
		}
		l.mu.Unlock()

		select {
		case <-l.notify:
		case <-deadline.C:
			l.mu.Lock()
			if l.cancelled {
				l.mu.Unlock()
				return nil, false, errCancelled
			}
			out, done, err := l.takeLocked()
			l.mu.Unlock()
			return m.finishBatch(id, out, done, err)
		}
	}
}

// finishBatch drops a listing that has ended and reports its error with the
// last batch.
func (m *Listings) finishBatch(id string, out []Item, done bool, err error) ([]Item, bool, error) {
	if !done {
		return out, false, nil
	}
	m.drop(id)
	if errors.Is(err, ErrKeptOnly) {
		return out, true, ErrKeptOnly
	}
	if err != nil {
		return nil, true, ReadError(err)
	}
	return out, true, nil
}

// Cancel stops a listing and drops it. An unknown ID is not an error.
func (m *Listings) Cancel(id string) {
	m.mu.Lock()
	l, ok := m.sessions[id]
	delete(m.sessions, id)
	m.mu.Unlock()
	if !ok {
		return
	}
	l.mu.Lock()
	l.cancelled = true
	l.mu.Unlock()
	l.cancel()
	l.signal()
}

func (m *Listings) drop(id string) {
	m.mu.Lock()
	l, ok := m.sessions[id]
	delete(m.sessions, id)
	m.mu.Unlock()
	if ok {
		l.cancel()
	}
}

// sweepLocked drops listings nobody has pulled for the idle timeout. Callers
// hold m.mu.
func (m *Listings) sweepLocked(now time.Time) {
	for id, l := range m.sessions {
		if now.Sub(l.lastPull) > m.idle() {
			l.cancel()
			delete(m.sessions, id)
		}
	}
}

// Forget drops the stored listings that a change of item can make wrong: the one
// of the folder that holds it, its own, and those below it.
func (m *Listings) Forget(item ID) {
	own := item.Format()
	m.mu.Lock()
	defer m.mu.Unlock()
	delete(m.cache, item.WithRel(parentRel(item.Rel)).Format())
	for key := range m.cache {
		if key == own || strings.HasPrefix(key, own+"/") {
			delete(m.cache, key)
		}
	}
}

// ForgetAll drops every stored listing.
func (m *Listings) ForgetAll() {
	m.mu.Lock()
	defer m.mu.Unlock()
	clear(m.cache)
}

// putCache stores a finished listing, evicting the oldest folder when full.
func (m *Listings) putCache(key string, items []Item, listedAt time.Time) {
	m.mu.Lock()
	defer m.mu.Unlock()
	if _, exists := m.cache[key]; !exists && len(m.cache) >= cacheMaxFolders {
		var oldestKey string
		var oldest time.Time
		for k, c := range m.cache {
			if oldestKey == "" || c.listedAt.Before(oldest) {
				oldestKey, oldest = k, c.listedAt
			}
		}
		delete(m.cache, oldestKey)
	}
	m.cache[key] = cachedFolder{items: items, listedAt: listedAt}
}

// ReadError keeps a *Error and turns any other error of a storage into one the
// person can read. The storage's own text can name hosts and accounts, so it
// goes to the debug log only.
func ReadError(err error) *Error {
	var le *Error
	if errors.As(err, &le) {
		return le
	}
	if errors.Is(err, crash.Err) {
		return &Error{Code: crash.Code, Message: crash.Message}
	}
	debuglog.Printf("[Locations] storage: %v", err)
	if AccessRefused(err) {
		return &Error{Code: "CAPABILITY_DENIED", Message: "the storage does not allow this"}
	}
	if runtime.GOOS == "ios" && noWayToHomeServer(err) {
		return &Error{Code: "LOCAL_NETWORK_DENIED", Message: "the server on this network did not answer"}
	}
	return &Error{Code: "LIST_ERROR", Message: "the storage did not answer"}
}

// noWayToHomeServer reports what an iPhone answers for a server of the home
// network while Local Network is off for the app. It answers the same for one
// that is switched off.
func noWayToHomeServer(err error) bool {
	var op *net.OpError
	if errors.Is(err, syscall.EHOSTUNREACH) && errors.As(err, &op) {
		addr, ok := op.Addr.(*net.TCPAddr)
		return ok && (addr.IP.IsPrivate() || addr.IP.IsLinkLocalUnicast())
	}
	var dns *net.DNSError
	return errors.As(err, &dns) && dns.IsNotFound && strings.HasSuffix(strings.TrimSuffix(dns.Name, "."), ".local")
}

// ServerTimes makes the storages opened with the returned context report the
// time they stored a file. S3 and some others keep the file's own time apart
// and give it only for one more request per file.
func ServerTimes(ctx context.Context) context.Context {
	ctx, ci := fsx.AddConfig(ctx)
	ci.UseServerModTime = true
	return ctx
}

// ListFolder returns a producer that lists the folder r with rclone. Recursive
// lists every level and is never cached by the caller. The change times are the
// storage's own (ServerTimes), and the type comes from the name: the exact ones
// cost one request per file on some storages.
func ListFolder(r Resolved, recursive bool) Producer {
	return func(ctx context.Context, emit func(Item)) error {
		ctx = ServerTimes(ctx)
		rfs, err := rclone.NewRcloneFS(ctx, r.Remote, r.Path())
		if err != nil {
			return notFoundOr(err)
		}
		opt := &operations.ListJSONOpt{Recurse: recursive, NoMimeType: true}
		err = operations.ListJSON(rfs.OpContext(ctx), rfs.Fs, "", opt, func(it *operations.ListJSONItem) error {
			rel := JoinRel(r.ID.Rel, it.Path)
			mime := "inode/directory"
			if !it.IsDir {
				mime = fsx.MimeTypeFromName(it.Name)
			}
			emit(Item{
				ID:       r.ID.WithRel(rel).Format(),
				Name:     it.Name,
				Path:     rel,
				IsFolder: it.IsDir,
				Size:     max(it.Size, 0),
				Modified: formatTime(it.ModTime.When),
				MIME:     mime,
			})
			return nil
		})
		if err != nil {
			return notFoundOr(err)
		}
		return nil
	}
}

func notFoundOr(err error) error {
	if errors.Is(err, fs.ErrNotExist) || errors.Is(err, fsx.ErrorDirNotFound) {
		return &Error{Code: "NOT_FOUND", Message: "folder not found"}
	}
	return ReadError(err)
}

func formatTime(t time.Time) string {
	if t.IsZero() {
		return ""
	}
	return t.UTC().Format(time.RFC3339)
}
