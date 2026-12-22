package resticops

import (
	"context"
	"fmt"
	"sync/atomic"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/restic/restic/pkg/client_adapter"
)

// cacheDir is where restic's local cache lives; empty disables it.
var cacheDir atomic.Pointer[string]

// SetCacheDir enables restic's local cache under dir for repositories opened
// afterwards (an empty dir disables it). The cache keeps index and snapshot
// files plus the packs holding directory trees on local disk, so opening a
// repository and browsing snapshots does not download them again.
func SetCacheDir(dir string) {
	cacheDir.Store(&dir)
}

// CacheDir returns the folder of restic's local cache, or empty without one.
func CacheDir() string {
	if dir := cacheDir.Load(); dir != nil {
		return *dir
	}
	return ""
}

// OpenOptions configures OpenRepository.
type OpenOptions struct {
	Repository client_adapter.Options
	// KeyHint is the ID of the key that unlocked this repository last time.
	// Trying it first skips listing and trying every key.
	KeyHint string
	// SkipIndex leaves the index unread. A damaged index must not stop the
	// repair that replaces it, and some callers read it after locking.
	SkipIndex bool
	// Logf receives non-fatal diagnostics (may be nil).
	Logf func(format string, args ...any)
}

// OpenRepository unlocks the repository on be and loads its index. Backend
// access is wrapped with retries, and restic's local cache is used for
// remote repositories when SetCacheDir was called.
func OpenRepository(ctx context.Context, be *backend.RcloneBackend, password string, opts OpenOptions) (*client_adapter.Repository, error) {
	logf := opts.Logf
	if logf == nil {
		logf = func(string, ...any) {}
	}

	repo, err := client_adapter.NewRepository(be.ForRepository(), opts.Repository)
	if err != nil {
		return nil, fmt.Errorf("failed to create repo: %w", err)
	}

	// Look up the config file while the key search runs its slow key
	// derivation; loading the config afterwards then skips that request.
	go func() {
		defer crash.Guard("open backup")
		_, _ = be.Stat(ctx, client_adapter.Handle{Type: client_adapter.ConfigFile})
	}()

	unlocked := false
	if opts.KeyHint != "" {
		if err := repo.SearchKey(ctx, password, 1, opts.KeyHint); err == nil {
			unlocked = true
		} else {
			logf("key hint did not unlock the repository, trying all keys: %v", err)
		}
	}
	if !unlocked {
		if err := repo.SearchKey(ctx, password, 10, ""); err != nil {
			// Tell "no repository here" from "wrong password" only on failure:
			// listing the keys first costs every open a round trip.
			keyCount := 0
			if listErr := be.List(ctx, client_adapter.KeyFile, func(client_adapter.FileInfo) error {
				keyCount++
				return nil
			}); listErr != nil {
				return nil, fmt.Errorf("failed to inspect repository keys: %w", listErr)
			}
			if keyCount == 0 {
				return nil, fmt.Errorf("%w: no key files found — run Setup → Create first", ErrRepositoryNotInitialized)
			}
			return nil, fmt.Errorf("invalid password: %w", err)
		}
	}

	UseCache(repo, be, logf)
	if opts.SkipIndex {
		return repo, nil
	}

	if err := repo.LoadIndex(ctx, nil); err != nil {
		return nil, fmt.Errorf("failed to load index: %w", err)
	}
	return repo, nil
}

// UseCache enables restic's local cache (see SetCacheDir) for an unlocked
// repository whose index is not loaded yet. Local repositories skip it: they
// are as fast as the cache itself.
func UseCache(repo *client_adapter.Repository, be *backend.RcloneBackend, logf func(format string, args ...any)) {
	dir := CacheDir()
	if dir == "" || be.IsLocal() {
		return
	}
	if logf == nil {
		logf = func(string, ...any) {}
	}
	if err := client_adapter.UseRepositoryCache(repo, dir, logf); err != nil {
		logf("repository cache disabled: %v", err)
	}
}

// InitRepository creates a new repository on be.
func InitRepository(ctx context.Context, be *backend.RcloneBackend, password string) (*client_adapter.Repository, error) {
	return client_adapter.InitRepository(ctx, be.ForRepository(), password)
}
