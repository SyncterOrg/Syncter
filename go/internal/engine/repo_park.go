//go:build !js

package engine

import (
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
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
