package account

import (
	"context"
	"errors"
	"regexp"
	"slices"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
	"golang.org/x/sync/errgroup"
)

// accountDeleteDirs are the repository directories of both layouts, in the order
// they are emptied. The keys and the config file go last, so an interrupted
// deletion can still be opened and finished.
var accountDeleteDirs = []string{"data", "snapshots", "snapshot", "index", "locks", "lock", "keys", "key"}

// A repository names its files by their SHA-256; an unfinished upload adds an
// ending to that name. Pack files sit in directories of two hex digits.
var (
	repositoryFileName = regexp.MustCompile(`^[0-9a-f]{64}`)
	repositoryPackDir  = regexp.MustCompile(`^[0-9a-f]{2}$`)
)

// accountDeleteWorkers is how many files or pack directories go at once.
const accountDeleteWorkers = 8

var configHandle = client_adapter.Handle{Type: client_adapter.ConfigFile}

// DeleteBackupFiles deletes the files of backup id on be, for an account deletion. An
// empty place counts as deleted only when this device emptied it before and then could
// not take the backup out of the account.
func (s *Service) DeleteBackupFiles(ctx context.Context, id string, be *backend.RcloneBackend, password string) error {
	err := deleteRepositoryFiles(ctx, be, password, func() error { return s.markBackupEmptied(id) })
	if errors.Is(err, resticops.ErrRepositoryNotInitialized) && s.backupEmptied(id) {
		return nil
	}
	return err
}

// markBackupEmptied records that this device deleted backup id's files.
func (s *Service) markBackupEmptied(id string) error {
	return s.locked(func(st *state, _ []byte) error {
		if slices.Contains(st.EmptiedBackups, id) {
			return nil
		}
		st.EmptiedBackups = append(st.EmptiedBackups, id)
		return s.saveState(st)
	})
}

func (s *Service) backupEmptied(id string) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	return err == nil && st != nil && slices.Contains(st.EmptiedBackups, id)
}

// deleteRepositoryFiles deletes a restic repository's own files on be. The
// repository is opened with its access key and locked first, so a path that does
// not open as this backup is not touched, and neither is a backup that is in
// use. A path that holds no repository is an error, not a success: an unmounted
// disk looks the same, and its backup would be left without a key. Only files the
// repository made are deleted, and a folder goes only when it is then empty. beforeLast
// runs before the last file goes; after that file nothing tells the place from an
// unmounted disk.
func deleteRepositoryFiles(ctx context.Context, be *backend.RcloneBackend, password string, beforeLast func() error) error {
	a := be.Adapter()
	repo, err := resticops.OpenRepository(ctx, be, password, resticops.OpenOptions{})
	if err != nil {
		if errors.Is(err, resticops.ErrRepositoryNotInitialized) && onlyConfigLeft(ctx, be) {
			return removeConfigAndFolder(ctx, be, beforeLast)
		}
		return err
	}
	unlock, ctx, err := resticops.LockForDelete(ctx, repo)
	if err != nil {
		return err
	}
	defer unlock()
	for _, dir := range accountDeleteDirs {
		if err := emptyRepositoryDir(ctx, a, dir); err != nil {
			return err
		}
	}
	return removeConfigAndFolder(ctx, be, beforeLast)
}

// onlyConfigLeft reports whether an earlier deletion stopped just before the
// config file.
func onlyConfigLeft(ctx context.Context, be *backend.RcloneBackend) bool {
	if _, err := be.Stat(ctx, configHandle); err != nil {
		return false
	}
	files, dirs, err := be.Adapter().ListEntries(ctx, "", "data")
	return err == nil && len(files)+len(dirs) == 0
}

func removeConfigAndFolder(ctx context.Context, be *backend.RcloneBackend, beforeLast func() error) error {
	if err := beforeLast(); err != nil {
		return err
	}
	if err := be.Remove(ctx, configHandle); err != nil {
		return err
	}
	return removeRepositoryDirIfEmpty(ctx, be.Adapter(), "")
}

// emptyRepositoryDir deletes the repository's files in dir and in its pack
// directories, a few at a time, and removes each directory that is then empty.
func emptyRepositoryDir(ctx context.Context, a *adapter.RESTAdapter, dir string) error {
	files, subdirs, err := a.ListEntries(ctx, "", dir)
	if err != nil {
		return err
	}
	group, groupCtx := errgroup.WithContext(ctx)
	group.SetLimit(accountDeleteWorkers)
	for _, name := range files {
		if repositoryFileName.MatchString(name) {
			group.Go(func() error { return a.DeleteBlob(groupCtx, "", dir, name) })
		}
	}
	for _, sub := range subdirs {
		if repositoryPackDir.MatchString(sub) {
			group.Go(func() error { return emptyPackDir(groupCtx, a, dir+"/"+sub) })
		}
	}
	if err := group.Wait(); err != nil {
		return err
	}
	return removeRepositoryDirIfEmpty(ctx, a, dir)
}

func emptyPackDir(ctx context.Context, a *adapter.RESTAdapter, dir string) error {
	files, _, err := a.ListEntries(ctx, "", dir)
	if err != nil {
		return err
	}
	for _, name := range files {
		if !repositoryFileName.MatchString(name) {
			continue
		}
		if err := a.DeleteBlob(ctx, "", dir, name); err != nil {
			return err
		}
	}
	return removeRepositoryDirIfEmpty(ctx, a, dir)
}

// removeRepositoryDirIfEmpty removes dir when nothing is left in it. Anything a
// person put there stays, and so does the folder that holds it.
func removeRepositoryDirIfEmpty(ctx context.Context, a *adapter.RESTAdapter, dir string) error {
	files, subdirs, err := a.ListEntries(ctx, "", dir)
	if err != nil {
		return err
	}
	if len(files)+len(subdirs) > 0 {
		return nil
	}
	return a.RemoveDir(ctx, "", dir)
}
