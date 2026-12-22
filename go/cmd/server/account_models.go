package main

import (
	"time"

	"gorm.io/gorm"
)

// MFAFactor is the per-account MFA configuration. TOTPSecretEncrypted is
// AES-GCM ciphertext produced with the server data encryption key.
type MFAFactor struct {
	ID                  string `gorm:"primaryKey" json:"-"`
	UserID              string `gorm:"uniqueIndex;not null" json:"-"`
	TOTPSecretEncrypted string `json:"-"`
	TOTPEnabled         bool   `gorm:"default:false" json:"totpEnabled"`
	EmailEnabled        bool   `gorm:"default:false" json:"emailEnabled"`
	DeviceEnabled       bool   `gorm:"default:false" json:"deviceEnabled"`
	// TOTPLastStep is the 30-second step of the last authenticator code used.
	TOTPLastStep int64     `gorm:"not null;default:0" json:"-"`
	CreatedAt    time.Time `json:"-"`
	UpdatedAt    time.Time `json:"-"`
}

func (f *MFAFactor) enabled() bool {
	return f != nil && (f.TOTPEnabled || f.EmailEnabled || f.DeviceEnabled)
}

// MFARecoveryCode is a single-use fallback code. CodeHash is an HMAC of the
// normalized code bound to its salt and purpose; plaintext is never stored.
type MFARecoveryCode struct {
	ID        string     `gorm:"primaryKey" json:"-"`
	UserID    string     `gorm:"index;not null" json:"-"`
	CodeHash  string     `gorm:"not null" json:"-"`
	Salt      string     `gorm:"not null" json:"-"`
	UsedAt    *time.Time `json:"-"`
	CreatedAt time.Time  `json:"-"`
}

// AccountOTP is a purpose-bound, hashed, short-lived email OTP. It is used for
// email verification, sign-in password reset, and email OTP 2FA. Recovery OTPs
// intentionally do not use this table.
type AccountOTP struct {
	ID          string     `gorm:"primaryKey" json:"-"`
	UserID      string     `gorm:"index:idx_account_otp_user_purpose;not null" json:"-"`
	Purpose     string     `gorm:"index:idx_account_otp_user_purpose;not null" json:"-"`
	CodeHash    string     `gorm:"not null" json:"-"`
	Salt        string     `gorm:"not null" json:"-"`
	ExpiresAt   time.Time  `gorm:"not null" json:"-"`
	Attempts    int        `gorm:"default:0" json:"-"`
	MaxAttempts int        `gorm:"default:5" json:"-"`
	ConsumedAt  *time.Time `json:"-"`
	CreatedAt   time.Time  `json:"-"`
}

// SocialIdentity links an external provider subject to a Syncter user. Provider
// tokens are not kept, except Apple's token (encrypted, only to revoke it when the
// account is deleted). Email is stored for display/audit only; linking always
// uses provider + subject, never email.
type SocialIdentity struct {
	ID               string    `gorm:"primaryKey" json:"-"`
	Provider         string    `gorm:"uniqueIndex:idx_social_identity_provider_subject;not null" json:"provider"`
	Subject          string    `gorm:"uniqueIndex:idx_social_identity_provider_subject;not null" json:"-"`
	UserID           string    `gorm:"index;not null" json:"-"`
	Email            string    `json:"email"`
	EmailVerified    bool      `json:"emailVerified"`
	AppleRevokeToken string    `json:"-"`
	AppleRevokeHint  string    `json:"-"`
	CreatedAt        time.Time `json:"-"`
	UpdatedAt        time.Time `json:"-"`
}

// SessionChallenge is a single-use refresh challenge. Only its hash is stored, so
// any server instance on the same database can check it.
type SessionChallenge struct {
	ID        string    `gorm:"primaryKey" json:"-"` // SHA-256 of the challenge token
	DeviceID  string    `gorm:"not null" json:"-"`
	ExpiresAt time.Time `gorm:"index;not null" json:"-"`
	CreatedAt time.Time `json:"-"`
}

// KeyBundle is the account's key bundle: one opaque ciphertext. The server cannot
// open it. Generation is the compare-and-set token for writes.
type KeyBundle struct {
	ID         string `gorm:"primaryKey" json:"-"`
	UserID     string `gorm:"uniqueIndex;not null" json:"-"`
	Ciphertext []byte `gorm:"not null" json:"-"`
	Generation int64  `gorm:"not null" json:"-"`
	// AccountPublicKey is the X25519 public half of the account key pair, base64.
	// Admins lock team key copies to it.
	AccountPublicKey string    `json:"-"`
	CreatedAt        time.Time `json:"-"`
	UpdatedAt        time.Time `json:"-"`
}

// KeyCopy is the key bundle locked to one unlock method (kind). Subject is the
// device id for device copies, the credential id for passkey and security key
// copies, and empty otherwise. The server cannot open WrappedKey.
type KeyCopy struct {
	ID         string    `gorm:"primaryKey" json:"-"`
	UserID     string    `gorm:"uniqueIndex:idx_key_copy_method;not null" json:"-"`
	Kind       string    `gorm:"uniqueIndex:idx_key_copy_method;not null" json:"-"`
	Subject    string    `gorm:"uniqueIndex:idx_key_copy_method;not null" json:"-"`
	WrappedKey string    `gorm:"not null" json:"-"`
	Salt       string    `json:"-"`
	KDFParams  string    `json:"-"`
	CreatedAt  time.Time `json:"-"`
	UpdatedAt  time.Time `json:"-"`
}

// DeviceApproval asks the account's other devices to approve a new device. Choices
// holds the right number and two decoys in random order; the approver must pick
// the number shown on the new device.
type DeviceApproval struct {
	ID        string    `gorm:"primaryKey" json:"-"`
	UserID    string    `gorm:"index;not null" json:"-"`
	DeviceID  string    `gorm:"index;not null" json:"-"`
	Number    string    `gorm:"not null" json:"-"`
	Choices   string    `gorm:"not null" json:"-"`
	Status    string    `gorm:"index;not null" json:"-"`
	ExpiresAt time.Time `gorm:"index;not null" json:"-"`
	CreatedAt time.Time `json:"-"`
	UpdatedAt time.Time `json:"-"`
}

// SignInTap is one "Tap on another device" request for a sign-in challenge. The
// challenge and the new device's signing key are stored as hashes only, so an
// approved tap works for that challenge and that device alone. The number is kept
// for the check and never logged.
type SignInTap struct {
	ID            string    `gorm:"primaryKey" json:"-"`
	UserID        string    `gorm:"index;not null" json:"-"`
	ChallengeID   string    `gorm:"index;not null" json:"-"` // SHA-256 of the challenge token
	DeviceKeyHash string    `gorm:"not null" json:"-"`       // SHA-256 of the new device's signing key
	DeviceName    string    `gorm:"not null" json:"-"`
	Platform      string    `gorm:"not null" json:"-"`
	City          string    `json:"-"`
	Number        string    `gorm:"not null" json:"-"`
	Choices       string    `gorm:"not null" json:"-"`
	Status        string    `gorm:"index;not null" json:"-"` // pending, approved, denied, used
	ExpiresAt     time.Time `gorm:"index;not null" json:"-"`
	CreatedAt     time.Time `gorm:"index" json:"-"`
	UpdatedAt     time.Time `json:"-"`
}

// MFAChallenge is a pending sign-in step-up after a correct password. Only the
// hash of the token is stored, so any server instance on the same database can
// check it.
type MFAChallenge struct {
	ID        string    `gorm:"primaryKey" json:"-"` // SHA-256 of the challenge token
	UserID    string    `gorm:"index;not null" json:"-"`
	Email     string    `json:"-"`
	Methods   string    `gorm:"not null" json:"-"` // JSON array of method names
	Attempts  int       `gorm:"default:0" json:"-"`
	ExpiresAt time.Time `gorm:"index;not null" json:"-"`
	CreatedAt time.Time `json:"-"`
}

// KeyBundleArchive keeps a key bundle and its copies after Start over replaced
// them. Nothing is deleted: the old keys stay readable with a key copy that is
// still held, such as the recovery key copy. Copies is JSON (archivedKeyCopy).
type KeyBundleArchive struct {
	ID               string    `gorm:"primaryKey" json:"-"`
	UserID           string    `gorm:"index;not null" json:"-"`
	Generation       int64     `gorm:"not null" json:"-"`
	Ciphertext       []byte    `gorm:"not null" json:"-"`
	AccountPublicKey string    `json:"-"`
	Copies           string    `gorm:"not null" json:"-"`
	ArchivedAt       time.Time `gorm:"index;not null" json:"-"`
}

// PasswordChangeGrant lets the device that answered "This wasn't me" set a new
// password once, without the old one. One row per device; UsedAt is set by the use.
type PasswordChangeGrant struct {
	ID        string     `gorm:"primaryKey" json:"-"`
	UserID    string     `gorm:"index;not null" json:"-"`
	DeviceID  string     `gorm:"uniqueIndex;not null" json:"-"`
	ExpiresAt time.Time  `gorm:"not null" json:"-"`
	UsedAt    *time.Time `json:"-"`
	CreatedAt time.Time  `json:"-"`
}

// KeyHandover moves the account's keys to the device that signs in after a password
// reset. Status is awaiting (no device yet), pending (device attached; other devices
// may seal its copy), done (copy stored) or cancelled ("This wasn't me" or superseded).
type KeyHandover struct {
	ID                string    `gorm:"primaryKey" json:"-"`
	UserID            string    `gorm:"index;not null" json:"-"`
	Status            string    `gorm:"index;not null" json:"-"`
	DeviceID          string    `gorm:"index" json:"-"`
	DeviceName        string    `json:"-"`
	Platform          string    `json:"-"`
	WrappingPublicKey string    `json:"-"`
	AttachedAt        time.Time `json:"-"`
	ExpiresAt         time.Time `gorm:"index;not null" json:"-"`
	CreatedAt         time.Time `json:"-"`
	UpdatedAt         time.Time `json:"-"`
}

// AccountAlert is one security event for an account. ActorDeviceID is the device
// that caused it; empty when no device did (a reset). That device does not list it.
type AccountAlert struct {
	ID            string    `gorm:"primaryKey" json:"-"`
	UserID        string    `gorm:"index;not null" json:"-"`
	Kind          string    `gorm:"index;not null" json:"-"`
	ActorDeviceID string    `gorm:"index" json:"-"`
	DeviceName    string    `json:"-"`
	City          string    `json:"-"`
	RefID         string    `json:"-"`
	CreatedAt     time.Time `gorm:"index" json:"-"`
}

// AccountAlertRead records that one device has read an alert.
type AccountAlertRead struct {
	AlertID  string    `gorm:"primaryKey" json:"-"`
	DeviceID string    `gorm:"primaryKey" json:"-"`
	ReadAt   time.Time `json:"-"`
}

// AccountSignInFailure is one wrong sign-in key for an account. Only the recent
// failures count toward the failed sign-in alert.
type AccountSignInFailure struct {
	ID        string    `gorm:"primaryKey" json:"-"`
	UserID    string    `gorm:"index;not null" json:"-"`
	CreatedAt time.Time `gorm:"index" json:"-"`
}

// migrateAccountModels creates/updates the tables owned by the account,
// MFA, and social-login implementation.
func migrateAccountModels(db *gorm.DB) error {
	return db.AutoMigrate(
		&MFAFactor{},
		&MFARecoveryCode{},
		&AccountOTP{},
		&SocialIdentity{},
		&Device{},
		&SessionChallenge{},
		&KeyBundle{},
		&KeyCopy{},
		&KeyBundleArchive{},
		&DeviceApproval{},
		&MFAChallenge{},
		&SignInTap{},
		&Workspace{},
		&WorkspaceMember{},
		&WorkspaceRole{},
		&WorkspacePolicy{},
		&WorkspaceKeyCopy{},
		&WorkspaceAuditKeyCopy{},
		&WorkspaceBundle{},
		&WorkspaceBundleArchive{},
		&WorkspaceInvite{},
		&WorkspaceRemoval{},
		&WorkspaceRestoreRequest{},
		&WorkspaceAuditEntry{},
		&WorkspaceSSOConfig{},
		&WorkspaceDomain{},
		&WorkspaceSSOFlow{},
		&SocialSignInFlow{},
		&AppleRevocation{},
		&KeyHandover{},
		&PasswordChangeGrant{},
		&AccountAlert{},
		&AccountAlertRead{},
		&AccountSignInFailure{},
		&PasskeyCredential{},
		&PasskeyCeremony{},
	)
}

// PasskeyCredential is a passkey or security key of an account. ID is the
// credential id (base64url). Credential holds the go-webauthn credential as JSON:
// its public key and sign count, never the PRF result (that stays on the device).
type PasskeyCredential struct {
	ID         string     `gorm:"primaryKey" json:"-"`
	UserID     string     `gorm:"index;not null" json:"-"`
	Kind       string     `gorm:"index;not null" json:"-"` // passkey or security_key
	Name       string     `gorm:"not null" json:"-"`
	AAGUID     string     `json:"-"`
	Credential string     `gorm:"type:text;not null" json:"-"`
	LastUsedAt *time.Time `json:"-"`
	CreatedAt  time.Time  `json:"-"`
	UpdatedAt  time.Time  `json:"-"`
}

// PasskeyCeremony is one WebAuthn ceremony in progress: a registration, an unlock,
// or a second sign-in step. It is used once. A sign-in step is found by the hash of
// its MFA challenge token.
type PasskeyCeremony struct {
	ID          string    `gorm:"primaryKey" json:"-"`
	UserID      string    `gorm:"index;not null" json:"-"`
	Purpose     string    `gorm:"index;not null" json:"-"` // register, unlock or sign_in
	Kind        string    `json:"-"`
	Name        string    `json:"-"`
	ChallengeID string    `gorm:"index" json:"-"` // SHA-256 of the MFA challenge token (sign_in)
	SessionData string    `gorm:"type:text;not null" json:"-"`
	ExpiresAt   time.Time `gorm:"index;not null" json:"-"`
	CreatedAt   time.Time `json:"-"`
}
