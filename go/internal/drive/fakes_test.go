package drive

import (
	"bytes"
	"context"
	"errors"
	"io"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// memFiles is an in-memory Files. Keys are the Location without its path,
// then the path, so a folder and its children share one map.
type memFiles struct {
	mu    sync.Mutex
	dirs  map[string]bool
	files map[string]string
	// blocked lists Location keys whose writes fail as a repository would.
	blocked map[string]bool
}

func newMemFiles() *memFiles {
	return &memFiles{dirs: map[string]bool{}, files: map[string]string{}, blocked: map[string]bool{}}
}

// splitKey separates a Location ID into its base (kind, head, snapshot, side)
// and its relative path. A malformed ID gets its own base, so it matches nothing.
func splitKey(id string) (string, string) {
	p, err := locations.Parse(id)
	if err != nil {
		return "!invalid", id
	}
	base := locations.ID{Kind: p.Kind, Head: p.Head, Snapshot: p.Snapshot, Side: p.Side}.Format()
	return base, p.Rel
}

func (m *memFiles) Stat(_ context.Context, id string) (Entry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	base, rel := splitKey(id)
	if rel == "" {
		return Entry{Name: "/", IsDir: true, ModTime: time.Unix(0, 0)}, nil
	}
	k := base + "#" + rel
	if c, ok := m.files[k]; ok {
		return Entry{Name: filepath.Base(rel), Size: int64(len(c)), ModTime: time.Unix(1_700_000_000, 0)}, nil
	}
	if m.dirs[k] {
		return Entry{Name: filepath.Base(rel), IsDir: true, ModTime: time.Unix(1_700_000_000, 0)}, nil
	}
	return Entry{}, &Error{Code: "NOT_FOUND", Message: "not found"}
}

func (m *memFiles) List(_ context.Context, id string) ([]Entry, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	base, rel := splitKey(id)
	seen := map[string]Entry{}
	add := func(full string, e Entry) {
		if !strings.HasPrefix(full, base+"#") {
			return
		}
		child := strings.TrimPrefix(full, base+"#")
		parent := ""
		name := child
		if i := strings.LastIndex(child, "/"); i >= 0 {
			parent, name = child[:i], child[i+1:]
		}
		if parent != rel || name == "" {
			return
		}
		e.Name = name
		seen[name] = e
	}
	for k, c := range m.files {
		add(k, Entry{Size: int64(len(c)), ModTime: time.Unix(1_700_000_000, 0)})
	}
	for k := range m.dirs {
		add(k, Entry{IsDir: true, ModTime: time.Unix(1_700_000_000, 0)})
	}
	out := make([]Entry, 0, len(seen))
	for _, e := range seen {
		out = append(out, e)
	}
	sort.Slice(out, func(i, j int) bool { return out[i].Name < out[j].Name })
	return out, nil
}

func (m *memFiles) Open(_ context.Context, id string, offset int64) (io.ReadCloser, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	base, rel := splitKey(id)
	c, ok := m.files[base+"#"+rel]
	if !ok {
		return nil, &Error{Code: "NOT_FOUND", Message: "not found"}
	}
	return io.NopCloser(bytes.NewReader([]byte(c)[offset:])), nil
}

func (m *memFiles) writeCheck(base string) error {
	if m.blocked[base] {
		return &Error{Code: "REPOSITORY_WRITE_BLOCKED", Message: "this would change a backup repository"}
	}
	return nil
}

func (m *memFiles) Create(_ context.Context, id string, body io.Reader) error {
	base, rel := splitKey(id)
	if err := m.writeCheck(base); err != nil {
		return err
	}
	// Read without the lock: the body of a COPY comes from Open.
	data, err := io.ReadAll(body)
	if err != nil {
		return err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	m.files[base+"#"+rel] = string(data)
	return nil
}

func (m *memFiles) Mkdir(_ context.Context, id string) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	base, rel := splitKey(id)
	if err := m.writeCheck(base); err != nil {
		return err
	}
	m.dirs[base+"#"+rel] = true
	return nil
}

func (m *memFiles) Remove(_ context.Context, id string, isDir bool) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	base, rel := splitKey(id)
	if err := m.writeCheck(base); err != nil {
		return err
	}
	k := base + "#" + rel
	delete(m.files, k)
	delete(m.dirs, k)
	if isDir {
		for kk := range m.files {
			if strings.HasPrefix(kk, k+"/") {
				delete(m.files, kk)
			}
		}
		for kk := range m.dirs {
			if strings.HasPrefix(kk, k+"/") {
				delete(m.dirs, kk)
			}
		}
	}
	return nil
}

func (m *memFiles) Move(_ context.Context, from, to string, isDir bool) error {
	m.mu.Lock()
	defer m.mu.Unlock()
	fb, fr := splitKey(from)
	tb, tr := splitKey(to)
	if err := m.writeCheck(fb); err != nil {
		return err
	}
	if err := m.writeCheck(tb); err != nil {
		return err
	}
	fk, tk := fb+"#"+fr, tb+"#"+tr
	if c, ok := m.files[fk]; ok {
		delete(m.files, fk)
		m.files[tk] = c
		return nil
	}
	if !m.dirs[fk] {
		return &Error{Code: "NOT_FOUND", Message: "not found"}
	}
	delete(m.dirs, fk)
	m.dirs[tk] = true
	for kk, c := range m.files {
		if strings.HasPrefix(kk, fk+"/") {
			delete(m.files, kk)
			m.files[tk+strings.TrimPrefix(kk, fk)] = c
		}
	}
	for kk := range m.dirs {
		if strings.HasPrefix(kk, fk+"/") {
			delete(m.dirs, kk)
			m.dirs[tk+strings.TrimPrefix(kk, fk)] = true
		}
	}
	return nil
}

func (m *memFiles) Replace(ctx context.Context, from, to string) error {
	st, err := m.Stat(ctx, from)
	if err != nil {
		return err
	}
	old, err := m.Stat(ctx, to)
	if err != nil {
		return err
	}
	if err := m.Remove(ctx, to, old.IsDir); err != nil {
		return err
	}
	return m.Move(ctx, from, to, st.IsDir)
}

func (m *memFiles) Same(_ context.Context, a, b string) bool { return a == b }

// fakeCatalog gives fixed names.
type fakeCatalog struct {
	conns   []Named
	pairs   []Named
	sides   map[string][]Named
	backups []Named
	snaps   map[string][]Snapshot
}

func (c *fakeCatalog) Connections(context.Context) ([]Named, error) { return c.conns, nil }
func (c *fakeCatalog) SyncPairs(context.Context) ([]Named, error)   { return c.pairs, nil }
func (c *fakeCatalog) PairSides(_ context.Context, key string) ([]Named, error) {
	return c.sides[key], nil
}
func (c *fakeCatalog) Backups(context.Context) ([]Named, error) { return c.backups, nil }
func (c *fakeCatalog) Snapshots(_ context.Context, key string) ([]Snapshot, error) {
	return c.snaps[key], nil
}

// memSecrets keeps the secret in memory.
type memSecrets struct {
	mu        sync.Mutex
	value     string
	ok        bool
	failSave  bool
	failLoads int // this many reads work, the later ones fail; 0 is never
	loads     int
	saveCalls int
}

func (s *memSecrets) Load() (string, bool, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.loads++
	if s.failLoads > 0 && s.loads > s.failLoads {
		return "", false, errors.New("the keychain is locked")
	}
	return s.value, s.ok, nil
}

func (s *memSecrets) Save(secret string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.saveCalls++
	if s.failSave {
		return errors.New("no keychain")
	}
	s.value, s.ok = secret, true
	return nil
}

func (s *memSecrets) Delete() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.value, s.ok = "", false
	return nil
}

// newTestStore creates an app database in a temp folder and returns its path.
func newTestStore(t *testing.T) string {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter.sqlite")
	if err := store.Create(path, "https://sync.example.test"); err != nil {
		t.Fatal(err)
	}
	return path
}

// newTestDrive returns a drive wired to fakes and a temp database.
func newTestDrive(t *testing.T, cat Catalog, files Files) (*Drive, *memSecrets, string) {
	t.Helper()
	dbPath := newTestStore(t)
	secrets := &memSecrets{}
	d := New(Options{
		DataDir: filepath.Dir(dbPath),
		Open: func() (*store.Store, error) {
			return store.Open(dbPath)
		},
		Files:   files,
		Catalog: cat,
		Secrets: secrets,
	})
	t.Cleanup(func() { d.SetLease(false) })
	return d, secrets, dbPath
}

func openTestStore(t *testing.T, path string) *store.Store {
	t.Helper()
	st, err := store.Open(path)
	if err != nil {
		t.Fatal(err)
	}
	return st
}
