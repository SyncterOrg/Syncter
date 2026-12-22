package locations

import (
	"encoding/json"
	"errors"
	"os"
	"path"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	"sync"
	"time"
)

// TreeCacheLimit caps the device copy of backup trees. Trees are kept by ID
// for good; the least recently used go first when the cap is passed.
const TreeCacheLimit = 512 << 20

// PinLowSpace is the free space under which the app warns that pins may fill
// the device.
const PinLowSpace = 5 << 30

var hexID = regexp.MustCompile(`^[0-9a-f]{1,128}$`)

// TreeCache keeps the raw JSON of backup trees on this device: one folder for
// each repository, with a file for each tree. Snapshots never change, so an
// entry never goes stale. The files hold names of the person's files, so they go
// with the backup (Forget).
type TreeCache struct {
	Dir   string
	Limit int64
}

// treeSizes is what each cache folder holds, so that a new tree does not cost a
// look at all the others.
var (
	treeSizesMu sync.Mutex
	treeSizes   = map[string]int64{}
)

func (c TreeCache) file(repo, id string) (string, bool) {
	return filepath.Join(c.Dir, repo, id+".json"), hexID.MatchString(repo) && hexID.MatchString(id)
}

// Load returns the tree with ID id of a repository, which its token names. A
// hit counts as a use.
func (c TreeCache) Load(repo, id string) ([]byte, bool) {
	p, ok := c.file(repo, id)
	if !ok {
		return nil, false
	}
	b, err := os.ReadFile(p)
	if err != nil {
		return nil, false
	}
	now := time.Now()
	_ = os.Chtimes(p, now, now)
	return b, true
}

// Store writes a tree. When the cache is above its limit, the least recently
// used trees go, but never the one just written.
func (c TreeCache) Store(repo, id string, data []byte) error {
	final, ok := c.file(repo, id)
	if !ok {
		return errors.New("repository token or tree ID is not hex")
	}
	if err := os.MkdirAll(filepath.Dir(final), 0o700); err != nil {
		return err
	}
	tmp := final + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	if err := os.Rename(tmp, final); err != nil {
		_ = os.Remove(tmp)
		return err
	}

	limit := c.Limit
	if limit <= 0 {
		limit = TreeCacheLimit
	}
	treeSizesMu.Lock()
	defer treeSizesMu.Unlock()
	total, known := treeSizes[c.Dir]
	total += int64(len(data))
	if !known || total > limit {
		total = c.evict(final, limit)
	}
	treeSizes[c.Dir] = total
	return nil
}

// Forget removes the trees of one repository, or of all with an empty token.
func (c TreeCache) Forget(repo string) error {
	treeSizesMu.Lock()
	defer treeSizesMu.Unlock()
	delete(treeSizes, c.Dir) // counted again with the next tree
	if repo != "" && !hexID.MatchString(repo) {
		return errors.New("repository token is not hex")
	}
	return os.RemoveAll(filepath.Join(c.Dir, repo))
}

// evict removes the least recently used trees while the cache is above limit
// and returns the size of what is left. It then goes on to nine tenths of the
// limit, so that the next trees do not each start it again.
func (c TreeCache) evict(keep string, limit int64) int64 {
	type file struct {
		path string
		size int64
		at   time.Time
	}
	var files []file
	var total int64
	_ = filepath.WalkDir(c.Dir, func(p string, e os.DirEntry, err error) error {
		if err != nil || e.IsDir() || !strings.HasSuffix(p, ".json") {
			return nil
		}
		if filepath.Dir(p) == filepath.Clean(c.Dir) {
			_ = os.Remove(p) // from before each repository had its folder
			return nil
		}
		if fi, err := e.Info(); err == nil {
			files = append(files, file{p, fi.Size(), fi.ModTime()})
			total += fi.Size()
		}
		return nil
	})
	if total <= limit {
		return total
	}
	sort.Slice(files, func(i, j int) bool { return files[i].at.Before(files[j].at) })
	for _, f := range files {
		if total <= limit/10*9 {
			break
		}
		if f.path != keep && os.Remove(f.path) == nil {
			total -= f.size
		}
	}
	return total
}

// Version is one snapshot in which a path exists. ID is the Location ID of
// the entry inside that snapshot.
type Version struct {
	Snapshot string `json:"snapshot"`
	Time     string `json:"time"`
	ID       string `json:"id"`
	IsFolder bool   `json:"is_folder"`
	Size     int64  `json:"size"`
	Modified string `json:"modified,omitempty"`
}

// VersionIndex is what is known about one path in one repository: the
// snapshots already read and the versions found in them. It is cached on the
// device and extended when new snapshots appear.
type VersionIndex struct {
	Path     string    `json:"path"`
	Read     []string  `json:"read"`
	Versions []Version `json:"versions"`
}

// Missing returns the snapshot IDs of snaps that the index has not read yet.
func (v VersionIndex) Missing(snaps []string) []string {
	have := map[string]bool{}
	for _, s := range v.Read {
		have[s] = true
	}
	var out []string
	for _, s := range snaps {
		if !have[s] {
			out = append(out, s)
		}
	}
	return out
}

// VersionIndexPath is the cache file of one path in one repository. The key
// hashes the repository token and the path, so the file name holds no path.
func VersionIndexPath(dir, repoToken, rel string) string {
	return filepath.Join(dir, repoToken+"-"+ShortHash(rel)+".json")
}

// LoadVersionIndex reads a cached index. A missing or unreadable file gives an
// empty index for rel.
func LoadVersionIndex(file, rel string) VersionIndex {
	b, err := os.ReadFile(file)
	if err != nil {
		return VersionIndex{Path: rel}
	}
	var v VersionIndex
	if err := json.Unmarshal(b, &v); err != nil || v.Path != rel {
		return VersionIndex{Path: rel}
	}
	return v
}

// ForgetVersionIndexes removes the indexes of one repository, or of all with an
// empty token.
func ForgetVersionIndexes(dir, repoToken string) error {
	entries, err := os.ReadDir(dir)
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	for _, e := range entries {
		if repoToken == "" || strings.HasPrefix(e.Name(), repoToken+"-") {
			err = errors.Join(err, os.Remove(filepath.Join(dir, e.Name())))
		}
	}
	return err
}

// VersionIndexLimit is how many paths keep their index; the ones not used for
// the longest time go first.
const VersionIndexLimit = 500

// trimVersionIndexes keeps at most VersionIndexLimit files in dir.
func trimVersionIndexes(dir string) {
	entries, err := os.ReadDir(dir)
	if err != nil || len(entries) <= VersionIndexLimit {
		return
	}
	used := func(e os.DirEntry) time.Time {
		fi, err := e.Info()
		if err != nil {
			return time.Time{}
		}
		return fi.ModTime()
	}
	sort.Slice(entries, func(i, j int) bool { return used(entries[i]).Before(used(entries[j])) })
	for _, e := range entries[:len(entries)-VersionIndexLimit] {
		_ = os.Remove(filepath.Join(dir, e.Name()))
	}
}

// SaveVersionIndex writes an index atomically.
func SaveVersionIndex(file string, v VersionIndex) error {
	if err := os.MkdirAll(filepath.Dir(file), 0o700); err != nil {
		return err
	}
	b, err := json.Marshal(v)
	if err != nil {
		return err
	}
	tmp := file + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return err
	}
	if err := os.Rename(tmp, file); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	trimVersionIndexes(filepath.Dir(file))
	return nil
}

// ShortHash is a stable 16 hex character hash of s, used for cache file names.
func ShortHash(s string) string {
	return token("file-cache\x00" + s)
}

// Pinned reports whether item rel is covered by a pin of pinRel. A folder pin
// covers everything below it; a file pin covers the file only.
func Pinned(pinRel string, isFolder bool, rel string) bool {
	if rel == pinRel {
		return true
	}
	return isFolder && pinRel != "" && strings.HasPrefix(rel, pinRel+"/")
}

// PinLocalPath is where the cache copy of item rel lives for a pin. The cache
// folder mirrors the pinned folder; a file pin keeps the file directly in it.
// It returns false when rel is not covered by the pin.
func PinLocalPath(cacheDir, pinRel string, isFolder bool, rel string) (string, bool) {
	if !Pinned(pinRel, isFolder, rel) {
		return "", false
	}
	base := pinRel
	if !isFolder {
		base = path.Dir(pinRel)
		if base == "." {
			base = ""
		}
	}
	inside := rel
	switch {
	case base == "":
	case rel == base:
		inside = ""
	default:
		inside = strings.TrimPrefix(rel, base+"/")
	}
	return filepath.Join(cacheDir, filepath.FromSlash(inside)), true
}

// SideStatus is the state of one file in a sync pair's merged view.
type SideStatus string

const (
	StatusSynced   SideStatus = "synced"
	StatusSyncing  SideStatus = "syncing"
	StatusConflict SideStatus = "conflict"
	StatusError    SideStatus = "error"
	StatusPending  SideStatus = "pending"
)

// MergePair merges the two sides of a pair at one folder into one list, one
// entry per name. A path in conflicts is a conflict; a path in refused (path to
// the short error text) is an error; an entry on both sides with the same kind
// and size is synced; any other entry is syncing while a run is active and
// pending otherwise. A name on both sides keeps side a's ID.
func MergePair(a, b []Item, conflicts map[string]bool, refused map[string]string, running bool) []Item {
	return MergePairWithin(a, b, conflicts, refused, running, 0)
}

// SizeOnly is the window of a pair with a side that keeps no change times.
const SizeOnly time.Duration = -1

// MergePairWithin is MergePair for sides that keep change times in different
// precision: files of one size are synced when their times differ by window at
// most, or at any time with SizeOnly.
func MergePairWithin(a, b []Item, conflicts map[string]bool, refused map[string]string, running bool, window time.Duration) []Item {
	byA := make(map[string]Item, len(a))
	for _, it := range a {
		byA[it.Name] = it
	}
	byB := make(map[string]Item, len(b))
	for _, it := range b {
		byB[it.Name] = it
	}
	names := make([]string, 0, len(byA)+len(byB))
	for name := range byA {
		names = append(names, name)
	}
	for name := range byB {
		if _, ok := byA[name]; !ok {
			names = append(names, name)
		}
	}
	sort.Strings(names)

	out := make([]Item, 0, len(names))
	for _, name := range names {
		ia, okA := byA[name]
		ib, okB := byB[name]
		it := ia
		if !okA {
			it = ib
		}
		status := StatusPending
		switch {
		case conflicts[it.Path]:
			status = StatusConflict
		case refused[it.Path] != "":
			status = StatusError
			it.Error = refused[it.Path]
		case okA && okB && sameContent(ia, ib, window):
			status = StatusSynced
		case running:
			status = StatusSyncing
		}
		it.Status = string(status)
		out = append(out, it)
	}
	return out
}

// sameContent reports whether two items of one name are the same kind and,
// for files, the same size and a change time within window.
func sameContent(x, y Item, window time.Duration) bool {
	if x.IsFolder != y.IsFolder {
		return false
	}
	if x.IsFolder {
		return true
	}
	return x.Size == y.Size && (window == SizeOnly || sameTime(x.Modified, y.Modified, window))
}

// sameTime compares two item times. Without a window they are equal as text;
// with one, a time that is not known matches nothing.
func sameTime(x, y string, window time.Duration) bool {
	if window == 0 {
		return x == y
	}
	tx, errX := time.Parse(time.RFC3339, x)
	ty, errY := time.Parse(time.RFC3339, y)
	return errX == nil && errY == nil && tx.Sub(ty).Abs() <= window
}

// LowSpace reports whether free bytes are under PinLowSpace.
func LowSpace(freeBytes int64) bool {
	return freeBytes < PinLowSpace
}

// FormatVersionTime formats a snapshot time for the version list.
func FormatVersionTime(t time.Time) string {
	return t.UTC().Format(time.RFC3339)
}
