package keystore

import (
	"encoding/json"
	"errors"
	"fmt"
	"regexp"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// loginDisplayKeys are the rclone config keys that are not secrets. The app may
// show and edit them. Every other key (keys, passwords, tokens) stays in the
// store: an allow list, so a new secret key in a backend is never shown by mistake.
var loginDisplayKeys = map[string]bool{
	"type":     true,
	"account":  true,
	"email":    true,
	"user":     true,
	"host":     true,
	"port":     true,
	"url":      true,
	"endpoint": true,
	"region":   true,
	"bucket":   true,
	"path":     true,
	"provider": true,
	"vendor":   true,
	"domain":   true,
	"key_file": true,
}

// DisplayFields returns the non-secret keys of a login config.
func DisplayFields(cfg map[string]string) map[string]string {
	out := map[string]string{}
	for k, v := range cfg {
		if loginDisplayKeys[k] {
			out[k] = v
		}
	}
	return out
}

// MergeLogin returns cfg with changes applied. A key in changes replaces the
// stored value; an empty value removes the key. Keys not in changes are kept,
// so a caller that sends only the fields it edited never loses a secret.
func MergeLogin(cfg, changes map[string]string) map[string]string {
	out := make(map[string]string, len(cfg)+len(changes))
	for k, v := range cfg {
		out[k] = v
	}
	for k, v := range changes {
		if v == "" {
			delete(out, k)
			continue
		}
		out[k] = v
	}
	return out
}

// UpdateLogin applies changes to the login under token and saves the result.
// The login must exist. The changes go over the login as it is stored at that
// moment, so a token another device refreshed meanwhile stays.
func (s *Store) UpdateLogin(token string, changes map[string]string) error {
	if len(changes) == 0 {
		return errors.New("keystore: no login fields to change")
	}
	return s.changeLogin(token, func(cfg map[string]string) (map[string]string, error) {
		return MergeLogin(cfg, changes), nil
	})
}

// changeLogin applies change to the login under token as it is stored now, in one
// write. errKeepStored from change writes nothing. A login that is not stored is
// ErrNoLogin.
func (s *Store) changeLogin(token string, change func(cfg map[string]string) (map[string]string, error)) error {
	var err error
	if src := s.bundle(); src != nil {
		scope, _, found, findErr := loginSpace(src, token)
		if findErr != nil {
			return findErr
		}
		if !found {
			return ErrNoLogin
		}
		err = src.Change(scope, func(k *Keys) error {
			cfg, ok := loginIn(*k, token)
			if !ok {
				return ErrNoLogin
			}
			next, err := change(cfg)
			if err != nil {
				return err
			}
			if scope != "" {
				if err := checkWorkspaceLogin(next); err != nil {
					return err
				}
			}
			raw, err := json.Marshal(next)
			if err != nil {
				return err
			}
			k.StorageLogins.Put(token, raw, k.StorageLogins.Next(token, time.Now()))
			return nil
		})
	} else {
		v, openErr := s.open()
		if openErr != nil {
			return openErr
		}
		err = v.EditData(func(d *vault.Data) error {
			all := decodeLogins(d.Settings[settingLogins])
			cfg, ok := all[token]
			if !ok {
				return ErrNoLogin
			}
			next, err := change(cfg)
			if err != nil {
				return err
			}
			all[token] = next
			d.Settings[settingLogins] = all
			return nil
		})
	}
	if errors.Is(err, errKeepStored) {
		return nil
	}
	return err
}

// RefreshLoginToken writes a refreshed OAuth token (an rclone token JSON) into
// the login under token. It keeps the stored token when that one expires later:
// a device that refreshed earlier must not overwrite a newer token another
// device wrote. The check and the write are one change, so two devices
// refreshing at once keep the newer token. It returns the token now stored.
func (s *Store) RefreshLoginToken(token, tokenJSON string) (string, error) {
	stored := tokenJSON
	err := s.changeLogin(token, func(cfg map[string]string) (map[string]string, error) {
		stored = keepNewerToken(cfg["token"], tokenJSON)
		if stored == cfg["token"] {
			return nil, errKeepStored
		}
		cfg["token"] = stored
		return cfg, nil
	})
	if err != nil {
		return "", err
	}
	return stored, nil
}

// keepNewerToken returns the token that expires later. A token whose expiry
// cannot be read loses to one that can; with neither, the new one wins.
func keepNewerToken(stored, fresh string) string {
	s, okS := tokenExpiry(stored)
	f, okF := tokenExpiry(fresh)
	switch {
	case okS && okF && s.After(f):
		return stored
	case okS && !okF:
		return stored
	}
	return fresh
}

// tokenExpiry reads the expiry of an rclone token JSON.
func tokenExpiry(tokenJSON string) (time.Time, bool) {
	var t struct {
		Expiry string `json:"expiry"`
	}
	if err := json.Unmarshal([]byte(tokenJSON), &t); err != nil || t.Expiry == "" {
		return time.Time{}, false
	}
	at, err := time.Parse(time.RFC3339Nano, t.Expiry)
	return at, err == nil
}

// workspaceLoginTypes are the storages a workspace's login may be for: the ones Syncter
// offers. rclone's wrappers (alias, union, crypt and others) take a whole second login in
// one field, past every check below.
var workspaceLoginTypes = map[string]bool{
	"s3": true, "b2": true, "drive": true, "onedrive": true, "dropbox": true,
	"sftp": true, "smb": true, "webdav": true,
}

// ownDeviceFields are login fields that make this device run a program, or use its own
// files, sockets and sign-ins. That is for the person at the device to choose.
var ownDeviceFields = map[string]bool{
	"ssh": true, "bearer_token_command": true, "unix_socket": true, "env_auth": true,
	"profile": true, "shared_credentials_file": true, "service_account_file": true,
	"kerberos_ccache": true, "use_kerberos": true,
}

// ownFileFields may name a file, because a team can keep its key at the same place on every
// device.
var ownFileFields = map[string]bool{"key_file": true, "known_hosts_file": true, "pubkey_file": true}

// leavesDevice reports whether opening the file reads from another computer, where Windows
// would sign in with the person's own account, or puts a variable of this device into the
// path.
func leavesDevice(file string) bool {
	p := strings.ReplaceAll(strings.TrimSpace(file), `\`, "/")
	return strings.HasPrefix(p, "//") || strings.HasPrefix(p, "/??/") || strings.Contains(p, "$")
}

// loginName is what a connection may be called: rclone reads settings out of a name that
// has a colon, a comma, an equals sign or a quote.
var loginName = regexp.MustCompile(`^[\p{L}\p{N}_.+@ -]+$`)

// WorkspaceLoginError is a storage login that a workspace may not hold, because every
// member's device would act on it.
type WorkspaceLoginError struct {
	// What names the part of the login that is refused.
	What string
}

func (e *WorkspaceLoginError) Error() string {
	return "A workspace's storage login cannot have " + e.What + ". It would act on every member's device."
}

// checkWorkspaceLogin refuses a login that may not come from a workspace's bundle. Any
// member who may add storage writes there, and the server cannot look inside.
func checkWorkspaceLogin(cfg map[string]string) error {
	if t := strings.TrimSpace(cfg["type"]); t != "" && !workspaceLoginTypes[t] {
		return &WorkspaceLoginError{What: fmt.Sprintf("the storage type %q", t)}
	}
	if name := cfg[LoginRemoteName]; name != "" && (!loginName.MatchString(name) || strings.EqualFold(strings.TrimSpace(name), "local")) {
		return &WorkspaceLoginError{What: fmt.Sprintf("the name %q", name)}
	}
	for field, value := range cfg {
		name := strings.ToLower(strings.TrimSpace(field))
		// A field with a dot, such as "global.x", changes a setting of rclone itself.
		if ownDeviceFields[name] || strings.Contains(field, ".") {
			return &WorkspaceLoginError{What: fmt.Sprintf("the field %q", field)}
		}
		if ownFileFields[name] && leavesDevice(value) {
			return &WorkspaceLoginError{What: fmt.Sprintf("a network path or a variable in %q", field)}
		}
	}
	return nil
}

// ErrLoginInUse means a backup in some space still stores its files at this
// login, so the login must stay.
var ErrLoginInUse = errors.New("keystore: storage login is in use by a backup")

// ForgetLogin removes a storage login that no backup uses. A login with a backup
// on it stays (ErrLoginInUse). The removal is a deletion marker in the account
// bundle, so an older copy from another device cannot bring it back.
func (s *Store) ForgetLogin(token string) error {
	if token == "" {
		return errors.New("keystore: login token is required")
	}
	backups, err := s.ListBackups(nil)
	if err != nil {
		return err
	}
	for _, b := range backups {
		if b.Storage == token {
			return ErrLoginInUse
		}
	}
	if _, err := s.LoginSpace(token); errors.Is(err, ErrNoLogin) {
		return nil
	} else if err != nil {
		return err
	}
	if src := s.bundle(); src != nil {
		scope, _, found, err := loginSpace(src, token)
		if err != nil {
			return err
		}
		if !found {
			return nil
		}
		return src.Change(scope, func(k *Keys) error {
			k.StorageLogins.Delete(token, k.StorageLogins.Next(token, time.Now()))
			return nil
		})
	}
	v, err := s.open()
	if err != nil {
		return err
	}
	return v.EditData(func(d *vault.Data) error {
		all := decodeLogins(d.Settings[settingLogins])
		delete(all, token)
		d.Settings[settingLogins] = all
		return nil
	})
}

// ErrLoginOtherSpace means a storage login lives in another space than the one
// asked for. A workspace backup uses only logins of its own workspace, and a
// personal backup uses only personal logins.
var ErrLoginOtherSpace = errors.New("keystore: storage login belongs to another space")

// ErrNeedsAccount means a workspace's data was asked for with no account signed
// in: only the account bundle can hold it.
var ErrNeedsAccount = errors.New("keystore: a workspace needs the account bundle")

// loginSpace finds the bundle that holds the login under token: the personal
// bundle first, then the workspace bundles. Not found returns false.
func loginSpace(src Source, token string) (string, Keys, bool, error) {
	return findIn(src, false, func(k Keys) bool {
		_, ok := liveJSON(k.StorageLogins, token)
		return ok
	})
}

// LoginSpace returns the workspace whose bundle holds the login under token, or
// "" for the personal bundle or the vault. It is ErrNoLogin when no login is
// stored under token.
func (s *Store) LoginSpace(token string) (string, error) {
	src := s.bundle()
	if src == nil {
		if _, err := s.Login(token); err != nil {
			return "", err
		}
		return "", nil
	}
	scope, _, found, err := loginSpace(src, token)
	if err != nil {
		return "", err
	}
	if !found {
		return "", ErrNoLogin
	}
	return scope, nil
}

// checkLoginSpace refuses a login that lives in another space than space. A
// login that is not stored anywhere passes; its use fails later.
func checkLoginSpace(src Source, token, space string) error {
	scope, _, found, err := loginSpace(src, token)
	if err != nil {
		return err
	}
	if found && scope != space {
		return ErrLoginOtherSpace
	}
	return nil
}

// PutLoginIn stores a login under token in workspaceID's bundle ("" for the
// personal bundle). A login already stored keeps its place: one stored in
// another space is refused with ErrLoginOtherSpace. A workspace needs the account, and
// refuses some logins with a WorkspaceLoginError.
func (s *Store) PutLoginIn(token string, config map[string]string, workspaceID string) error {
	src := s.bundle()
	if src == nil {
		if workspaceID != "" {
			return ErrNeedsAccount
		}
		return s.PutLogin(token, config)
	}
	if err := checkLoginSpace(src, token, workspaceID); err != nil {
		return err
	}
	if workspaceID != "" {
		if err := checkWorkspaceLogin(config); err != nil {
			return err
		}
	}
	raw, err := json.Marshal(config)
	if err != nil {
		return err
	}
	return src.Change(workspaceID, func(k *Keys) error {
		k.StorageLogins.Put(token, raw, k.StorageLogins.Next(token, time.Now()))
		return nil
	})
}
