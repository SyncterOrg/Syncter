package account

// fakeServer follows server-contract.md (steps 1 and 2, and the step 3
// approval list fields). The real handlers in cmd/server are package main and
// cannot be imported, so tests run against this fake.

import (
	"crypto/ed25519"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"math/big"
	"net/http"
	"net/http/httptest"
	"strings"
	"sync"
	"testing"
	"time"
)

const (
	fakeSignUpCode = "123456"
	fakeMFACode    = "654321"
)

type fakeUser struct {
	id, email string
	verified  bool
	signInKey []byte
	kdf       KDF
	bundle    *fakeBundle
	copies    map[string]map[string]any // "kind|subject" -> Copy object
	mfaOn     bool
	devices   []string
	// accountKey is the account X25519 public key the server stores.
	accountKey string
	// resetCode and startOverCode are the emailed codes the fake expects.
	resetCode, startOverCode string
	previous                 []fakePrevious
}

type fakeBundle struct {
	ciphertext string
	gen        int
}

type fakeDevice struct {
	id, userID, name, platform string
	signPub                    ed25519.PublicKey
	wrapPub                    []byte
	refresh                    string
	history                    map[string]time.Time // replaced refresh tokens
	revoked, wipe, ended       bool
}

type fakeApproval struct {
	id, deviceID, userID, right string
	choices                     []string
	status                      string
	expires                     time.Time
}

type fakeChallenge struct {
	deviceID string
	expires  time.Time
}

type fakeServer struct {
	t   *testing.T
	srv *httptest.Server

	mu         sync.Mutex
	now        func() time.Time
	users      map[string]*fakeUser // by email
	usersByID  map[string]*fakeUser
	devices    map[string]*fakeDevice
	tokens     map[string]string // access token -> device id
	challenges map[string]fakeChallenge
	approvals  map[string]*fakeApproval
	mfa        map[string]string // MFA challenge token -> user id
	codes      map[string]string // user id -> sign-up code

	// bundleConflicts makes the next N bundle writes of an account with a
	// bundle lose a race (see putKeys).
	bundleConflicts int

	// copyWritesFail makes the next N device-copy writes answer 500.
	copyWritesFail int

	// refreshFails answers the next N refresh calls with 503 before any work.
	refreshFails int
	// refreshLost processes the next N refresh calls, then answers 503: the
	// client never sees the new pair.
	refreshLost int
	// keyWritesFail answers the next N bundle writes with 503 before any work.
	// keyWritesLost stores the next N bundle writes, then answers 503.
	keyWritesFail, keyWritesLost int
	// keyReads counts GET /accounts/keys answers, so tests can tell a read the
	// server answered from one a device copy answered.
	keyReads int
}

func newFakeServer(t *testing.T) *fakeServer {
	t.Helper()
	f := &fakeServer{
		t:          t,
		now:        time.Now,
		users:      map[string]*fakeUser{},
		usersByID:  map[string]*fakeUser{},
		devices:    map[string]*fakeDevice{},
		tokens:     map[string]string{},
		challenges: map[string]fakeChallenge{},
		approvals:  map[string]*fakeApproval{},
		mfa:        map[string]string{},
		codes:      map[string]string{},
	}
	mux := http.NewServeMux()
	f.routes(mux)
	f.srv = httptest.NewServer(mux)
	t.Cleanup(f.srv.Close)
	return f
}

func (f *fakeServer) url() string { return f.srv.URL }

func (f *fakeServer) routes(m *http.ServeMux) {
	m.HandleFunc("POST /api/v1/accounts/kdf", f.kdf)
	m.HandleFunc("POST /api/v1/accounts/signup", f.signup)
	m.HandleFunc("POST /api/v1/accounts/email/confirm", f.authRoute(f.confirm))
	m.HandleFunc("POST /api/v1/accounts/email/code", f.authRoute(f.resendCode))
	m.HandleFunc("POST /api/v1/accounts/login", f.login)
	m.HandleFunc("POST /api/v1/accounts/login/mfa", f.loginMFA)
	m.HandleFunc("POST /api/v1/accounts/session/challenge", f.challenge)
	m.HandleFunc("POST /api/v1/accounts/session/refresh", f.refresh)
	m.HandleFunc("POST /api/v1/accounts/session/sign-out", f.authRoute(f.signOutSelf))
	m.HandleFunc("GET /api/v1/accounts/devices", f.authRoute(f.listDevices))
	m.HandleFunc("PATCH /api/v1/accounts/devices/{id}", f.authRoute(f.renameDevice))
	m.HandleFunc("POST /api/v1/accounts/devices/{id}/sign-out", f.authRoute(f.signOutDevice))
	m.HandleFunc("GET /api/v1/accounts/keys", f.authRoute(f.getKeys))
	m.HandleFunc("PUT /api/v1/accounts/keys", f.authRoute(f.putKeys))
	m.HandleFunc("PUT /api/v1/accounts/keys/copies", f.authRoute(f.putCopy))
	m.HandleFunc("GET /api/v1/accounts/keys/copies/{kind}", f.authRoute(f.getCopy))
	m.HandleFunc("POST /api/v1/accounts/device-approvals", f.authRoute(f.requestApproval))
	m.HandleFunc("GET /api/v1/accounts/device-approvals", f.authRoute(f.listApprovals))
	m.HandleFunc("GET /api/v1/accounts/device-approvals/{id}", f.authRoute(f.approvalStatus))
	m.HandleFunc("POST /api/v1/accounts/device-approvals/{id}/respond", f.authRoute(f.respond))
	f.registerResetRoutes(m)
}

// ---- helpers ----

type fakeCaller struct {
	device *fakeDevice
	user   *fakeUser
}

type authedFunc func(w http.ResponseWriter, r *http.Request, c fakeCaller)

// authRoute checks the bearer token and device state, then calls h. Callers
// hold f.mu inside h.
func (f *fakeServer) authRoute(h authedFunc) http.HandlerFunc {
	return func(w http.ResponseWriter, r *http.Request) {
		f.mu.Lock()
		defer f.mu.Unlock()
		tok := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		devID, ok := f.tokens[tok]
		if !ok {
			fakeError(w, http.StatusUnauthorized, "unauthorized", "Sign in again.")
			return
		}
		d := f.devices[devID]
		if d == nil {
			fakeError(w, http.StatusUnauthorized, "session_ended", "This session ended. Sign in again.")
			return
		}
		if d.revoked || d.wipe {
			fakeError(w, http.StatusUnauthorized, "device_wipe_required", "This device was signed out. Wipe its local data and sign in again.")
			return
		}
		if d.ended {
			fakeError(w, http.StatusUnauthorized, "session_ended", "This session ended. Sign in again.")
			return
		}
		h(w, r, fakeCaller{device: d, user: f.usersByID[d.userID]})
	}
}

func fakeError(w http.ResponseWriter, status int, code, msg string) {
	writeFakeJSON(w, status, map[string]any{"error": msg, "code": code})
}

func writeFakeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(v)
}

func decodeFakeBody(r *http.Request, v any) bool {
	return json.NewDecoder(r.Body).Decode(v) == nil
}

func randToken(n int) string {
	b := make([]byte, n)
	_, _ = rand.Read(b)
	return base64.RawURLEncoding.EncodeToString(b)
}

func (f *fakeServer) addDevice(u *fakeUser, name, platform string, signPub ed25519.PublicKey, wrapPub []byte) *fakeDevice {
	d := &fakeDevice{
		id: fmt.Sprintf("dev-%d-%s", len(f.devices)+1, randToken(6)), userID: u.id,
		name: name, platform: platform, signPub: signPub, wrapPub: wrapPub,
		history: map[string]time.Time{},
	}
	f.devices[d.id] = d
	u.devices = append(u.devices, d.id)
	return d
}

// issue creates a token pair for d and returns the session object.
func (f *fakeServer) issue(u *fakeUser, d *fakeDevice) map[string]any {
	access := randToken(24)
	f.tokens[access] = d.id
	d.refresh = randToken(32)
	d.ended = false
	return map[string]any{
		"accessToken":           access,
		"accessTokenExpiresAt":  f.now().Add(15 * time.Minute).Unix(),
		"refreshToken":          d.refresh,
		"refreshTokenExpiresAt": f.now().Add(30 * 24 * time.Hour).Unix(),
		"userId":                u.id,
		"email":                 u.email,
		"emailVerified":         u.verified,
		"device":                map[string]any{"id": d.id, "name": d.name, "platform": d.platform, "createdAt": f.now().UTC().Format(time.RFC3339)},
	}
}

func (f *fakeServer) registerDevice(u *fakeUser, reg deviceReg) (*fakeDevice, error) {
	if len(reg.SigningPublicKey) != ed25519.PublicKeySize || len(reg.WrappingPublicKey) != 32 {
		return nil, fmt.Errorf("device keys have the wrong size")
	}
	return f.addDevice(u, reg.Name, reg.Platform, ed25519.PublicKey(reg.SigningPublicKey), reg.WrappingPublicKey), nil
}

// ---- pre-login and sign-up ----

func (f *fakeServer) kdf(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Email string `json:"email"`
	}
	if !decodeFakeBody(r, &in) || in.Email == "" {
		fakeError(w, 400, "email_required", "Enter your email.")
		return
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if u, ok := f.users[strings.ToLower(in.Email)]; ok {
		writeFakeJSON(w, 200, map[string]any{"kdf": u.kdf})
		return
	}
	salt := base64.StdEncoding.EncodeToString(make([]byte, 16))
	writeFakeJSON(w, 200, map[string]any{"kdf": KDF{Algorithm: "argon2id", Salt: salt, MemoryKiB: 65536, Iterations: 3, Parallelism: 4}})
}

func (f *fakeServer) signup(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Email     string    `json:"email"`
		SignInKey string    `json:"signInKey"`
		KDF       KDF       `json:"kdf"`
		Device    deviceReg `json:"device"`
	}
	if !decodeFakeBody(r, &in) {
		fakeError(w, 400, "invalid_request", "Request body is invalid.")
		return
	}
	key, err := base64.StdEncoding.DecodeString(in.SignInKey)
	if err != nil || len(key) != 32 {
		fakeError(w, 400, "sign_in_key_invalid", "sign-in key")
		return
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	email := strings.ToLower(strings.TrimSpace(in.Email))
	if _, taken := f.users[email]; taken {
		fakeError(w, 409, "email_taken", "This email already has an account. Sign in instead.")
		return
	}
	u := &fakeUser{id: fmt.Sprintf("usr-%s", randToken(8)), email: email, signInKey: key, kdf: in.KDF, copies: map[string]map[string]any{}}
	f.users[email] = u
	f.usersByID[u.id] = u
	d, err := f.registerDevice(u, in.Device)
	if err != nil {
		fakeError(w, 400, "device_invalid", err.Error())
		return
	}
	f.codes[u.id] = fakeSignUpCode
	writeFakeJSON(w, 201, map[string]any{"session": f.issue(u, d), "emailCodeSent": true})
}

func (f *fakeServer) confirm(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	var in struct {
		Code string `json:"code"`
	}
	if !decodeFakeBody(r, &in) || in.Code == "" {
		fakeError(w, 400, "code_required", "Enter the code.")
		return
	}
	if in.Code != f.codes[c.user.id] {
		fakeError(w, 400, "invalid_code", "That code is not right.")
		return
	}
	c.user.verified = true
	writeFakeJSON(w, 200, map[string]any{"success": true, "verified": true, "emailVerified": true})
}

func (f *fakeServer) resendCode(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if c.user.verified {
		writeFakeJSON(w, 200, map[string]any{"success": true, "alreadyVerified": true})
		return
	}
	writeFakeJSON(w, 200, map[string]any{"success": true, "expiresIn": 600})
}

// ---- sign-in ----

func (f *fakeServer) login(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Email     string    `json:"email"`
		SignInKey string    `json:"signInKey"`
		Device    deviceReg `json:"device"`
	}
	if !decodeFakeBody(r, &in) {
		fakeError(w, 400, "invalid_request", "Request body is invalid.")
		return
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	u, ok := f.users[strings.ToLower(strings.TrimSpace(in.Email))]
	key, _ := base64.StdEncoding.DecodeString(in.SignInKey)
	if !ok || string(key) != string(u.signInKey) {
		fakeError(w, 401, "invalid_credentials", "That email or password is not right.")
		return
	}
	if u.mfaOn {
		tok := randToken(20)
		f.mfa[tok] = u.id
		writeFakeJSON(w, 200, map[string]any{"mfaRequired": true, "challengeToken": tok, "methods": []string{"totp", "email"}, "expiresIn": 300})
		return
	}
	d, err := f.registerDevice(u, in.Device)
	if err != nil {
		fakeError(w, 400, "device_invalid", err.Error())
		return
	}
	writeFakeJSON(w, 200, map[string]any{"session": f.issue(u, d)})
}

func (f *fakeServer) loginMFA(w http.ResponseWriter, r *http.Request) {
	var in struct {
		ChallengeToken string    `json:"challengeToken"`
		Code           string    `json:"code"`
		Device         deviceReg `json:"device"`
	}
	if !decodeFakeBody(r, &in) {
		fakeError(w, 400, "invalid_request", "Request body is invalid.")
		return
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	uid, ok := f.mfa[in.ChallengeToken]
	if !ok {
		fakeError(w, 400, "invalid_challenge", "Sign in again.")
		return
	}
	if in.Code != fakeMFACode {
		fakeError(w, 400, "invalid_code", "That code is not right.")
		return
	}
	delete(f.mfa, in.ChallengeToken)
	u := f.usersByID[uid]
	d, err := f.registerDevice(u, in.Device)
	if err != nil {
		fakeError(w, 400, "device_invalid", err.Error())
		return
	}
	writeFakeJSON(w, 200, map[string]any{"session": f.issue(u, d)})
}

func (f *fakeServer) challenge(w http.ResponseWriter, r *http.Request) {
	var in struct {
		DeviceID string `json:"deviceId"`
	}
	if !decodeFakeBody(r, &in) || in.DeviceID == "" {
		fakeError(w, 400, "invalid_request", "Request body is invalid.")
		return
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	ch := randToken(32)
	f.challenges[ch] = fakeChallenge{deviceID: in.DeviceID, expires: f.now().Add(60 * time.Second)}
	writeFakeJSON(w, 200, map[string]any{"challenge": ch, "expiresIn": 60})
}

func (f *fakeServer) refresh(w http.ResponseWriter, r *http.Request) {
	var in struct {
		DeviceID     string `json:"deviceId"`
		RefreshToken string `json:"refreshToken"`
		Challenge    string `json:"challenge"`
		Signature    string `json:"signature"`
	}
	if !decodeFakeBody(r, &in) {
		fakeError(w, 400, "invalid_request", "Request body is invalid.")
		return
	}
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.refreshFails > 0 {
		f.refreshFails--
		fakeError(w, 503, "unavailable", "Try again.")
		return
	}
	ch, ok := f.challenges[in.Challenge]
	delete(f.challenges, in.Challenge) // single use, even when a later check fails
	if !ok || ch.deviceID != in.DeviceID || f.now().After(ch.expires) {
		fakeError(w, 401, "challenge_invalid", "Sign in again.")
		return
	}
	d, ok := f.devices[in.DeviceID]
	if !ok {
		fakeError(w, 401, "session_ended", "This session ended. Sign in again.")
		return
	}
	if d.revoked || d.wipe {
		fakeError(w, 401, "device_wipe_required", "This device was signed out. Wipe its local data and sign in again.")
		return
	}
	sig, err := base64.StdEncoding.DecodeString(in.Signature)
	msg := "syncter-session-refresh-v1\n" + in.DeviceID + "\n" + in.Challenge
	if err != nil || !ed25519.Verify(d.signPub, []byte(msg), sig) {
		fakeError(w, 401, "signature_invalid", "Signature is not right.")
		return
	}
	if d.ended {
		fakeError(w, 401, "session_ended", "This session ended. Sign in again.")
		return
	}
	if in.RefreshToken != d.refresh {
		replacedAt, replaced := d.history[in.RefreshToken]
		if !replaced {
			fakeError(w, 401, "refresh_token_invalid", "Sign in again.")
			return
		}
		if f.now().Sub(replacedAt) > 30*time.Second {
			d.refresh = ""
			d.ended = true
			fakeError(w, 401, "session_ended", "This session ended. Sign in again.")
			return
		}
	}
	u := f.usersByID[d.userID]
	old := d.refresh
	pair := f.issue(u, d)
	d.history[old] = f.now()
	out := map[string]any{
		"accessToken":           pair["accessToken"],
		"accessTokenExpiresAt":  pair["accessTokenExpiresAt"],
		"refreshToken":          pair["refreshToken"],
		"refreshTokenExpiresAt": pair["refreshTokenExpiresAt"],
	}
	if f.refreshLost > 0 {
		f.refreshLost--
		fakeError(w, 503, "unavailable", "Try again.")
		return
	}
	writeFakeJSON(w, 200, out)
}

// ---- sessions and devices ----

func (f *fakeServer) signOutSelf(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	c.device.refresh = ""
	c.device.ended = true
	writeFakeJSON(w, 200, map[string]any{"success": true, "deviceId": c.device.id})
}

func (f *fakeServer) deviceView(d *fakeDevice, current string) map[string]any {
	return map[string]any{
		"id": d.id, "name": d.name, "platform": d.platform,
		"createdAt": "2026-12-19T10:00:00Z", "lastSeenAt": "2026-12-19T10:00:00Z",
		"city": "", "current": d.id == current,
	}
}

func (f *fakeServer) listDevices(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	var list []map[string]any
	for _, id := range c.user.devices {
		if d := f.devices[id]; !d.revoked {
			list = append(list, f.deviceView(d, c.device.id))
		}
	}
	writeFakeJSON(w, 200, map[string]any{"devices": list})
}

func (f *fakeServer) ownDevice(c fakeCaller, id string) *fakeDevice {
	d, ok := f.devices[id]
	if !ok || d.userID != c.user.id || d.revoked {
		return nil
	}
	return d
}

func (f *fakeServer) renameDevice(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	d := f.ownDevice(c, r.PathValue("id"))
	if d == nil {
		fakeError(w, 404, "device_not_found", "Device not found.")
		return
	}
	var in struct {
		Name string `json:"name"`
	}
	if !decodeFakeBody(r, &in) || strings.TrimSpace(in.Name) == "" {
		fakeError(w, 400, "device_name_invalid", "Use a device name of 1 to 64 characters.")
		return
	}
	d.name = strings.TrimSpace(in.Name)
	writeFakeJSON(w, 200, map[string]any{"device": f.deviceView(d, c.device.id)})
}

func (f *fakeServer) signOutDevice(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	id := r.PathValue("id")
	if id == c.device.id {
		fakeError(w, 400, "cannot_sign_out_current_device", "Use sign-out for this device.")
		return
	}
	d := f.ownDevice(c, id)
	if d == nil {
		fakeError(w, 404, "device_not_found", "Device not found.")
		return
	}
	d.revoked = true
	d.wipe = true
	d.refresh = ""
	writeFakeJSON(w, 200, map[string]any{"success": true, "deviceId": id})
}

// ---- keys ----

// verified gates the key endpoints: a confirmed email is needed.
func verified(w http.ResponseWriter, c fakeCaller) bool {
	if !c.user.verified {
		fakeError(w, 403, "email_unconfirmed", "Confirm your email first.")
		return false
	}
	return true
}

func (f *fakeServer) getKeys(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	f.keyReads++
	if c.user.bundle == nil {
		fakeError(w, 404, "bundle_not_found", "No keys yet.")
		return
	}
	var deviceCopy any
	if cp, ok := c.user.copies["device|"+c.device.id]; ok {
		deviceCopy = cp
	}
	writeFakeJSON(w, 200, map[string]any{
		"bundle":     map[string]any{"generation": c.user.bundle.gen, "ciphertext": c.user.bundle.ciphertext},
		"deviceCopy": deviceCopy,
	})
}

func (f *fakeServer) putKeys(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	var in struct {
		Ciphertext       string `json:"ciphertext"`
		Generation       int    `json:"generation"`
		AccountPublicKey string `json:"accountPublicKey"`
		RecoveryCopy     *struct {
			WrappedKey string `json:"wrappedKey"`
		} `json:"recoveryCopy"`
	}
	if !decodeFakeBody(r, &in) || in.Ciphertext == "" {
		fakeError(w, 400, "bundle_invalid", "Bundle is empty.")
		return
	}
	if f.keyWritesFail > 0 {
		f.keyWritesFail--
		fakeError(w, 503, "unavailable", "Try again.")
		return
	}
	// bundleConflicts makes the next writes lose a race: another device writes
	// first, so this write sees a stale generation.
	if f.bundleConflicts > 0 && c.user.bundle != nil {
		f.bundleConflicts--
		c.user.bundle.gen++
	}
	cur := 0
	if c.user.bundle != nil {
		cur = c.user.bundle.gen
	}
	if in.Generation != cur {
		writeFakeJSON(w, 409, map[string]any{"error": "The keys changed on another device.", "code": "generation_conflict", "generation": cur})
		return
	}
	if c.user.bundle == nil {
		if raw, err := base64.StdEncoding.DecodeString(in.AccountPublicKey); err != nil || len(raw) != 32 {
			fakeError(w, 400, "account_key_invalid", "accountPublicKey is required to create the bundle")
			return
		}
		if in.RecoveryCopy == nil {
			fakeError(w, 400, "recovery_copy_required", "A recovery copy is required to create the bundle")
			return
		}
	}
	if in.RecoveryCopy != nil {
		if raw, err := base64.StdEncoding.DecodeString(in.RecoveryCopy.WrappedKey); err != nil || len(raw) == 0 {
			fakeError(w, 400, "wrapped_key_invalid", "Wrapped key is invalid.")
			return
		}
		c.user.copies["recovery|"] = map[string]any{"kind": "recovery", "wrappedKey": in.RecoveryCopy.WrappedKey}
	}
	if in.AccountPublicKey != "" {
		c.user.accountKey = in.AccountPublicKey
	}
	c.user.bundle = &fakeBundle{ciphertext: in.Ciphertext, gen: cur + 1}
	if f.keyWritesLost > 0 {
		f.keyWritesLost--
		fakeError(w, 503, "unavailable", "Try again.")
		return
	}
	writeFakeJSON(w, 200, map[string]any{"success": true, "generation": cur + 1})
}

func (f *fakeServer) putCopy(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	var in map[string]any
	if !decodeFakeBody(r, &in) {
		fakeError(w, 400, "invalid_request", "Request body is invalid.")
		return
	}
	kind, _ := in["kind"].(string)
	subject, _ := in["subject"].(string)
	wrapped, _ := in["wrappedKey"].(string)
	if raw, err := base64.StdEncoding.DecodeString(wrapped); err != nil || len(raw) == 0 {
		fakeError(w, 400, "wrapped_key_invalid", "Wrapped key is invalid.")
		return
	}
	switch kind {
	case "password", "recovery":
		subject = ""
		if kind == "password" && c.user.bundle == nil {
			fakeError(w, 404, "bundle_not_found", "No keys yet.")
			return
		}
	case "device":
		if f.copyWritesFail > 0 {
			f.copyWritesFail--
			fakeError(w, 500, "copy_write_failed", "The copy could not be written.")
			return
		}
		if f.ownDevice(c, subject) == nil {
			fakeError(w, 404, "device_not_found", "Device not found.")
			return
		}
	default:
		fakeError(w, 400, "kind_invalid", "Unknown copy kind.")
		return
	}
	cp := map[string]any{"kind": kind, "wrappedKey": wrapped}
	if subject != "" {
		cp["subject"] = subject
	}
	if kind == "password" {
		cp["kdf"] = in["kdf"]
	}
	c.user.copies[kind+"|"+subject] = cp
	writeFakeJSON(w, 200, map[string]any{"success": true, "kind": kind, "subject": subject})
}

func (f *fakeServer) getCopy(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	kind := r.PathValue("kind")
	subject := r.URL.Query().Get("subject")
	if kind == "password" || kind == "recovery" {
		subject = ""
	}
	cp, ok := c.user.copies[kind+"|"+subject]
	if !ok {
		fakeError(w, 404, "copy_not_found", "No such copy.")
		return
	}
	writeFakeJSON(w, 200, map[string]any{"copy": cp})
}

// dropCopy removes a locked copy, as for a social account with no password.
func (f *fakeServer) dropCopy(email, kind string) {
	f.mu.Lock()
	defer f.mu.Unlock()
	delete(f.users[email].copies, kind+"|")
}

// ---- device approvals ----

func (f *fakeServer) requestApproval(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	if c.user.bundle == nil {
		fakeError(w, 404, "bundle_not_found", "No keys yet.")
		return
	}
	right, choices := fakeNumbers()
	for _, a := range f.approvals {
		if a.deviceID == c.device.id && a.status == "pending" {
			a.status = "replaced"
		}
	}
	a := &fakeApproval{
		id: fmt.Sprintf("apr-%s", randToken(8)), deviceID: c.device.id, userID: c.user.id,
		right: right, choices: choices, status: "pending", expires: f.now().Add(5 * time.Minute),
	}
	f.approvals[a.id] = a
	writeFakeJSON(w, 201, map[string]any{"approval": map[string]any{"id": a.id, "number": right, "expiresAt": a.expires.Unix()}})
}

// fakeNumbers returns the right number and two wrong ones, in random order.
func fakeNumbers() (string, []string) {
	nums := make([]string, 0, 3)
	for len(nums) < 3 {
		n := fmt.Sprintf("%d", 10+mustInt(90))
		dup := false
		for _, x := range nums {
			dup = dup || x == n
		}
		if !dup {
			nums = append(nums, n)
		}
	}
	right := nums[0]
	for i := len(nums) - 1; i > 0; i-- {
		j := mustInt(i + 1)
		nums[i], nums[j] = nums[j], nums[i]
	}
	return right, nums
}

func mustInt(n int) int {
	v, err := rand.Int(rand.Reader, big.NewInt(int64(n)))
	if err != nil {
		panic(err)
	}
	return int(v.Int64())
}

func (f *fakeServer) listApprovals(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	out := []map[string]any{}
	for _, a := range f.approvals {
		if a.userID != c.user.id || a.deviceID == c.device.id || a.status != "pending" || f.now().After(a.expires) {
			continue
		}
		d := f.devices[a.deviceID]
		out = append(out, map[string]any{
			"id": a.id, "deviceName": d.name, "platform": d.platform, "city": "",
			"requestedAt": "2026-12-19T10:00:00Z", "expiresAt": a.expires.Unix(),
			"numbers": a.choices, "deviceId": d.id,
			"wrappingPublicKey": base64.StdEncoding.EncodeToString(d.wrapPub),
		})
	}
	writeFakeJSON(w, 200, map[string]any{"approvals": out})
}

func (f *fakeServer) approvalStatus(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	a, ok := f.approvals[r.PathValue("id")]
	if !ok || a.deviceID != c.device.id {
		fakeError(w, 404, "approval_not_found", "No such request.")
		return
	}
	status := a.status
	if status == "pending" && f.now().After(a.expires) {
		status = "expired"
	}
	var deviceCopy any
	if status == "approved" {
		if cp, ok := c.user.copies["device|"+c.device.id]; ok {
			deviceCopy = cp
		}
	}
	writeFakeJSON(w, 200, map[string]any{"status": status, "deviceCopy": deviceCopy})
}

func (f *fakeServer) respond(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	var in struct {
		Number *string `json:"number"`
		NotMe  bool    `json:"notMe"`
	}
	if !decodeFakeBody(r, &in) || (in.Number == nil && !in.NotMe) {
		fakeError(w, 400, "invalid_request", "Send a number or notMe.")
		return
	}
	a, ok := f.approvals[r.PathValue("id")]
	if !ok || a.userID != c.user.id {
		fakeError(w, 404, "approval_not_found", "No such request.")
		return
	}
	if a.deviceID == c.device.id {
		fakeError(w, 403, "cannot_approve_own_request", "Approve from another device.")
		return
	}
	if a.status != "pending" {
		fakeError(w, 409, "approval_resolved", "This request was already answered.")
		return
	}
	if f.now().After(a.expires) {
		a.status = "expired"
		fakeError(w, 410, "approval_expired", "This request expired.")
		return
	}
	if in.NotMe || *in.Number != a.right {
		a.status = "denied"
		writeFakeJSON(w, 200, map[string]any{"status": "denied"})
		return
	}
	a.status = "approved"
	writeFakeJSON(w, 200, map[string]any{"status": "approved"})
}
