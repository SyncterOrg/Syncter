//go:build js && wasm

package main

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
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
