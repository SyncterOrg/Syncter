package account

// SignInSendEmailCode emails the second-step code of a pending sign-in whose
// account uses email as a second factor. Call it when the person picks "email"
// on the sign-in step; the server limits sends to one per 60 seconds.
func (s *Service) SignInSendEmailCode() (CodeSentResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.pending == nil {
		return CodeSentResult{}, fail("no_mfa_pending")
	}
	p := s.pending
	var resp CodeSentResult
	if err := s.api(p.root).do("POST", "/auth/mfa/email/send", "", map[string]string{"challengeToken": p.challenge}, &resp); err != nil {
		return CodeSentResult{}, err
	}
	return resp, nil
}
