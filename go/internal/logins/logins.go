// Package logins says how a storage login from the key store is used. The app's
// engine and the browser's share it.
package logins

import (
	"fmt"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/config/obscure"
)

// HostKey is the login field with the known-hosts line of the SFTP server the
// login was first used with.
const HostKey = "hostKey"

// Section returns the rclone section of a stored login: without the fields that
// are the engine's own, and with every password option of its backend in
// rclone's hidden form, which rclone expects in its config. A login keeps its
// passwords as somebody typed them, so each one is hidden exactly once.
func Section(login map[string]string) (map[string]string, error) {
	remoteType := strings.TrimSpace(login["type"])
	remoteInfo, err := fs.Find(remoteType)
	if err != nil {
		return nil, fmt.Errorf("unknown remote type %q", remoteType)
	}
	section := keystore.MergeLogin(login, map[string]string{keystore.LoginRemoteName: "", HostKey: "", OwnAppKey: ""})
	for _, option := range remoteInfo.Options {
		value := section[option.Name]
		if !option.IsPassword || value == "" {
			continue
		}
		hidden, err := obscure.Obscure(value)
		if err != nil {
			return nil, fmt.Errorf("failed to obscure config key %q: %w", option.Name, err)
		}
		section[option.Name] = hidden
	}
	return section, nil
}

// identity are the fields that say which server and which person a login is for.
var identity = []string{"type", "host", "user", "url", "endpoint", "account", "access_key_id"}

// ExistsMessage is the text that goes with LOGIN_EXISTS: another server's or
// person's login has the name.
const ExistsMessage = "A connection with this name already signs in somewhere else. Use another name."

// Same reports whether two logins are for the same server and person.
func Same(a, b map[string]string) bool {
	norm := func(s string) string {
		return strings.ToLower(strings.TrimRight(strings.TrimSpace(s), "/"))
	}
	for _, key := range identity {
		if norm(a[key]) != norm(b[key]) {
			return false
		}
	}
	return true
}
