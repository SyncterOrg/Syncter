package main

import "time"

// WorkspaceSSOConfig is the company sign-in (OIDC) setup of one workspace. The
// client secret is stored encrypted with encryptString and is never returned.
type WorkspaceSSOConfig struct {
	ID            string    `gorm:"primaryKey" json:"-"`
	WorkspaceID   string    `gorm:"uniqueIndex;not null" json:"-"`
	Issuer        string    `gorm:"not null" json:"-"`
	ClientID      string    `gorm:"not null" json:"-"`
	ClientSecret  string    `gorm:"not null" json:"-"`
	RequireSignIn bool      `gorm:"not null;default:false" json:"-"`
	CreatedAt     time.Time `json:"-"`
	UpdatedAt     time.Time `json:"-"`
}

// WorkspaceDomain is an email domain a workspace claims. Company sign-in,
// enforcement and auto-join use a domain only while Verified is true, which
// needs its DNS TXT record to be present. Token is the public value the admin
// publishes; it is not a secret.
type WorkspaceDomain struct {
	ID          string     `gorm:"primaryKey" json:"-"`
	WorkspaceID string     `gorm:"uniqueIndex:idx_workspace_domain;not null" json:"-"`
	Domain      string     `gorm:"uniqueIndex:idx_workspace_domain;index;not null" json:"-"`
	Token       string     `gorm:"not null" json:"-"`
	Verified    bool       `gorm:"index;not null;default:false" json:"-"`
	VerifiedAt  *time.Time `json:"-"`
	CheckedAt   *time.Time `json:"-"`
	// FailedChecks counts failed daily re-checks in a row; the domain unverifies
	// at the third. A DNS error does not count.
	FailedChecks int       `gorm:"not null;default:0" json:"-"`
	CreatedAt    time.Time `json:"-"`
	UpdatedAt    time.Time `json:"-"`
}

// WorkspaceSSOFlow is one company sign-in in progress. StateHash is the hash of
// the state the app sent to the provider; Verifier (PKCE) is encrypted. The
// callback fills Email and Subject from the verified ID token, and the app's
// completion call consumes the row.
type WorkspaceSSOFlow struct {
	StateHash   string `gorm:"primaryKey" json:"-"`
	WorkspaceID string `gorm:"index;not null" json:"-"`
	Nonce       string `gorm:"not null" json:"-"`
	Verifier    string `gorm:"not null" json:"-"`
	Email       string `json:"-"`
	Subject     string `json:"-"`
	ReturnTo    string `json:"-"`
	Verified    bool   `gorm:"not null;default:false" json:"-"`
	// FinishHash is the hash of the one-time code sent back through the browser.
	FinishHash string    `json:"-"`
	ExpiresAt  time.Time `gorm:"index;not null" json:"-"`
	CreatedAt  time.Time `json:"-"`
}
