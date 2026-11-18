package backend

import (
	"context"
	"fmt"
	"sync"
	"sync/atomic"

	"github.com/restic/restic/pkg/client_adapter"
	"golang.org/x/sync/errgroup"
)

// Layout is the on-disk arrangement of repository files.
type Layout int

const (
	// LayoutStandard is restic's default layout, used by `restic init` and
	// readable by every restic client: config, keys/, locks/, snapshots/,
	// index/, data/<first two hex digits>/<id>.
	LayoutStandard Layout = iota
	// LayoutLegacy is the layout Syncter used before it adopted the standard
	// one: config, key/, lock/, snapshot/, index/, data/<id> (no subdirs).
	// The restic CLI cannot read it.
	LayoutLegacy
)

func (l Layout) String() string {
	if l == LayoutLegacy {
		return "legacy"
	}
	return "standard"
}

// Directory names. The index directory and the config file are the same in
// both layouts; pack files differ only in the two-character subdirectory.
var (
	standardDirs = map[string]string{"data": "data", "key": "keys", "lock": "locks", "snapshot": "snapshots", "index": "index"}
	legacyDirs   = map[string]string{"data": "data", "key": "key", "lock": "lock", "snapshot": "snapshot", "index": "index"}
)

// layoutState is what was detected about a repository location.
//
//   - New and standard repositories write the standard layout.
//   - Repositories that only have legacy directories keep writing the legacy
//     layout, so devices still running an older Syncter keep working, until
//     the user upgrades them with MigrateToStandardLayout.
//   - Reads fall back to the other layout whenever it may hold files: a
//     legacy repository may be mid-upgrade by another device, and an
//     interrupted upgrade leaves files in both layouts.
type layoutState struct {
	write        Layout
	readStandard bool
	readLegacy   bool
}

type location struct {
	dir  string
	name string
}

func (s layoutState) locationFor(l Layout, h client_adapter.Handle) location {
	if h.Type == client_adapter.ConfigFile {
		return location{name: "config"}
	}
	kind := h.Type.String()
	if l == LayoutLegacy {
		return location{dir: legacyDirs[kind], name: h.Name}
	}
	if h.Type == client_adapter.PackFile && len(h.Name) >= 2 {
		return location{dir: "data/" + h.Name[:2], name: h.Name}
	}
	return location{dir: standardDirs[kind], name: h.Name}
}

// readLocations returns where h may live, the write location first.
func (s layoutState) readLocations(h client_adapter.Handle) []location {
	primary := s.locationFor(s.write, h)
	other := LayoutLegacy
	if s.write == LayoutLegacy {
		other = LayoutStandard
	}
	if (other == LayoutLegacy && !s.readLegacy) || (other == LayoutStandard && !s.readStandard) {
		return []location{primary}
	}
	secondary := s.locationFor(other, h)
	if secondary == primary {
		return []location{primary}
	}
	return []location{primary, secondary}
}

// listDirs returns the directories that may hold files of a non-pack type.
func (s layoutState) listDirs(kind string) []string {
	var dirs []string
	add := func(dir string) {
		for _, existing := range dirs {
			if existing == dir {
				return
			}
		}
		dirs = append(dirs, dir)
	}
	if s.write == LayoutStandard || s.readStandard {
		add(standardDirs[kind])
	}
	if s.write == LayoutLegacy || s.readLegacy {
		add(legacyDirs[kind])
	}
	return dirs
}

// detectLayout lists the repository root once and derives the layout from
// the directories present.
func (rb *RcloneBackend) detectLayout(ctx context.Context) (layoutState, error) {
	_, dirs, err := rb.adapter.ListEntries(ctx, rb.basePath, "")
	if err != nil {
		return layoutState{}, err
	}
	present := make(map[string]bool, len(dirs))
	for _, dir := range dirs {
		present[dir] = true
	}
	hasLegacy := present["key"] || present["snapshot"] || present["lock"]
	hasStandard := present["keys"] || present["snapshots"] || present["locks"]

	if hasLegacy && !hasStandard {
		return layoutState{write: LayoutLegacy, readLegacy: true, readStandard: true}, nil
	}
	return layoutState{write: LayoutStandard, readStandard: true, readLegacy: hasLegacy}, nil
}

// layout returns the cached layout, detecting it on first use. A failed
// detection is not cached.
func (rb *RcloneBackend) layout(ctx context.Context) (layoutState, error) {
	rb.layoutMu.Lock()
	defer rb.layoutMu.Unlock()
	if rb.layoutKnown {
		return rb.layoutState, nil
	}
	state, err := rb.detectLayout(ctx)
	if err != nil {
		return layoutState{}, fmt.Errorf("detect repository layout: %w", err)
	}
	rb.layoutState, rb.layoutKnown = state, true
	return state, nil
}

// RefreshLayout re-detects the repository layout. Saving a lock file calls
// it, so every locked operation starts from the current layout even if
// another device upgraded the repository since this backend was created.
func (rb *RcloneBackend) RefreshLayout(ctx context.Context) (Layout, error) {
	state, err := rb.detectLayout(ctx)
	if err != nil {
		return LayoutStandard, err
	}
	rb.layoutMu.Lock()
	rb.layoutState, rb.layoutKnown = state, true
	rb.layoutMu.Unlock()
	return state.write, nil
}

// RepositoryLayout reports the layout new files are written in.
func (rb *RcloneBackend) RepositoryLayout(ctx context.Context) (Layout, error) {
	state, err := rb.layout(ctx)
	return state.write, err
}

// HasLegacyFiles reports whether legacy-layout directories are present, i.e.
// whether MigrateToStandardLayout has (more) work to do.
func (rb *RcloneBackend) HasLegacyFiles(ctx context.Context) (bool, error) {
	state, err := rb.layout(ctx)
	return state.readLegacy, err
}

// MigrationProgress is reported while a repository is upgraded.
type MigrationProgress struct {
	Total int `json:"total"`
	Moved int `json:"moved"`
}

// migrationConcurrency bounds parallel moves. Most backends move server-side,
// so this mainly limits concurrent API requests.
const migrationConcurrency = 8

// MigrateToStandardLayout moves every file from the legacy layout to the
// standard restic layout, so the restic CLI (and any restic client) can open
// the repository. The caller must hold an exclusive repository lock.
//
// Files are moved server-side where the backend supports it. Keys move last:
// until then the repository is still recognised as legacy and reads fall
// back to both layouts, so an interrupted upgrade leaves a readable
// repository and can simply be run again. Devices running a Syncter version
// without standard-layout support cannot open the repository afterwards.
func (rb *RcloneBackend) MigrateToStandardLayout(ctx context.Context, onProgress func(MigrationProgress)) (MigrationProgress, error) {
	type move struct{ srcDir, dstDir, name string }
	var phases [2][]move // phase 0: data, snapshots, locks; phase 1: keys

	// Legacy packs are the files directly inside data/.
	packs, _, err := rb.adapter.ListEntries(ctx, rb.basePath, "data")
	if err != nil {
		return MigrationProgress{}, fmt.Errorf("list legacy packs: %w", err)
	}
	for _, name := range packs {
		if len(name) >= 2 {
			phases[0] = append(phases[0], move{srcDir: "data", dstDir: "data/" + name[:2], name: name})
		}
	}
	for _, kind := range []string{"snapshot", "lock", "key"} {
		names, _, err := rb.adapter.ListEntries(ctx, rb.basePath, legacyDirs[kind])
		if err != nil {
			return MigrationProgress{}, fmt.Errorf("list legacy %s files: %w", kind, err)
		}
		phase := 0
		if kind == "key" {
			phase = 1
		}
		for _, name := range names {
			phases[phase] = append(phases[phase], move{srcDir: legacyDirs[kind], dstDir: standardDirs[kind], name: name})
		}
	}

	total := len(phases[0]) + len(phases[1])
	var moved atomic.Int64
	var progressMu sync.Mutex
	report := func() {
		if onProgress == nil {
			return
		}
		progressMu.Lock()
		defer progressMu.Unlock()
		onProgress(MigrationProgress{Total: total, Moved: int(moved.Load())})
	}
	report()

	for _, phase := range phases {
		g, gctx := errgroup.WithContext(ctx)
		g.SetLimit(migrationConcurrency)
		for _, m := range phase {
			g.Go(func() error {
				if err := rb.adapter.MoveBlob(gctx, rb.basePath, m.srcDir, m.name, m.dstDir, m.name); err != nil {
					return err
				}
				moved.Add(1)
				report()
				return nil
			})
		}
		if err := g.Wait(); err != nil {
			return MigrationProgress{Total: total, Moved: int(moved.Load())}, err
		}
	}

	// Remove the now-empty legacy directories so the location is detected as
	// standard. Failures are harmless: empty legacy directories only enable
	// read fallbacks.
	for _, kind := range []string{"snapshot", "lock", "key"} {
		_ = rb.adapter.RemoveDir(ctx, rb.basePath, legacyDirs[kind])
	}
	if _, err := rb.RefreshLayout(ctx); err != nil {
		return MigrationProgress{Total: total, Moved: int(moved.Load())}, err
	}
	return MigrationProgress{Total: total, Moved: int(moved.Load())}, nil
}
