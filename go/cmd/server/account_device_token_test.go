package main

import (
	"net/http"
	"net/http/httptest"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v4"
)

// deviceLessTokenForTest signs an access token with no device id, the shape
// older sessions had. The server must refuse it everywhere a token is read.
func (s *accountTestServer) deviceLessTokenForTest(t *testing.T, user *User) string {
	t.Helper()
	claims := Claims{
		UserID: user.ID,
		Email:  user.Email,
		RegisteredClaims: jwt.RegisteredClaims{
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(time.Hour)),
			IssuedAt:  jwt.NewNumericDate(time.Now()),
		},
	}
	token, err := jwt.NewWithClaims(jwt.SigningMethodHS256, claims).SignedString([]byte(s.jwtSecret))
	if err != nil {
		t.Fatalf("sign token: %v", err)
	}
	return token
}

// TestTokenWithoutDeviceIsRefused checks that a valid token with no device id is
// refused as an invalid token by required and optional routes alike.
func TestTokenWithoutDeviceIsRefused(t *testing.T) {
	s := newAccountTestServer(t)
	user, token := s.createUser(t, "no-device@example.com")
	s.markVerifiedForTest(t, "no-device@example.com")
	bare := s.deviceLessTokenForTest(t, user)

	// Optional-auth routes drop a device-less token instead of trusting it.
	var seen string
	optional := s.optionalAuth(func(w http.ResponseWriter, r *http.Request) {
		seen, _ = r.Context().Value("userID").(string)
	})
	optional(httptest.NewRecorder(), requestWithBearer(bare))
	if seen != "" {
		t.Fatal("optional auth trusted a device-less token")
	}
	optional(httptest.NewRecorder(), requestWithBearer(token))
	if seen != user.ID {
		t.Fatalf("optional auth with a device token saw %q, want %s", seen, user.ID)
	}
	if s.accountUserFromRequest(requestWithBearer(bare)) != nil {
		t.Fatal("device-less token accepted by the challenge-or-token check")
	}
	if s.accountUserFromRequest(requestWithBearer(token)) == nil {
		t.Fatal("device token refused by the challenge-or-token check")
	}

	for _, path := range []string{"/api/v1/accounts/devices", "/api/v1/accounts/alerts", "/api/v1/accounts/session/sign-out"} {
		method := http.MethodGet
		if path == "/api/v1/accounts/session/sign-out" {
			method = http.MethodPost
		}
		refused := accountTestDo(t, s.mux, method, path, nil, bare)
		accountTestExpectStatus(t, refused, http.StatusUnauthorized)
		if accountTestMap(t, refused)["error"] != "Invalid token" {
			t.Fatalf("%s with a device-less token: %s", path, refused.Body.String())
		}
		accountTestExpectStatus(t, accountTestDo(t, s.mux, method, path, nil, token), http.StatusOK)
	}

}

func requestWithBearer(token string) *http.Request {
	request := httptest.NewRequest(http.MethodGet, "http://syncter.test/", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	return request
}
