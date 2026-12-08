//go:build !js

package engine

import (
	"context"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/restic/restic/pkg/client_adapter"
	"golang.org/x/sync/singleflight"
)

// repoTarget names the repository a JSON request is for. A request that
// names one runs on that repository's own connection (open or parked), not
// on the app-wide current one, so a long operation (restore, prune, opening
// a large file) never makes another location wait.
type repoTarget struct {
	Remote string `json:"remote"`
	Path   string `json:"path"`
}

type repoTargetKey struct{}

// context returns ctx carrying t, or ctx itself when t names nothing.
func (t repoTarget) context(ctx context.Context) context.Context {
	if t.Path == "" {
		return ctx
	}
	if t.Remote == "" {
		t.Remote = "local"
	}
	return context.WithValue(ctx, repoTargetKey{}, t)
}

// otherTarget returns the repository ctx names when it is not the current
// connection.
func otherTarget(ctx context.Context) (repoTarget, bool) {
	t, ok := ctx.Value(repoTargetKey{}).(repoTarget)
	if !ok {
		return repoTarget{}, false
	}
	repoStateMu.RLock()
	defer repoStateMu.RUnlock()
	current := currentRcloneBackend != nil && currentBackendRemote == t.Remote && currentBackendPath == t.Path
	return t, !current
}

var targetOpenGroup singleflight.Group

// openTargetRepo returns t's repository from its parked connection, opening
// it (and connecting a backend) when needed. The current connection is
// never changed.
func openTargetRepo(ctx context.Context, t repoTarget, pwd string, opts client_adapter.Options) (*client_adapter.Repository, error) {
	key := repoKey(t.Remote, t.Path)
	compression := opts.Compression.String()

	repoStateMu.Lock()
	entry, parked := parkedRepos[key]
	if parked && entry.repo != nil && entry.pwd == pwd && entry.compression == compression {
		storeParkedLocked(key, entry) // most recently used
		repoStateMu.Unlock()
		return entry.repo, nil
	}
	repoStateMu.Unlock()

	value, err, _ := targetOpenGroup.Do(key+"\x00"+pwd+"\x00"+compression, func() (interface{}, error) {
		be := entry.backend
		if be == nil {
			var err error
			if be, err = backend.NewRcloneBackend(ctx, t.Remote, t.Path); err != nil {
				return nil, err
			}
		}
		repo, err := openRepoOnBackend(ctx, be, pwd, opts, entry.keyHint)
		if err != nil {
			return nil, err
		}
		opened := parkedRepo{
			backend:     be,
			repo:        repo,
			pwd:         pwd,
			compression: compression,
			keyHint:     client_adapter.RepositoryKeyID(repo).String(),
		}
		repoStateMu.Lock()
		if currentBackendRemote == t.Remote && currentBackendPath == t.Path {
			// Connected meanwhile: let the current connection use it too.
			if cachedRepo == nil {
				cachedRepo, cachedRepoPwd, cachedRepoCompression, cachedKeyHint = repo, pwd, compression, opened.keyHint
			}
		} else {
			storeParkedLocked(key, opened)
		}
		repoStateMu.Unlock()
		return repo, nil
	})
	if err != nil {
		return nil, err
	}
	return value.(*client_adapter.Repository), nil
}
