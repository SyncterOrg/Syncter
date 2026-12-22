package locations

import (
	"context"
	"errors"
	io_fs "io/fs"
	"net/http"
	"regexp"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	fsx "github.com/rclone/rclone/fs"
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

// inRepository reports whether r, or a folder above it in the same Location, is
// the root of a backup repository. On a storage it asks for each folder's
// config file and lists a folder only when it has one, so a folder with many
// files costs one request. An error means the storage could not say. A login
// that may not look at a path is no error: such a login could never write. above
// is how many folders above r a storage is asked about, -1 for all of them.
func inRepository(ctx context.Context, r Resolved, above int) (bool, error) {
	if r.Remote == "local" {
		for rel := r.ID.Rel; ; rel = parentRel(rel) {
			if repoLayoutAt(r.At(rel).Path()) {
				return true, nil
			}
			if rel == "" {
				return false, nil
			}
		}
	}
	rfs, err := rclone.NewRcloneFS(ctx, r.Remote, r.At("").Path())
	if err != nil {
		return false, unlessAbsent(err)
	}
	opCtx := rfs.OpContext(ctx)
	for rel := r.ID.Rel; ; rel, above = parentRel(rel), above-1 {
		at := r.At(rel)
		// The top level of an object store holds only buckets.
		if at.Path() != "" || !rclone.ObjectStore(r.Backend) {
			_, err := rfs.Fs.NewObject(opCtx, JoinRel(rel, "config"))
			if err == nil {
				entries, err := ListEntries(ctx, at)
				if err != nil {
					return false, err
				}
				if IsRepositoryLayout(entries) {
					return true, nil
				}
			} else if err := unlessAbsent(err); err != nil {
				// Some servers answer a path below a file with a plain failure.
				if info, _, statErr := Stat(ctx, at); rel == "" || statErr != nil || info.IsDir {
					return false, err
				}
			}
		}
		if rel == "" || above == 0 {
			return false, nil
		}
	}
}

// unlessAbsent drops an error that says nothing readable is there, and keeps
// one that says the storage did not answer.
func unlessAbsent(err error) error {
	for _, absent := range []error{fsx.ErrorObjectNotFound, fsx.ErrorDirNotFound, fsx.ErrorIsDir, fsx.ErrorIsFile, fsx.ErrorNotAFile} {
		if errors.Is(err, absent) {
			return nil
		}
	}
	if AccessRefused(err) {
		return nil
	}
	return err
}

// refusedText matches the answers of storages that name no typed error.
var refusedText = regexp.MustCompile(`(?i)access ?denied|permission ?denied|forbidden|\b403\b`)

// AccessRefused reports whether err is the storage's answer that this login may
// not see a path, and not a failure to answer.
func AccessRefused(err error) bool {
	var status interface{ HTTPStatusCode() int }
	if errors.As(err, &status) {
		return status.HTTPStatusCode() == http.StatusForbidden
	}
	return errors.Is(err, io_fs.ErrPermission) || refusedText.MatchString(err.Error())
}

// GuardWrite fails when an operation would touch a restic repository. op is
// the action (write, move, rename or delete); every target is checked. It also
// fails when the storage cannot say whether a repository is there.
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
		if err := GuardRepositories(ctx, src.Repositories(), t, removes, -1); err != nil {
			return ioError(err)
		}
	}
	return nil
}

// GuardRepositories is the part of GuardWrite that keeps backups whole, for one
// target. repos are the repositories known so far; holds also refuses a target
// that contains one of them. above is how many folders above the target a
// storage is asked about, -1 for all. A refusal is an *Error with the code
// REPOSITORY_WRITE_BLOCKED; any other error is the storage's own and means that
// it could not say.
func GuardRepositories(ctx context.Context, repos []Repository, t Resolved, holds bool, above int) error {
	local := t.Remote == "local"
	target := t.Path()
	for _, repo := range repos {
		if repo.Remote != t.Remote {
			continue
		}
		if within(local, target, repo.Path) {
			return failf("REPOSITORY_WRITE_BLOCKED", "this is inside a backup repository")
		}
		if holds && within(local, repo.Path, target) {
			return failf("REPOSITORY_WRITE_BLOCKED", "this contains a backup repository")
		}
	}
	found, err := inRepository(ctx, t, above)
	if err != nil {
		return err
	}
	if found {
		return failf("REPOSITORY_WRITE_BLOCKED", "this would change a backup repository")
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
