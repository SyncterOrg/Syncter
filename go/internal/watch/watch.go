// Package watch watches directory trees and calls a callback once changes
// under a tree have been quiet for that tree's debounce, mirroring the Flutter
// app's folder sync watchers.
package watch

import (
	"errors"
	"fmt"
	"io/fs"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/fsnotify/fsnotify"
)

var errClosed = errors.New("watch: watcher closed")

type keyState struct {
	root     string
	debounce time.Duration
	timer    *time.Timer
	dirs     map[string]struct{} // directories this key accounts for
}

// Watcher watches directory trees and calls OnChange(key) once changes under a
// tree have been quiet for that tree's debounce.
type Watcher struct {
	mu       sync.Mutex
	onChange func(key string)
	logf     func(format string, args ...any)
	fsys     *fsnotify.Watcher
	keys     map[string]*keyState
	refs     map[string]int // per-directory reference count across keys
	closed   bool
	inflight sync.WaitGroup // callbacks past the closed check; Close waits
	ignored  []string       // trees never watched and whose events never count
}

// New creates a Watcher. A nil logf discards log lines.
func New(onChange func(key string), logf func(format string, args ...any)) (*Watcher, error) {
	if logf == nil {
		logf = func(string, ...any) {}
	}
	fsys, err := fsnotify.NewWatcher()
	if err != nil {
		return nil, err
	}
	w := &Watcher{
		onChange: onChange,
		logf:     logf,
		fsys:     fsys,
		keys:     make(map[string]*keyState),
		refs:     make(map[string]int),
	}
	go w.loop()
	return w, nil
}

// Ignore excludes trees from every key: no directory under them is watched
// and no event under them schedules a callback. Syncter's own data, cache
// and temp folders go here, or backing up a folder that contains them would
// trigger itself forever.
func (w *Watcher) Ignore(roots ...string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	for _, root := range roots {
		if root = strings.TrimSpace(root); root != "" {
			w.ignored = append(w.ignored, filepath.Clean(root))
		}
	}
}

// inAny reports whether path sits in one of the trees.
func inAny(roots []string, path string) bool {
	for _, root := range roots {
		if contains(root, path) {
			return true
		}
	}
	return false
}

// Set starts watching root (recursively) under key, replacing any earlier
// root or debounce for that key. root must be an existing directory.
func (w *Watcher) Set(key, root string, debounce time.Duration) error {
	root = filepath.Clean(root)
	fi, err := os.Stat(root)
	if err != nil {
		return err
	}
	if !fi.IsDir() {
		return fmt.Errorf("watch: %s is not a directory", root)
	}
	w.mu.Lock()
	ignored := w.ignored
	w.mu.Unlock()
	// fsnotify is not recursive: collect every directory first so a failed
	// walk leaves existing state untouched.
	var dirs []string
	if err := filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return err
		}
		if d.IsDir() {
			if inAny(ignored, path) {
				return filepath.SkipDir
			}
			dirs = append(dirs, path)
		}
		return nil
	}); err != nil {
		return err
	}

	w.mu.Lock()
	defer w.mu.Unlock()
	if w.closed {
		return errClosed
	}

	w.dropKeyLocked(key)

	st := &keyState{root: root, debounce: debounce, dirs: make(map[string]struct{}, len(dirs))}
	var added []string
	for _, d := range dirs {
		if w.refs[d] == 0 {
			added = append(added, d)
		}
		w.refs[d]++
		st.dirs[d] = struct{}{}
	}
	for _, d := range added {
		if err := w.fsys.Add(d); err != nil {
			// Roll back so the key ends up not watched.
			for _, dd := range dirs {
				w.refs[dd]--
				delete(st.dirs, dd)
				if w.refs[dd] <= 0 {
					delete(w.refs, dd)
					_ = w.fsys.Remove(dd)
				}
			}
			return err
		}
	}
	w.keys[key] = st
	return nil
}

// Remove stops watching key and cancels its pending callback.
func (w *Watcher) Remove(key string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.dropKeyLocked(key)
}

// Keys returns the keys being watched, sorted.
func (w *Watcher) Keys() []string {
	w.mu.Lock()
	defer w.mu.Unlock()
	keys := make([]string, 0, len(w.keys))
	for k := range w.keys {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	return keys
}

// Close stops everything. No callback runs after Close returns.
func (w *Watcher) Close() error {
	w.mu.Lock()
	if w.closed {
		w.mu.Unlock()
		return nil
	}
	w.closed = true
	for key := range w.keys {
		w.dropKeyLocked(key)
	}
	err := w.fsys.Close()
	w.mu.Unlock()
	// Wait out callbacks already past the closed check. The callback itself
	// must not call Close: it would wait for itself.
	w.inflight.Wait()
	return err
}

// dropKeyLocked removes key's state, stopping its timer and releasing the
// directory references only it held. Callers hold w.mu.
func (w *Watcher) dropKeyLocked(key string) {
	st := w.keys[key]
	if st == nil {
		return
	}
	if st.timer != nil {
		st.timer.Stop()
	}
	for d := range st.dirs {
		w.refs[d]--
		if w.refs[d] <= 0 {
			delete(w.refs, d)
			// Errors mean fsnotify already dropped the watch (directory
			// removed or renamed); nothing to do.
			_ = w.fsys.Remove(d)
		}
	}
	delete(w.keys, key)
}

func (w *Watcher) loop() {
	for {
		select {
		case ev, ok := <-w.fsys.Events:
			if !ok {
				return
			}
			w.handle(ev)
		case err, ok := <-w.fsys.Errors:
			if !ok {
				return
			}
			w.logf("watch: %v", err)
		}
	}
}

func (w *Watcher) handle(ev fsnotify.Event) {
	// Chmod-only events are ignored: Spotlight/antivirus touch files
	// constantly.
	if ev.Op&(fsnotify.Create|fsnotify.Write|fsnotify.Remove|fsnotify.Rename) == 0 {
		return
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.closed || inAny(w.ignored, ev.Name) {
		return
	}
	if ev.Op&fsnotify.Create != 0 {
		// A new directory may already hold files created before we could
		// watch it, so the walk itself also schedules the callback below.
		if fi, err := os.Stat(ev.Name); err == nil && fi.IsDir() {
			w.addTreeLocked(ev.Name)
		}
	}
	if ev.Op&(fsnotify.Remove|fsnotify.Rename) != 0 {
		w.pruneLocked(ev.Name)
	}
	for key, st := range w.keys {
		if contains(st.root, ev.Name) {
			w.scheduleLocked(key, st)
		}
	}
}

// addTreeLocked watches every directory under root that no key accounts for
// yet. Callers hold w.mu.
func (w *Watcher) addTreeLocked(root string) {
	var dirs []string
	_ = filepath.WalkDir(root, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			return nil // directory vanished mid-walk
		}
		if d.IsDir() {
			if inAny(w.ignored, path) {
				return filepath.SkipDir
			}
			dirs = append(dirs, path)
		}
		return nil
	})
	for _, d := range dirs {
		before := w.refs[d]
		for _, st := range w.keys {
			if _, ok := st.dirs[d]; !ok && contains(st.root, d) {
				st.dirs[d] = struct{}{}
				w.refs[d]++
			}
		}
		if before == 0 && w.refs[d] > 0 {
			if err := w.fsys.Add(d); err != nil {
				w.logf("watch: add %s: %v", d, err)
			}
		}
	}
}

// pruneLocked drops bookkeeping for a directory fsnotify stopped watching on
// its own (removed or renamed), so a later re-creation gets watched again.
// Callers hold w.mu.
func (w *Watcher) pruneLocked(path string) {
	if _, ok := w.refs[path]; !ok {
		return // a file, or a directory we never watched
	}
	for _, st := range w.keys {
		for d := range st.dirs {
			if d == path || isUnder(path, d) {
				delete(st.dirs, d)
				w.refs[d]--
				if w.refs[d] <= 0 {
					delete(w.refs, d)
					_ = w.fsys.Remove(d)
				}
			}
		}
	}
}

// scheduleLocked (re)starts key's debounce timer. Callers hold w.mu.
func (w *Watcher) scheduleLocked(key string, st *keyState) {
	if st.timer == nil {
		k, s := key, st
		st.timer = time.AfterFunc(st.debounce, func() { w.fire(k, s) })
		return
	}
	st.timer.Reset(st.debounce)
}

// fire runs the callback unless the key was removed, replaced or the watcher
// closed while the timer was pending.
func (w *Watcher) fire(key string, st *keyState) {
	w.mu.Lock()
	if w.closed || w.keys[key] != st {
		w.mu.Unlock()
		return
	}
	w.inflight.Add(1)
	w.mu.Unlock()
	w.onChange(key)
	w.inflight.Done()
}

// contains reports whether path sits inside root (root itself included).
func contains(root, path string) bool {
	rel, err := filepath.Rel(root, path)
	if err != nil {
		return false
	}
	return rel == "." || !escapes(rel)
}

// isUnder reports whether path is strictly inside root.
func isUnder(root, path string) bool {
	rel, err := filepath.Rel(root, path)
	if err != nil {
		return false
	}
	return rel != "." && !escapes(rel)
}

// escapes reports whether a filepath.Rel result points outside root. A bare
// prefix check on ".." would also reject names like "..data" that are inside.
func escapes(rel string) bool {
	return rel == ".." || strings.HasPrefix(rel, ".."+string(filepath.Separator))
}
