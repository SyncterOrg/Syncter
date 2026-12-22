//go:build !js

package engine

import (
	"context"
	"errors"
	"path"
	"path/filepath"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	syncterrclone "github.com/SyncterOrg/Syncter/go/internal/rclone"
	fsconfig "github.com/rclone/rclone/fs/config"
)

// syncCodeBackupStorage stops a run that would write into a backup's storage or
// delete there.
const syncCodeBackupStorage = "BACKUP_STORAGE"

func newSyncBackupStorageError(side string) error {
	return newSyncError(syncCodeBackupStorage,
		"the %s folder is in the storage of a backup or holds one; nothing was changed. "+
			"Choose another folder: a sync there can destroy the backup", side)
}

// guardBackupStorage refuses a run that would change a backup: a destination
// that is, lies in or holds a backup's storage, and in a move or a two-way sync,
// which also change the source, a source that is or lies in one. What such a
// source holds shows in its listing (see syncBackupIn).
//
// The backups this device and its account know of cost no request. For a backup
// nobody here knows, the storage is asked about the folder and the one above
// it. A storage that does not answer stops the run.
//
// ctx must not carry the pair's filter: it would hide the backup's files.
func guardBackupStorage(ctx context.Context, req *syncStartRequest) error {
	checked := map[syncEndpoint]bool{}
	check := func(side string, at syncEndpoint, holds bool) error {
		if checked[at] {
			return nil
		}
		checked[at] = true
		repos, err := knownBackupsOn(at.Remote)
		if err != nil {
			return newSyncError(syncCodeInternalError, "read the saved backups: %v", err)
		}
		err = locations.GuardRepositories(ctx, repos, syncFolder(at), holds, 1)
		var refused *locations.Error
		if errors.As(err, &refused) {
			return newSyncBackupStorageError(side)
		}
		if err != nil && side == syncSideSource {
			return classifySourceListError(at.Path, err)
		}
		if err != nil {
			return classifyDestListError(at.Path, err)
		}
		return nil
	}
	for _, source := range req.Sources {
		for _, destination := range req.Destinations {
			at := syncEndpoint{Remote: destination.Remote, Path: combineSyncDestinationPath(destination.Path, source.Path, req.IncludeSourceFolder)}
			if isPairCrypt(destination.Remote) {
				// Names below the pair's folder are encrypted; the folder is not.
				folder, _ := fsconfig.FileGetValue(destination.Remote, "remote")
				at.Remote, at.Path = splitRemotePath(folder)
			}
			if isPinCopy(at) {
				continue
			}
			if err := check(syncSideDestination, at, true); err != nil {
				return err
			}
		}
		if req.Mode == syncModeMove || req.Mode == syncModeTwoWay {
			if err := check(syncSideSource, source, false); err != nil {
				return err
			}
		}
	}
	return nil
}

// isPairCrypt reports whether remote is the encryption around a sync pair's
// destination (see PairCryptRemote), not a connection.
func isPairCrypt(remote string) bool {
	return strings.HasPrefix(remote, "syncter_") && syncterrclone.RemoteType(remote) == "crypt"
}

// isPinCopy reports whether at is the copy of a folder kept on this device. A
// backup in it is a copy too.
func isPinCopy(at syncEndpoint) bool {
	local, ok := localEndpointPath(at)
	return ok && locations.WithinLocal(local, pinRoot())
}

// syncFolder is the address of one side for the checks of package locations.
func syncFolder(at syncEndpoint) locations.Resolved {
	if local, ok := localEndpointPath(at); ok {
		local = filepath.Clean(local)
		root := filepath.VolumeName(local) + string(filepath.Separator)
		return locations.Resolved{
			ID:      locations.ID{Kind: locations.KindLocal, Rel: filepath.ToSlash(strings.TrimPrefix(local, root))},
			Backend: "local", Remote: "local", Root: root,
		}
	}
	r := locations.Resolved{ID: locations.ID{Kind: locations.KindConn}, Backend: syncterrclone.RemoteType(at.Remote), Remote: at.Remote}
	// A path from "/" is another folder than one from the login's home on SFTP.
	if strings.HasPrefix(at.Path, "/") && !syncterrclone.ObjectStore(r.Backend) {
		r.Root = "/"
	}
	r.ID.Rel = strings.Trim(normalizeSyncPath(at.Path), "/")
	return r
}

// knownBackupsOn lists the backups stored on remote: the ones the engine has
// connected, the ones saved on this device and the ones of the account's other
// devices. A path on a storage is listed with and without its leading "/": a
// backup and a pair may spell the same folder differently.
func knownBackupsOn(remote string) ([]locations.Repository, error) {
	remote = strings.TrimSpace(remote)
	local := normalizeSyncRemote(remote) == "local"
	if local {
		remote = "local"
	}
	var paths []string
	for _, repo := range (engineSources{}).Repositories() {
		if repo.Remote == remote {
			paths = append(paths, repo.Path)
		}
	}
	// Without an app database there are no saved backups.
	if st, err := openDriveStore(); err == nil {
		defer st.Close()
		saved, err := st.Repositories()
		if err != nil {
			return nil, err
		}
		for _, repo := range saved {
			if repo.RemoteName == remote || repo.ConnectionID == remote || local && repo.Type == "local" {
				paths = append(paths, repo.Path)
			}
		}
	}
	if !local {
		// A locked vault or an account that cannot be read adds none.
		others, _ := keyStore().BackupPaths(locations.ConnectionToken(remote))
		paths = append(paths, others...)
	}
	var repos []locations.Repository
	for _, p := range paths {
		if local {
			repos = append(repos, locations.Repository{Remote: remote, Path: p})
		} else if p = strings.Trim(path.Clean("/"+p), "/"); p != "" {
			repos = append(repos, locations.Repository{Remote: remote, Path: p}, locations.Repository{Remote: remote, Path: "/" + p})
		}
	}
	return repos, nil
}

// syncBackupIn reports whether the listed files hold a backup's storage: a
// config file beside a keys folder with restic's key files. A backup that is
// also in other is a synced copy and does not count.
func syncBackupIn(files, other map[string]int64) bool {
	for file := range files {
		keys, name := path.Split(file)
		if len(name) != 64 || path.Base(keys) != "keys" || strings.Trim(name, "0123456789abcdef") != "" {
			continue
		}
		config := path.Join(path.Dir(path.Clean(keys)), "config")
		if _, ok := files[config]; !ok {
			continue
		}
		if _, copied := other[config]; !copied {
			return true
		}
	}
	return false
}
