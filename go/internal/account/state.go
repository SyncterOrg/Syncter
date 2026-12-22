package account

import (
	"encoding/json"
	"runtime"
	"strings"
	"unicode/utf8"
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
	// PendingSignOutAt is a sign-out time this device could not write into the
	// account bundle, because the keys were closed. The next pass writes it.
	PendingSignOutAt int64 `json:"pendingSignOutAt,omitempty"`
	// PendingTeamSignOut holds, per workspace, a time of a member leaving or being
	// removed that this device could not write into the workspace bundle yet.
	PendingTeamSignOut map[string]int64 `json:"pendingTeamSignOut,omitempty"`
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
	raw, ok := v.Setting(settingKey)
	if !ok {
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
	return &st, nil
}

// saveState writes the account setting. A nil state deletes it.
func (s *Service) saveState(st *state) error {
	v, err := s.openedVault()
	if err != nil {
		return err
	}
	if st == nil {
		return v.SetSetting(settingKey, nil)
	}
	raw, err := json.Marshal(st)
	if err != nil {
		return err
	}
	return v.SetSetting(settingKey, json.RawMessage(raw))
}

// requireSession returns the local state of a signed-in device.
func (s *Service) requireSession() (*state, error) {
	st, err := s.loadState()
	if err != nil {
		return nil, err
	}
	if st == nil || st.RefreshToken == "" {
		return nil, fail("not_signed_in")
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

// checkPassword applies the vault's length rule to the trimmed password. The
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
