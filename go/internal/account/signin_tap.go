package account

// "Tap on another device" for a sign-in (second step). The new device asks for a
// tap and shows the number it gets back. When another device of the account
// approves the right number, the sign-in completes with the device method and no
// code. The tap's request id stays in memory with the pending sign-in.

// SignInTapResult is the number the new device shows while it waits.
type SignInTapResult struct {
	Number    string `json:"number"`
	ExpiresIn int    `json:"expiresIn"`
}

// SignInTapStatusResult is the state of the tap: waiting, approved, denied or
// expired.
type SignInTapStatusResult struct {
	Status string `json:"status"`
}

// SignInRequestTap starts a tap for the pending sign-in.
func (s *Service) SignInRequestTap() (SignInTapResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.openedVault(); err != nil {
		return SignInTapResult{}, err
	}
	if s.pending == nil {
		return SignInTapResult{}, fail("no_mfa_pending")
	}
	p := s.pending
	var resp struct {
		RequestID string `json:"requestId"`
		Number    string `json:"number"`
		ExpiresIn int    `json:"expiresIn"`
	}
	err := s.api(p.root).do("POST", "/accounts/login/tap", "", map[string]any{
		"challengeToken": p.challenge,
		"device":         p.keys.registration(p.name, p.platform),
	}, &resp)
	if err != nil {
		return SignInTapResult{}, err
	}
	p.tapID = resp.RequestID
	return SignInTapResult{Number: resp.Number, ExpiresIn: resp.ExpiresIn}, nil
}

// SignInTapStatus reads the state of the pending sign-in's tap.
func (s *Service) SignInTapStatus() (SignInTapStatusResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, err := s.openedVault(); err != nil {
		return SignInTapStatusResult{}, err
	}
	if s.pending == nil {
		return SignInTapStatusResult{}, fail("no_mfa_pending")
	}
	p := s.pending
	if p.tapID == "" {
		return SignInTapStatusResult{}, fail("no_tap_pending")
	}
	var resp SignInTapStatusResult
	err := s.api(p.root).do("POST", "/accounts/login/tap/"+escape(p.tapID)+"/status", "", map[string]any{
		"challengeToken": p.challenge,
	}, &resp)
	if err != nil {
		return SignInTapStatusResult{}, err
	}
	return resp, nil
}
