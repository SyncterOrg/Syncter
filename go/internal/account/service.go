package account

import (
	"bytes"
	"crypto/ed25519"
	"net/http"
	"net/url"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// Service runs the account flows. It keeps keys only in the vault setting
// and in memory while the bundle is open.
type Service struct {
	mu    sync.Mutex
	vault settingStore
	http  *http.Client

	// retryEvery and retryFor bound refresh retries. Tests shorten them.
	retryEvery time.Duration
	retryFor   time.Duration
	// lookupHost resolves a host name for the plain-http address rule. Tests
	// replace it.
	lookupHost func(host string) ([]string, error)

	access    string
	accessExp int64
	// lastFailedContact is when the server last could not be reached, zero after an
	// answer. copyAnswers is set while a call runs that has an answer on this device
	// (see answerFromCopy).
	lastFailedContact time.Time
	copyAnswers       bool

	bundle  *openBundle
	pending *pendingSignIn
	// passing is set while an account pass runs; a second pass returns at once.
	passing atomic.Bool
	// rotateMu serialises access key passes in this process (access_keys.go).
	rotateMu sync.Mutex
	// browser is the browser sign-in in progress, if any (browser.go).
	browser *browserSignIn
	// storage opens a backup's repository for a pass (access_keys.go). Nil means
	// a pass replaces no access keys.
	storage BackupStorage
	// onWiped runs after the server ordered this device to forget its keys.
	onWiped func()
	// passkey is the passkey ceremony in progress, if any (passkey.go).
	passkey *pendingPasskey
}

// openBundle is the bundle this process has decrypted.
type openBundle struct {
	key        []byte
	generation int
	bundle     Bundle
}

// pendingSignIn is an MFA sign-in waiting for its code.
type pendingSignIn struct {
	root, email, name, platform, challenge string
	deviceID                               string
	// tapID is the request of a "Tap on another device" step, once one is made.
	tapID   string
	keys    deviceKeys
	copyKey []byte
	kdf     KDF
	// browser is set for a browser sign-in: it has no password copy key.
	browser bool
}

// settingStore is where the account keeps its local state: the device vault,
// or memory in the web build (NewMemoryService).
type settingStore interface {
	Unlocked() bool
	Refresh() error
	Setting(key string) (any, bool)
	SetSetting(key string, value any) error
	// EditData changes the stored values as they are now, in one write.
	EditData(edit func(d *vault.Data) error) error
}

// NewService makes a service on v. v may be nil until SetVault.
func NewService(v *vault.Vault) *Service {
	s := &Service{
		http:       &http.Client{Timeout: clientTimeout},
		retryEvery: 2 * time.Second,
		retryFor:   25 * time.Second,
		lookupHost: systemLookup,
	}
	if v != nil {
		s.vault = v
	}
	return s
}

// SetVault replaces the vault. Keys in memory are dropped.
func (s *Service) SetVault(v *vault.Vault) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.clearMemory()
	s.vault = nil
	if v != nil {
		s.vault = v
	}
}

// vaultOrNil returns the device vault when the service has one, else nil.
func (s *Service) vaultOrNil() *vault.Vault {
	v, _ := s.vault.(*vault.Vault)
	return v
}

// openedVault returns the local store when it is unlocked.
func (s *Service) openedVault() (settingStore, error) {
	if s.vault == nil || !s.vault.Unlocked() {
		return nil, fail("vault_not_open")
	}
	return s.vault, nil
}

// closeBundle drops the open bundle and its key from memory.
func (s *Service) closeBundle() {
	if s.bundle != nil {
		zero(s.bundle.key)
		s.bundle = nil
	}
}

// clearMemory drops every decrypted value this service holds.
func (s *Service) clearMemory() {
	s.closeBundle()
	if s.pending != nil {
		zero(s.pending.copyKey)
		s.pending.keys.wipe()
		s.pending = nil
	}
	s.access = ""
	s.accessExp = 0
	s.clearPasskeyLocked()
	s.dropBrowserLocked()
}

// clearLocal drops memory and the account setting on this device.
func (s *Service) clearLocal() error {
	s.clearMemory()
	if s.vault == nil || !s.vault.Unlocked() {
		return nil
	}
	// The bundle copy is sealed under the bundle key, which goes with the state.
	return s.vault.EditData(func(d *vault.Data) error {
		delete(d.Settings, settingKey)
		delete(d.Settings, settingBundleCopy)
		return nil
	})
}

// api returns the client for a server root address.
func (s *Service) api(root string) *api {
	return &api{base: root, http: s.http}
}

// wiped reports whether a failure means the device must forget its keys. Only the
// server's order to do so counts.
func wiped(err error) bool { return codeOf(err) == "device_wipe_required" }

// sessionOver reports whether a failure means that this device must sign in again.
// Its keys stay: the person signs in on top of them.
func sessionOver(err error) bool {
	switch codeOf(err) {
	case "session_ended", "refresh_token_expired", "refresh_token_invalid":
		return true
	}
	return false
}

// endSession forgets the tokens of st after the server ended its session. The keys,
// the bundle copy and everything not sent yet stay on this device. Nothing changes
// when another process renewed the session meanwhile.
func (s *Service) endSession(st *state) {
	s.access, s.accessExp = "", 0
	cur, err := s.loadState()
	if err != nil || cur == nil || cur.RefreshToken != st.RefreshToken {
		return
	}
	st.RefreshToken = ""
	st.RefreshTokenExpiresAt = 0
	_ = s.saveState(st)
}

// obey does what a failed answer of the server asks of this device: a wipe drops the
// keys, the end of the session only the tokens. It returns err.
func (s *Service) obey(st *state, err error) error {
	switch {
	case wiped(err):
		_ = s.clearLocal()
		if s.onWiped != nil {
			go s.onWiped() // s.mu is held here
		}
	case sessionOver(err):
		s.endSession(st)
	}
	return err
}

// sessionLockWait is how long a renewal waits for another process that renews the
// session of the same vault. After that it goes on: the server takes a replaced
// token again for a short time.
const sessionLockWait = 10 * time.Second

// refresh renews this device's session. Another process that uses this vault renews
// the same one, so only one of them does it at a time, with the token the other has
// just saved. A renewal whose reply was lost is tried again inside the minute in which
// the server still takes the replaced token. Without a connection nothing was sent, so nothing is waited for.
func (s *Service) refresh(st *state) error {
	if v := s.vaultOrNil(); v != nil {
		defer vault.LockBeside(v.Path, "session", sessionLockWait)()
	}
	deadline := time.Now().Add(s.retryFor)
	replyLost := false
	for {
		sent, err := s.refreshOnce(st)
		if err == nil {
			return nil
		}
		replyLost = replyLost || sent
		if !replyLost || !transient(err) || !time.Now().Before(deadline) {
			return s.obey(st, err)
		}
		time.Sleep(s.retryEvery)
	}
}

// refreshOnce asks for a new session once. sent reports whether the request that
// replaces the token went out.
func (s *Service) refreshOnce(st *state) (sent bool, err error) {
	cur, err := s.loadState()
	if err != nil {
		return false, err
	}
	switch {
	case cur == nil || cur.DeviceID != st.DeviceID:
		return false, fail("not_signed_in")
	case cur.RefreshToken == "":
		return false, fail("session_ended")
	}
	st.takeTokens(cur)
	var ch struct {
		Challenge string `json:"challenge"`
	}
	if err := s.api(st.ServerURL).do("POST", "/accounts/session/challenge", "",
		map[string]string{"deviceId": st.DeviceID}, &ch); err != nil {
		return false, err
	}
	var out session
	err = s.api(st.ServerURL).do("POST", "/accounts/session/refresh", "", map[string]string{
		"deviceId":     st.DeviceID,
		"refreshToken": st.RefreshToken,
		"challenge":    ch.Challenge,
		"signature":    refreshSignature(ed25519.PrivateKey(st.SigningPrivateKey), st.DeviceID, ch.Challenge),
	}, &out)
	if err != nil {
		return true, err
	}
	st.RefreshToken = out.RefreshToken
	st.RefreshTokenExpiresAt = out.RefreshTokenExpiresAt
	if err := s.saveState(st); err != nil {
		return true, err
	}
	s.access = out.AccessToken
	s.accessExp = out.AccessTokenExpiresAt
	return true, nil
}

// accessToken returns a token valid for at least 60 more seconds.
func (s *Service) accessToken(st *state) (string, error) {
	if s.access != "" && s.accessExp-time.Now().Unix() > 60 {
		return s.access, nil
	}
	if err := s.refresh(st); err != nil {
		return "", err
	}
	return s.access, nil
}

// contactMemory is how long a call that has an answer on this device goes without
// the server after the server could not be reached.
const contactMemory = 45 * time.Second

// answerFromCopy marks the calls until the returned function runs as having an
// answer on this device when have is true. They do not wait for a server that could
// not be reached a moment ago. Every other call still tries.
func (s *Service) answerFromCopy(have bool) (done func()) {
	s.copyAnswers = have
	return func() { s.copyAnswers = false }
}

// authedWith calls a device-bound endpoint.
func (s *Service) authedWith(st *state, method, path string, in, out any) error {
	if st.RefreshToken == "" {
		return fail("session_ended")
	}
	if s.copyAnswers && time.Since(s.lastFailedContact) < contactMemory {
		return fail("network_error")
	}
	tok, err := s.accessToken(st)
	if err == nil {
		err = s.obey(st, s.api(st.ServerURL).do(method, path, tok, in, out))
	}
	if unreachable(err) {
		s.lastFailedContact = time.Now()
	} else {
		s.lastFailedContact = time.Time{}
	}
	return err
}

// authed is authedWith for the stored session.
func (s *Service) authed(method, path string, in, out any) error {
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	return s.authedWith(st, method, path, in, out)
}

// readyForSignIn checks that a person may sign in on this device. An unfinished
// sign-up is dropped first: another address, or the same one again, starts over. A
// device whose session is over keeps its account; its state is returned, and only the
// same account may sign in on top of it (startSession).
func (s *Service) readyForSignIn() (*state, error) {
	st, err := s.loadState()
	if err != nil || st == nil {
		return nil, err
	}
	if st.unfinished() {
		// The server lets only the first device of an unconfirmed account sign in, so
		// this one goes there too.
		if err := s.authedWith(st, "POST", "/accounts/session/sign-out", nil, nil); unreachable(err) {
			return nil, err
		}
		return nil, s.clearLocal()
	}
	if st.RefreshToken != "" {
		return nil, fail("already_signed_in")
	}
	return st, nil
}

// startSession stores the session of a finished sign-in and returns the state to go
// on with. When this device's own session is over, the new one goes on top of it: the
// keys, the bundle copy and everything not sent yet stay. Another account is refused,
// because its sign-in would replace them; the session just made for it is ended. The
// server makes the account ids, so the same address with another id is this account, made
// again on a server that lost its data. browser marks a sign-in without a password, and
// signUp has the pending password of a new account.
func (s *Service) startSession(root string, sess session, keys deviceKeys, browser bool, signUp *handoverWait) (*state, error) {
	old, err := s.loadState()
	if err != nil {
		return nil, err
	}
	st := newState(root, sess, keys)
	// Until the keys open, the account of a browser sign-in is taken as having no
	// password. The keys' check replaces it.
	st.NoPassword = browser
	formerID := ""
	var offer func(d *vault.Data) error
	if old != nil {
		madeAgain := old.UserID != sess.UserID
		if madeAgain && !old.sameAddress(root, sess.Email) || old.ServerURL != root {
			_ = s.api(root).do("POST", "/accounts/session/sign-out", sess.AccessToken, nil, nil)
			return nil, fail("different_account")
		}
		offer = func(d *vault.Data) error { return offerCopy(d, madeAgain) }
		next := *old
		next.UserID = st.UserID
		next.Email, next.EmailVerified, next.NoPassword = st.Email, st.EmailVerified, st.NoPassword
		next.DeviceID, next.deviceKeys = st.DeviceID, st.deviceKeys
		next.RefreshToken, next.RefreshTokenExpiresAt = st.RefreshToken, st.RefreshTokenExpiresAt
		if old.DeviceID != st.DeviceID {
			formerID = old.DeviceID
			next.FormerDeviceIDs = append(slices.Clone(old.FormerDeviceIDs), formerID)
		}
		st = &next
	}
	if signUp != nil {
		st.PendingPasswordKey, st.PendingKDF = signUp.PasswordKey, &signUp.KDF
	}
	if err := s.saveStateWith(st, offer); err != nil {
		return nil, err
	}
	s.access = sess.AccessToken
	s.accessExp = sess.AccessTokenExpiresAt
	if formerID != "" {
		// Nothing uses the earlier entry any more. Left alone it would stay in the
		// device list and count as a device.
		_ = s.authedWith(st, "POST", "/accounts/devices/"+escape(formerID)+"/sign-out", nil, nil)
	}
	return st, nil
}

// SignUpInput is the sign-up request. Password is used as typed for keys.
type SignUpInput struct {
	Email, Password, DeviceName, Platform, ServerURL string
}

// SignUpResult reports the new account. The email code is sent separately
// when EmailCodeSent is false.
type SignUpResult struct {
	EmailCodeSent bool   `json:"emailCodeSent"`
	Email         string `json:"email"`
	EmailVerified bool   `json:"emailVerified"`
	DeviceID      string `json:"deviceId"`
}

// SignUp creates the account on the server and keeps the password copy key
// pending until the email is confirmed.
func (s *Service) SignUp(in SignUpInput) (SignUpResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.openedVault(); err != nil {
		return SignUpResult{}, err
	}
	old, err := s.readyForSignIn()
	if err != nil {
		return SignUpResult{}, err
	}
	email, err := normalizeEmail(in.Email)
	if err != nil {
		return SignUpResult{}, err
	}
	if err := checkPassword(in.Password); err != nil {
		return SignUpResult{}, err
	}
	name, err := checkDeviceName(in.DeviceName)
	if err != nil {
		return SignUpResult{}, err
	}
	root, err := s.serverRoot(in.ServerURL)
	if err != nil {
		return SignUpResult{}, err
	}
	// Keys left from an ended session go only into the same account, made again on a
	// server that lost its data.
	if old != nil && !old.sameAddress(root, email) {
		return SignUpResult{}, fail("different_account")
	}
	platform := in.Platform
	if platform == "" {
		platform = defaultPlatform()
	}
	keys, err := newDeviceKeys()
	if err != nil {
		return SignUpResult{}, err
	}
	kdf, err := signUpKDF()
	if err != nil {
		keys.wipe()
		return SignUpResult{}, err
	}
	signIn, copyKey, err := derivePasswordKeys(in.Password, kdf)
	if err != nil {
		keys.wipe()
		return SignUpResult{}, err
	}
	defer zero(signIn)
	var resp struct {
		Session       session `json:"session"`
		EmailCodeSent bool    `json:"emailCodeSent"`
	}
	err = s.api(root).do("POST", "/accounts/signup", "", map[string]any{
		"email":     email,
		"signInKey": b64(signIn),
		"kdf":       kdf,
		"device":    keys.registration(name, platform),
	}, &resp)
	if err != nil {
		zero(copyKey)
		keys.wipe()
		return SignUpResult{}, err
	}
	st, err := s.startSession(root, resp.Session, keys, false, &handoverWait{PasswordKey: copyKey, KDF: kdf})
	if err != nil {
		zero(copyKey)
		return SignUpResult{}, err
	}
	return SignUpResult{EmailCodeSent: resp.EmailCodeSent, Email: st.Email, DeviceID: st.DeviceID}, nil
}

// ConfirmResult reports the confirm step. RecoveryKey is set only once, in
// the call that makes the recovery copy.
type ConfirmResult struct {
	EmailVerified bool   `json:"emailVerified"`
	SetupDone     bool   `json:"setupDone"`
	RecoveryKey   string `json:"recoveryKey,omitempty"`
}

// ConfirmEmail confirms the sign-up code and finishes account setup.
func (s *Service) ConfirmEmail(code string) (ConfirmResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return ConfirmResult{}, err
	}
	code = strings.TrimSpace(code)
	if code == "" {
		return ConfirmResult{}, fail("code_required")
	}
	if err := s.authedWith(st, "POST", "/accounts/email/confirm", map[string]string{"code": code}, nil); err != nil {
		return ConfirmResult{}, err
	}
	st.EmailVerified = true
	if err := s.saveState(st); err != nil {
		return ConfirmResult{}, err
	}
	recovery, done, err := s.finishSetup(st)
	if err != nil {
		return ConfirmResult{EmailVerified: true}, err
	}
	if done {
		// Keys made before the account existed move into its new bundle. A failed
		// move is retried at the next pass.
		_, _ = s.moveVaultKeysLocked(st)
	}
	return ConfirmResult{EmailVerified: true, SetupDone: done, RecoveryKey: recovery}, nil
}

// ResendResult reports a resent sign-up code.
type ResendResult struct {
	EmailCodeSent bool `json:"emailCodeSent"`
	ExpiresIn     int  `json:"expiresIn"`
}

// ResendCode asks the server to send the sign-up code again.
func (s *Service) ResendCode() (ResendResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var resp struct {
		ExpiresIn       int  `json:"expiresIn"`
		AlreadyVerified bool `json:"alreadyVerified"`
	}
	if err := s.authed("POST", "/accounts/email/code", nil, &resp); err != nil {
		return ResendResult{}, err
	}
	return ResendResult{EmailCodeSent: !resp.AlreadyVerified, ExpiresIn: resp.ExpiresIn}, nil
}

// SignInInput is the password sign-in request.
type SignInInput struct {
	Email, Password, DeviceName, Platform, ServerURL string
	// DeviceID is the device the browser kept from its last sign-in, if any.
	DeviceID string
}

// SignInResult is either a signed-in device (BundleOpen set) or an MFA step
// (Methods and ExpiresIn set).
type SignInResult struct {
	Status     string   `json:"status"`
	BundleOpen *bool    `json:"bundleOpen,omitempty"`
	Methods    []string `json:"methods,omitempty"`
	ExpiresIn  int      `json:"expiresIn,omitempty"`
	// BackupsMoved counts the backups whose keys moved from this device's vault
	// into the account at sign-in.
	BackupsMoved int `json:"backupsMoved,omitempty"`
	// RecoveryKey is set only in the call that makes the account's first keys: a
	// browser sign-in of a new account, or any sign-in where the account has none yet.
	// It is shown once.
	RecoveryKey string `json:"recoveryKey,omitempty"`
	// DeviceID is this sign-in's device. The app keeps it and sends it at the
	// next sign-in on this browser.
	DeviceID string `json:"deviceId,omitempty"`
}

type loginResp struct {
	Session        *session `json:"session"`
	MFARequired    bool     `json:"mfaRequired"`
	ChallengeToken string   `json:"challengeToken"`
	Methods        []string `json:"methods"`
	ExpiresIn      int      `json:"expiresIn"`
}

// SignIn signs this device in with the password.
func (s *Service) SignIn(in SignInInput) (SignInResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.openedVault(); err != nil {
		return SignInResult{}, err
	}
	if old, err := s.readyForSignIn(); err != nil {
		return SignInResult{}, err
	} else if old != nil && in.DeviceID == "" {
		in.DeviceID = old.DeviceID
	}
	email, err := normalizeEmail(in.Email)
	if err != nil {
		return SignInResult{}, err
	}
	if in.Password == "" {
		return SignInResult{}, fail("password_required")
	}
	root, err := s.serverRoot(in.ServerURL)
	if err != nil {
		return SignInResult{}, err
	}
	name, err := checkDeviceName(in.DeviceName)
	if err != nil {
		return SignInResult{}, err
	}
	platform := in.Platform
	if platform == "" {
		platform = defaultPlatform()
	}
	var pre struct {
		KDF KDF `json:"kdf"`
	}
	if err := s.api(root).do("POST", "/accounts/kdf", "", map[string]string{"email": email}, &pre); err != nil {
		return SignInResult{}, err
	}
	signIn, copyKey, err := derivePasswordKeys(in.Password, pre.KDF)
	if err != nil {
		return SignInResult{}, err
	}
	defer zero(signIn)
	keys, err := newDeviceKeys()
	if err != nil {
		zero(copyKey)
		return SignInResult{}, err
	}
	var resp loginResp
	err = s.api(root).do("POST", "/accounts/login", "", map[string]any{
		"email":     email,
		"signInKey": b64(signIn),
		"device":    keys.registration(name, platform),
		"deviceId":  in.DeviceID,
	}, &resp)
	if err != nil {
		zero(copyKey)
		keys.wipe()
		return SignInResult{}, err
	}
	if resp.MFARequired {
		if s.pending != nil {
			zero(s.pending.copyKey)
			s.pending.keys.wipe()
		}
		s.pending = &pendingSignIn{
			root: root, email: email, name: name, platform: platform, deviceID: in.DeviceID,
			challenge: resp.ChallengeToken, keys: keys, copyKey: copyKey, kdf: pre.KDF,
		}
		return SignInResult{Status: "mfa_required", Methods: resp.Methods, ExpiresIn: resp.ExpiresIn}, nil
	}
	if resp.Session == nil {
		zero(copyKey)
		keys.wipe()
		return SignInResult{}, fail("bad_response")
	}
	return s.finishSignIn(root, *resp.Session, keys, copyKey, pre.KDF)
}

// SignInMFA completes a pending MFA sign-in with a code.
func (s *Service) SignInMFA(code, method string) (SignInResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.openedVault(); err != nil {
		return SignInResult{}, err
	}
	if s.pending == nil {
		return SignInResult{}, fail("no_mfa_pending")
	}
	code = strings.TrimSpace(code)
	// The tap step needs no code: the approval on the other device is the proof.
	if code == "" && method != "device" {
		return SignInResult{}, fail("code_required")
	}
	p := s.pending
	req := map[string]any{
		"challengeToken": p.challenge,
		"code":           code,
		"device":         p.keys.registration(p.name, p.platform),
		"deviceId":       p.deviceID,
	}
	if method != "" {
		req["method"] = method
	}
	var resp loginResp
	err := s.api(p.root).do("POST", "/accounts/login/mfa", "", req, &resp)
	switch c := codeOf(err); {
	case err == nil:
	case c == "invalid_code" || transient(err):
		return SignInResult{}, err
	default:
		s.pending = nil
		zero(p.copyKey)
		p.keys.wipe()
		return SignInResult{}, err
	}
	s.pending = nil
	if resp.Session == nil {
		zero(p.copyKey)
		p.keys.wipe()
		return SignInResult{}, fail("bad_response")
	}
	if p.browser {
		return s.finishBrowserSignIn(p.root, *resp.Session, p.keys)
	}
	return s.finishSignIn(p.root, *resp.Session, p.keys, p.copyKey, p.kdf)
}

// finishSignIn stores the new session and opens the bundle with the password
// copy. It takes ownership of copyKey and keys.
func (s *Service) finishSignIn(root string, sess session, keys deviceKeys, copyKey []byte, kdf KDF) (SignInResult, error) {
	defer zero(copyKey)
	defer keys.wipe()
	st, err := s.startSession(root, sess, keys, false, nil)
	if err != nil {
		return SignInResult{}, err
	}
	open, recovery, err := s.openForNewDevice(st, copyKey, kdf)
	if wiped(err) || sessionOver(err) {
		return SignInResult{}, err
	}
	// The sign-in stands even when the keys did not open now, for example because the
	// connection dropped. The answer says so, and they open at the next unlock.
	open = open && err == nil
	res := SignInResult{Status: "signed_in", BundleOpen: &open, DeviceID: st.DeviceID, RecoveryKey: recovery}
	if open {
		// A failed move is retried at the next pass, so sign-in itself still succeeds.
		res.BackupsMoved, _ = s.moveVaultKeysLocked(st)
	}
	return res, nil
}

// openForNewDevice opens the bundle on a device without a device copy, using the key
// this device kept from before its session ended, or the password copy. With no copy
// it returns false and no error. When the bundle exists but no password copy does (a
// reset removed it), the password key waits in the account setting until another
// device sends the keys.
//
// When the server says that the account has no bundle, its first keys are made here,
// as at sign-up, and the new recovery key is returned. That is so when a sign-up
// stopped half-way, and after the first proof of an address. Two devices can do this at
// the same time. The server takes one bundle, and the other device opens that one.
func (s *Service) openForNewDevice(st *state, copyKey []byte, kdf KDF) (opened bool, recovery string, err error) {
	var resp bundleResp
	err = s.authedWith(st, "GET", "/accounts/keys", nil, &resp)
	raced := false
	if codeOf(err) == "bundle_not_found" {
		if copyKey == nil {
			return false, "", nil
		}
		st.PendingPasswordKey = append([]byte(nil), copyKey...)
		st.PendingKDF = &kdf
		if err := s.saveState(st); err != nil || !st.EmailVerified {
			return false, "", err
		}
		recovery, done, err := s.finishSetup(st)
		if codeOf(err) != "generation_conflict" {
			return done, recovery, err
		}
		raced = true
		st.PendingPasswordKey, st.PendingKDF = nil, nil
		if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
			return false, "", err
		}
	} else if err != nil {
		return false, "", err
	}
	if copyKey == nil {
		opened, err = s.openHereLocked(st, resp)
		return opened, "", err
	}
	cp, copyErr := s.getCopy(st, "password", "")
	for try := 0; raced && try < 5 && codeOf(copyErr) == "copy_not_found"; try++ {
		// The other device writes its password copy right after the bundle.
		time.Sleep(s.retryEvery / 4)
		cp, copyErr = s.getCopy(st, "password", "")
	}
	if wiped(copyErr) || sessionOver(copyErr) {
		return false, "", copyErr
	}
	// A key that waits here makes the password copy as soon as the keys are open. When
	// this device can open them itself, that is now, and a copy the server already has
	// is only written again.
	missing := codeOf(copyErr) == "copy_not_found"
	if missing || (copyErr != nil && st.BundleKey != nil) {
		st.HandoverWait = &handoverWait{PasswordKey: append([]byte(nil), copyKey...), KDF: kdf}
		if resp.Handover != nil {
			st.HandoverWait.ID = resp.Handover.ID
			st.HandoverWait.ExpiresAt = resp.Handover.ExpiresAt
		}
		if err := s.saveState(st); err != nil {
			return false, "", err
		}
	}
	if opened, err := s.openHereLocked(st, resp); opened || wiped(err) || sessionOver(err) {
		return opened, "", err
	}
	if missing {
		return false, "", nil
	}
	if copyErr != nil {
		return false, "", copyErr
	}
	key, err := openAEAD(copyKey, aadPasswordCopy, cp.WrappedKey)
	if err != nil {
		return false, "", fail("password_wrong")
	}
	return true, "", s.openedLocked(st, s.adoptBundle(st, key, resp, true))
}

// openHereLocked opens the bundle the server answered with using what this device has:
// the key it keeps, else its device copy. The key it keeps does not open a bundle that
// another device started over. opened is false when this device has neither.
func (s *Service) openHereLocked(st *state, resp bundleResp) (opened bool, err error) {
	if own, err := s.bundleKeyLocked(st); err == nil {
		switch _, err := decodeBundle(own, resp.Bundle.Ciphertext); codeOf(err) {
		case "":
			key := append([]byte(nil), own...)
			return true, s.openedLocked(st, s.adoptBundle(st, key, resp, resp.DeviceCopy == nil))
		case "bundle_tampered":
			// Copies made with this key would open nothing, and neither would the recovery
			// key that was made with it.
			s.closeBundle()
			if st.RecoveryUnconfirmed {
				st.RecoveryUnconfirmed = false
				if err := s.saveState(st); err != nil {
					return false, err
				}
			}
		default:
			return false, err
		}
	}
	if resp.DeviceCopy == nil {
		return false, nil
	}
	key, err := openFromDevice(st.WrappingPrivateKey, resp.DeviceCopy.WrappedKey)
	if err != nil {
		return false, fail("bundle_tampered")
	}
	return true, s.openedLocked(st, s.adoptBundle(st, key, resp, false))
}

// adoptBundle opens the bundle with key, keeps it in memory and in the vault,
// and optionally makes this device's device copy.
func (s *Service) adoptBundle(st *state, key []byte, resp bundleResp, makeDeviceCopy bool) error {
	b, err := decodeBundle(key, resp.Bundle.Ciphertext)
	if err != nil {
		zero(key)
		return err
	}
	if s.bundle != nil {
		zero(s.bundle.key)
	}
	s.bundle = &openBundle{key: key, generation: resp.Bundle.Generation, bundle: b}
	if oldKey := st.BundleKey; !bytes.Equal(oldKey, key) {
		st.BundleKey = append([]byte(nil), key...)
		if err := s.saveStateWith(st, func(d *vault.Data) error {
			return resealCopy(d, oldKey, key, resp.Bundle.Generation)
		}); err != nil {
			return err
		}
	}
	// Offline reads need a copy from the first open on. Changes this device has not
	// sent yet go out now. A failure only leaves them for later, so the open still
	// succeeds.
	if _, err := s.takePersonalLocked(st, key, resp); wiped(err) {
		return err
	}
	if makeDeviceCopy {
		// The keys are open. A copy that did not reach the server goes with the next
		// pass.
		if err := s.putDeviceCopy(st, key); wiped(err) || sessionOver(err) {
			return err
		}
	}
	return s.applyForgottenWorkspaces(st)
}

// resealCopy seals the bundle copy in d under newKey when it was sealed under oldKey
// and has changes that the server's bundle at generation lacks. The account's keys
// were replaced while this device was away; its changes must open with the new key.
func resealCopy(d *vault.Data, oldKey, newKey []byte, generation int) error {
	if len(oldKey) == 0 {
		return nil
	}
	cp, err := decodeCopy(d.Settings[settingBundleCopy])
	if err != nil || !cp.unsent(generation) {
		return nil
	}
	b, err := decodeBundle(oldKey, cp.Ciphertext)
	if err != nil {
		return nil
	}
	if cp.Ciphertext, err = encodeBundle(newKey, b); err != nil {
		return err
	}
	return putCopy(d, *cp)
}

// applyForgottenWorkspaces removes workspaces whose removal arrived while the
// bundle was closed. A failed write keeps the list for the next open, so the
// unlock itself still succeeds.
func (s *Service) applyForgottenWorkspaces(st *state) error {
	if len(st.ForgottenWorkspaces) == 0 {
		return nil
	}
	ids := st.ForgottenWorkspaces
	err := s.updateBundleLocked(st, func(b *Bundle) error {
		for _, id := range ids {
			delete(b.TeamKeys, id)
		}
		return nil
	})
	if err != nil {
		if wiped(err) {
			return err
		}
		return nil
	}
	st.ForgottenWorkspaces = nil
	return s.saveState(st)
}

// putDeviceCopy seals key to this device's wrapping key and uploads it.
func (s *Service) putDeviceCopy(st *state, key []byte) error {
	sealed, err := sealForDevice(st.WrappingPublicKey, key)
	if err != nil {
		return err
	}
	err = s.authedWith(st, "PUT", "/accounts/keys/copies", map[string]string{
		"kind":       "device",
		"subject":    st.DeviceID,
		"wrappedKey": sealed,
	}, nil)
	if err != nil {
		return fail("device_copy_failed")
	}
	return nil
}

// getCopy reads one locked copy.
func (s *Service) getCopy(st *state, kind, subject string) (copyObject, error) {
	path := "/accounts/keys/copies/" + escape(kind)
	if subject != "" {
		path += "?subject=" + url.QueryEscape(subject)
	}
	var resp struct {
		Copy copyObject `json:"copy"`
	}
	if err := s.authedWith(st, "GET", path, nil, &resp); err != nil {
		return copyObject{}, err
	}
	return resp.Copy, nil
}

// finishSetup makes the bundle, the password copy, this device's device copy
// and the recovery copy, in that order. The first bundle write makes the
// recovery copy too, so the recovery key comes back from the call that stores
// it. It returns the recovery key only when it made one.
func (s *Service) finishSetup(st *state) (recovery string, done bool, err error) {
	var resp bundleResp
	var key []byte
	existing := false
	resumed := s.bundle == nil || st.PendingPasswordKey != nil
	err = s.authedWith(st, "GET", "/accounts/keys", nil, &resp)
	switch {
	case err == nil:
		key, err = s.setupBundleKey(st)
		if err != nil {
			return "", false, err
		}
		if err := s.adoptBundle(st, key, resp, false); err != nil {
			return "", false, err
		}
		existing = true
	case codeOf(err) == "bundle_not_found":
		key, recovery, err = s.createBundle(st)
		if err != nil {
			return "", false, err
		}
	default:
		return "", false, err
	}
	if err := s.ensurePasswordCopy(st, key); err != nil {
		return "", false, err
	}
	if resp.DeviceCopy == nil {
		if err := s.putDeviceCopy(st, key); err != nil {
			return "", false, err
		}
	}
	if existing && resumed && st.RecoveryUnconfirmed {
		// Nobody has seen the key of the copy that is there: the reply to its write was
		// lost.
		if recovery, err = s.renewRecoveryCopyLocked(st, key); err != nil {
			return "", false, err
		}
	}
	return recovery, true, nil
}

// setupBundleKey finds the key of a bundle that already exists: this device's
// cached key, else the key the pending password copy opens.
func (s *Service) setupBundleKey(st *state) ([]byte, error) {
	if st.BundleKey != nil {
		return append([]byte(nil), st.BundleKey...), nil
	}
	if st.PendingPasswordKey == nil || st.PendingKDF == nil {
		return nil, fail("setup_pending")
	}
	cp, err := s.getCopy(st, "password", "")
	if err != nil {
		return nil, err
	}
	return openAEAD(st.PendingPasswordKey, aadPasswordCopy, cp.WrappedKey)
}

// createBundle makes the first bundle and the recovery copy in one write. The
// key is kept before the upload, so the recovery flag is set before the key is
// shown.
func (s *Service) createBundle(st *state) (key []byte, recovery string, err error) {
	// A key kept from an earlier attempt is used again: that attempt may still reach
	// the server.
	kept := st.BundleKey
	key = append([]byte(nil), kept...)
	if len(key) == 0 {
		if key, err = randomBytes(32); err != nil {
			return nil, "", err
		}
	}
	b, err := newBundle()
	if err != nil {
		zero(key)
		return nil, "", err
	}
	// A server that was restored from an older backup may have lost the account's
	// bundle, and its workspaces with it. What this device has goes back then.
	sent := ""
	if cp, err := s.copyLoad(); err == nil && cp != nil {
		if local, err := decodeBundle(key, cp.Ciphertext); err == nil {
			b, sent = local, cp.Ciphertext
			b.TeamKeys = map[string]string{}
			if err := s.addRestoredTeamsLocked(st, local, &b); err != nil {
				zero(key)
				return nil, "", err
			}
		}
	}
	sealed, err := encodeBundle(key, b)
	if err != nil {
		zero(key)
		return nil, "", err
	}
	recovery, wrapped, err := recoveryCopyFor(key)
	if err != nil {
		zero(key)
		return nil, "", err
	}
	st.BundleKey = append([]byte(nil), key...)
	st.RecoveryUnconfirmed = true
	if err := s.saveState(st); err != nil {
		zero(key)
		return nil, "", err
	}
	var put struct {
		Generation int `json:"generation"`
	}
	err = s.authedWith(st, "PUT", "/accounts/keys", map[string]any{
		"ciphertext":       sealed,
		"generation":       0,
		"accountPublicKey": b.Account.PublicKey,
		"recoveryCopy":     map[string]string{"wrappedKey": wrapped},
	}, &put)
	if err != nil {
		zero(key)
		// After a lost reply the bundle may exist, and this key is then the only way in.
		// It stays until the set-up is tried again.
		if !transient(err) && len(kept) == 0 {
			st.BundleKey = nil
			st.RecoveryUnconfirmed = false
			_ = s.saveState(st)
		}
		return nil, "", err
	}
	if s.bundle != nil {
		zero(s.bundle.key)
	}
	s.bundle = &openBundle{key: key, generation: put.Generation, bundle: b}
	// Keys can be made offline from now on.
	_ = s.rememberPersonalLocked(bundleSave{Bundle: b, Generation: put.Generation, Ciphertext: sealed}, sent)
	return key, recovery, nil
}

// ensurePasswordCopy uploads the password copy from the pending key when it
// is missing, then drops the pending key.
func (s *Service) ensurePasswordCopy(st *state, key []byte) error {
	if st.NoPassword {
		return nil
	}
	_, err := s.getCopy(st, "password", "")
	switch {
	case err == nil:
	case codeOf(err) == "copy_not_found":
		if st.PendingPasswordKey == nil || st.PendingKDF == nil {
			return fail("setup_pending")
		}
		wrapped, err := sealAEAD(st.PendingPasswordKey, aadPasswordCopy, key)
		if err != nil {
			return err
		}
		kdf := *st.PendingKDF
		if err := s.authedWith(st, "PUT", "/accounts/keys/copies", map[string]any{
			"kind":       "password",
			"wrappedKey": wrapped,
			"kdf":        kdf,
		}, nil); err != nil {
			return err
		}
	default:
		return err
	}
	zero(st.PendingPasswordKey)
	st.PendingPasswordKey = nil
	st.PendingKDF = nil
	return s.saveState(st)
}

// recoveryCopyFor makes a recovery key and the bundle key locked under it. The
// caller shows the display form once and never stores the normalized key.
func recoveryCopyFor(key []byte) (display, wrapped string, err error) {
	display, normalized, err := newRecoveryKey()
	if err != nil {
		return "", "", err
	}
	defer zero(normalized)
	ck, err := recoveryCopyKey(normalized)
	if err != nil {
		return "", "", err
	}
	defer zero(ck)
	wrapped, err = sealAEAD(ck, aadRecoveryCopy, key)
	if err != nil {
		return "", "", err
	}
	return display, wrapped, nil
}

// writeRecoveryCopy replaces the recovery copy. The bundle ciphertext is sent
// unchanged with its generation, so the write is a compare-and-set and only
// the recovery copy changes. The flag is set before the write and restored if
// the server refuses the write. After a lost reply it stays: the server may have the
// new key, which nobody has seen. It returns the key to show and the new generation.
func (s *Service) writeRecoveryCopy(st *state, key []byte, cur bundleResp) (string, int, error) {
	display, wrapped, err := recoveryCopyFor(key)
	if err != nil {
		return "", 0, err
	}
	was := st.RecoveryUnconfirmed
	st.RecoveryUnconfirmed = true
	if err := s.saveState(st); err != nil {
		return "", 0, err
	}
	var put struct {
		Generation int `json:"generation"`
	}
	err = s.authedWith(st, "PUT", "/accounts/keys", map[string]any{
		"ciphertext":   cur.Bundle.Ciphertext,
		"generation":   cur.Bundle.Generation,
		"recoveryCopy": map[string]string{"wrappedKey": wrapped},
	}, &put)
	if err != nil {
		if !transient(err) {
			st.RecoveryUnconfirmed = was
			_ = s.saveState(st)
		}
		return "", 0, err
	}
	return display, put.Generation, nil
}

// RenewRecoveryKey makes a new recovery key, replaces the recovery copy and
// returns the key once. Used when the earlier key was never confirmed. The
// new key stays unconfirmed until ConfirmRecoveryKeySaved runs.
func (s *Service) RenewRecoveryKey() (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return "", err
	}
	key, err := s.bundleKeyFor(st)
	if err != nil {
		return "", err
	}
	defer zero(key)
	return s.renewRecoveryCopyLocked(st, key)
}

// renewRecoveryCopyLocked makes a new recovery key for the bundle that key opens and
// returns it.
func (s *Service) renewRecoveryCopyLocked(st *state, key []byte) (string, error) {
	for attempt := 0; ; attempt++ {
		var cur bundleResp
		if err := s.authedWith(st, "GET", "/accounts/keys", nil, &cur); err != nil {
			return "", err
		}
		if _, err := decodeBundle(key, cur.Bundle.Ciphertext); err != nil {
			return "", err
		}
		display, gen, err := s.writeRecoveryCopy(st, key, cur)
		if err == nil {
			if s.bundle != nil {
				s.bundle.generation = gen
			}
			return display, nil
		}
		if codeOf(err) != "generation_conflict" || attempt >= bundleWriteRetries {
			return "", err
		}
	}
}

// ConfirmRecoveryKeySaved clears the unconfirmed flag after the person saved
// the recovery key.
func (s *Service) ConfirmRecoveryKeySaved() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	st.RecoveryUnconfirmed = false
	return s.saveState(st)
}

// bundleKeyFor returns a copy of the bundle key, to make another copy of the keys
// with. A key kept from an earlier start is checked against the server's bundle
// first: a copy made with one that opens nothing would lock the person out.
func (s *Service) bundleKeyFor(st *state) ([]byte, error) {
	if s.bundle == nil && st.BundleKey != nil {
		var resp bundleResp
		if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
			return nil, err
		}
		if _, err := s.openHereLocked(st, resp); err != nil {
			return nil, err
		}
	}
	if s.bundle == nil {
		return nil, fail("bundle_locked")
	}
	return append([]byte(nil), s.bundle.key...), nil
}

// RefreshSession rotates the refresh token and returns the new access token
// expiry (Unix seconds).
func (s *Service) RefreshSession() (int64, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return 0, err
	}
	if err := s.refresh(st); err != nil {
		return 0, err
	}
	return s.accessExp, nil
}

// SignOutThisDevice signs this device out. Local keys are removed even when
// the server call fails; serverSignedOut reports whether the server agreed. It is
// refused with keys_not_moved while something is only on this device.
func (s *Service) SignOutThisDevice() (serverSignedOut bool, err error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil {
		return false, err
	}
	// Keys made before a sign-up that never finished stay in the vault, so only an
	// account with keys is checked.
	if st != nil && !s.withoutKeysLocked(st) {
		left, err := s.keysOnlyHereLocked(st)
		if err != nil {
			return false, err
		}
		if left > 0 && st.RefreshToken == "" {
			return false, &Error{
				Code:    "keys_not_moved",
				Message: "Some backups on this device are not in your account yet. Sign in again, then sign out.",
			}
		}
		if left > 0 {
			return false, fail("keys_not_moved")
		}
	}
	if st != nil && st.RefreshToken != "" {
		err = s.authedWith(st, "POST", "/accounts/session/sign-out", nil, nil)
		serverSignedOut = err == nil
	}
	if err := s.clearLocal(); err != nil {
		return serverSignedOut, err
	}
	return serverSignedOut, nil
}

// KeysOnlyHere counts the backup keys, storage logins and backup settings that are on
// this device and not in the account: the ones made before the sign-in, and the
// changes made while the server could not be reached. It sends them first when it can.
// Signing out and deleting the account remove them, so both wait until it is 0.
func (s *Service) KeysOnlyHere() (int, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil || st == nil || s.withoutKeysLocked(st) {
		return 0, err
	}
	return s.keysOnlyHereLocked(st)
}

// withoutKeysLocked reports whether the account has no keys at all, here or on the
// server. This device's backups are then still in its own vault and stay there.
func (s *Service) withoutKeysLocked(st *state) bool {
	if st.unfinished() {
		return true
	}
	if cp, err := s.copyLoad(); err != nil || cp != nil || s.bundle != nil || st.RefreshToken == "" {
		return false
	}
	return codeOf(s.authedWith(st, "GET", "/accounts/keys", nil, nil)) == "bundle_not_found"
}

func (s *Service) keysOnlyHereLocked(st *state) (int, error) {
	_, _ = s.moveVaultKeysLocked(st)
	left, err := s.vaultHoldsNoAccountKeys()
	if err != nil {
		return 0, err
	}
	key, keyErr := s.bundleKeyLocked(st)
	if keyErr == nil {
		_ = s.flushLocked(st, key)
	}
	cp, err := s.copyLoad()
	if err != nil {
		return 0, err
	}
	if cp == nil || !cp.Pending {
		return left, nil
	}
	changed := 0
	if keyErr == nil && cp.FetchedAt > 0 {
		if b, err := decodeBundle(key, cp.Ciphertext); err == nil {
			for _, entries := range []keystore.Entries{b.BackupKeys, b.StorageLogins, b.BackupSettings} {
				for _, e := range entries {
					if e.At >= cp.FetchedAt {
						changed++
					}
				}
			}
		}
	}
	// The copy waits for something, even when none of these three changed.
	return left + max(changed, 1), nil
}

// Device is the server's device object. Current is true for this device.
type Device struct {
	ID         string `json:"id"`
	Name       string `json:"name"`
	Platform   string `json:"platform"`
	CreatedAt  string `json:"createdAt"`
	LastSeenAt string `json:"lastSeenAt"`
	City       string `json:"city"`
	Current    bool   `json:"current"`
}

// ListDevices returns the account's devices.
func (s *Service) ListDevices() ([]Device, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var resp struct {
		Devices []Device `json:"devices"`
	}
	if err := s.authed("GET", "/accounts/devices", nil, &resp); err != nil {
		return nil, err
	}
	return resp.Devices, nil
}

// RenameDevice renames one of the account's devices.
func (s *Service) RenameDevice(id, name string) (Device, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	name, err := checkDeviceName(name)
	if err != nil {
		return Device{}, err
	}
	var resp struct {
		Device Device `json:"device"`
	}
	if err := s.authed("PATCH", "/accounts/devices/"+escape(id), map[string]string{"name": name}, &resp); err != nil {
		return Device{}, err
	}
	return resp.Device, nil
}

// SignOutDevice signs another device of this account out. The sign-out time goes
// into the account bundle, so the personal backup keys older than it are replaced
// by a pass. A pass starts once this call returns. Signing out this device does not
// replace keys.
func (s *Service) SignOutDevice(id string) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var resp struct {
		DeviceID string `json:"deviceId"`
	}
	if err := s.authed("POST", "/accounts/devices/"+escape(id)+"/sign-out", nil, &resp); err != nil {
		return "", err
	}
	st, err := s.requireSession()
	if err != nil {
		return resp.DeviceID, err
	}
	if id == st.DeviceID {
		return resp.DeviceID, nil
	}
	at := time.Now().UnixMilli()
	if err := s.changePersonalLocked(st, signOutMark(at)); err != nil {
		// The keys are closed here. The time waits in the account state; the next
		// pass that has the keys writes it. The sign-out itself stands.
		if at > st.PendingSignOutAt {
			st.PendingSignOutAt = at
		}
		_ = s.saveState(st)
	}
	// The pass waits for the lock, which this call releases on return.
	go func() { _, _ = s.Pass() }()
	return resp.DeviceID, nil
}

// Status is the non-secret account state.
type Status struct {
	VaultOpen bool `json:"vaultOpen"`
	SignedIn  bool `json:"signedIn"`
	// SessionExpired is true when the session is over and the person must sign in
	// again. The keys on this device still work, so SignedIn stays true.
	SessionExpired bool   `json:"sessionExpired"`
	Email          string `json:"email"`
	EmailVerified  bool   `json:"emailVerified"`
	DeviceID       string `json:"deviceId"`
	ServerURL      string `json:"serverUrl"`
	BundleOpen     bool   `json:"bundleOpen"`
	SetupPending   bool   `json:"setupPending"`
	MFAPending     bool   `json:"mfaPending"`
	// RecoveryKeyUnconfirmed is true until the person confirms the saved key.
	RecoveryKeyUnconfirmed bool `json:"recoveryKeyUnconfirmed"`
	// InsecureTransport is true when the server address uses plain http.
	InsecureTransport bool `json:"insecureTransport"`
	// HasPassword is false for an account made by a browser sign-in. Its keys
	// open without a password.
	HasPassword bool `json:"hasPassword"`
	// WaitingForDevices is true while the keys wait for another device of the
	// account to send them. WaitingUntil is Unix seconds, 0 when the server
	// gives no expiry.
	WaitingForDevices bool  `json:"waitingForDevices"`
	WaitingUntil      int64 `json:"waitingUntil"`
	// AccessKeysPending counts this account's personal backups that still wait
	// for a new access key after another device was signed out.
	AccessKeysPending int `json:"accessKeysPending"`
}

// Status reports the account state. Without an open vault every field is
// empty except MFAPending.
func (s *Service) Status() (Status, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	out := Status{MFAPending: s.pending != nil, BundleOpen: s.bundle != nil}
	if _, err := s.openedVault(); err != nil {
		out.BundleOpen = false
		return out, nil
	}
	out.VaultOpen = true
	st, err := s.loadState()
	if err != nil {
		return Status{}, err
	}
	if st == nil {
		return out, nil
	}
	out.SignedIn = true
	out.SessionExpired = st.RefreshToken == ""
	out.Email = st.Email
	out.EmailVerified = st.EmailVerified
	out.DeviceID = st.DeviceID
	out.ServerURL = st.ServerURL
	out.SetupPending = st.PendingPasswordKey != nil
	out.RecoveryKeyUnconfirmed = st.RecoveryUnconfirmed
	out.InsecureTransport = insecureTransport(st.ServerURL)
	out.HasPassword = !st.NoPassword
	if w := st.HandoverWait; w != nil && s.bundle == nil {
		out.WaitingForDevices = true
		out.WaitingUntil = w.ExpiresAt
	}
	if b, err := s.personalBundleLocked(st); err == nil {
		out.AccessKeysPending = pendingAccessKeyCount(b) + s.pendingTeamAccessKeysLocked(st, b)
	}
	return out, nil
}

// finishInterruptedSetup finishes a sign-up or a sign-in that stopped half-way: it
// makes the keys when the account has none yet, and otherwise finds out whether the
// account has a password. The recovery key made here is not shown: it stays
// unconfirmed, so the app asks the person to make one.
func (s *Service) finishInterruptedSetup(st *state) error {
	if !st.EmailVerified || !(st.NoPassword && s.bundle == nil || st.PendingPasswordKey != nil) {
		return nil
	}
	err := s.authedWith(st, "GET", "/accounts/keys", nil, nil)
	switch {
	case codeOf(err) == "bundle_not_found":
		_, _, err = s.finishSetup(st)
		return err
	case err == nil && st.PendingPasswordKey != nil && st.PendingKDF != nil:
		// The keys exist: the reply to an earlier attempt was lost, or another device made
		// them first. The password key opens or makes the password copy (receiveHandover).
		st.HandoverWait = &handoverWait{PasswordKey: st.PendingPasswordKey, KDF: *st.PendingKDF}
		st.PendingPasswordKey, st.PendingKDF = nil, nil
		return s.saveState(st)
	case err == nil && st.NoPassword:
		return s.notePasswordLocked(st)
	}
	return nil
}

// notePasswordLocked records whether the account has a password copy of its keys.
func (s *Service) notePasswordLocked(st *state) error {
	_, err := s.getCopy(st, "password", "")
	if err != nil && codeOf(err) != "copy_not_found" {
		return err
	}
	st.NoPassword = err != nil
	return s.saveState(st)
}

// Unlock opens the bundle with the cached bundle key, else this device's
// device copy.
func (s *Service) Unlock() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	if s.bundle != nil {
		return nil
	}
	if err := s.finishInterruptedSetup(st); err != nil || s.bundle != nil {
		return err
	}
	var resp bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
		return err
	}
	opened, err := s.openHereLocked(st, resp)
	if err == nil && !opened {
		return fail("device_copy_missing")
	}
	return err
}

// UnlockWithPassword opens the bundle with the password copy and makes this
// device's device copy. The password is checked in every case, also when the keys are
// open already: the app takes the answer as proof of who is there. Open keys stay as
// they are.
func (s *Service) UnlockWithPassword(password string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	if st.NoPassword {
		return fail("no_password")
	}
	var resp bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
		return err
	}
	cp, err := s.getCopy(st, "password", "")
	if err != nil {
		if codeOf(err) == "copy_not_found" {
			return fail("password_copy_missing")
		}
		return err
	}
	if cp.KDF == nil {
		return fail("kdf_invalid")
	}
	signIn, copyKey, err := derivePasswordKeys(password, *cp.KDF)
	if err != nil {
		return err
	}
	zero(signIn)
	defer zero(copyKey)
	key, err := openAEAD(copyKey, aadPasswordCopy, cp.WrappedKey)
	if err != nil {
		return fail("password_wrong")
	}
	return s.unlockedWith(st, key, resp)
}

// unlockedWith opens the bundle with key, which a password, a recovery key or a
// passkey just gave, and makes this device's device copy. A bundle that is open stays
// as it is.
func (s *Service) unlockedWith(st *state, key []byte, resp bundleResp) error {
	if s.bundle != nil {
		zero(key)
		return nil
	}
	return s.openedLocked(st, s.adoptBundle(st, key, resp, true))
}

// openedLocked ends every way of opening the keys. After a password reset the account
// has no password copy, and this device kept the key for a new one: it is made as soon
// as the keys are open. A failure here leaves the rest to the next pass.
func (s *Service) openedLocked(st *state, err error) error {
	if err != nil || s.bundle == nil {
		return err
	}
	if err := s.finishHandoverWait(st); wiped(err) {
		return err
	}
	if err := s.claimSettingsLocked(st); wiped(err) {
		return err
	}
	return nil
}

// UnlockWithRecoveryKey opens the bundle with the recovery copy and makes this
// device's device copy. The key is checked in every case, as in UnlockWithPassword.
func (s *Service) UnlockWithRecoveryKey(recoveryKey string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	normalized, err := parseRecoveryKey(recoveryKey)
	if err != nil {
		return err
	}
	defer zero(normalized)
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	var resp bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
		return err
	}
	cp, err := s.getCopy(st, "recovery", "")
	if err != nil {
		if codeOf(err) == "copy_not_found" {
			return fail("recovery_copy_missing")
		}
		return err
	}
	ck, err := recoveryCopyKey(normalized)
	if err != nil {
		return err
	}
	defer zero(ck)
	key, err := openAEAD(ck, aadRecoveryCopy, cp.WrappedKey)
	if err != nil {
		return fail("recovery_key_wrong")
	}
	return s.unlockedWith(st, key, resp)
}

// Lock drops the open bundle from memory. The cached key stays in the vault.
func (s *Service) Lock() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.bundle != nil {
		zero(s.bundle.key)
		s.bundle = nil
	}
}

// BundleOpen reports whether the bundle is open in memory.
func (s *Service) BundleOpen() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.bundle != nil
}

// Bundle returns a copy of the open bundle.
func (s *Service) Bundle() (Bundle, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.bundle == nil {
		return Bundle{}, fail("bundle_locked")
	}
	return s.bundle.bundle.clone()
}
