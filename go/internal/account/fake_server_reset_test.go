package account

// Fake handlers for password change and reset, and for Start over. The server
// side is not built yet for change and reset (see engine-contract.md, step 5);
// these follow the proposed shapes written there.

import (
	"encoding/base64"
	"fmt"
	"net/http"
	"strings"
	"time"
)

const (
	fakeResetCode     = "222333"
	fakeStartOverCode = "444555"
)

// registerResetRoutes adds the routes for change, reset and Start over.
func (f *fakeServer) registerResetRoutes(m *http.ServeMux) {
	m.HandleFunc("POST /api/v1/accounts/password/reset/code", f.resetCodeSend)
	m.HandleFunc("POST /api/v1/accounts/password/reset", f.resetPassword)
	m.HandleFunc("POST /api/v1/accounts/password/change", f.authRoute(f.changePassword))
	m.HandleFunc("POST /api/v1/accounts/keys/start-over/code", f.authRoute(f.startOverCode))
	m.HandleFunc("POST /api/v1/accounts/keys/start-over", f.authRoute(f.startOver))
	m.HandleFunc("GET /api/v1/accounts/keys/previous", f.authRoute(f.previousKeys))
}

func (f *fakeServer) resetCodeSend(w http.ResponseWriter, r *http.Request) {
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
		u.resetCode = fakeResetCode
	}
	// The same answer for unknown addresses, as the server does.
	writeFakeJSON(w, 200, map[string]any{"success": true, "expiresIn": 600})
}

func (f *fakeServer) resetPassword(w http.ResponseWriter, r *http.Request) {
	var in struct {
		Email     string `json:"email"`
		Code      string `json:"code"`
		SignInKey string `json:"signInKey"`
		KDF       KDF    `json:"kdf"`
		MFAMethod string `json:"mfaMethod"`
		MFACode   string `json:"mfaCode"`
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
	u, ok := f.users[strings.ToLower(strings.TrimSpace(in.Email))]
	if !ok || u.resetCode == "" || in.Code != u.resetCode {
		fakeError(w, 401, "invalid_code", "That code is not right.")
		return
	}
	if u.mfaOn {
		if in.MFACode == "" {
			fakeError(w, 401, "mfa_required", "Enter a two-factor code.")
			return
		}
		if in.MFACode != fakeMFACode {
			fakeError(w, 401, "invalid_code", "That code is not right.")
			return
		}
	}
	u.resetCode = ""
	u.signInKey = key
	u.kdf = in.KDF
	// The password copy was locked with the old password. It goes now.
	delete(u.copies, "password|")
	writeFakeJSON(w, 200, map[string]any{"success": true})
}

func (f *fakeServer) changePassword(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	var in struct {
		CurrentSignInKey string `json:"currentSignInKey"`
		SignInKey        string `json:"signInKey"`
		KDF              KDF    `json:"kdf"`
		PasswordCopy     *struct {
			WrappedKey string `json:"wrappedKey"`
		} `json:"passwordCopy"`
	}
	if !decodeFakeBody(r, &in) || in.PasswordCopy == nil {
		fakeError(w, 400, "invalid_request", "Request body is invalid.")
		return
	}
	cur, err := base64.StdEncoding.DecodeString(in.CurrentSignInKey)
	if err != nil || string(cur) != string(c.user.signInKey) {
		fakeError(w, 401, "invalid_credentials", "Email or password is not right.")
		return
	}
	next, err := base64.StdEncoding.DecodeString(in.SignInKey)
	if err != nil || len(next) != 32 {
		fakeError(w, 400, "sign_in_key_invalid", "sign-in key")
		return
	}
	c.user.signInKey = next
	c.user.kdf = in.KDF
	c.user.copies["password|"] = map[string]any{"kind": "password", "wrappedKey": in.PasswordCopy.WrappedKey, "kdf": in.KDF}
	writeFakeJSON(w, 200, map[string]any{"success": true})
}

func (f *fakeServer) startOverCode(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	if c.user.bundle == nil {
		fakeError(w, 404, "bundle_not_found", "No key bundle exists for this account")
		return
	}
	c.user.startOverCode = fakeStartOverCode
	writeFakeJSON(w, 200, map[string]any{"success": true, "expiresIn": 600})
}

func (f *fakeServer) startOver(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	if !verified(w, c) {
		return
	}
	var in struct {
		Code             string `json:"code"`
		MFAMethod        string `json:"mfaMethod"`
		MFACode          string `json:"mfaCode"`
		Ciphertext       string `json:"ciphertext"`
		AccountPublicKey string `json:"accountPublicKey"`
		RecoveryCopy     *struct {
			WrappedKey string `json:"wrappedKey"`
		} `json:"recoveryCopy"`
		Copies []struct {
			Kind       string `json:"kind"`
			Subject    string `json:"subject"`
			WrappedKey string `json:"wrappedKey"`
		} `json:"copies"`
	}
	if !decodeFakeBody(r, &in) || in.Code == "" {
		fakeError(w, 400, "code_required", "The email code is required")
		return
	}
	if in.RecoveryCopy == nil {
		fakeError(w, 400, "recovery_copy_required", "A recovery copy is required")
		return
	}
	ownDevice := false
	for _, cp := range in.Copies {
		if cp.Kind == "device" && cp.Subject == c.device.id {
			ownDevice = true
		}
	}
	if !ownDevice {
		fakeError(w, 400, "device_copy_required", "Send a device copy for this device")
		return
	}
	if in.Code != c.user.startOverCode {
		fakeError(w, 401, "invalid_code", "Invalid email code")
		return
	}
	c.user.startOverCode = ""
	if c.user.mfaOn && in.MFACode != fakeMFACode {
		fakeError(w, 401, "mfa_required", "Enter a two-factor code from your authenticator app or a recovery code")
		return
	}
	for _, other := range c.user.devices {
		if other == c.device.id {
			continue
		}
		d := f.devices[other]
		if _, held := c.user.copies["device|"+other]; held && !d.revoked {
			fakeError(w, 409, "other_device_signed_in", "Sign out the other devices first")
			return
		}
	}
	// Archive the old bundle and its copies, then replace them.
	archived := []map[string]any{}
	for key, cp := range c.user.copies {
		if strings.HasPrefix(key, "device|") || strings.HasPrefix(key, "recovery|") || strings.HasPrefix(key, "password|") {
			archived = append(archived, cp)
		}
	}
	if c.user.bundle != nil {
		c.user.previous = append([]fakePrevious{{
			id:               fmt.Sprintf("prev-%s", randToken(6)),
			archivedAt:       f.now().UTC().Format(time.RFC3339),
			generation:       c.user.bundle.gen,
			accountPublicKey: c.user.accountKey,
			ciphertext:       c.user.bundle.ciphertext,
			copies:           archived,
		}}, c.user.previous...)
	}
	c.user.copies = map[string]map[string]any{}
	c.user.copies["recovery|"] = map[string]any{"kind": "recovery", "wrappedKey": in.RecoveryCopy.WrappedKey}
	for _, cp := range in.Copies {
		c.user.copies[cp.Kind+"|"+cp.Subject] = map[string]any{"kind": cp.Kind, "subject": cp.Subject, "wrappedKey": cp.WrappedKey}
	}
	gen := 1
	if c.user.bundle != nil {
		gen = c.user.bundle.gen + 1
	}
	c.user.bundle = &fakeBundle{ciphertext: in.Ciphertext, gen: gen}
	c.user.accountKey = in.AccountPublicKey
	writeFakeJSON(w, 200, map[string]any{"success": true, "generation": gen})
}

// fakePrevious is one bundle kept by Start over.
type fakePrevious struct {
	id, archivedAt, ciphertext, accountPublicKey string
	generation                                   int
	copies                                       []map[string]any
}

func (f *fakeServer) previousKeys(w http.ResponseWriter, r *http.Request, c fakeCaller) {
	out := []map[string]any{}
	for _, p := range c.user.previous {
		out = append(out, map[string]any{
			"id": p.id, "archivedAt": p.archivedAt, "generation": p.generation,
			"accountPublicKey": p.accountPublicKey, "ciphertext": p.ciphertext, "copies": p.copies,
		})
	}
	writeFakeJSON(w, 200, map[string]any{"previous": out})
}
