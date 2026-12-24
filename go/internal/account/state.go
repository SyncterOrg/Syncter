package account

import (
	"bytes"
	"encoding/json"
	"runtime"
	"slices"
	"strings"
	"unicode/utf8"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// settingKey is the vault setting that holds the local account state.
const settingKey = "account"

// state is the local account setting. Device keys and the bundle key are
// base64 in JSON; the whole setting is encrypted by the vault.
type state struct {
	ServerURL     string `json:"serverUrl"`
	UserID        string `json:"userId"`
	Email         string `json:"email"`
	EmailVerified bool   `json:"emailVerified"`
	DeviceID      string `json:"deviceId"`
	deviceKeys
	RefreshToken          string `json:"refreshToken"`
	RefreshTokenExpiresAt int64  `json:"refreshTokenExpiresAt"`
	BundleKey             []byte `json:"bundleKey,omitempty"`
	PendingPasswordKey    []byte `json:"pendingPasswordKey,omitempty"`
	PendingKDF            *KDF   `json:"pendingKDF,omitempty"`
	// RecoveryUnconfirmed is set from the moment a recovery key is made until
	// the person confirms they saved it. It survives a crash in between.
	RecoveryUnconfirmed bool `json:"recoveryUnconfirmed,omitempty"`
	// ForgottenWorkspaces are workspaces whose team key must leave the bundle
	// when it next opens here (the bundle was closed when the removal arrived).
	ForgottenWorkspaces []string `json:"forgottenWorkspaces,omitempty"`
	// WorkspaceCache holds the last workspace bundle read per workspace.
	WorkspaceCache map[string]cachedWorkspace `json:"workspaceCache,omitempty"`
	// HandoverWait is set when this device signed in and no copy opens the keys
	// yet (a reset removed the password copy). Another device sends the keys.
	HandoverWait *handoverWait `json:"handoverWait,omitempty"`
	// DeviceNames maps this account's device IDs to names, as the server last
	// listed them. Backup listings show them offline.
	DeviceNames map[string]string `json:"deviceNames,omitempty"`
	// AuditQueue holds audit entries whose post failed. They wait here, oldest
	// first, until a team pass posts them. The vault encrypts the setting.
	AuditQueue []queuedAudit `json:"auditQueue,omitempty"`
	// NoPassword is true for an account that has no password copy: one made by
	// a browser sign-in (Google, Apple, Microsoft, GitHub or company). Its keys
	// open by another device, the recovery key or start over.
	NoPassword bool `json:"noPassword,omitempty"`
	// AccessKeyCleanup lists backups whose access key was replaced but whose old
	// password keys were not all removed yet. The next pass removes them.
	AccessKeyCleanup []string `json:"accessKeyCleanup,omitempty"`

	// ApprovedDevices holds the devices approved here that still wait for their copy of
	// the bundle key, by approval.
	ApprovedDevices map[string]approvedDevice `json:"approvedDevices,omitempty"`

	// EmptiedBackups lists backups whose files this device deleted for an account
	// deletion.
	EmptiedBackups []string `json:"emptiedBackups,omitempty"`

	// PendingSignOutAt is a sign-out time this device could not write into the
	// account bundle, because the keys were closed. The next pass writes it.
	PendingSignOutAt int64 `json:"pendingSignOutAt,omitempty"`

	// FormerDeviceIDs are the IDs this device had before it signed in again on top of
	// its own account, until its backup settings name the new one (claimSettingsLocked).
	FormerDeviceIDs []string `json:"formerDeviceIds,omitempty"`

	// stored holds the fields as this process last read or wrote them. It is nil
	// for a new sign-in. saveState writes only what changed since.
	stored stateFields
}

// takeTokens makes the tokens another process stored the tokens of st.
func (st *state) takeTokens(cur *state) {
	st.RefreshToken = cur.RefreshToken
	st.RefreshTokenExpiresAt = cur.RefreshTokenExpiresAt
	if st.stored != nil {
		for _, name := range []string{"refreshToken", "refreshTokenExpiresAt"} {
			st.stored[name] = cur.stored[name]
		}
	}
}

// unfinished reports whether a sign-up stopped before the email was confirmed. No
// keys exist then, so nothing is lost when this state goes.
func (st *state) unfinished() bool {
	return !st.EmailVerified && len(st.BundleKey) == 0
}

// sameAddress reports whether st is the account of email on the server at root.
func (st *state) sameAddress(root, email string) bool {
	return st.ServerURL == root && strings.EqualFold(st.Email, email)
}

// stateFields is the account setting with each field in its JSON form.
type stateFields map[string]json.RawMessage

func (st *state) fields() (stateFields, error) {
	raw, err := json.Marshal(st)
	if err != nil {
		return nil, err
	}
	var out stateFields
	return out, json.Unmarshal(raw, &out)
}

// handoverWait is the wait for keys from another device. The password copy is
// made from PasswordKey once the keys arrive, so the person types no password
// again.
type handoverWait struct {
	PasswordKey []byte `json:"passwordKey"`
	KDF         KDF    `json:"kdf"`
	// ID and ExpiresAt come from the handover object of GET /accounts/keys.
	ID        string `json:"id,omitempty"`
	ExpiresAt int64  `json:"expiresAt,omitempty"`
}

// session is the server's session object.
type session struct {
	AccessToken           string `json:"accessToken"`
	AccessTokenExpiresAt  int64  `json:"accessTokenExpiresAt"`
	RefreshToken          string `json:"refreshToken"`
	RefreshTokenExpiresAt int64  `json:"refreshTokenExpiresAt"`
	UserID                string `json:"userId"`
	Email                 string `json:"email"`
	EmailVerified         bool   `json:"emailVerified"`
	Device                struct {
		ID string `json:"id"`
	} `json:"device"`
}

// deviceReg is the device registration sent on sign-up, sign-in and MFA.
type deviceReg struct {
	Name              string `json:"name"`
	Platform          string `json:"platform"`
	SigningPublicKey  []byte `json:"signingPublicKey"`
	WrappingPublicKey []byte `json:"wrappingPublicKey"`
}

func (k deviceKeys) registration(name, platform string) deviceReg {
	return deviceReg{
		Name:              name,
		Platform:          platform,
		SigningPublicKey:  k.SigningPublicKey,
		WrappingPublicKey: k.WrappingPublicKey,
	}
}

// copyObject is the server's Copy object. KDF is set for password copies only.
type copyObject struct {
	Kind       string `json:"kind"`
	Subject    string `json:"subject"`
	WrappedKey string `json:"wrappedKey"`
	Salt       string `json:"salt"`
	KDF        *KDF   `json:"kdf"`
}

// bundleResp is GET /accounts/keys. Handover is set while this device waits for
// its keys from another device; ExpiresAt is Unix seconds.
type bundleResp struct {
	Bundle struct {
		Generation int    `json:"generation"`
		Ciphertext string `json:"ciphertext"`
	} `json:"bundle"`
	DeviceCopy *copyObject     `json:"deviceCopy"`
	Handover   *handoverExpiry `json:"handover"`
}

// handoverExpiry is the server's view of this device's pending handover.
type handoverExpiry struct {
	ID        string `json:"id"`
	ExpiresAt int64  `json:"expiresAt"`
}

// newState builds the local state for a new session on this device.
func newState(serverURL string, sess session, keys deviceKeys) *state {
	return &state{
		ServerURL:             serverURL,
		UserID:                sess.UserID,
		Email:                 sess.Email,
		EmailVerified:         sess.EmailVerified,
		DeviceID:              sess.Device.ID,
		deviceKeys:            keys,
		RefreshToken:          sess.RefreshToken,
		RefreshTokenExpiresAt: sess.RefreshTokenExpiresAt,
	}
}

// loadState reads the account setting. It returns nil when no account is set
// up on this device.
func (s *Service) loadState() (*state, error) {
	v, err := s.openedVault()
	if err != nil {
		return nil, err
	}
	if err := v.Refresh(); err != nil {
		return nil, err
	}
	raw, _ := v.Setting(settingKey)
	return decodeState(raw)
}

// decodeState reads the account setting's value. It returns nil when there is none.
func decodeState(raw any) (*state, error) {
	if raw == nil {
		return nil, nil
	}
	encoded, err := json.Marshal(raw)
	if err != nil {
		return nil, fail("account_state_invalid")
	}
	var st state
	if err := json.Unmarshal(encoded, &st); err != nil {
		return nil, fail("account_state_invalid")
	}
	if st.stored, err = st.fields(); err != nil {
		return nil, fail("account_state_invalid")
	}
	return &st, nil
}

// sharedLists are the state fields that two processes can add to and take from at the
// same time, so they are saved entry by entry.
var sharedLists = []string{"auditQueue", "accessKeyCleanup"}

// mergeList applies what changed between the lists before and mine to stored. It
// returns nil for an empty list.
func mergeList(before, mine, stored json.RawMessage) (json.RawMessage, error) {
	var lists [3][]json.RawMessage
	for i, raw := range []json.RawMessage{before, mine, stored} {
		if len(raw) == 0 {
			continue
		}
		if err := json.Unmarshal(raw, &lists[i]); err != nil {
			return nil, err
		}
	}
	has := func(list []json.RawMessage, entry json.RawMessage) bool {
		return slices.ContainsFunc(list, func(e json.RawMessage) bool { return bytes.Equal(e, entry) })
	}
	merged := slices.DeleteFunc(lists[2], func(e json.RawMessage) bool { return has(lists[0], e) && !has(lists[1], e) })
	for _, e := range lists[1] {
		if !has(lists[0], e) && !has(merged, e) {
			merged = append(merged, e)
		}
	}
	if len(merged) == 0 {
		return nil, nil
	}
	return json.Marshal(merged)
}

// saveState writes the account setting. Only the fields changed since st was read
// are written: another process that uses this vault (the command line tool, the
// scheduler) may have renewed the session meanwhile, and st takes over what it
// wrote. A state read before the device was signed out or wiped is refused, so it
// cannot bring the keys back.
func (s *Service) saveState(st *state) error {
	return s.saveStateWith(st, nil)
}

// saveStateWith is saveState with edit in the same write. edit may be nil.
func (s *Service) saveStateWith(st *state, edit func(d *vault.Data) error) error {
	v, err := s.openedVault()
	if err != nil {
		return err
	}
	mine, err := st.fields()
	if err != nil {
		return err
	}
	var saved *state
	err = v.EditData(func(d *vault.Data) error {
		next := mine
		if st.stored != nil {
			cur, err := decodeState(d.Settings[settingKey])
			if err != nil {
				return err
			}
			if cur == nil || !bytes.Equal(cur.stored["deviceId"], st.stored["deviceId"]) {
				return fail("not_signed_in")
			}
			next = cur.stored
			for _, name := range sharedLists {
				merged, err := mergeList(st.stored[name], mine[name], next[name])
				if err != nil {
					return err
				}
				if delete(mine, name); merged != nil {
					mine[name] = merged
				}
			}
			for name := range st.stored {
				if _, ok := mine[name]; !ok {
					delete(next, name)
				}
			}
			for name, value := range mine {
				if !bytes.Equal(value, st.stored[name]) {
					next[name] = value
				}
			}
		}
		raw, err := json.Marshal(next)
		if err != nil {
			return err
		}
		if saved, err = decodeState(json.RawMessage(raw)); err != nil {
			return err
		}
		d.Settings[settingKey] = json.RawMessage(raw)
		if edit != nil {
			return edit(d)
		}
		return nil
	})
	if err != nil {
		return err
	}
	*st = *saved
	return nil
}

// requireAccount returns the local state of a device with an account. The session may
// be over: the keys on this device still answer then.
func (s *Service) requireAccount() (*state, error) {
	st, err := s.loadState()
	if err != nil {
		return nil, err
	}
	if st == nil {
		return nil, fail("not_signed_in")
	}
	return st, nil
}

// requireSession returns the local state of a signed-in device.
func (s *Service) requireSession() (*state, error) {
	st, err := s.requireAccount()
	if err != nil {
		return nil, err
	}
	if st.RefreshToken == "" {
		return nil, fail("session_ended")
	}
	return st, nil
}

// normalizeEmail trims and lowercases the address and checks its shape. The
// server checks the rest.
func normalizeEmail(raw string) (string, error) {
	e := strings.ToLower(strings.TrimSpace(raw))
	if e == "" || len(e) > 254 || !strings.Contains(e, "@") {
		return "", fail("email_invalid")
	}
	return e, nil
}

// checkPassword applies the length rule to the trimmed password. The
// key itself is derived from the password as typed.
func checkPassword(password string) error {
	if utf8.RuneCountInString(strings.TrimSpace(password)) < 12 {
		return fail("password_too_short")
	}
	return nil
}

// checkDeviceName returns the trimmed name when it has 1 to 64 characters.
func checkDeviceName(raw string) (string, error) {
	n := strings.TrimSpace(raw)
	if l := utf8.RuneCountInString(n); l < 1 || l > 64 {
		return "", fail("device_name_invalid")
	}
	return n, nil
}

// defaultPlatform names this build's platform in the server's terms.
func defaultPlatform() string {
	switch runtime.GOOS {
	case "darwin":
		return "macos"
	case "windows", "linux", "android", "ios":
		return runtime.GOOS
	case "js":
		return "web"
	}
	return "linux"
}

// approvedDevice is a device whose approval the server accepted.
type approvedDevice struct {
	DeviceID          string `json:"deviceId"`
	WrappingPublicKey string `json:"wrappingPublicKey"`
}
