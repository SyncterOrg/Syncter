//go:build !js

package engine

import (
	"encoding/base64"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// keyVault is the vault the key store reads. AccountOpenVault and the vault
// exports below set it; nil until one of them runs.
var (
	keyVaultMu sync.Mutex
	keyVault   *vault.Vault
)

// ErrRecoveryKeyWrong means the recovery key does not open the vault.
var ErrRecoveryKeyWrong = &vault.Error{
	Code:    "recovery_key_wrong",
	Message: "That recovery key does not open this vault.",
}

// setKeyVault makes v the vault the key store and the account service read.
// The account service needs the vault to find the signed-in account's bundle.
func setKeyVault(v *vault.Vault) {
	keyVaultMu.Lock()
	defer keyVaultMu.Unlock()
	if v != keyVault {
		accountService().SetVault(v)
	}
	keyVault = v
}

func currentKeyVault() *vault.Vault {
	keyVaultMu.Lock()
	defer keyVaultMu.Unlock()
	return keyVault
}

// keyStore reads and writes keys through the account bundle while the account
// is signed in, and through the vault otherwise.
func keyStore() *keystore.Store {
	return keystore.NewWithSource(currentKeyVault, account.KeySource(accountService()))
}

// storeFor is keyStore over the vault v. Recovery work on a vault that is not
// yet the key vault (a convert) still reads keys from the account when signed in.
func storeFor(v *vault.Vault) *keystore.Store {
	return keystore.NewWithSource(func() *vault.Vault { return v }, account.KeySource(accountService()))
}

// keyFail maps a key store, vault or device key error to the envelope.
// Messages never name a key or a backup ID.
func keyFail(err error) string {
	var verr *vault.Error
	var aerr *account.Error
	switch {
	case errors.As(err, &verr):
		return encodeResponse(false, nil, verr.Message, verr.Code)
	case errors.As(err, &aerr):
		// Account errors (such as a role that may not manage a workspace) pass
		// their code and text on.
		return encodeResponse(false, nil, aerr.Message, aerr.Code)
	case errors.Is(err, keystore.ErrNoVault):
		return encodeResponse(false, nil, "Unlock your vault first.", "VAULT_NOT_OPEN")
	case errors.Is(err, keystore.ErrNoKey):
		return encodeResponse(false, nil, "This backup has no access key on this device.", "KEY_NOT_FOUND")
	case errors.Is(err, keystore.ErrNoLogin):
		return encodeResponse(false, nil, "This connection has no saved login on this device.", "LOGIN_NOT_FOUND")
	case errors.Is(err, keystore.ErrLoginInUse):
		return encodeResponse(false, nil, "A backup still uses this storage login.", "LOGIN_IN_USE")
	case errors.Is(err, keystore.ErrLoginOtherSpace):
		return encodeResponse(false, nil, "A backup uses only a storage login from its own workspace or from your personal space.", "LOGIN_OTHER_SPACE")
	case errors.Is(err, keystore.ErrNeedsAccount):
		return encodeResponse(false, nil, "Sign in first.", "NOT_SIGNED_IN")
	case errors.Is(err, devicekey.ErrNotFound):
		return encodeResponse(false, nil, "This device has no device key for the vault. Recover the vault with the recovery key.", "DEVICE_KEY_MISSING")
	case errors.Is(err, devicekey.ErrUnavailable):
		return encodeResponse(false, nil, "The device key store could not be used.", "DEVICE_KEY_UNAVAILABLE")
	case errors.Is(err, keystore.ErrOffline):
		return encodeResponse(false, nil, "Could not reach Syncter, and this device has no saved copy of the keys.", "KEYS_OFFLINE")
	case errors.Is(err, keystore.ErrNotOwner):
		return encodeResponse(false, nil, "Another device owns these backup settings.", "NOT_OWNER")
	case errors.Is(err, errRemoteRegister):
		return encodeResponse(false, nil, "The storage connection could not be set up on this device.", "REMOTE_REGISTER_FAILED")
	case errors.Is(err, errRecoverySlot):
		return encodeResponse(false, nil, "The recovery key could not be added to a backup.", "RECOVERY_SLOT_FAILED")
	}
	return encodeResponse(false, nil, "The key could not be used.", "KEY_ERROR")
}

// keyInput decodes an export's JSON body; an empty body is an empty object.
func keyInput(inputJSON string, v any) error {
	if inputJSON == "" {
		return nil
	}
	return json.Unmarshal([]byte(inputJSON), v)
}

func vaultPathOr(path string) string {
	if path == "" {
		return appdirs.VaultPath()
	}
	return path
}

// deviceKey decodes the 32-byte device key the app keeps in OS secure storage.
func deviceKey(b64 string) ([]byte, error) {
	key, err := base64.StdEncoding.DecodeString(b64)
	if err != nil || len(key) != 32 {
		return nil, &vault.Error{Code: "vault_key_invalid", Message: "The vault key is not valid."}
	}
	return key, nil
}

// optionalDeviceKey returns nil when the app sent no key, which means the
// engine keeps the device key itself (desktop).
func optionalDeviceKey(b64 string) ([]byte, error) {
	if b64 == "" {
		return nil, nil
	}
	return deviceKey(b64)
}

func wipe(b []byte) {
	for i := range b {
		b[i] = 0
	}
}

// CreateDeviceKeyVault makes a password-free vault at path whose device key
// the engine keeps. It returns the recovery key, which is shown once.
func CreateDeviceKeyVault(path string) (string, error) {
	return createLocal(path, nil)
}

// createLocal makes the password-free vault at path, sealed with key. A nil
// key means the engine makes and stores the device key.
func createLocal(path string, key []byte) (string, error) {
	if key == nil {
		var err error
		if key, err = devicekey.Ensure(filepath.Dir(path)); err != nil {
			return "", err
		}
		defer wipe(key)
	}
	display, normalized, err := keystore.NewRecoveryKey()
	if err != nil {
		return "", err
	}
	defer wipe(normalized)
	v, err := vault.CreateWithKey(path, key, keystore.RecoveryKEK(normalized))
	if err != nil {
		return "", err
	}
	setKeyVault(v)
	if err := setRecoveryState(normalized); err != nil {
		return "", err
	}
	return display, nil
}

// VaultCreateLocal makes a password-free vault. Without vaultKeyB64 the engine
// keeps the device key (desktop); with it the app keeps the key (phones). The
// recovery key returns once.
// Input: {"vaultPath"?, "vaultKeyB64"?}. Output: {"recoveryKey"}.
func VaultCreateLocal(inputJSON string) string {
	var in struct {
		VaultPath   string `json:"vaultPath"`
		VaultKeyB64 string `json:"vaultKeyB64"`
	}
	if err := keyInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "invalid JSON", "INVALID_INPUT")
	}
	key, err := optionalDeviceKey(in.VaultKeyB64)
	if err != nil {
		return keyFail(err)
	}
	defer wipe(key)
	display, err := createLocal(vaultPathOr(in.VaultPath), key)
	if err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"recoveryKey": display}, "", "")
}

// setRecoveryState records the recovery-derived backup password and marks the
// new recovery key unconfirmed.
func setRecoveryState(normalized []byte) error {
	s := keyStore()
	if err := s.SetRecoveryPassword(keystore.RecoveryBackupPassword(normalized)); err != nil {
		return err
	}
	return s.SetRecoveryPending(true)
}

// OpenDeviceKeyVault opens the password-free vault at path with the device
// key and makes it the vault the key store uses.
func OpenDeviceKeyVault(path string) (*vault.Vault, error) {
	rec, err := vault.Load(path)
	if err != nil {
		return nil, err
	}
	if !rec.Passwordless {
		return nil, &vault.Error{
			Code:    "VAULT_PASSWORD_REQUIRED",
			Message: "This vault is protected by a password. Unlock it with its password once to move it to the device key.",
		}
	}
	key, err := devicekey.Read(filepath.Dir(path))
	if err != nil {
		return nil, err
	}
	defer wipe(key)
	v, err := vault.UnlockWithKey(path, key)
	if err != nil {
		return nil, err
	}
	setKeyVault(v)
	return v, nil
}

// VaultOpenWithDeviceKey opens the password-free vault with the device key
// and finishes any recovery key removals left from an earlier change.
// Input: {"vaultPath"?}. Output: {"opened": true}.
func VaultOpenWithDeviceKey(inputJSON string) string {
	var in struct {
		VaultPath string `json:"vaultPath"`
	}
	if err := keyInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "invalid JSON", "INVALID_INPUT")
	}
	v, err := OpenDeviceKeyVault(vaultPathOr(in.VaultPath))
	if err != nil {
		return keyFail(err)
	}
	_, _ = finishRecoveryRemovals(v)
	return encodeResponse(true, map[string]any{"opened": true}, "", "")
}

// VaultConfirmRecoveryKeySaved clears the unconfirmed flag once the person
// saved the recovery key. Output: {"recoveryKeyUnconfirmed": false}.
func VaultConfirmRecoveryKeySaved(inputJSON string) string {
	if err := keyStore().SetRecoveryPending(false); err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"recoveryKeyUnconfirmed": false}, "", "")
}

// ReopenVaultWithRecoveryKey opens the vault at path with the recovery key, on
// a device that lost its device key. A nil key makes a new device key, which
// the engine stores once the vault opens.
func ReopenVaultWithRecoveryKey(path, recoveryKey string, key []byte) (*vault.Vault, error) {
	normalized, err := keystore.ParseRecoveryKey(recoveryKey)
	if err != nil {
		return nil, &vault.Error{Code: "recovery_key_invalid", Message: "Recovery key is not valid."}
	}
	defer wipe(normalized)
	device := key == nil
	if device {
		if key, err = devicekey.Generate(); err != nil {
			return nil, err
		}
	}
	defer wipe(key)
	v, err := vault.ReopenWithDeviceRecovery(path, keystore.RecoveryKEK(normalized), key)
	if err != nil {
		var verr *vault.Error
		if errors.As(err, &verr) && verr.Code == "vault_bad_credentials" {
			return nil, ErrRecoveryKeyWrong
		}
		return nil, err
	}
	if device {
		if err := devicekey.Save(filepath.Dir(path), key); err != nil {
			return nil, &vault.Error{
				Code:    "DEVICE_KEY_NOT_SAVED",
				Message: "The vault opened, but this device could not save its new device key. Recover again with the recovery key.",
			}
		}
	}
	setKeyVault(v)
	return v, nil
}

// VaultReopenWithRecoveryKey opens the vault with the recovery key and seals it
// under newVaultKeyB64, or under a new device key when that is empty.
// Input: {"vaultPath"?, "recoveryKey", "newVaultKeyB64"?}. Output: {"opened": true}.
func VaultReopenWithRecoveryKey(inputJSON string) string {
	var in struct {
		VaultPath      string `json:"vaultPath"`
		RecoveryKey    string `json:"recoveryKey"`
		NewVaultKeyB64 string `json:"newVaultKeyB64"`
	}
	if err := keyInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "invalid JSON", "INVALID_INPUT")
	}
	key, err := optionalDeviceKey(in.NewVaultKeyB64)
	if err != nil {
		return keyFail(err)
	}
	defer wipe(key)
	if _, err := ReopenVaultWithRecoveryKey(vaultPathOr(in.VaultPath), in.RecoveryKey, key); err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"opened": true}, "", "")
}

// ConvertPasswordVault opens a vault made by the password app with its password
// once, adds a recovery key to every backup and makes the vault password-free.
// A nil key makes a new device key, which is stored before the vault changes.
// It returns the recovery key, which is shown once.
func ConvertPasswordVault(path, password string, key []byte) (string, *vault.Vault, error) {
	v, err := vault.Open(path)
	if err != nil {
		return "", nil, err
	}
	if err := v.Unlock(password); err != nil {
		return "", nil, err
	}
	if key == nil {
		if key, err = devicekey.Generate(); err != nil {
			return "", nil, err
		}
		defer wipe(key)
		if err := devicekey.Save(filepath.Dir(path), key); err != nil {
			return "", nil, err
		}
	}
	display, normalized, err := keystore.NewRecoveryKey()
	if err != nil {
		return "", nil, err
	}
	defer wipe(normalized)
	if err := commitRecoveryKey(v, normalized, key); err != nil {
		return "", nil, err
	}
	setKeyVault(v)
	return display, v, nil
}

// VaultConvertPasswordVault is ConvertPasswordVault for the export. Input:
// {"vaultPath"?, "accountPassword", "newVaultKeyB64"?}. Output: {"recoveryKey"}.
func VaultConvertPasswordVault(inputJSON string) string {
	var in struct {
		VaultPath       string `json:"vaultPath"`
		AccountPassword string `json:"accountPassword"`
		NewVaultKeyB64  string `json:"newVaultKeyB64"`
	}
	if err := keyInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "invalid JSON", "INVALID_INPUT")
	}
	key, err := optionalDeviceKey(in.NewVaultKeyB64)
	if err != nil {
		return keyFail(err)
	}
	defer wipe(key)
	display, _, err := ConvertPasswordVault(vaultPathOr(in.VaultPath), in.AccountPassword, key)
	if err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"recoveryKey": display}, "", "")
}

// VaultRenewRecoveryKey replaces the recovery key. The old key stops opening
// this vault. Old keys that could not be removed from a backup stay pending and
// are removed on a later open. Output: {"recoveryKey", "recoveryKeyUnconfirmed": true,
// "pendingRemovals"}.
func VaultRenewRecoveryKey(inputJSON string) string {
	v := currentKeyVault()
	if v == nil || !v.Unlocked() {
		return keyFail(keystore.ErrNoVault)
	}
	// Signed in, the account's recovery key replaces the local one, which is
	// removed from the backups; a renewed local key would be added back.
	if st, err := accountService().Status(); err == nil && st.SignedIn {
		return encodeResponse(false, nil, "Your account's recovery key replaces this one. Renew it in your account settings.", "ACCOUNT_RECOVERY_KEY")
	}
	key := v.KeyCopy()
	defer wipe(key)
	display, normalized, err := keystore.NewRecoveryKey()
	if err != nil {
		return keyFail(err)
	}
	defer wipe(normalized)
	if err := commitRecoveryKey(v, normalized, key); err != nil {
		return keyFail(err)
	}
	pending, _ := finishRecoveryRemovals(v)
	return encodeResponse(true, map[string]any{
		"recoveryKey":            display,
		"recoveryKeyUnconfirmed": true,
		"pendingRemovals":        pending,
	}, "", "")
}

// VaultStatus reports non-secret vault state for the app. Recovery and pending
// fields are null while the vault is not open, because they are inside it.
// Input: {"vaultPath"?}. Output: {"exists", "kind", "open", "deviceKeyPresent",
// "recoveryKeyUnconfirmed", "pendingRemovals"}. kind is "passwordless",
// "password" or "unreadable" ("" when no vault exists).
func VaultStatus(inputJSON string) string {
	var in struct {
		VaultPath string `json:"vaultPath"`
	}
	if err := keyInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "invalid JSON", "INVALID_INPUT")
	}
	path := vaultPathOr(in.VaultPath)
	out := map[string]any{
		"exists":                 false,
		"kind":                   "",
		"open":                   false,
		"deviceKeyPresent":       false,
		"recoveryKeyUnconfirmed": nil,
		"pendingRemovals":        nil,
	}
	if _, err := os.Stat(path); err == nil {
		out["exists"] = true
		out["kind"] = "unreadable"
		if rec, err := vault.Load(path); err == nil {
			out["kind"] = "password"
			if rec.Passwordless {
				out["kind"] = "passwordless"
			}
		}
	}
	if key, err := devicekey.Read(filepath.Dir(path)); err == nil {
		wipe(key)
		out["deviceKeyPresent"] = true
	}
	if v := currentKeyVault(); v != nil && v.Unlocked() && filepath.Clean(v.Path) == filepath.Clean(path) {
		s := keyStore()
		out["open"] = true
		out["recoveryKeyUnconfirmed"] = s.RecoveryPending()
		out["pendingRemovals"] = len(s.PendingRemovals())
	}
	return encodeResponse(true, out, "", "")
}

// FinishRecoveryKeyRemovals removes the old recovery keys still pending on v
// and returns how many remain. The command line calls it after it opens a vault.
func FinishRecoveryKeyRemovals(v *vault.Vault) (int, error) {
	return finishRecoveryRemovals(v)
}

// VaultFinishRecoveryKeyRemovals removes the old recovery keys still pending
// on backups that could not be reached before. Output: {"pendingRemovals"}.
func VaultFinishRecoveryKeyRemovals(inputJSON string) string {
	v := currentKeyVault()
	if v == nil || !v.Unlocked() {
		return keyFail(keystore.ErrNoVault)
	}
	pending, err := finishRecoveryRemovals(v)
	if err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"pendingRemovals": pending}, "", "")
}

// KeyStoreConnectBackup stores the access key of a backup made outside this
// key store. The password is taken once; it is never returned.
// Input: {"backupId", "password"}. Output: {"stored": true}.
func KeyStoreConnectBackup(inputJSON string) string {
	var in struct {
		BackupID string `json:"backupId"`
		Password string `json:"password"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.BackupID == "" {
		return encodeResponse(false, nil, "backupId and password are required", "INVALID_INPUT")
	}
	if err := keyStore().PutPassword(in.BackupID, in.Password); err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"stored": true}, "", "")
}

// checkLoginRight refuses a change to a workspace's storage login when this
// account's role may not manage that workspace's storage. A login that is not
// stored is left to the change itself to report.
func checkLoginRight(token string) error {
	space, err := keyStore().LoginSpace(token)
	if errors.Is(err, keystore.ErrNoLogin) {
		return nil
	}
	if err != nil || space == "" {
		return err
	}
	return accountService().CheckWorkspaceStorage(space)
}

// KeyStoreRegisterLogin registers a connection's storage login once: the
// remote is registered and its config kept in the key store under the
// connection token. A workspaceId keeps the login in that workspace's bundle,
// for every member's device; the role must allow managing the storage.
// secretsHidden says that the passwords are in rclone's hidden form, as in an
// rclone config. A login for another server or person under the same name gives
// LOGIN_EXISTS unless reconnect is set.
// Input: {"remoteName", "config", "workspaceId"?, "secretsHidden"?, "reconnect"?}.
// Output: {"token"}.
func KeyStoreRegisterLogin(inputJSON string) string {
	var in struct {
		registerRemoteInput
		WorkspaceID   string `json:"workspaceId"`
		SecretsHidden bool   `json:"secretsHidden"`
		Reconnect     bool   `json:"reconnect"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.RemoteName == "" {
		return encodeResponse(false, nil, "remoteName is required", "INVALID_INPUT")
	}
	if in.WorkspaceID != "" {
		if err := accountService().CheckWorkspaceStorage(in.WorkspaceID); err != nil {
			return keyFail(err)
		}
	}
	token, err := StoreLogin(nil, in.RemoteName, in.Config, in.WorkspaceID, in.SecretsHidden, in.Reconnect)
	if err != nil {
		return accessFail(err)
	}
	return encodeResponse(true, map[string]any{"token": token}, "", "")
}

// RcloneRegisterRemoteByLogin registers a remote from the login the key store
// holds, so the app never sends the secrets again. A workspaceId asks for a
// login kept in that workspace; another space's login gives LOGIN_OTHER_SPACE.
// Input: {"remoteName", "workspaceId"?}.
func RcloneRegisterRemoteByLogin(inputJSON string) string {
	var in struct {
		RemoteName  string `json:"remoteName"`
		WorkspaceID string `json:"workspaceId"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.RemoteName == "" {
		return encodeResponse(false, nil, "remoteName is required", "INVALID_INPUT")
	}
	if in.WorkspaceID != "" {
		space, err := keyStore().LoginSpace(locations.ConnectionToken(in.RemoteName))
		if err != nil {
			return keyFail(err)
		}
		if space != in.WorkspaceID {
			return keyFail(keystore.ErrLoginOtherSpace)
		}
	}
	// The app calls this with the name it uses for the connection, which can
	// differ from the name saved with the login.
	if _, err := StoredLoginRemote(nil, in.RemoteName, locations.ConnectionToken(in.RemoteName), false); err != nil {
		return accessFail(err)
	}
	return encodeResponse(true, map[string]string{"remote": in.RemoteName}, "", "")
}

// envelopeOK reports whether an engine envelope says success.
func envelopeOK(resp string) bool {
	var env struct {
		Success bool `json:"success"`
	}
	return json.Unmarshal([]byte(resp), &env) == nil && env.Success
}

// KeyStoreConnectWithRecoveryKey connects an existing backup with the recovery
// key. The derived password is stored only after the backup opens with it.
// Input: {"backupId", "recoveryKey", "remote"?, "path"}. Output: {"stored": true}.
func KeyStoreConnectWithRecoveryKey(inputJSON string) string {
	var in struct {
		BackupID    string `json:"backupId"`
		RecoveryKey string `json:"recoveryKey"`
		Remote      string `json:"remote"`
		Path        string `json:"path"`
	}
	if err := keyInput(inputJSON, &in); err != nil || in.BackupID == "" || in.Path == "" {
		return encodeResponse(false, nil, "backupId and path are required", "INVALID_INPUT")
	}
	normalized, err := keystore.ParseRecoveryKey(in.RecoveryKey)
	if err != nil {
		return encodeResponse(false, nil, "Recovery key is not valid.", "recovery_key_invalid")
	}
	defer wipe(normalized)
	pw := keystore.RecoveryBackupPassword(normalized)
	req, _ := json.Marshal(map[string]string{"remote": in.Remote, "path": in.Path, "password": pw})
	if !envelopeOK(ResticCheckAdvanced(string(req))) {
		return encodeResponse(false, nil, "That recovery key does not open this backup.", "recovery_key_wrong")
	}
	if err := keyStore().PutPassword(in.BackupID, pw); err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, map[string]any{"stored": true}, "", "")
}
