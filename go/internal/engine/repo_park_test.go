//go:build !js

package engine

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
)

func TestParkedReposRestoreEvictAndDrop(t *testing.T) {
	repoStateMu.Lock()
	defer repoStateMu.Unlock()
	parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
	defer func() {
		parkedRepos, parkedOrder = map[string]parkedRepo{}, nil
		setCurrentLocked("", "", parkedRepo{})
	}()

	connect := func(remote, path, pwd string) *backend.RcloneBackend {
		if parked, ok := takeParkedLocked(repoKey(remote, path)); ok {
			parkCurrentLocked()
			setCurrentLocked(remote, path, parked)
			return parked.backend
		}
		b := &backend.RcloneBackend{}
		parkCurrentLocked()
		setCurrentLocked(remote, path, parkedRepo{backend: b, pwd: pwd})
		return b
	}

	a := connect("r2", "bucket/a", "pa")
	connect("local", "/b", "pb")
	if got := connect("r2", "bucket/a", ""); got != a || cachedRepoPwd != "pa" {
		t.Fatalf("switching back did not restore the parked connection")
	}
	// Four more repositories evict the oldest parked ones (limit 3).
	for _, p := range []string{"/c", "/d", "/e", "/f"} {
		connect("local", p, p)
	}
	if len(parkedRepos) != maxParkedRepos || len(parkedOrder) != maxParkedRepos {
		t.Fatalf("parked %d/%d, want %d", len(parkedRepos), len(parkedOrder), maxParkedRepos)
	}
	if _, ok := parkedRepos[repoKey("r2", "bucket/a")]; ok {
		t.Fatalf("oldest parked repository was not evicted")
	}
	connect("r2", "bucket/z", "pz")
	connect("local", "/g", "pg")
	dropParkedRemoteLocked("r2")
	for key := range parkedRepos {
		if key == repoKey("r2", "bucket/z") {
			t.Fatalf("dropParkedRemoteLocked kept %q", key)
		}
	}
}
