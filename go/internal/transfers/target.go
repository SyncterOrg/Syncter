package transfers

import (
	"context"
	"errors"
	"path"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/fs"
)

// relistAfter is how long the listing of a target folder is used. A name that
// someone else adds meanwhile is seen after that.
const relistAfter = 5 * time.Minute

// targetView tells what is in the folders a job copies into. On a storage it
// lists each folder once, so a folder of many files costs one listing and not
// some requests for every file.
type targetView struct {
	sources  locations.Sources
	folders  map[string]*targetFolder // by path in the Location
	blocked  map[string]bool          // folders below the item, by where they are placed, that take nothing
	other    map[string]bool          // target folders that are not the folder their files come from
	anyCase  bool                     // the storage ignores letter case
	caseRead bool
}

type targetFolder struct {
	names      map[string]bool // whether each name is a folder
	repository bool
	listed     time.Time
}

func newTargetView(sources locations.Sources) *targetView {
	return &targetView{sources: sources, folders: map[string]*targetFolder{}, blocked: map[string]bool{}, other: map[string]bool{}}
}

func (v *targetView) key(name string) string {
	if v.anyCase {
		return strings.ToLower(name)
	}
	return name
}

// folder returns the listing of a storage folder. One that its own parent does
// not hold is empty.
func (v *targetView) folder(ctx context.Context, at locations.Resolved) (*targetFolder, error) {
	fresh := func(rel string) *targetFolder {
		if f := v.folders[rel]; f != nil && time.Since(f.listed) < relistAfter {
			return f
		}
		return nil
	}
	if f := fresh(at.ID.Rel); f != nil {
		return f, nil
	}
	if at.ID.Rel != "" {
		if up := fresh(at.Parent().ID.Rel); up != nil && !up.names[v.key(at.Name())] {
			return &targetFolder{}, nil
		}
	}
	if !v.caseRead {
		rfs, err := rclone.NewRcloneFS(ctx, at.Remote, at.Path())
		if err != nil {
			return nil, err
		}
		v.anyCase, v.caseRead = rfs.Fs.Features().CaseInsensitive, true
	}
	entries, err := locations.ListEntries(ctx, at)
	if err != nil && !errors.Is(err, fs.ErrorDirNotFound) {
		return nil, err
	}
	f := &targetFolder{names: make(map[string]bool, len(entries)), repository: locations.IsRepositoryLayout(entries), listed: time.Now()}
	for _, e := range entries {
		f.names[v.key(e.Name)] = e.IsDir
	}
	v.folders[at.ID.Rel] = f
	return f, nil
}

// has reports whether to exists.
func (v *targetView) has(ctx context.Context, to locations.Resolved) (bool, error) {
	if to.Remote == "local" {
		_, ok, err := locations.Stat(ctx, to)
		return ok, err
	}
	f, err := v.folder(ctx, to.Parent())
	if err != nil {
		return false, err
	}
	_, ok := f.names[v.key(to.Name())]
	return ok, nil
}

// look is locations.Stat that asks the storage only about an item that exists.
func (v *targetView) look(ctx context.Context, to locations.Resolved) (locations.Info, bool, error) {
	if to.Remote != "local" {
		ok, err := v.has(ctx, to)
		if err != nil || !ok {
			return locations.Info{}, false, err
		}
		if v.folders[to.Parent().ID.Rel].names[v.key(to.Name())] {
			return locations.Info{IsDir: true}, true, nil
		}
	}
	return locations.Stat(ctx, to)
}

// add records an item that the job made at to.
func (v *targetView) add(to locations.Resolved, isDir bool) {
	if to.Remote == "local" {
		return
	}
	if f := v.folders[to.Parent().ID.Rel]; f != nil {
		f.names[v.key(to.Name())] = isDir
	}
	if isDir {
		v.folders[to.ID.Rel] = &targetFolder{names: map[string]bool{}, listed: time.Now()}
	}
}

// checkOtherFolder is locations.CheckOtherFolder, asked once for each target folder.
func (v *targetView) checkOtherFolder(ctx context.Context, from, to locations.Resolved) error {
	if v.other[to.ID.Rel] {
		return nil
	}
	err := locations.CheckOtherFolder(ctx, from, to)
	v.other[to.ID.Rel] = err == nil
	return err
}

// guardMerge refuses to copy into the folder to, which was there already, when
// it is a backup repository.
func (v *targetView) guardMerge(ctx context.Context, to locations.Resolved) error {
	if to.Remote != "local" {
		if f, err := v.folder(ctx, to); err != nil || !f.repository {
			return err
		}
	}
	return locations.GuardWrite(ctx, v.sources, locations.ActionWrite, to)
}

// blockedBelow reports whether a folder above the entry at rel takes nothing:
// it is still a file at the target because its clash was skipped, or it could
// not be made. Each folder from the target down is checked, top first, so a
// file never gets a path below it. rel is where the entry is placed.
func (v *targetView) blockedBelow(ctx context.Context, target locations.Resolved, rel string) (bool, error) {
	if rel == "" {
		return false, nil
	}
	parts := strings.Split(rel, "/")
	for n := range len(parts) {
		folder := path.Join(parts[:n]...)
		blocked, ok := v.blocked[folder]
		if !ok {
			info, exists, err := v.look(ctx, target.At(childRel(target.ID.Rel, folder)))
			if err != nil {
				return false, err
			}
			blocked = exists && !info.IsDir
			v.blocked[folder] = blocked
		}
		if blocked {
			return true, nil
		}
	}
	return false, nil
}
