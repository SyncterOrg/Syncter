//go:build !js

package engine

import (
	"context"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/obscure"
	"github.com/restic/restic/pkg/client_adapter"
)

// parkedRepo is a repository connection kept open while another one is
// connected.
type parkedRepo struct {
	backend     *backend.RcloneBackend
	repo        *client_adapter.Repository
	pwd         string
	compression string
	keyHint     string
}

// maxParkedRepos bounds memory: an opened repository holds its index.
const maxParkedRepos = 3

// parkedRepos keeps recently connected repositories, keyed by repoKey, so
// switching between them (the dashboard visits every backup, a backup job
// disconnects when it ends) does not unlock the repository and load its
// index again: ~1.5 s on R2. Guarded by repoStateMu.
var (
	parkedRepos = map[string]parkedRepo{}
	parkedOrder []string // least recently parked first
)

func repoKey(remote, path string) string { return remote + "\x00" + path }

// parkCurrentLocked moves the connected repository into parkedRepos and
// leaves no repository connected.
func parkCurrentLocked() {
	if currentRcloneBackend == nil {
		return
	}
	storeParkedLocked(repoKey(currentBackendRemote, currentBackendPath), parkedRepo{
		backend:     currentRcloneBackend,
		repo:        cachedRepo,
		pwd:         cachedRepoPwd,
		compression: cachedRepoCompression,
		keyHint:     cachedKeyHint,
	})
	setCurrentLocked("", "", parkedRepo{})
}

// storeParkedLocked parks entry under key as the most recently used,
// evicting the least recently used beyond maxParkedRepos.
func storeParkedLocked(key string, entry parkedRepo) {
	removeParkedLocked(key)
	parkedRepos[key] = entry
	parkedOrder = append(parkedOrder, key)
	for len(parkedOrder) > maxParkedRepos {
		delete(parkedRepos, parkedOrder[0])
		parkedOrder = parkedOrder[1:]
	}
}

// takeParkedLocked removes and returns the parked repository for key.
func takeParkedLocked(key string) (parkedRepo, bool) {
	parked, ok := parkedRepos[key]
	if ok {
		removeParkedLocked(key)
	}
	return parked, ok
}

func removeParkedLocked(key string) {
	delete(parkedRepos, key)
	for i, k := range parkedOrder {
		if k == key {
			parkedOrder = append(parkedOrder[:i], parkedOrder[i+1:]...)
			break
		}
	}
}

// dropParkedRemoteLocked forgets parked repositories on remote, whose
// settings (credentials, endpoint) are changing.
func dropParkedRemoteLocked(remote string) {
	for key := range parkedRepos {
		if strings.HasPrefix(key, remote+"\x00") {
			removeParkedLocked(key)
		}
	}
}

// sameRemoteConfig reports whether the rclone section of a remote already
// holds config, whose passwords are hidden. The connections made with it can
// then stay.
func sameRemoteConfig(remote string, config map[string]string) bool {
	info, err := fs.Find(config["type"])
	if err != nil {
		return false
	}
	password := map[string]bool{}
	for _, option := range info.Options {
		password[option.Name] = option.IsPassword
	}
	data := fsconfig.LoadedData()
	if len(data.GetKeyList(remote)) != len(config) {
		return false
	}
	for key, value := range config {
		old, ok := data.GetValue(remote, key)
		if !ok {
			return false
		}
		if password[key] { // hidden differently each time
			old, _ = obscure.Reveal(old)
			value, _ = obscure.Reveal(value)
		}
		if old != value {
			return false
		}
	}
	return true
}

// dropOldLogin deletes settings of an earlier login that config does not
// have, for example a password after a change to a key file.
func dropOldLogin(remote string, config map[string]string) {
	data := fsconfig.LoadedData()
	for _, key := range data.GetKeyList(remote) {
		if _, ok := config[key]; !ok {
			data.DeleteKey(remote, key)
		}
	}
}

// renewRemoteConnections replaces the connections made with the old settings
// of a remote. The current one is connected again, so that the app stays
// connected; its repository opens again with the next request.
func renewRemoteConnections(remote string) {
	repoStateMu.Lock()
	dropParkedRemoteLocked(remote)
	old, path := currentRcloneBackend, currentBackendPath
	current := old != nil && currentBackendRemote == remote
	repoStateMu.Unlock()
	if !current {
		return
	}
	renewed, err := backend.NewRcloneBackend(context.Background(), remote, path)
	if err != nil {
		debuglog.Printf("[RcloneRegisterRemote] reconnect: %v", err)
		return
	}
	repoStateMu.Lock()
	if currentRcloneBackend == old {
		setCurrentLocked(remote, path, parkedRepo{backend: renewed})
	}
	repoStateMu.Unlock()
}

// setCurrentLocked makes state the connected repository. The generation
// changes, so work started for the previous connection never fills the
// shared caches.
func setCurrentLocked(remote, path string, state parkedRepo) {
	currentRcloneBackend = state.backend
	currentBackendRemote = remote
	currentBackendPath = path
	repoGeneration++
	cachedRepo = state.repo
	cachedRepoPwd = state.pwd
	cachedRepoCompression = state.compression
	cachedKeyHint = state.keyHint
}

// clearBrowseCaches drops the snapshot and tree caches, which belong to one
// connection. Extracted files stay: they are keyed by snapshot ID, a content
// hash, so reopening a file after the dashboard switched connections does
// not download it again.
func clearBrowseCaches() {
	snapshotCacheMu.Lock()
	snapshotCache = map[snapshotCacheKey]*client_adapter.Snapshot{}
	snapshotCacheMu.Unlock()
	treeCacheMu.Lock()
	treeCache, treeCacheNodes = map[treeCacheKey]*client_adapter.Tree{}, 0
	treeCacheMu.Unlock()
}
