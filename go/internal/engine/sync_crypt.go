//go:build !js

package engine

import (
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"strconv"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// pairRemoteID replaces what an rclone remote name cannot hold.
func pairRemoteID(id string) string {
	return strings.Map(func(r rune) rune {
		if r >= 'a' && r <= 'z' || r >= 'A' && r <= 'Z' || r >= '0' && r <= '9' || r == '_' {
			return r
		}
		return '_'
	}, id)
}

// FolderSyncCryptRemote registers the encryption remote of one destination of a
// folder pair and returns its name. The key belongs to the engine: it is a
// login in the key store, so every device of the account uses the same one.
// Input: {"pairId", "index", "remote", "path", "firstRun"}. Output: {"remote"}. Errors:
// VAULT_LOCKED, PAIR_KEY_MISSING, ENCRYPTION_SETUP_FAILED.
func FolderSyncCryptRemote(inputJSON string) string {
	var in struct {
		PairID string `json:"pairId"`
		Index  int    `json:"index"`
		Remote string `json:"remote"`
		Path   string `json:"path"`
		// FirstRun is true for a pair that never ran on this device.
		FirstRun bool `json:"firstRun"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &in); err != nil || in.PairID == "" || in.Remote == "" || in.Index < 0 {
		return encodeResponse(false, nil, "pairId and remote are required", "INVALID_INPUT")
	}
	name, err := PairCryptRemote(nil, in.PairID, in.Index, in.Remote, in.Path, in.FirstRun)
	if err != nil {
		return accessFail(err)
	}
	return encodeResponse(true, map[string]string{"remote": name}, "", "")
}

// PairCryptRemote is FolderSyncCryptRemote for the engine's own callers. v is
// the vault to use when the process opened none for the key store. Only the first run
// of a pair makes its key: a pair that ran has one, in the account when this device is
// signed out, and files encrypted with a second key could not be opened later.
func PairCryptRemote(v *vault.Vault, pairID string, index int, remote, path string, firstRun bool) (string, error) {
	adoptVault(v)
	locked := &AccessError{Code: "VAULT_LOCKED", Message: "Unlock the vault to create the folder-sync encryption key."}
	fail := func(err error) (string, error) {
		return "", &AccessError{Code: "ENCRYPTION_SETUP_FAILED", Message: err.Error()}
	}
	vlt := currentKeyVault()
	if vlt == nil || !vlt.Unlocked() {
		return "", locked
	}

	name := "syncter_" + pairRemoteID(pairID) + "_" + strconv.Itoa(index) + "_crypt"
	token := locations.ConnectionToken(name)
	spec := remote + ":" + path
	cfg, err := keyStore().Login(token)
	switch {
	case errors.Is(err, keystore.ErrNoLogin) && !firstRun:
		return "", &AccessError{Code: "PAIR_KEY_MISSING", Message: "This device does not have the key of this encrypted folder pair. Sign in to your account, then try again."}
	case errors.Is(err, keystore.ErrNoLogin):
		key := make([]byte, 32)
		if _, err := rand.Read(key); err != nil {
			return fail(err)
		}
		cfg = map[string]string{
			"type":                      "crypt",
			"remote":                    spec,
			"password":                  base64.URLEncoding.EncodeToString(key),
			"filename_encryption":       "standard",
			"directory_name_encryption": "true",
			"filename_encoding":         "base64",
			"suffix":                    "none",
			keystore.LoginRemoteName:    name,
		}
		if err := keyStore().PutLogin(token, cfg); err != nil {
			return "", accessError(err)
		}
	case errors.Is(err, keystore.ErrNoVault):
		return "", locked
	case err != nil:
		return "", accessError(err)
	case cfg["remote"] != spec:
		// The destination of the pair was changed.
		if err := keyStore().UpdateLogin(token, map[string]string{"remote": spec}); err != nil {
			return "", accessError(err)
		}
		cfg["remote"] = spec
	}
	if err := ensureLoginRemote(name, token, cfg, false); err != nil {
		return fail(err)
	}
	return name, nil
}
