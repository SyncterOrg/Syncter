//go:build !js

package engine

import (
	"context"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"strconv"
	"strings"
	"sync"
	"unicode"
	"unicode/utf8"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/rclone/rclone/fs/config/obscure"
	"github.com/rclone/rclone/fs/filter"
	"github.com/rclone/rclone/fs/operations"
	"golang.org/x/sync/errgroup"
)

// Vault settings of an earlier version, which kept one encryption key per pair
// in this device's vault only. The key stays there for good; the second setting
// records the destinations whose files under it were taken over.
const (
	oldPairCryptKey  = "folder_sync_crypt_key::"
	oldPairCryptDone = "folder_sync_crypt_key_done::"
)

// oldCryptSets holds, by encryption remote, a second remote that reads the same
// folder with the pair's old key, until a run has taken its files over.
var (
	oldCryptMu   sync.Mutex
	oldCryptSets = map[string]oldCryptSet{}
)

type oldCryptSet struct {
	remote string // reads the folder with the old key
	done   string // vault setting that records the take-over
}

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
// login in the key store, so every device of the account uses the same one. A
// pair that only has a key from an earlier version keeps it.
// Input: {"pairId", "index", "remote", "path"}. Output: {"remote"}. Errors:
// VAULT_LOCKED, ENCRYPTION_SETUP_FAILED.
func FolderSyncCryptRemote(inputJSON string) string {
	var in struct {
		PairID string `json:"pairId"`
		Index  int    `json:"index"`
		Remote string `json:"remote"`
		Path   string `json:"path"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &in); err != nil || in.PairID == "" || in.Remote == "" || in.Index < 0 {
		return encodeResponse(false, nil, "pairId and remote are required", "INVALID_INPUT")
	}
	name, err := PairCryptRemote(nil, in.PairID, in.Index, in.Remote, in.Path)
	if err != nil {
		return accessFail(err)
	}
	return encodeResponse(true, map[string]string{"remote": name}, "", "")
}

// PairCryptRemote is FolderSyncCryptRemote for the engine's own callers. v is
// the vault to use when the process opened none for the key store.
func PairCryptRemote(v *vault.Vault, pairID string, index int, remote, path string) (string, error) {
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
	spec := remote + ":" + strings.TrimSpace(path)
	old, err := oldPairKey(vlt, pairID)
	if err != nil {
		return fail(err)
	}

	cfg, err := keyStore().Login(token)
	switch {
	case errors.Is(err, keystore.ErrNoLogin):
		cfg = map[string]string{
			"type":                      "crypt",
			"filename_encryption":       "standard",
			"directory_name_encryption": "true",
			"filename_encoding":         "base64",
			"suffix":                    "none",
			keystore.LoginRemoteName:    name,
		}
		if old != "" {
			cfg["password"], cfg[loginSecretsHidden] = old, "1"
		} else if cfg["password"], err = newPairKey(); err != nil {
			return fail(err)
		}
		cfg["remote"] = spec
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
	if err := noteOldCryptSet(vlt, pairID, index, name, old); err != nil {
		return fail(err)
	}
	return name, nil
}

// newPairKey makes the key of a new pair. Its padding keeps older versions of
// the engine from taking it for a password in rclone's hidden form.
func newPairKey() (string, error) {
	key := make([]byte, 32)
	if _, err := rand.Read(key); err != nil {
		return "", err
	}
	return base64.URLEncoding.EncodeToString(key), nil
}

// oldPairKey returns the pair's key from an earlier version in rclone's hidden
// form, or "". That version handed the key to rclone as if it were hidden
// already whenever it read as such, so the files were written with what it
// reveals to. The same reading here keeps them readable.
func oldPairKey(v *vault.Vault, pairID string) (string, error) {
	value, _ := v.Setting(oldPairCryptKey + pairID)
	key, _ := value.(string)
	key = strings.TrimSpace(key)
	if key == "" {
		return "", nil
	}
	if _, err := obscure.Reveal(key); err == nil {
		return key, nil
	}
	return obscure.Obscure(key)
}

// noteOldCryptSet registers a remote that reads the pair's destination with the
// old key, when the pair has another key by now and no run took those files
// over yet. App and background once made a key each, so such a destination can
// hold files that only the old key opens.
func noteOldCryptSet(v *vault.Vault, pairID string, index int, name, old string) error {
	oldCryptMu.Lock()
	defer oldCryptMu.Unlock()
	delete(oldCryptSets, name)
	if old == "" {
		return nil
	}
	done := oldPairCryptDone + pairID + "::" + strconv.Itoa(index)
	if value, ok := v.Setting(done); ok && value == true {
		return nil
	}
	oldPlain, err := obscure.Reveal(old)
	if err != nil {
		return err
	}
	current, err := obscure.Reveal(fsconfig.GetValue(name, "password"))
	if err != nil {
		return err
	}
	if oldPlain == current {
		return nil
	}
	section := map[string]string{"password": old}
	for _, key := range fsconfig.LoadedData().GetKeyList(name) {
		if key != "password" {
			section[key] = fsconfig.GetValue(name, key)
		}
	}
	if err := writeRemote(name+"_old", section); err != nil {
		return err
	}
	oldCryptSets[name] = oldCryptSet{remote: name + "_old", done: done}
	return nil
}

// takeOverOldCryptSet copies the files that only the pair's old key can read
// into the set of its present key, on the encryption remote name. A file the
// present set has already is left alone, and nothing of the old set is changed
// or deleted. It does nothing for a remote without an old set.
func takeOverOldCryptSet(ctx context.Context, name string) error {
	oldCryptMu.Lock()
	set, ok := oldCryptSets[name]
	oldCryptMu.Unlock()
	if !ok {
		return nil
	}
	// Every file counts, also one the pair's rules leave out today.
	all, err := filter.NewFilter(nil)
	if err != nil {
		return err
	}
	ctx, ci := fs.AddConfig(filter.ReplaceConfig(ctx, all))
	ci.BackupDir, ci.Suffix = "", ""
	from, err := fs.NewFs(ctx, set.remote+":")
	if err != nil {
		return fmt.Errorf("open the files under the old key: %w", err)
	}
	to, err := fs.NewFs(ctx, name+":")
	if err != nil {
		return err
	}
	have, _, err := listSyncFiles(ctx, to, true)
	if err != nil {
		return err
	}
	old, _, err := listSyncFiles(ctx, from, true)
	if err != nil {
		return fmt.Errorf("list the files under the old key: %w", err)
	}
	copies, copyCtx := errgroup.WithContext(ctx)
	copies.SetLimit(ci.Transfers)
	for rel := range old {
		if _, ok := have[rel]; ok || !readableName(rel) {
			continue
		}
		copies.Go(func() error {
			object, err := from.NewObject(copyCtx, rel)
			if err == nil {
				_, err = operations.Copy(copyCtx, to, nil, rel, object)
			}
			return err
		})
	}
	if err := copies.Wait(); err != nil {
		return fmt.Errorf("take over the files under the old key: %w", err)
	}
	if v := currentKeyVault(); v != nil && v.Unlocked() {
		if err := v.SetSetting(set.done, true); err != nil {
			return err
		}
	}
	oldCryptMu.Lock()
	delete(oldCryptSets, name)
	oldCryptMu.Unlock()
	return nil
}

// readableName reports whether a decrypted name is one. About one name in 256
// that was written with another key passes the padding check and reads as
// random bytes; such a file belongs to the other set.
func readableName(name string) bool {
	return utf8.ValidString(name) && !strings.ContainsFunc(name, unicode.IsControl)
}
