//go:build !js

package engine

import (
	"context"
	"errors"
	"os"
	"path"
	"regexp"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs"
)

// Items kept on this device stay readable while their storage is out of reach.
// A storage counts as out of reach when it does not answer within storageWait.
// It is asked again after storageRest: an offline folder would otherwise wait
// for each of its items.
var (
	storageWait = 5 * time.Second
	storageRest = 30 * time.Second
)

var (
	silentMu sync.Mutex
	silent   = map[string]time.Time{} // connection token: when to ask it again
)

var errStorageSilent = errors.New("the storage did not answer a moment ago")

// askSoon runs one request to the storage of a connection and gives up after
// storageWait, also when the storage's client does not listen to its context.
func askSoon[T any](ctx context.Context, token string, ask func(context.Context) (T, error)) (T, error) {
	var none T
	silentMu.Lock()
	again := silent[token]
	silentMu.Unlock()
	if time.Now().Before(again) {
		return none, errStorageSilent
	}
	type answer struct {
		value T
		err   error
	}
	short, cancel := context.WithTimeout(ctx, storageWait)
	defer cancel()
	got := make(chan answer, 1)
	go func() {
		v, err := ask(short)
		got <- answer{v, err}
	}()
	var a answer
	select {
	case a = <-got:
	case <-short.Done():
		a.err = short.Err()
	}
	if a.err != nil && ctx.Err() == nil {
		debuglog.Printf("[Files] storage out of reach: %v", a.err)
		silentMu.Lock()
		silent[token] = time.Now().Add(storageRest)
		silentMu.Unlock()
	}
	return a.value, a.err
}

// keptItem is an item of a connection that is on this device, or a folder on
// the way to one. copyPath is empty for such a folder.
type keptItem struct {
	name     string
	copyPath string
	info     locations.Info
	pin      store.Pin
}

// matches reports whether the copy is the file the storage describes with info:
// the sync engine gives a copy the size and time of its source.
func (k keptItem) matches(info locations.Info) bool {
	return !info.IsDir && k.info.Size == info.Size && k.info.Modified.Sub(info.Modified).Abs() <= time.Second
}

// keptAt returns the item at r as this device keeps it.
func keptAt(r locations.Resolved) (keptItem, bool) {
	if r.ID.Kind != locations.KindConn {
		return keptItem{}, false
	}
	onTheWay := false
	for _, p := range pinsOfConnection(r.ID.Head) {
		if copyPath, ok := locations.PinLocalPath(p.CachePath, p.rel, p.Kind == pinKindFolder, r.ID.Rel); ok {
			if fi, err := os.Stat(copyPath); err == nil {
				return newKeptItem(p.Pin, copyPath, fi), true
			}
		}
		onTheWay = onTheWay || r.ID.Rel == "" || strings.HasPrefix(p.rel, r.ID.Rel+"/")
	}
	return keptItem{name: r.Name(), info: locations.Info{IsDir: true}}, onTheWay
}

func newKeptItem(p store.Pin, copyPath string, fi os.FileInfo) keptItem {
	info := locations.Info{IsDir: fi.IsDir(), Modified: fi.ModTime()}
	if !info.IsDir {
		info.Size = fi.Size()
	}
	return keptItem{name: fi.Name(), copyPath: copyPath, info: info, pin: p}
}

// unfinished matches the name rclone gives a copy that is not complete yet.
var unfinished = regexp.MustCompile(`\.[0-9a-f]{8}\.partial$`)

// keptIn lists what this device keeps of the connection folder r.
func keptIn(r locations.Resolved) []keptItem {
	if r.ID.Kind != locations.KindConn {
		return nil
	}
	var out []keptItem
	seen := map[string]bool{}
	add := func(k keptItem) {
		if !seen[k.name] && !unfinished.MatchString(k.name) {
			seen[k.name] = true
			out = append(out, k)
		}
	}
	for _, p := range pinsOfConnection(r.ID.Head) {
		folder := p.Kind == pinKindFolder
		if copyPath, ok := locations.PinLocalPath(p.CachePath, p.rel, folder, r.ID.Rel); ok {
			entries, _ := os.ReadDir(copyPath) // a file, or no copy yet: nothing in it
			for _, e := range entries {
				if fi, err := e.Info(); err == nil {
					add(newKeptItem(p.Pin, path.Join(copyPath, e.Name()), fi))
				}
			}
			continue
		}
		below := p.rel
		if r.ID.Rel != "" {
			var ok bool
			if below, ok = strings.CutPrefix(p.rel, r.ID.Rel+"/"); !ok {
				continue
			}
		}
		if name, _, deeper := strings.Cut(below, "/"); deeper {
			add(keptItem{name: name, info: locations.Info{IsDir: true}})
		} else if k, ok := keptAt(r.At(p.rel)); ok && k.copyPath != "" {
			k.name = name // the copy of a folder has the pin's own name
			add(k)
		}
	}
	return out
}

// reachable reports whether the storage of r answers, with one request.
func reachable(ctx context.Context, r locations.Resolved) bool {
	_, err := askSoon(ctx, r.ID.Head, func(ctx context.Context) (struct{}, error) {
		f, err := rclone.NewRcloneFS(ctx, r.Remote, "")
		if err != nil {
			return struct{}{}, err
		}
		_, err = f.Fs.NewObject(f.OpContext(ctx), pinnedBelow(r))
		for _, answered := range []error{fs.ErrorObjectNotFound, fs.ErrorDirNotFound, fs.ErrorIsDir, fs.ErrorNotAFile} {
			if errors.Is(err, answered) {
				return struct{}{}, nil
			}
		}
		return struct{}{}, err
	})
	return err == nil
}

// pinnedBelow is a path to ask the storage of r for: r itself, or for the root
// of a connection the first kept item.
func pinnedBelow(r locations.Resolved) string {
	if p := r.Path(); p != "" {
		return p
	}
	return pinsOfConnection(r.ID.Head)[0].rel
}

// statOrKept is locations.Stat. For an item that this device keeps, the copy
// answers when the storage is out of reach.
func statOrKept(ctx context.Context, r locations.Resolved) (locations.Info, bool, error) {
	kept, ok := keptAt(r)
	if !ok {
		return locations.Stat(ctx, r)
	}
	info, exists, err := statSoon(ctx, r)
	if err != nil && ctx.Err() == nil {
		return kept.info, true, nil
	}
	return info, exists, err
}

// statSoon is locations.Stat for an item this device keeps.
func statSoon(ctx context.Context, r locations.Resolved) (locations.Info, bool, error) {
	type found struct {
		info   locations.Info
		exists bool
	}
	got, err := askSoon(ctx, r.ID.Head, func(ctx context.Context) (found, error) {
		info, exists, err := locations.Stat(ctx, r)
		return found{info, exists}, err
	})
	return got.info, got.exists, err
}

// freshKeptFile returns the copy of the file r on this device, when it is the
// file the storage has, or when the storage is out of reach. A single kept file
// that has changed on the storage is copied again for the next time; a kept
// folder has its timer.
func freshKeptFile(ctx context.Context, r locations.Resolved) (string, bool) {
	kept, ok := keptAt(r)
	if !ok || kept.copyPath == "" || kept.info.IsDir {
		return "", false
	}
	info, exists, err := statSoon(ctx, r)
	if ctx.Err() != nil {
		return "", false
	}
	if err != nil || (exists && kept.matches(info)) {
		return kept.copyPath, true
	}
	if exists && kept.pin.Kind == pinKindFile {
		if st, err := openDriveStore(); err == nil {
			defer st.Close()
			if err := queuePin(st, kept.pin, true); err != nil {
				debuglog.Printf("[Files] kept file not refreshed: %v", err)
			}
		}
	}
	return "", false
}

// orKeptItems lists what this device keeps of the connection folder r when its
// storage is out of reach. Without kept items in it the listing is produce's.
func orKeptItems(r locations.Resolved, produce locations.Producer) locations.Producer {
	return func(ctx context.Context, emit func(locations.Item)) error {
		kept := keptIn(r)
		if len(kept) == 0 || reachable(ctx, r) || ctx.Err() != nil {
			return produce(ctx, emit)
		}
		for _, k := range kept {
			emit(locations.NewItem(r, r.ID.Rel, k.name, k.info.IsDir, k.info.Size, k.info.Modified, ""))
		}
		return locations.ErrKeptOnly
	}
}

// forgetListing drops the stored listing of the folder that holds an item.
func forgetListing(item locations.ID) {
	dir := path.Dir(item.Rel)
	if dir == "." {
		dir = ""
	}
	locations.Default.Forget(item.WithRel(dir))
}
