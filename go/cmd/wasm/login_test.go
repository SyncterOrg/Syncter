//go:build js && wasm

package main

import (
	"context"
	"errors"
	"fmt"
	"maps"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/obscure"
)

// A password typed in the browser reaches rclone in its hidden form, and nothing
// of the login that had the name before stays.
func TestTypedLoginBecomesAnRcloneSection(t *testing.T) {
	const remote, typed = "web-dav", "Zk4vT9sQ2mLx8RbN1cWd7HpY"
	login := map[string]string{"type": "webdav", "url": "https://a.example.invalid", "bearer_token": "x"}
	if err := writeWebLoginRemote(remote, "token", login); err != nil {
		t.Fatal(err)
	}
	login = map[string]string{"type": "webdav", "url": "https://b.example.invalid", "pass": typed, keystore.LoginRemoteName: remote}
	if err := writeWebLoginRemote(remote, "token", login); err != nil {
		t.Fatal(err)
	}
	if got, err := obscure.Reveal(fsconfig.GetValue(remote, "pass")); err != nil || got != typed {
		t.Errorf("rclone reads the password as %q, %v", got, err)
	}
	for _, key := range []string{"bearer_token", keystore.LoginRemoteName} {
		if fsconfig.GetValue(remote, key) != "" {
			t.Errorf("the section holds %s", key)
		}
	}
}

// A tab stays open for longer than a cloud token lives, and the app registers a
// login only once: the next call must bring the new token to rclone.
func TestCallRenewsAnExpiringCloudLogin(t *testing.T) {
	const remote = "cloud"
	token := locations.ConnectionToken(remote)
	cloudToken := func(access string, left time.Duration) string {
		return fmt.Sprintf(`{"access_token":%q,"refresh_token":"r","expiry":%q}`, access, time.Now().Add(left).UTC().Format(time.RFC3339))
	}
	oldKeys, oldRefresh := browserKeys, refreshCloudToken
	t.Cleanup(func() { browserKeys, refreshCloudToken = oldKeys, oldRefresh })
	browserKeys = keystore.NewMemory()
	renewals := 0
	refreshCloudToken = func(_ context.Context, _ *http.Client, _ string, cfg map[string]string) (map[string]string, error) {
		renewals++
		fresh := maps.Clone(cfg)
		fresh["token"] = cloudToken("new", time.Hour)
		return fresh, nil
	}

	login := map[string]string{"type": "drive", "scope": "drive.file", "token": cloudToken("old", 2*time.Minute), keystore.LoginRemoteName: remote}
	if err := browserKeys.PutLogin(token, login); err != nil {
		t.Fatal(err)
	}
	if err := writeWebLoginRemote(remote, token, login); err != nil {
		t.Fatal(err)
	}
	invoke("getBackupProgress", "")
	if renewals != 0 {
		t.Error("a question that does not reach the storage renewed the login")
	}
	for range 2 {
		invoke("listSnapshots", "")
	}
	if renewals != 1 {
		t.Errorf("%d renewals, want 1", renewals)
	}
	if got := fsconfig.GetValue(remote, "token"); !strings.Contains(got, `"new"`) {
		t.Errorf("rclone still has the token %s", got)
	}
	if fsconfig.GetValue(remote, "scope") != "drive.file" {
		t.Error("the renewal lost other fields of the section")
	}
	if stored, err := browserKeys.Login(token); err != nil || !strings.Contains(stored["token"], `"new"`) {
		t.Errorf("the key store has %q, %v", stored["token"], err)
	}
}

// A login that was withdrawn at its storage must not slow down every call.
func TestCallsDoNotWaitForALoginThatCannotRenew(t *testing.T) {
	const remote = "withdrawn"
	token := locations.ConnectionToken(remote)
	oldKeys, oldRefresh := browserKeys, refreshCloudToken
	t.Cleanup(func() { browserKeys, refreshCloudToken = oldKeys, oldRefresh })
	browserKeys = keystore.NewMemory()
	renewals := 0
	refreshCloudToken = func(context.Context, *http.Client, string, map[string]string) (map[string]string, error) {
		renewals++
		return nil, errors.New("invalid_grant")
	}
	login := map[string]string{
		"type": "drive", keystore.LoginRemoteName: remote,
		"token": fmt.Sprintf(`{"access_token":"old","refresh_token":"r","expiry":%q}`, time.Now().Add(-time.Hour).UTC().Format(time.RFC3339)),
	}
	if err := browserKeys.PutLogin(token, login); err != nil {
		t.Fatal(err)
	}
	calls := func() {
		for range 3 {
			invoke("listSnapshots", "")
		}
	}
	register := func() {
		t.Helper()
		if err := writeWebLoginRemote(remote, token, login); err != nil {
			t.Fatal(err)
		}
	}
	register()
	calls()
	if renewals != 1 {
		t.Errorf("three calls asked %d times, want once", renewals)
	}
	webLoginRemotes[remote].renewAfter = time.Now().Add(-time.Second)
	calls()
	if renewals != 2 {
		t.Errorf("a minute later: %d renewals, want 2", renewals)
	}
	register() // a new sign-in counts at once
	calls()
	if renewals != 3 {
		t.Errorf("after a new sign-in: %d renewals, want 3", renewals)
	}
}

// rclone keeps the context it connected with to renew a login later.
func TestConnectionOutlivesTheConnectLimit(t *testing.T) {
	var kept context.Context
	if err := connectWithin(20*time.Millisecond, func(ctx context.Context) error { kept = ctx; return nil }); err != nil {
		t.Fatal(err)
	}
	time.Sleep(60 * time.Millisecond)
	if kept.Err() != nil {
		t.Error("the context of an open connection ended")
	}
	err := connectWithin(20*time.Millisecond, func(ctx context.Context) error { <-ctx.Done(); return ctx.Err() })
	if !errors.Is(err, context.DeadlineExceeded) {
		t.Errorf("a storage that does not answer gives %v", err)
	}
}
