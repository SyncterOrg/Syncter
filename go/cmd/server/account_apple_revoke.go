package main

import (
	"context"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net/http"
	"net/url"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// An Apple sign-in gives the server a token. The server keeps it encrypted only so
// it can revoke it at Apple when the account is deleted. Apple's client secret
// must still be valid then: it expires after at most six months.

const (
	appleRevokeGiveUpAfter = 7 * 24 * time.Hour
	appleRevokeFirstDelay  = time.Hour
	appleRevokeMaxDelay    = 24 * time.Hour
	appleRevokeHintRefresh = "refresh_token"
	appleRevokeHintAccess  = "access_token"
)

// AppleRevocation is an Apple token waiting to be revoked after its account was
// deleted. It names no account. Token is encrypted.
type AppleRevocation struct {
	ID        string    `gorm:"primaryKey" json:"-"`
	Token     string    `gorm:"not null" json:"-"`
	Hint      string    `gorm:"not null" json:"-"`
	Attempts  int       `gorm:"not null;default:0" json:"-"`
	NextTryAt time.Time `gorm:"index;not null" json:"-"`
	CreatedAt time.Time `gorm:"index;not null" json:"-"`
}

// appleRevokeTokenFor picks the token to revoke from an Apple exchange: the refresh
// token, or the access token when Apple gave no refresh token.
func appleRevokeTokenFor(tokens socialTokenSet) (string, string) {
	if tokens.RefreshToken != "" {
		return tokens.RefreshToken, appleRevokeHintRefresh
	}
	if tokens.AccessToken != "" {
		return tokens.AccessToken, appleRevokeHintAccess
	}
	return "", ""
}

// appleConfigured reports whether Apple sign-in is set up. Nothing is kept or sent
// for Apple without it.
func appleConfigured() bool {
	_, err := socialConfigFor(socialProviderApple)
	return err == nil
}

// socialKeepAppleToken stores the Apple token of a completed sign-in on the
// identity. A later Apple sign-in replaces it.
func (s *SyncServer) socialKeepAppleToken(identityID string, flow *SocialSignInFlow) {
	if flow.Provider != socialProviderApple || flow.AppleRevokeToken == "" {
		return
	}
	if err := s.db.Model(&SocialIdentity{}).Where("id = ?", identityID).Updates(map[string]any{
		"apple_revoke_token": flow.AppleRevokeToken,
		"apple_revoke_hint":  flow.AppleRevokeHint,
	}).Error; err != nil {
		log.Printf("[apple-revoke] keep token failed: %v", err)
	}
}

// appleKeepRevocations moves the Apple tokens of an account's identities into
// pending revocations, before the identities are deleted. It runs inside the
// deletion's transaction, so the token survives even if the revocation itself fails.
// onlyUnverified leaves out the identities whose address Apple verified.
func appleKeepRevocations(tx *gorm.DB, userID string, onlyUnverified bool, now time.Time) ([]string, error) {
	if !appleConfigured() {
		return nil, nil
	}
	var identities []SocialIdentity
	query := tx.Where("user_id = ? AND provider = ? AND apple_revoke_token <> ''", userID, socialProviderApple)
	if onlyUnverified {
		query = query.Where("email_verified = ?", false)
	}
	if err := query.Find(&identities).Error; err != nil {
		return nil, err
	}
	ids := make([]string, 0, len(identities))
	for _, identity := range identities {
		row := AppleRevocation{
			ID:        uuid.NewString(),
			Token:     identity.AppleRevokeToken,
			Hint:      identity.AppleRevokeHint,
			NextTryAt: now,
			CreatedAt: now,
		}
		if err := tx.Create(&row).Error; err != nil {
			return nil, err
		}
		ids = append(ids, row.ID)
	}
	return ids, nil
}

// appleRevokeNow tries a pending revocation right after the deletion. A failure
// keeps the row for the periodic pass and never changes the deletion's answer.
func (s *SyncServer) appleRevokeNow(id string) {
	var row AppleRevocation
	if err := s.db.First(&row, "id = ?", id).Error; err != nil {
		return
	}
	s.appleRevokeAttempt(&row)
}

// appleRevokeAttempt sends one revocation. Success removes the row; a failure
// counts the attempt and sets the next try with backoff.
func (s *SyncServer) appleRevokeAttempt(row *AppleRevocation) {
	err := s.appleRevokeStored(row)
	if err == nil {
		if err := s.db.Delete(&AppleRevocation{}, "id = ?", row.ID).Error; err != nil {
			log.Printf("[apple-revoke] remove done revocation failed: %v", err)
		}
		return
	}
	row.Attempts++
	next := time.Now().Add(appleRevokeBackoff(row.Attempts))
	if err := s.db.Model(&AppleRevocation{}).Where("id = ?", row.ID).
		Updates(map[string]any{"attempts": row.Attempts, "next_try_at": next}).Error; err != nil {
		log.Printf("[apple-revoke] save attempt failed: %v", err)
	}
	log.Printf("[apple-revoke] attempt %d failed, next try %s: %v", row.Attempts, next.UTC().Format(time.RFC3339), err)
}

func (s *SyncServer) appleRevokeStored(row *AppleRevocation) error {
	token, err := s.decryptString(row.Token)
	if err != nil {
		return fmt.Errorf("decrypt kept token: %w", err)
	}
	return appleRevoke(context.Background(), token, row.Hint)
}

// appleRevokeBackoff doubles the wait after each failed attempt, up to a day.
func appleRevokeBackoff(attempts int) time.Duration {
	delay := appleRevokeFirstDelay
	for i := 1; i < attempts && delay < appleRevokeMaxDelay; i++ {
		delay *= 2
	}
	if delay > appleRevokeMaxDelay {
		delay = appleRevokeMaxDelay
	}
	return delay
}

// appleRevoke asks Apple to revoke one token. Apple's 400 invalid_grant means the
// token is already gone, which is the same as revoked.
func appleRevoke(ctx context.Context, token, hint string) error {
	cfg, err := socialConfigFor(socialProviderApple)
	if err != nil {
		return err
	}
	form := url.Values{}
	form.Set("client_id", cfg.ClientID)
	form.Set("client_secret", cfg.ClientSecret)
	form.Set("token", token)
	form.Set("token_type_hint", hint)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, appleRevokeEndpoint(), strings.NewReader(form.Encode()))
	if err != nil {
		return fmt.Errorf("create revoke request: %w", err)
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	resp, err := socialHTTPClient.Do(req)
	if err != nil {
		return fmt.Errorf("apple revoke request: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode == http.StatusOK {
		return nil
	}
	var payload map[string]any
	_ = json.NewDecoder(io.LimitReader(resp.Body, 1<<16)).Decode(&payload)
	if code, _ := payload["error"].(string); resp.StatusCode == http.StatusBadRequest && code == "invalid_grant" {
		return nil
	}
	return fmt.Errorf("apple revoke returned %d", resp.StatusCode)
}

// sweepAppleRevocations runs from the hourly cleanup. It drops revocations older
// than seven days and sends the others that are due.
func (s *SyncServer) sweepAppleRevocations() {
	now := time.Now()
	res := s.db.Where("created_at < ?", now.Add(-appleRevokeGiveUpAfter)).Delete(&AppleRevocation{})
	if res.Error != nil {
		log.Printf("[apple-revoke] drop old revocations failed: %v", res.Error)
		return
	}
	if res.RowsAffected > 0 {
		log.Printf("[apple-revoke] gave up on %d revocation(s) after 7 days", res.RowsAffected)
	}
	if !appleConfigured() {
		return
	}
	var due []AppleRevocation
	if err := s.db.Where("next_try_at <= ?", now).Find(&due).Error; err != nil {
		log.Printf("[apple-revoke] read pending revocations failed: %v", err)
		return
	}
	for i := range due {
		s.appleRevokeAttempt(&due[i])
	}
}
