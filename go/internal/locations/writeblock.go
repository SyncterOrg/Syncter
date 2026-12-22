package locations

import (
	"context"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/fs/operations"
)

// Entry is one name in a folder, as the layout check needs it.
type Entry struct {
	Name  string
	IsDir bool
}

// IsRepositoryLayout reports whether a folder's entries look like a restic
// repository root: a config file and a keys folder. restic creates only these
// at init; data, index and snapshots appear with the first backup, so a new
// repository must already count.
func IsRepositoryLayout(entries []Entry) bool {
	var hasConfig, hasKeys bool
	for _, e := range entries {
		switch {
		case e.Name == "config" && !e.IsDir:
			hasConfig = true
		case e.Name == "keys" && e.IsDir:
			hasKeys = true
		}
	}
	return hasConfig && hasKeys
}

// ListEntries returns the direct children of a folder Location. It is the
// one listing the layout check uses; the browser listing streams instead.
func ListEntries(ctx context.Context, r Resolved) ([]Entry, error) {
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, r.Path())
	if err != nil {
		return nil, err
	}
	var out []Entry
	opt := &operations.ListJSONOpt{NoModTime: true, NoMimeType: true}
	err = operations.ListJSON(rfs.OpContext(ctx), rfs.Fs, "", opt, func(it *operations.ListJSONItem) error {
		out = append(out, Entry{Name: it.Name, IsDir: it.IsDir})
		return nil
	})
	return out, err
}

// GuardWrite fails when an operation would touch a restic repository. op is
// the action (write, move, rename or delete); every target is checked.
//
// A target is blocked when it, or a folder above it in the same Location, has
// a repository layout. It is blocked when it lies inside a known repository,
// and for delete, move and rename also when it contains one. Known gap: the
// "contains" test sees only repositories the engine has connected, not ones
// below the target that it has never seen.
func GuardWrite(ctx context.Context, src Sources, op Action, targets ...Resolved) error {
	removes := op == ActionDelete || op == ActionMove || op == ActionRename
	for _, t := range targets {
		if t.ID.Kind == KindSnap {
			continue // backups are read-only; Check reports that
		}
		if t.Remote == "local" {
			for _, p := range ProtectedFolders() {
				if within(true, t.Path(), p) || (removes && within(true, p, t.Path())) {
					return failf("PROTECTED_FOLDER", "this folder belongs to Syncter and cannot be changed here")
				}
			}
		}
		for rel := t.ID.Rel; ; rel = parentRel(rel) {
			at := t
			at.ID = t.ID.WithRel(rel)
			if entries, err := ListEntries(ctx, at); err == nil && IsRepositoryLayout(entries) {
				return failf("REPOSITORY_WRITE_BLOCKED", "this would change a backup repository")
			}
			if rel == "" {
				break
			}
		}

		local := t.Remote == "local"
		target := t.Path()
		for _, repo := range src.Repositories() {
			if repo.Remote != t.Remote {
				continue
			}
			if within(local, target, repo.Path) {
				return failf("REPOSITORY_WRITE_BLOCKED", "this is inside a backup repository")
			}
			if removes && within(local, repo.Path, target) {
				return failf("REPOSITORY_WRITE_BLOCKED", "this contains a backup repository")
			}
		}
	}
	return nil
}

// ProtectedFolders lists the folders of Syncter's own data on this device. No
// write, move, rename or delete may touch them or a folder that holds them.
// The engine sets it; tests replace it.
var ProtectedFolders = func() []string { return nil }

// WithinLocal reports whether a local child path is parent or lies below it.
func WithinLocal(child, parent string) bool { return within(true, child, parent) }

// parentRel drops the last segment of a cleaned relative path.
func parentRel(rel string) string {
	if i := strings.LastIndex(rel, "/"); i >= 0 {
		return rel[:i]
	}
	return ""
}
