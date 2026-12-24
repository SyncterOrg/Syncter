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
	"runtime"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/fsnotify/fsnotify"
)

var errClosed = errors.New("watch: watcher closed")

// closeWait is how long Close waits for fsnotify. On Windows fsnotify forgets
// the request when it reports an error at the same moment, and never answers.
const closeWait = time.Second

// Change is one path whose event started or extended a key's debounce.
type Change struct {
	Path  string
	IsDir bool
}

type keyState struct {
	root     string
	real     string // root with a link resolved; events name paths below it
	rootInfo os.FileInfo
	debounce time.Duration
	timer    *time.Timer
	firstAt  time.Time // when the change that started this wait came
	seq      uint64
	dirs     map[string]struct{} // directories this key accounts for
	changes  map[string]Change   // paths changed since the timer started
}

// Watcher watches directory trees and calls OnChange(key) once changes under a
// tree have been quiet for that tree's debounce.
type Watcher struct {
	mu       sync.Mutex
	onChange func(key string, changes []Change)
	logf     func(format string, args ...any)
	fsys     *fsnotify.Watcher
	keys     map[string]*keyState
	refs     map[string]int // per-directory reference count across keys
	closed   bool
	signals  chan signal    // from pump to loop
	stop     chan struct{}  // closed by Close: ends the event loop
	done     chan struct{}  // closed when the event loop exits
	inflight sync.WaitGroup // callbacks past the closed check; Close waits
	ignored  []string       // trees never watched and whose events never count
}

// New creates a Watcher. A nil logf discards log lines.
func New(onChange func(key string), logf func(format string, args ...any)) (*Watcher, error) {
	if onChange == nil {
		onChange = func(string) {}
	}
	return NewWithChanges(func(key string, _ []Change) { onChange(key) }, logf)
}

// NewWithChanges creates a Watcher that also reports the changed paths that
// were debounced for each key. A nil logf discards log lines.
func NewWithChanges(onChange func(key string, changes []Change), logf func(format string, args ...any)) (*Watcher, error) {
	if onChange == nil {
		onChange = func(string, []Change) {}
	}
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
		signals:  make(chan signal),
		stop:     make(chan struct{}),
		done:     make(chan struct{}),
	}
	go w.pump()
	go w.loop()
	if runtime.GOOS == "windows" {
		go w.watchRootsLoop()
	}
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
		if root = strings.TrimSpace(root); root == "" {
			continue
		}
		w.ignored = append(w.ignored, filepath.Clean(root))
		// Below a watched link, events name the resolved path.
		if real, err := filepath.EvalSymlinks(root); err == nil && real != filepath.Clean(root) {
			w.ignored = append(w.ignored, real)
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
// root or debounce for that key. root must be an existing directory. A folder
// below it that may not be read is left out: changes in it go unnoticed, but
// the rest of the tree is watched.
func (w *Watcher) Set(key, root string, debounce time.Duration) error {
	root = filepath.Clean(root)
	fi, err := os.Stat(root)
	if err != nil {
		return err
	}
	if !fi.IsDir() {
		return fmt.Errorf("watch: %s is not a directory", root)
	}
	// WalkDir does not follow a root that is a link, and would watch nothing.
	real := root
	if li, err := os.Lstat(root); err == nil && li.Mode()&os.ModeSymlink != 0 {
		if real, err = filepath.EvalSymlinks(root); err != nil {
			return err
		}
	}
	w.mu.Lock()
	ignored := w.ignored
	w.mu.Unlock()
	// fsnotify is not recursive: collect every directory first so a failed
	// walk leaves existing state untouched.
	var dirs []string
	if err := filepath.WalkDir(real, func(path string, d fs.DirEntry, err error) error {
		if err != nil {
			if path == real {
				return err
			}
			return nil // reported when its watch is added below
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

	st := &keyState{root: root, real: real, rootInfo: fi, debounce: debounce, dirs: make(map[string]struct{}, len(dirs))}
	var added []string
	for _, d := range dirs {
		if w.refs[d] == 0 {
			added = append(added, d)
		}
		w.refs[d]++
		st.dirs[d] = struct{}{}
	}
	for _, d := range added {
		err := w.fsys.Add(d)
		if err != nil && d != real && unreadable(err) {
			w.logf("watch: leave out %s: %v", d, err)
			delete(st.dirs, d)
			delete(w.refs, d)
			continue
		}
		if err != nil {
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

// unreadable reports a folder that may not be read or is gone already. It is
// left out; every other failure means the system cannot watch any more folders.
func unreadable(err error) bool {
	return errors.Is(err, fs.ErrPermission) || errors.Is(err, fs.ErrNotExist)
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

// MissingRoots returns the watched keys whose root directory disappeared,
// was renamed or was replaced by another directory. The caller removes and
// re-adds those keys so a replaced folder is watched again.
func (w *Watcher) MissingRoots() []string {
	w.mu.Lock()
	defer w.mu.Unlock()
	missing := w.missingRootsLocked()
	sort.Strings(missing)
	return missing
}

// missingRootsLocked is MissingRoots without the lock. Callers hold w.mu.
func (w *Watcher) missingRootsLocked() []string {
	var missing []string
	for key, st := range w.keys {
		fi, err := os.Stat(st.root)
		if err != nil || !fi.IsDir() || !os.SameFile(st.rootInfo, fi) {
			missing = append(missing, key)
		}
	}
	return missing
}

// watchRootsLoop drops keys whose root vanished, was renamed or was
// replaced. Windows ReadDirectoryChangesW never reports the watched
// directory's own rename or removal to that directory's own handle (unlike
// inotify's IN_MOVE_SELF and the macOS vnode NOTE_RENAME event), so no event
// arrives and the stale key would keep watching a dead path until something
// else woke the watcher. Only Windows runs this check; the other platforms
// get the event and behave exactly as before.
func (w *Watcher) watchRootsLoop() {
	ticker := time.NewTicker(time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-w.done:
			return
		case <-ticker.C:
		}
		w.mu.Lock()
		if w.closed {
			w.mu.Unlock()
			return
		}
		for _, key := range w.missingRootsLocked() {
			w.dropKeyLocked(key)
		}
		w.mu.Unlock()
	}
}

// Close stops everything. No callback runs after Close returns.
func (w *Watcher) Close() error {
	w.mu.Lock()
	if w.closed {
		w.mu.Unlock()
		// Another Close is already closing; wait for the same completion.
		w.inflight.Wait()
		<-w.done
		return nil
	}
	w.closed = true
	for key := range w.keys {
		w.dropKeyLocked(key)
	}
	close(w.stop)
	w.mu.Unlock()
	closed := make(chan error, 1)
	go func() { closed <- w.fsys.Close() }()
	// Wait out callbacks already past the closed check. The callback itself
	// must not call Close: it would wait for itself.
	w.inflight.Wait()
	<-w.done
	select {
	case err := <-closed:
		return err
	case <-time.After(closeWait):
		w.logf("watch: the system's watcher did not close")
		return nil
	}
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
		st.timer = nil
	}
	st.seq++
	st.changes = nil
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

// signal is one event or error of fsnotify.
type signal struct {
	event fsnotify.Event
	err   error
}

// pump takes what fsnotify sends at once and hands it to loop in order. On
// Windows the goroutine that sends the events also adds and removes the
// watches, so loop would wait for ever for a watch of its own while more events
// come in than fsnotify's channel holds.
func (w *Watcher) pump() {
	stop := w.stop
	var waiting []signal
	keep := func(s signal) {
		if stop != nil {
			waiting = append(waiting, s)
		}
	}
	for {
		var out chan<- signal
		var next signal
		if len(waiting) > 0 {
			out, next = w.signals, waiting[0]
		}
		select {
		case ev, ok := <-w.fsys.Events:
			if !ok {
				return
			}
			keep(signal{event: ev})
		case err, ok := <-w.fsys.Errors:
			if !ok {
				return
			}
			keep(signal{err: err})
		case out <- next:
			waiting = waiting[1:]
		case <-stop:
			stop, waiting = nil, nil
		}
	}
}

func (w *Watcher) loop() {
	defer close(w.done)
	for {
		select {
		case <-w.stop:
			return
		case s := <-w.signals:
			if s.err != nil {
				w.failed(s.err)
				continue
			}
			w.handle(s.event)
		}
	}
}

// failed handles an error of the system's watcher. When it lost events, nobody
// knows which new folders were missed, so every key is dropped: the owner sets
// them again and covers the gap with one run.
func (w *Watcher) failed(err error) {
	w.logf("watch: %v", err)
	if !errors.Is(err, fsnotify.ErrEventOverflow) {
		return
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	for key := range w.keys {
		w.dropKeyLocked(key)
	}
}

func (w *Watcher) handle(ev fsnotify.Event) {
	defer crash.Guard("folder watcher")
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
	isDir := false
	if fi, err := os.Stat(ev.Name); err == nil && fi.IsDir() {
		isDir = true
	} else if _, ok := w.refs[ev.Name]; ok {
		// A removed or renamed directory no longer stats, but it was watched.
		isDir = true
	}
	if ev.Op&fsnotify.Create != 0 && isDir {
		// A new directory may already hold files created before we could
		// watch it, so the walk itself also schedules the callback below.
		w.addTreeLocked(ev.Name)
	}
	if ev.Op&(fsnotify.Remove|fsnotify.Rename) != 0 {
		w.pruneLocked(ev.Name)
	}
	isRemoval := ev.Op&(fsnotify.Remove|fsnotify.Rename) != 0
	for key, st := range w.keys {
		if !contains(st.real, ev.Name) {
			continue
		}
		if isRemoval && filepath.Clean(ev.Name) == st.real {
			// The root itself disappeared or moved: stop the key so Reconcile
			// retries when the folder is back, instead of firing on a stale
			// path from a dead directory handle.
			w.dropKeyLocked(key)
			continue
		}
		w.scheduleLocked(key, st, Change{Path: st.given(ev.Name), IsDir: isDir})
	}
}

// given names path as it is below the root the caller asked for: the owner
// compares it with that root.
func (st *keyState) given(path string) string {
	if st.real == st.root {
		return path
	}
	rel, err := filepath.Rel(st.real, path)
	if err != nil {
		return path
	}
	return filepath.Join(st.root, rel)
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
			if _, ok := st.dirs[d]; !ok && contains(st.real, d) {
				st.dirs[d] = struct{}{}
				w.refs[d]++
			}
		}
		if before == 0 && w.refs[d] > 0 {
			if err := w.fsys.Add(d); err != nil {
				w.logf("watch: add %s: %v", d, err)
				w.leaveOutLocked(d, unreadable(err))
			}
		}
	}
}

// leaveOutLocked takes back a directory that could not be watched. When the
// system cannot watch more folders, the keys that need it are dropped, so the
// owner learns of it instead of missing every later change there. Callers hold
// w.mu.
func (w *Watcher) leaveOutLocked(dir string, onlyDir bool) {
	delete(w.refs, dir)
	for key, st := range w.keys {
		if _, ok := st.dirs[dir]; !ok {
			continue
		}
		delete(st.dirs, dir)
		if !onlyDir {
			w.dropKeyLocked(key)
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

// longestWait is how long a folder that keeps changing may put off its
// callback: ten debounces, but no more than an hour. Without a limit a folder
// with a log or a database in it never gets one.
func longestWait(debounce time.Duration) time.Duration {
	return max(debounce, min(10*debounce, time.Hour))
}

// scheduleLocked records the changed paths and (re)starts key's debounce
// timer. Callers hold w.mu.
func (w *Watcher) scheduleLocked(key string, st *keyState, changes ...Change) {
	if st.changes == nil {
		st.changes = map[string]Change{}
	}
	for _, change := range changes {
		if change.Path != "" {
			st.changes[change.Path] = change
		}
	}
	// A fresh timer per debounce window avoids Reset racing a timer that has
	// already fired: Reset on a fired AfterFunc can schedule a second call,
	// which would deliver an empty change set and trigger a spurious run.
	if st.timer != nil {
		st.timer.Stop()
		st.timer = nil
	} else {
		st.firstAt = time.Now()
	}
	st.seq++
	seq := st.seq
	k, s := key, st
	wait := min(st.debounce, max(0, time.Until(st.firstAt.Add(longestWait(st.debounce)))))
	st.timer = time.AfterFunc(wait, func() { w.fire(k, s, seq) })
}

// fire runs the callback unless the key was removed, replaced, rescheduled or
// the watcher closed while the timer was pending.
func (w *Watcher) fire(key string, st *keyState, seq uint64) {
	w.mu.Lock()
	if w.closed || w.keys[key] != st || st.seq != seq {
		w.mu.Unlock()
		return
	}
	st.timer = nil
	st.seq++
	changes := make([]Change, 0, len(st.changes))
	for _, change := range st.changes {
		changes = append(changes, change)
	}
	st.changes = nil
	w.inflight.Add(1)
	w.mu.Unlock()
	defer w.inflight.Done()
	defer crash.Guard("folder watcher")
	w.onChange(key, changes)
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
