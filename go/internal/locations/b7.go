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
	"time"
)

// TreeCacheLimit caps the device copy of backup trees. Trees are kept by ID
// for good; the least recently used go first when the cap is passed.
const TreeCacheLimit = 512 << 20

// PinLowSpace is the free space under which the app warns that pins may fill
// the device.
const PinLowSpace = 5 << 30

var hexID = regexp.MustCompile(`^[0-9a-f]{1,128}$`)

// TreeCache keeps the raw JSON of backup trees on this device, keyed by tree
// ID. Snapshots never change, so an entry never goes stale.
type TreeCache struct {
	Dir   string
	Limit int64
}

// Load returns the stored tree with ID id. A hit counts as a use.
func (c TreeCache) Load(id string) ([]byte, bool) {
	if !hexID.MatchString(id) {
		return nil, false
	}
	p := filepath.Join(c.Dir, id+".json")
	b, err := os.ReadFile(p)
	if err != nil {
		return nil, false
	}
	now := time.Now()
	_ = os.Chtimes(p, now, now)
	return b, true
}

// Store writes a tree and then evicts the least recently used trees while the
// folder is above the limit. The tree just written is never removed.
func (c TreeCache) Store(id string, data []byte) error {
	if !hexID.MatchString(id) {
		return errors.New("tree ID is not hex")
	}
	if err := os.MkdirAll(c.Dir, 0o700); err != nil {
		return err
	}
	final := filepath.Join(c.Dir, id+".json")
	tmp := final + ".tmp"
	if err := os.WriteFile(tmp, data, 0o600); err != nil {
		return err
	}
	if err := os.Rename(tmp, final); err != nil {
		_ = os.Remove(tmp)
		return err
	}
	return c.evict(final)
}

func (c TreeCache) evict(keep string) error {
	limit := c.Limit
	if limit <= 0 {
		limit = TreeCacheLimit
	}
	entries, err := os.ReadDir(c.Dir)
	if err != nil {
		return err
	}
	type file struct {
		path string
		size int64
		at   time.Time
	}
	var files []file
	var total int64
	for _, e := range entries {
		if e.IsDir() || !strings.HasSuffix(e.Name(), ".json") {
			continue
		}
		fi, err := e.Info()
		if err != nil {
			continue
		}
		p := filepath.Join(c.Dir, e.Name())
		files = append(files, file{p, fi.Size(), fi.ModTime()})
		total += fi.Size()
	}
	if total <= limit {
		return nil
	}
	sort.Slice(files, func(i, j int) bool { return files[i].at.Before(files[j].at) })
	for _, f := range files {
		if total <= limit {
			break
		}
		if f.path == keep {
			continue
		}
		if os.Remove(f.path) == nil {
			total -= f.size
		}
	}
	return nil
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
		case okA && okB && sameContent(ia, ib):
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
// for files, the same size and change time.
func sameContent(x, y Item) bool {
	if x.IsFolder != y.IsFolder {
		return false
	}
	if x.IsFolder {
		return true
	}
	return x.Size == y.Size && x.Modified == y.Modified
}

// LowSpace reports whether free bytes are under PinLowSpace.
func LowSpace(freeBytes int64) bool {
	return freeBytes < PinLowSpace
}

// FormatVersionTime formats a snapshot time for the version list.
func FormatVersionTime(t time.Time) string {
	return t.UTC().Format(time.RFC3339)
}
