package main

import (
	"bytes"
	"encoding/base64"
	"encoding/hex"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"sort"
	"strings"
	"time"

	"github.com/go-webauthn/webauthn/protocol"
	"github.com/go-webauthn/webauthn/webauthn"
	"github.com/google/uuid"
	"gorm.io/gorm"
)

// Passkeys and security keys. Each one is a second
// sign-in step. One that can open the keys (WebAuthn PRF) also has a key copy under
// its credential id; the server stores that copy and never the PRF result.

const (
	passkeyCeremonyTTL     = 5 * time.Minute
	passkeyNameMaxLength   = 64
	passkeyPurposeRegister = "register"
	passkeyPurposeUnlock   = "unlock"
	passkeyPurposeSignIn   = "sign_in"
	passkeyRelyingPartyTag = "Syncter"
)

var errPasskeysUnavailable = errors.New("passkeys are not configured")

// passkeyProviders names the authenticators whose AAGUID is well known. Any other
// AAGUID shows no provider. The names are the ones the community AAGUID list
// (passkeydeveloper/passkey-authenticator-aaguids, combined_aaguid.json, commit
// d6ec190a6127 of 2026-12-16) gives for each AAGUID. Check new entries against
// that list before adding them.
var passkeyProviders = map[string]string{
	"fbfc3007-154e-4ecc-8c0b-6e020557d7bd": "Apple Passwords",
	"ea9b8d66-4d01-1d21-3ce4-b6b48cb575d4": "Google Password Manager",
	"fa2b99dc-9e39-4257-8f92-4a30d23c4118": "YubiKey 5 Series with NFC",
}

// passkeyWebAuthn builds the relying party from the server's public address. The
// host is the RP ID, and the address itself is an allowed origin. WEBAUTHN_RP_ID
// replaces the host, and WEBAUTHN_ORIGINS (comma list) adds origins, for the apps.
// An iPhone app answers with the RP ID as its origin, so that one is always allowed.
func passkeyWebAuthn() (*webauthn.WebAuthn, error) {
	rpID := strings.TrimSpace(os.Getenv("WEBAUTHN_RP_ID"))
	var origins []string
	if publicURL := strings.TrimRight(strings.TrimSpace(os.Getenv("SYNC_SERVER_PUBLIC_URL")), "/"); publicURL != "" {
		parsed, err := url.Parse(publicURL)
		if err != nil || parsed.Host == "" {
			return nil, errPasskeysUnavailable
		}
		origins = append(origins, parsed.Scheme+"://"+parsed.Host)
		if rpID == "" {
			rpID = parsed.Hostname()
		}
	}
	for _, origin := range strings.Split(os.Getenv("WEBAUTHN_ORIGINS"), ",") {
		if trimmed := strings.TrimSpace(origin); trimmed != "" {
			origins = append(origins, trimmed)
		}
	}
	if rpID == "" || len(origins) == 0 {
		return nil, errPasskeysUnavailable
	}
	return webauthn.New(&webauthn.Config{
		RPID:          rpID,
		RPDisplayName: passkeyRelyingPartyTag,
		RPOrigins:     append(origins, "https://"+rpID),
		// Some passkey apps, such as KeePassDX, add "credProps" without being asked.
		ExtensionsUnsolicitedOutputPolicy: protocol.UnsolicitedOutputPolicyIgnore,
	})
}

// passkeyServer returns the relying party, or writes the 503 answer.
func (s *SyncServer) passkeyServer(w http.ResponseWriter) (*webauthn.WebAuthn, bool) {
	wa, err := passkeyWebAuthn()
	if err != nil {
		accountWriteError(w, http.StatusServiceUnavailable, "passkeys_unavailable", "Passkeys are not set up on this server.")
		return nil, false
	}
	return wa, true
}

// passkeyUser is the WebAuthn view of an account and its passkeys.
type passkeyUser struct {
	id    string
	email string
	creds []webauthn.Credential
}

func (u passkeyUser) WebAuthnID() []byte                         { return []byte(u.id) }
func (u passkeyUser) WebAuthnName() string                       { return u.email }
func (u passkeyUser) WebAuthnDisplayName() string                { return u.email }
func (u passkeyUser) WebAuthnCredentials() []webauthn.Credential { return u.creds }

// passkeyRows lists the account's passkeys, oldest first.
func (s *SyncServer) passkeyRows(userID string) ([]PasskeyCredential, error) {
	var rows []PasskeyCredential
	err := s.db.Where("user_id = ?", userID).Order("created_at ASC").Find(&rows).Error
	return rows, err
}

// passkeyUserFor loads the account and its credentials. rows and creds line up.
func (s *SyncServer) passkeyUserFor(userID string) (passkeyUser, []PasskeyCredential, error) {
	user, err := s.accountLoadUserByID(userID)
	if err != nil {
		return passkeyUser{}, nil, err
	}
	rows, err := s.passkeyRows(userID)
	if err != nil {
		return passkeyUser{}, nil, err
	}
	creds := make([]webauthn.Credential, 0, len(rows))
	for _, row := range rows {
		var cred webauthn.Credential
		if err := json.Unmarshal([]byte(row.Credential), &cred); err != nil {
			return passkeyUser{}, nil, err
		}
		creds = append(creds, cred)
	}
	return passkeyUser{id: user.ID, email: user.Email, creds: creds}, rows, nil
}

// accountHasPasskeys reports whether the account has a passkey or security key.
func (s *SyncServer) accountHasPasskeys(userID string) (bool, error) {
	var count int64
	err := s.db.Model(&PasskeyCredential{}).Where("user_id = ?", userID).Count(&count).Error
	return count > 0, err
}

// accountTwoStepOn reports whether any second step is on, a passkey included. A
// caller must stop on an error: "off" would let a sign-in skip the second step.
func (s *SyncServer) accountTwoStepOn(userID string, factor *MFAFactor) (bool, error) {
	if factor.enabled() {
		return true, nil
	}
	return s.accountHasPasskeys(userID)
}

// passkeyCredentialIDOf is the id the apps and the key copies use for a credential.
func passkeyCredentialIDOf(raw []byte) string {
	return base64.RawURLEncoding.EncodeToString(raw)
}

func passkeyAAGUIDText(raw []byte) string {
	if len(raw) != 16 {
		return ""
	}
	h := hex.EncodeToString(raw)
	return h[0:8] + "-" + h[8:12] + "-" + h[12:16] + "-" + h[16:20] + "-" + h[20:]
}

// passkeyView is one passkey as the account's apps see it.
type passkeyView struct {
	ID         string  `json:"id"`
	Kind       string  `json:"kind"`
	Name       string  `json:"name"`
	Provider   string  `json:"provider,omitempty"`
	PRFCopy    bool    `json:"prfCopy"`
	CreatedAt  string  `json:"createdAt"`
	LastUsedAt *string `json:"lastUsedAt"`
}

// passkeyViews lists rows with whether each has a key copy (it can open the keys).
func (s *SyncServer) passkeyViews(userID string, rows []PasskeyCredential) ([]passkeyView, error) {
	var subjects []string
	if err := s.db.Model(&KeyCopy{}).Where("user_id = ? AND kind IN ?", userID, []string{keyCopyPasskey, keyCopySecurityKey}).
		Pluck("subject", &subjects).Error; err != nil {
		return nil, err
	}
	copied := make(map[string]bool, len(subjects))
	for _, subject := range subjects {
		copied[subject] = true
	}
	views := make([]passkeyView, 0, len(rows))
	for _, row := range rows {
		views = append(views, passkeyViewOf(row, copied[row.ID]))
	}
	return views, nil
}

func passkeyViewOf(row PasskeyCredential, prfCopy bool) passkeyView {
	view := passkeyView{
		ID:        row.ID,
		Kind:      row.Kind,
		Name:      row.Name,
		Provider:  passkeyProviders[row.AAGUID],
		PRFCopy:   prfCopy,
		CreatedAt: row.CreatedAt.UTC().Format(time.RFC3339),
	}
	if row.LastUsedAt != nil {
		used := row.LastUsedAt.UTC().Format(time.RFC3339)
		view.LastUsedAt = &used
	}
	return view
}

// passkeyStoreCeremony keeps a ceremony until it is used or expires.
func (s *SyncServer) passkeyStoreCeremony(row *PasskeyCeremony) error {
	now := time.Now()
	if err := s.db.Where("expires_at < ?", now).Delete(&PasskeyCeremony{}).Error; err != nil {
		return err
	}
	return s.db.Create(row).Error
}

// passkeyTakeCeremony removes a ceremony of this account and purpose. Only one
// request can take it. It returns nil when there is none.
func (s *SyncServer) passkeyTakeCeremony(userID, purpose, id string) (*PasskeyCeremony, error) {
	var row PasskeyCeremony
	err := s.db.First(&row, "id = ? AND user_id = ? AND purpose = ?", id, userID, purpose).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	result := s.db.Delete(&PasskeyCeremony{}, "id = ?", row.ID)
	if result.Error != nil {
		return nil, result.Error
	}
	if result.RowsAffected != 1 {
		return nil, nil
	}
	return &row, nil
}

// passkeyCeremonyLive reports whether a taken ceremony can still finish.
func passkeyCeremonyLive(row *PasskeyCeremony, now time.Time) bool {
	return !now.After(row.ExpiresAt)
}

func passkeySessionFrom(row *PasskeyCeremony) (webauthn.SessionData, error) {
	var session webauthn.SessionData
	err := json.Unmarshal([]byte(row.SessionData), &session)
	return session, err
}

func passkeyCredentialDescriptors(creds []webauthn.Credential) []protocol.CredentialDescriptor {
	out := make([]protocol.CredentialDescriptor, 0, len(creds))
	for _, cred := range creds {
		out = append(out, protocol.CredentialDescriptor{Type: protocol.PublicKeyCredentialType, CredentialID: cred.ID})
	}
	return out
}

func (s *SyncServer) registerAccountPasskeyRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/accounts/passkeys/register/begin", s.corsMiddleware(s.requireAuth(s.handlePasskeyRegisterBegin)))
	mux.HandleFunc("POST /api/v1/accounts/passkeys/register/finish", s.corsMiddleware(s.requireAuth(s.handlePasskeyRegisterFinish)))
	mux.HandleFunc("GET /api/v1/accounts/passkeys", s.corsMiddleware(s.requireAuth(s.handleListPasskeys)))
	mux.HandleFunc("PATCH /api/v1/accounts/passkeys/{id}", s.corsMiddleware(s.requireAuth(s.handleRenamePasskey)))
	mux.HandleFunc("DELETE /api/v1/accounts/passkeys/{id}", s.corsMiddleware(s.requireAuth(s.handleRemovePasskey)))
	mux.HandleFunc("POST /api/v1/accounts/passkeys/unlock/begin", s.corsMiddleware(s.requireAuth(s.handlePasskeyUnlockBegin)))
	mux.HandleFunc("POST /api/v1/accounts/passkeys/unlock/finish", s.corsMiddleware(s.requireAuth(s.handlePasskeyUnlockFinish)))
	mux.HandleFunc("POST /api/v1/accounts/login/passkey", s.corsMiddleware(s.handlePasskeyLoginBegin))
	mux.HandleFunc("POST /api/v1/accounts/login/passkey/finish", s.corsMiddleware(s.handlePasskeyLoginFinish))
}

type passkeyRegisterBeginRequest struct {
	Kind    string `json:"kind"`
	Name    string `json:"name"`
	PRFSalt string `json:"prfSalt"`
	Code    string `json:"code"`
}

type passkeyRegisterFinishRequest struct {
	CeremonyID string          `json:"ceremonyId"`
	Credential json.RawMessage `json:"credential"`
}

type passkeyRenameRequest struct {
	Name string `json:"name"`
}

type passkeyUnlockFinishRequest struct {
	CeremonyID string          `json:"ceremonyId"`
	Credential json.RawMessage `json:"credential"`
}

type passkeyLoginBeginRequest struct {
	ChallengeToken string `json:"challengeToken"`
}

type passkeyLoginFinishRequest struct {
	ChallengeToken string             `json:"challengeToken"`
	Credential     json.RawMessage    `json:"credential"`
	Device         deviceRegistration `json:"device"`
	DeviceID       string             `json:"deviceId"`
}

// passkeyNameFrom trims and checks a passkey name. It writes the error and returns
// false when the name is not 1 to 64 characters.
func passkeyNameFrom(w http.ResponseWriter, raw string) (string, bool) {
	name, ok := accountNameValid(raw, passkeyNameMaxLength)
	if !ok {
		accountWriteError(w, http.StatusBadRequest, "passkey_name_invalid", "name must be 1 to 64 characters")
		return "", false
	}
	return name, true
}

// handlePasskeyRegisterBegin starts adding a passkey or security key. A PRF salt
// is put in the creation options, so the platform can return the PRF result that
// the engine turns into a key copy.
func (s *SyncServer) handlePasskeyRegisterBegin(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var req passkeyRegisterBeginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	kind := strings.TrimSpace(req.Kind)
	if kind != keyCopyPasskey && kind != keyCopySecurityKey {
		accountWriteError(w, http.StatusBadRequest, "kind_invalid", "kind must be passkey or security_key")
		return
	}
	name, ok := passkeyNameFrom(w, req.Name)
	if !ok {
		return
	}
	var salt []byte
	if req.PRFSalt != "" {
		if !keySaltValid(req.PRFSalt) {
			accountWriteError(w, http.StatusBadRequest, "salt_invalid", "salt must be base64 of 16 to 64 bytes")
			return
		}
		salt, _ = base64.StdEncoding.DecodeString(req.PRFSalt)
	}
	wa, ok := s.passkeyServer(w)
	if !ok {
		return
	}
	user, _, err := s.passkeyUserFor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the passkey")
		return
	}
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	on, ok := s.accountCheckAnotherStep(w, userID, factor, req.Code)
	if !ok {
		return
	}

	selection := protocol.AuthenticatorSelection{UserVerification: protocol.VerificationPreferred}
	if kind == keyCopyPasskey {
		selection.ResidentKey = protocol.ResidentKeyRequirementPreferred
	} else {
		selection.AuthenticatorAttachment = protocol.CrossPlatform
		selection.ResidentKey = protocol.ResidentKeyRequirementDiscouraged
	}
	opts := []webauthn.RegistrationOption{
		webauthn.WithAuthenticatorSelection(selection),
		webauthn.WithConveyancePreference(protocol.PreferNoAttestation),
		webauthn.WithExclusions(passkeyCredentialDescriptors(user.creds)),
	}
	if salt != nil {
		opts = append(opts, webauthn.WithExtensions(webauthn.WithExtensionPRF(protocol.PRFValues{First: salt})))
	}
	creation, session, err := wa.BeginRegistration(user, opts...)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the passkey")
		return
	}
	raw, err := json.Marshal(session)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the passkey")
		return
	}
	now := time.Now()
	row := PasskeyCeremony{
		ID:          uuid.NewString(),
		UserID:      userID,
		Purpose:     passkeyPurposeRegister,
		Kind:        kind,
		Name:        name,
		Proven:      on,
		SessionData: string(raw),
		ExpiresAt:   now.Add(passkeyCeremonyTTL),
		CreatedAt:   now,
	}
	if err := s.passkeyStoreCeremony(&row); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the passkey")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"ceremonyId": row.ID, "options": creation})
}

// handlePasskeyRegisterFinish stores the new credential. The PRF result is not in
// the request body the engine sends here.
func (s *SyncServer) handlePasskeyRegisterFinish(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var req passkeyRegisterFinishRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.CeremonyID == "" || len(req.Credential) == 0 {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "ceremonyId and credential are required")
		return
	}
	ceremony, err := s.passkeyTakeCeremony(userID, passkeyPurposeRegister, req.CeremonyID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to add the passkey")
		return
	}
	if ceremony == nil {
		accountWriteError(w, http.StatusBadRequest, "passkey_ceremony_invalid", "This passkey request is unknown or was already used. Start again.")
		return
	}
	if !passkeyCeremonyLive(ceremony, time.Now()) {
		accountWriteError(w, http.StatusGone, "passkey_expired", "This passkey request expired. Start again.")
		return
	}
	session, err := passkeySessionFrom(ceremony)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to add the passkey")
		return
	}
	wa, ok := s.passkeyServer(w)
	if !ok {
		return
	}
	user, _, err := s.passkeyUserFor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to add the passkey")
		return
	}
	parsed, err := protocol.ParseCredentialCreationResponseBody(bytes.NewReader(req.Credential))
	if err != nil {
		accountWriteError(w, http.StatusBadRequest, "passkey_invalid", "The passkey response could not be read.")
		return
	}
	cred, err := wa.CreateCredential(user, session, parsed)
	if err != nil {
		accountWriteError(w, http.StatusUnauthorized, "passkey_invalid", "This passkey could not be added. Try again.")
		return
	}
	credJSON, err := json.Marshal(cred)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to add the passkey")
		return
	}
	id := passkeyCredentialIDOf(cred.ID)
	var existing PasskeyCredential
	if err := s.db.First(&existing, "id = ?", id).Error; err == nil {
		accountWriteError(w, http.StatusConflict, "passkey_exists", "This passkey is already added")
		return
	}
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	wasOn, err := s.accountTwoStepOn(userID, factor)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	// The ceremony may be from before the first second step was turned on.
	if wasOn && !ceremony.Proven {
		accountWriteError(w, http.StatusBadRequest, "passkey_ceremony_invalid", "Two-step sign-in was turned on since this passkey request. Start again.")
		return
	}
	now := time.Now()
	row := PasskeyCredential{
		ID:         id,
		UserID:     userID,
		Kind:       ceremony.Kind,
		Name:       ceremony.Name,
		AAGUID:     passkeyAAGUIDText(cred.Authenticator.AAGUID),
		Credential: string(credJSON),
		CreatedAt:  now,
		UpdatedAt:  now,
	}
	if err := s.db.Create(&row).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to add the passkey")
		return
	}
	s.logAction(userID, "passkey_added", "Added a passkey or security key")
	if !wasOn {
		s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "on"))
	}
	accountWriteJSON(w, http.StatusCreated, map[string]any{"passkey": passkeyViewOf(row, false)})
}

func (s *SyncServer) handleListPasskeys(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	rows, err := s.passkeyRows(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to read passkeys")
		return
	}
	views, err := s.passkeyViews(userID, rows)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to read passkeys")
		return
	}
	sort.SliceStable(views, func(i, j int) bool { return views[i].CreatedAt < views[j].CreatedAt })
	accountWriteJSON(w, http.StatusOK, map[string]any{"passkeys": views})
}

// passkeyOwned loads one of the account's passkeys by its id.
func (s *SyncServer) passkeyOwned(w http.ResponseWriter, userID, id string) (*PasskeyCredential, bool) {
	var row PasskeyCredential
	err := s.db.First(&row, "id = ? AND user_id = ?", id, userID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusNotFound, "passkey_not_found", "Passkey not found")
		return nil, false
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to read passkeys")
		return nil, false
	}
	return &row, true
}

func (s *SyncServer) handleRenamePasskey(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var req passkeyRenameRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	name, ok := passkeyNameFrom(w, req.Name)
	if !ok {
		return
	}
	row, ok := s.passkeyOwned(w, userID, r.PathValue("id"))
	if !ok {
		return
	}
	if err := s.db.Model(&PasskeyCredential{}).Where("id = ?", row.ID).
		Updates(map[string]any{"name": name, "updated_at": time.Now()}).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to rename the passkey")
		return
	}
	row.Name = name
	views, err := s.passkeyViews(userID, []PasskeyCredential{*row})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to rename the passkey")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"passkey": views[0]})
}

// handleRemovePasskey removes a passkey and its key copy, after a code from a second
// step (see accountCheckSecondStep). The account's other second steps stay as they
// are; when none is left, the recovery codes go too.
func (s *SyncServer) handleRemovePasskey(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	var req accountCodeRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil && !errors.Is(err, io.EOF) {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	row, ok := s.passkeyOwned(w, userID, r.PathValue("id"))
	if !ok {
		return
	}
	factor, err := s.accountLoadMFAFactor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
		return
	}
	if !s.accountCheckSecondStep(w, userID, factor, req.Code) {
		return
	}
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Delete(&PasskeyCredential{}, "id = ? AND user_id = ?", row.ID, userID).Error; err != nil {
			return err
		}
		return tx.Delete(&KeyCopy{}, "user_id = ? AND kind IN ? AND subject = ?", userID,
			[]string{keyCopyPasskey, keyCopySecurityKey}, row.ID).Error
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_delete_failed", "Failed to remove the passkey")
		return
	}
	if s.accountDropSpareRecoveryCodes(userID, factor) {
		s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSourceWithState(s.accountSourceForDevice(accountRequestDeviceID(r)), "off"))
	}
	s.logAction(userID, "passkey_removed", "Removed a passkey or security key")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "id": row.ID})
}

// handlePasskeyUnlockBegin offers the passkeys that have a key copy. Each one's PRF
// salt goes into the request, so the platform evaluates the same PRF input.
func (s *SyncServer) handlePasskeyUnlockBegin(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var bundles int64
	if err := s.db.Model(&KeyBundle{}).Where("user_id = ?", user.ID).Count(&bundles).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the unlock")
		return
	}
	if bundles == 0 {
		accountWriteError(w, http.StatusNotFound, "bundle_not_found", "No key bundle exists for this account")
		return
	}
	wa, ok := s.passkeyServer(w)
	if !ok {
		return
	}
	account, rows, err := s.passkeyUserFor(user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the unlock")
		return
	}
	var copies []KeyCopy
	if err := s.db.Where("user_id = ? AND kind IN ?", user.ID, []string{keyCopyPasskey, keyCopySecurityKey}).
		Find(&copies).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the unlock")
		return
	}
	saltBy := make(map[string]string, len(copies))
	for _, key := range copies {
		saltBy[key.Subject] = key.Salt
	}
	var allowed []webauthn.Credential
	evals := map[string]protocol.PRFValues{}
	for i, row := range rows {
		salt, ok := saltBy[row.ID]
		if !ok {
			continue
		}
		raw, err := base64.StdEncoding.DecodeString(salt)
		if err != nil {
			continue
		}
		allowed = append(allowed, account.creds[i])
		evals[row.ID] = protocol.PRFValues{First: raw}
	}
	if len(allowed) == 0 {
		accountWriteError(w, http.StatusNotFound, "passkey_copy_missing", "No passkey can open the keys on this account")
		return
	}
	scoped := account
	scoped.creds = allowed
	assertion, session, err := wa.BeginLogin(scoped,
		webauthn.WithUserVerification(protocol.VerificationPreferred),
		webauthn.WithAllowedCredentials(passkeyCredentialDescriptors(allowed)),
		webauthn.WithAssertionExtensions(webauthn.WithExtensionPRFByCredential(evals, nil)),
	)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the unlock")
		return
	}
	raw, err := json.Marshal(session)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the unlock")
		return
	}
	now := time.Now()
	row := PasskeyCeremony{
		ID:          uuid.NewString(),
		UserID:      user.ID,
		Purpose:     passkeyPurposeUnlock,
		SessionData: string(raw),
		ExpiresAt:   now.Add(passkeyCeremonyTTL),
		CreatedAt:   now,
	}
	if err := s.passkeyStoreCeremony(&row); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the unlock")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"ceremonyId": row.ID, "options": assertion})
}

// handlePasskeyUnlockFinish checks the assertion. The engine reads the key copy
// after this and opens it with the PRF result it holds.
func (s *SyncServer) handlePasskeyUnlockFinish(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var req passkeyUnlockFinishRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.CeremonyID == "" || len(req.Credential) == 0 {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "ceremonyId and credential are required")
		return
	}
	ceremony, err := s.passkeyTakeCeremony(user.ID, passkeyPurposeUnlock, req.CeremonyID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to unlock")
		return
	}
	if ceremony == nil {
		accountWriteError(w, http.StatusBadRequest, "passkey_ceremony_invalid", "This passkey request is unknown or was already used. Start again.")
		return
	}
	if !passkeyCeremonyLive(ceremony, time.Now()) {
		accountWriteError(w, http.StatusGone, "passkey_expired", "This passkey request expired. Start again.")
		return
	}
	row, ok := s.finishPasskeyAssertion(w, r, user.ID, ceremony, req.Credential, true)
	if !ok {
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "id": row.ID, "kind": row.Kind})
}

// finishPasskeyAssertion checks an assertion for the account and stores its sign
// count and last use. needCopy refuses a passkey without a key copy. It returns
// the passkey, or writes the error and returns false.
func (s *SyncServer) finishPasskeyAssertion(w http.ResponseWriter, r *http.Request, userID string, ceremony *PasskeyCeremony, raw json.RawMessage, needCopy bool) (PasskeyCredential, bool) {
	wa, ok := s.passkeyServer(w)
	if !ok {
		return PasskeyCredential{}, false
	}
	session, err := passkeySessionFrom(ceremony)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to check the passkey")
		return PasskeyCredential{}, false
	}
	parsed, err := protocol.ParseCredentialRequestResponseBody(bytes.NewReader(raw))
	if err != nil {
		accountWriteError(w, http.StatusBadRequest, "passkey_invalid", "The passkey response could not be read.")
		return PasskeyCredential{}, false
	}
	account, rows, err := s.passkeyUserFor(userID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to check the passkey")
		return PasskeyCredential{}, false
	}
	id := passkeyCredentialIDOf(parsed.RawID)
	index := -1
	for i, row := range rows {
		if row.ID == id {
			index = i
			break
		}
	}
	if index < 0 {
		accountWriteError(w, http.StatusForbidden, "passkey_not_found", "This passkey is not on this account.")
		return PasskeyCredential{}, false
	}
	if needCopy {
		var copies int64
		if err := s.db.Model(&KeyCopy{}).Where("user_id = ? AND kind IN ? AND subject = ?", userID,
			[]string{keyCopyPasskey, keyCopySecurityKey}, id).Count(&copies).Error; err != nil || copies == 0 {
			accountWriteError(w, http.StatusNotFound, "copy_not_found", "No key copy for this passkey")
			return PasskeyCredential{}, false
		}
	}
	cred, err := wa.ValidateLogin(account, session, parsed)
	if err != nil {
		accountWriteError(w, http.StatusUnauthorized, "passkey_invalid", "This passkey did not confirm the request.")
		return PasskeyCredential{}, false
	}
	credJSON, err := json.Marshal(cred)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to check the passkey")
		return PasskeyCredential{}, false
	}
	now := time.Now()
	if err := s.db.Model(&PasskeyCredential{}).Where("id = ?", id).
		Updates(map[string]any{"credential": string(credJSON), "last_used_at": now}).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to check the passkey")
		return PasskeyCredential{}, false
	}
	if cred.Authenticator.CloneWarning {
		s.logAction(userID, "passkey_clone_warning", "A passkey reported a sign count that went back")
	}
	return rows[index], true
}

// handlePasskeyLoginBegin starts the passkey second step of a sign-in. The
// challenge token of the sign-in names the account.
func (s *SyncServer) handlePasskeyLoginBegin(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("passkey-login:ip:"+accountRateKey(r), 20, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req passkeyLoginBeginRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	token := strings.TrimSpace(req.ChallengeToken)
	if token == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "challengeToken is required")
		return
	}
	challenge, ok := s.mfaChallengeRow(token)
	if !ok {
		accountWriteError(w, http.StatusUnauthorized, "invalid_challenge", "Invalid or expired challenge")
		return
	}
	if !accountContainsString(challenge.Methods, "passkey") {
		accountWriteError(w, http.StatusBadRequest, "passkey_method_unavailable", "A passkey is not offered for this sign-in")
		return
	}
	wa, ok := s.passkeyServer(w)
	if !ok {
		return
	}
	account, _, err := s.passkeyUserFor(challenge.UserID)
	if err != nil || len(account.creds) == 0 {
		accountWriteError(w, http.StatusBadRequest, "passkey_method_unavailable", "A passkey is not offered for this sign-in")
		return
	}
	assertion, session, err := wa.BeginLogin(account, webauthn.WithUserVerification(protocol.VerificationPreferred))
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the passkey")
		return
	}
	raw, err := json.Marshal(session)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the passkey")
		return
	}
	challengeID := sessionHashToken(token)
	s.db.Delete(&PasskeyCeremony{}, "purpose = ? AND challenge_id = ?", passkeyPurposeSignIn, challengeID)
	now := time.Now()
	row := PasskeyCeremony{
		ID:          uuid.NewString(),
		UserID:      challenge.UserID,
		Purpose:     passkeyPurposeSignIn,
		ChallengeID: challengeID,
		SessionData: string(raw),
		ExpiresAt:   challenge.ExpiresAt,
		CreatedAt:   now,
	}
	if err := s.passkeyStoreCeremony(&row); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "passkey_failed", "Failed to start the passkey")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"options": assertion})
}

// handlePasskeyLoginFinish completes a sign-in with a passkey. A wrong passkey, or
// a reused challenge, counts as a failed attempt on the sign-in.
func (s *SyncServer) handlePasskeyLoginFinish(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("passkey-login-finish:ip:"+accountRateKey(r), 20, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	var req passkeyLoginFinishRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	token := strings.TrimSpace(req.ChallengeToken)
	if token == "" || len(req.Credential) == 0 {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "challengeToken and credential are required")
		return
	}
	deviceName, message := validateDeviceRegistration(req.Device)
	if message != "" {
		accountWriteDeviceError(w, message)
		return
	}
	challenge, ok := s.accountBeginMFAChallenge(token)
	if !ok {
		accountWriteError(w, http.StatusUnauthorized, "invalid_challenge", "Invalid or expired challenge")
		return
	}
	if !accountContainsString(challenge.Methods, "passkey") {
		s.accountFailMFAChallenge(token, challenge)
		accountWriteError(w, http.StatusBadRequest, "passkey_method_unavailable", "A passkey is not offered for this sign-in")
		return
	}
	ceremony := s.passkeyTakeSignInCeremony(challenge.UserID, sessionHashToken(token))
	if ceremony == nil || !passkeyCeremonyLive(ceremony, time.Now()) {
		s.accountFailMFAChallenge(token, challenge)
		accountWriteError(w, http.StatusUnauthorized, "passkey_ceremony_invalid", "This passkey request is unknown, used or expired. Start again.")
		return
	}
	if _, ok := s.finishPasskeyAssertion(w, r, challenge.UserID, ceremony, req.Credential, false); !ok {
		s.accountFailMFAChallenge(token, challenge)
		return
	}
	s.completeMFASignIn(w, r, token, challenge, req.Device, req.DeviceID, deviceName, "login_passkey", "Completed passkey sign-in on a device")
}

// passkeyTakeSignInCeremony removes the sign-in ceremony of a challenge. Only one
// request can take it.
func (s *SyncServer) passkeyTakeSignInCeremony(userID, challengeID string) *PasskeyCeremony {
	var row PasskeyCeremony
	if err := s.db.First(&row, "user_id = ? AND purpose = ? AND challenge_id = ?", userID, passkeyPurposeSignIn, challengeID).Error; err != nil {
		return nil
	}
	result := s.db.Delete(&PasskeyCeremony{}, "id = ?", row.ID)
	if result.Error != nil || result.RowsAffected != 1 {
		return nil
	}
	return &row
}
