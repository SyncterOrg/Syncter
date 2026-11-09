package main

import (
	"time"

	"gorm.io/gorm"
)

// UserVault stores the client-encrypted vault blob. The server never parses,
// decrypts, or logs Ciphertext; it is opaque bytes supplied by the client.
type UserVault struct {
	ID         string    `gorm:"primaryKey" json:"-"`
	UserID     string    `gorm:"uniqueIndex;not null" json:"-"`
	Ciphertext []byte    `gorm:"type:blob;not null" json:"-"`
	Generation int64     `gorm:"not null" json:"generation"`
	CreatedAt  time.Time `json:"-"`
	UpdatedAt  time.Time `json:"-"`
}

// MFAFactor is the per-account MFA configuration. TOTPSecretEncrypted is
// AES-GCM ciphertext produced with the server data encryption key.
type MFAFactor struct {
	ID                  string    `gorm:"primaryKey" json:"-"`
	UserID              string    `gorm:"uniqueIndex;not null" json:"-"`
	TOTPSecretEncrypted string    `json:"-"`
	TOTPEnabled         bool      `gorm:"default:false" json:"totpEnabled"`
	EmailEnabled        bool      `gorm:"default:false" json:"emailEnabled"`
	CreatedAt           time.Time `json:"-"`
	UpdatedAt           time.Time `json:"-"`
}

func (f *MFAFactor) enabled() bool {
	return f != nil && (f.TOTPEnabled || f.EmailEnabled)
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

// SocialIdentity links an external provider subject to a Syncter user. Tokens
// are never persisted. Email is stored for display/audit only; linking always
// uses provider + subject, never email.
type SocialIdentity struct {
	ID            string    `gorm:"primaryKey" json:"-"`
	Provider      string    `gorm:"uniqueIndex:idx_social_identity_provider_subject;not null" json:"provider"`
	Subject       string    `gorm:"uniqueIndex:idx_social_identity_provider_subject;not null" json:"-"`
	UserID        string    `gorm:"index;not null" json:"-"`
	Email         string    `json:"email"`
	EmailVerified bool      `json:"emailVerified"`
	CreatedAt     time.Time `json:"-"`
	UpdatedAt     time.Time `json:"-"`
}

// migrateAccountModels creates/updates the tables owned by the account, vault,
// MFA, and social-login implementation.
func migrateAccountModels(db *gorm.DB) error {
	return db.AutoMigrate(
		&UserVault{},
		&MFAFactor{},
		&MFARecoveryCode{},
		&AccountOTP{},
		&SocialIdentity{},
	)
}
