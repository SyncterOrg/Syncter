package account

import (
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

func TestAccessTokenFreshExpiredAndSignedOut(t *testing.T) {
	f := newFakeServer(t)
	path := filepath.Join(t.TempDir(), "syncter-vault.json")
	v, err := vault.CreateWithKey(path, testVaultKey, testVaultKey, nil)
	mustOK(t, err)
	s := NewService(v)
	signUpAndSetup(t, f, s, "access@example.com")

	st, err := s.loadState()
	mustOK(t, err)
	refreshBefore := st.RefreshToken

	first, err := s.AccessToken()
	mustOK(t, err)
	if first.AccessToken == "" || first.ExpiresAt == 0 || first.ServerURL != f.url() {
		t.Fatalf("access token = %+v", first)
	}
	raw, err := json.Marshal(first)
	mustOK(t, err)
	if strings.Contains(string(raw), refreshBefore) {
		t.Fatal("refresh token in the access token output")
	}

	// A fresh token is returned as it is, without a refresh.
	again, err := s.AccessToken()
	mustOK(t, err)
	if again.AccessToken != first.AccessToken {
		t.Fatal("a fresh token was replaced")
	}

	// An expired token is refreshed once: the refresh token rotates once.
	s.accessExp = 0
	expired, err := s.AccessToken()
	mustOK(t, err)
	if expired.AccessToken == first.AccessToken {
		t.Fatal("expired token was not refreshed")
	}
	st, err = s.loadState()
	mustOK(t, err)
	if st.RefreshToken == refreshBefore {
		t.Fatal("refresh token did not rotate")
	}
	if strings.Contains(string(mustJSON(t, expired)), st.RefreshToken) {
		t.Fatal("rotated refresh token in the access token output")
	}

	if _, err := s.SignOutThisDevice(); err != nil {
		t.Fatal(err)
	}
	if _, err := s.AccessToken(); codeOf(err) != "not_signed_in" {
		t.Fatalf("signed out: err = %v, want not_signed_in", err)
	}
}

func mustJSON(t *testing.T, v any) []byte {
	t.Helper()
	raw, err := json.Marshal(v)
	mustOK(t, err)
	return raw
}
