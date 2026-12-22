package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"net/http"
	"testing"
	"time"
)

// TestSessionChallengeSharedAcrossInstances runs two server instances on one
// database. A challenge issued by one must be usable on the other, once.
func TestSessionChallengeSharedAcrossInstances(t *testing.T) {
	first := newAccountTestServer(t)
	second := newAccountTestServerWithDB(t, first.db)

	device := newSessionTestDevice(t, "Phone")
	session := first.signUpForTest(t, "shared@example.com", device, sessionTestSignInKey(t))
	deviceID := sessionDeviceID(t, session)
	refreshToken := sessionString(t, session, "refreshToken")

	challenge := first.challengeForTest(t, deviceID)
	signature := base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(sessionRefreshDomain+"\n"+deviceID+"\n"+challenge)))
	body := map[string]any{"deviceId": deviceID, "refreshToken": refreshToken, "challenge": challenge, "signature": signature}

	accountTestExpectStatus(t, accountTestDo(t, second.mux, http.MethodPost, "/api/v1/accounts/session/refresh", body, ""), http.StatusOK)
	again := accountTestDo(t, first.mux, http.MethodPost, "/api/v1/accounts/session/refresh", body, "")
	accountTestExpectStatus(t, again, http.StatusUnauthorized)
	if accountTestMap(t, again)["code"] != "challenge_invalid" {
		t.Fatalf("challenge used on two instances: %s", again.Body.String())
	}
}

// TestExpiredSessionChallengesAreRemoved checks that creating a challenge clears
// rows whose time has passed, and keeps live ones.
func TestExpiredSessionChallengesAreRemoved(t *testing.T) {
	s := newAccountTestServer(t)
	stale := SessionChallenge{ID: "stale-row", DeviceID: "d", ExpiresAt: time.Now().Add(-time.Minute)}
	if err := s.db.Create(&stale).Error; err != nil {
		t.Fatalf("insert stale challenge: %v", err)
	}

	live := s.challengeForTest(t, "11111111-1111-1111-1111-111111111111")
	var staleCount, liveCount int64
	s.db.Model(&SessionChallenge{}).Where("id = ?", "stale-row").Count(&staleCount)
	s.db.Model(&SessionChallenge{}).Where("id = ?", sessionHashToken(live)).Count(&liveCount)
	if staleCount != 0 {
		t.Fatalf("expired challenge row still stored")
	}
	if liveCount != 1 {
		t.Fatalf("live challenge row count = %d, want 1", liveCount)
	}
}

// TestSessionChallengeStoresOnlyHash keeps the challenge token out of the database.
func TestSessionChallengeStoresOnlyHash(t *testing.T) {
	s := newAccountTestServer(t)
	token := s.challengeForTest(t, "22222222-2222-2222-2222-222222222222")
	var row SessionChallenge
	if err := s.db.First(&row, "id = ?", token).Error; err == nil {
		t.Fatal("challenge token stored in plain text")
	}
	if err := s.db.First(&row, "id = ?", sessionHashToken(token)).Error; err != nil {
		t.Fatalf("hashed challenge not stored: %v", err)
	}
}
