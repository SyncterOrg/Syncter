//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	fsconfig "github.com/rclone/rclone/fs/config"
)

func TestSignOutClosesTheBackupsThatAreOpen(t *testing.T) {
	loginTestVault(t)
	ctx := context.Background()
	newRepo := func() (string, *backend.RcloneBackend) {
		dir := t.TempDir()
		be, err := backend.NewRcloneBackend(ctx, "local", dir)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := resticops.InitRepository(ctx, be, "pw"); err != nil {
			t.Fatal(err)
		}
		return dir, be
	}
	current, be := newRepo()
	parked, _ := newRepo()
	t.Cleanup(ForgetRepositories)
	t.Cleanup(func() { WebDAVStop() })
	ForgetRepositories()
	repoStateMu.Lock()
	setCurrentLocked("local", current, parkedRepo{backend: be})
	repoStateMu.Unlock()
	if _, err := initRepo(ctx, "pw"); err != nil {
		t.Fatal(err)
	}
	if _, err := initRepo(repoTarget{Path: parked}.context(ctx), "pw"); err != nil {
		t.Fatal(err)
	}
	started := decodeLocations(t, startWebDAV(`{"password":"pw"}`))
	if !started.Success {
		t.Fatalf("WebDAV: %s", started.Error)
	}
	var server struct{ URL, Token string }
	if err := json.Unmarshal(started.Data, &server); err != nil {
		t.Fatal(err)
	}
	resp, err := http.Get(server.URL + "?token=" + server.Token)
	if err != nil {
		t.Fatal(err)
	}
	resp.Body.Close()

	if out := decodeLocations(t, AccountSignOutThisDevice("{}")); !out.Success {
		t.Fatalf("sign-out: %s", out.Error)
	}
	if resp, err := http.Get(server.URL + "?token=" + server.Token); err == nil {
		resp.Body.Close()
		t.Errorf("the WebDAV server still answers: %d", resp.StatusCode)
	}
	for name, dir := range map[string]string{"current": current, "parked": parked} {
		if _, ok := knownRepoPassword("local", dir); ok {
			t.Errorf("the password of the %s backup is still known", name)
		}
	}
	// A backup whose key stayed in the vault goes on without a new connection.
	if _, err := initRepo(ctx, "pw"); err != nil {
		t.Errorf("the current connection is gone: %v", err)
	}
}

func TestConnectionWithoutALoginIsNotUsed(t *testing.T) {
	loginTestVault(t)
	const remote = "left-from-before"
	fsconfig.FileSetValue(remote, "type", "memory")
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	if got, err := connectionRemote(locations.ConnectionToken(remote)); !errors.Is(err, keystore.ErrNoLogin) {
		t.Fatalf("connectionRemote = %q, %v; want no login", got, err)
	}
}
