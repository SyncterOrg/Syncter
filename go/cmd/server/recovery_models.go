package main

import (
	"errors"
	"time"
)

// Cloud Recovery state machine statuses. Only the server writes these values.
const (
	RecoveryStatusRequested = "requested"
	RecoveryStatusVerified  = "verified"
	RecoveryStatusWaiting   = "waiting"
	RecoveryStatusCompleted = "completed"
	RecoveryStatusCancelled = "cancelled"
	RecoveryStatusExpired   = "expired"
)

// Cloud Recovery policy bounds. The delay is per-account and is snapshotted
// into each request so that later policy changes can never shorten a pending
// recovery.
const (
	RecoveryMinDelayHours     = 12
	RecoveryMaxDelayHours     = 72
	RecoveryDefaultDelayHours = 24

	// RecoveryOTPTTL is how long an emailed OTP remains valid.
	RecoveryOTPTTL = 10 * time.Minute

	// RecoveryMaxOTPAttempts is the number of failed OTP submissions before a
	// request is locked and marked expired.
	RecoveryMaxOTPAttempts = 5

	// RecoveryCompletionWindow is how long after executeAfter a verified
	// request can still release the escrow. After this window the request is
	// expired and the user must start over.
	RecoveryCompletionWindow = 24 * time.Hour

	// RecoveryPolicyVersion is stored with every enrollment for audit and
	// future migration. Client-side AAD may bind to this value.
	RecoveryPolicyVersion = "cloud-recovery-v1"

	// RecoveryMaxEscrowBlobBytes bounds the stored client ciphertext. A normal
	// X25519/AES-GCM escrow envelope is a few hundred bytes.
	RecoveryMaxEscrowBlobBytes = 64 << 10

	// RecoveryMaxRequestBodyBytes bounds every public recovery JSON body. It is
	// slightly larger than the escrow limit so the enroll handler can report an
	// oversized blob itself rather than failing at the HTTP decoder.
	RecoveryMaxRequestBodyBytes = RecoveryMaxEscrowBlobBytes + (4 << 10)

	// RecoveryRequestTokenBytes is the entropy of the single-purpose token
	// returned when a request is created. Only its SHA-256 hash is stored.
	RecoveryRequestTokenBytes = 32
)

// RecoveryEnrollment is the opt-in Cloud Recovery enrollment for one account.
// EscrowBlob is ciphertext produced by the client to the KMS public key; the
// server never has a plaintext vault key at rest.
type RecoveryEnrollment struct {
	ID             string    `gorm:"primaryKey;size:64" json:"id"`
	UserID         string    `gorm:"uniqueIndex;not null;size:64" json:"userId"`
	EscrowBlob     string    `gorm:"type:text;not null" json:"-"`
	DelayHours     int       `gorm:"not null;default:24" json:"delayHours"`
	PolicyVersion  string    `gorm:"size:64;not null" json:"policyVersion"`
	ConsentVersion string    `gorm:"size:64;not null;default:''" json:"consentVersion"`
	Enabled        bool      `gorm:"not null;default:false" json:"enabled"`
	CreatedAt      time.Time `json:"createdAt"`
	UpdatedAt      time.Time `json:"updatedAt"`
}

// TableName keeps the table aligned with the escrow specification's
// cloud_recovery_* naming rather than GORM's default recovery_enrollments.
func (RecoveryEnrollment) TableName() string { return "cloud_recovery_enrollments" }

// RecoveryRequest is a single recovery attempt. Only hashes of the OTP and the
// per-request token are stored; the plaintext values exist only in memory and
// in the email/response that authorized them.
type RecoveryRequest struct {
	ID               string     `gorm:"primaryKey;size:64" json:"id"`
	UserID           string     `gorm:"index;not null;size:64" json:"-"`
	EmailHash        string     `gorm:"index;size:64" json:"-"`
	Email            string     `gorm:"size:254" json:"-"`
	Status           string     `gorm:"index;size:32;not null" json:"status"`
	OTPHash          string     `gorm:"size:128" json:"-"`
	OTPSalt          string     `gorm:"size:64" json:"-"`
	OTPExpiresAt     time.Time  `json:"-"`
	Attempts         int        `gorm:"not null;default:0" json:"attempts"`
	DeviceID         string     `gorm:"size:255" json:"deviceId,omitempty"`
	RequestTokenHash string     `gorm:"size:64" json:"-"`
	RequestedAt      time.Time  `json:"requestedAt"`
	ExecuteAfter     time.Time  `json:"executeAfter"`
	VerifiedAt       *time.Time `json:"verifiedAt,omitempty"`
	CompletedAt      *time.Time `json:"completedAt,omitempty"`
	CancelledAt      *time.Time `json:"cancelledAt,omitempty"`
}

// TableName keeps the table aligned with the escrow specification.
func (RecoveryRequest) TableName() string { return "cloud_recovery_requests" }

// RecoveryAudit is an append-only record of recovery security events. Metadata
// is JSON and must never contain OTPs, request tokens, escrow ciphertext, or
// vault keys.
type RecoveryAudit struct {
	ID        string    `gorm:"primaryKey;size:64" json:"id"`
	UserID    string    `gorm:"index;size:64" json:"-"`
	RequestID string    `gorm:"index;size:64" json:"requestId,omitempty"`
	Event     string    `gorm:"index;size:64;not null" json:"event"`
	Metadata  string    `gorm:"type:text" json:"-"`
	CreatedAt time.Time `json:"createdAt"`
}

// TableName keeps the table aligned with the escrow specification.
func (RecoveryAudit) TableName() string { return "cloud_recovery_audits" }

// autoMigrateRecovery creates or updates the Cloud Recovery tables. It is safe
// to call on every startup and does not require the KMS to be configured; the
// recovery endpoints fail closed when the KMS is unavailable.
func (s *SyncServer) autoMigrateRecovery() error {
	if s == nil || s.db == nil {
		return errors.New("recovery: database is not initialized")
	}
	return s.db.AutoMigrate(
		&RecoveryEnrollment{},
		&RecoveryRequest{},
		&RecoveryAudit{},
	)
}

func clampRecoveryDelayHours(hours int) int {
	switch {
	case hours == 0:
		return RecoveryDefaultDelayHours
	case hours < RecoveryMinDelayHours:
		return RecoveryMinDelayHours
	case hours > RecoveryMaxDelayHours:
		return RecoveryMaxDelayHours
	default:
		return hours
	}
}

func recoveryActiveStatuses() []string {
	return []string{RecoveryStatusRequested, RecoveryStatusVerified, RecoveryStatusWaiting}
}
