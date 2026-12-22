package main

import "time"

// SocialSignInFlow is one social sign-in in progress. StateHash is the hash of
// the state the app sent to the provider; Verifier (PKCE) is encrypted. The
// callback fills the identity, and the app's completion call consumes the row,
// so any server instance on the same database can finish it.
type SocialSignInFlow struct {
	StateHash string `gorm:"primaryKey" json:"-"`
	Provider  string `gorm:"index;not null" json:"-"`
	Nonce     string `gorm:"not null" json:"-"`
	Verifier  string `gorm:"not null" json:"-"`
	ReturnTo  string `json:"-"`
	// Verified means the provider returned an identity. FinishHash is the hash of
	// the one-time code then sent back through the browser.
	Verified   bool   `gorm:"not null;default:false" json:"-"`
	FinishHash string `json:"-"`
	Subject    string `json:"-"`
	// Email is empty when the provider sent none, which is fine for a
	// returning identity (Apple sends it only the first time).
	Email         string `json:"-"`
	EmailVerified bool   `gorm:"not null;default:false" json:"-"`
	// AppleRevokeToken is Apple's token from an Apple sign-in, encrypted. It moves
	// to the identity when the sign-in completes.
	AppleRevokeToken string    `json:"-"`
	AppleRevokeHint  string    `json:"-"`
	ExpiresAt        time.Time `gorm:"index;not null" json:"-"`
	CreatedAt        time.Time `json:"-"`
}
