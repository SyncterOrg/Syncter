package account

// AccessToken is a short-lived session token for the server routes the app
// still calls itself. The refresh token never leaves the engine.
type AccessToken struct {
	AccessToken string `json:"accessToken"`
	ServerURL   string `json:"serverUrl"`
	ExpiresAt   int64  `json:"expiresAt"`
}

// AccessToken returns a token valid for at least a minute. An expiring token is
// refreshed first, which rotates the refresh token on this device. Signed out,
// it fails with not_signed_in.
func (s *Service) AccessToken() (AccessToken, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return AccessToken{}, err
	}
	tok, err := s.accessToken(st)
	if err != nil {
		return AccessToken{}, err
	}
	return AccessToken{AccessToken: tok, ServerURL: st.ServerURL, ExpiresAt: s.accessExp}, nil
}
