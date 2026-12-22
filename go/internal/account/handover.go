package account

// handover is a pending key handover to another device of this account. The
// server lists only the other devices' handovers.
type handover struct {
	ID                string `json:"id"`
	DeviceID          string `json:"deviceId"`
	WrappingPublicKey string `json:"wrappingPublicKey"`
}

// sendHandovers seals the open bundle key for each waiting device of this
// account. It asks nobody: the alerts are the protection. It
// returns how many copies went out. A handover that closed meanwhile is skipped.
func (s *Service) sendHandovers(st *state) (int, error) {
	var resp struct {
		Handovers []handover `json:"handovers"`
	}
	if err := s.authedWith(st, "GET", "/accounts/key-handovers", nil, &resp); err != nil {
		return 0, err
	}
	sent := 0
	for _, h := range resp.Handovers {
		pub := unb64(h.WrappingPublicKey)
		if len(pub) != 32 {
			continue
		}
		sealed, err := sealForDevice(pub, s.bundle.key)
		if err != nil {
			return sent, err
		}
		err = s.authedWith(st, "POST", "/accounts/key-handovers/"+escape(h.ID)+"/copy", map[string]string{
			"wrappedKey": sealed,
		}, nil)
		if err == nil {
			sent++
			continue
		}
		switch codeOf(err) {
		case "handover_resolved", "handover_expired", "handover_not_found":
			continue
		}
		return sent, err
	}
	return sent, nil
}

// receiveHandover opens the bundle on a device that has none open: from the
// cached key, else from its device copy. A device that signed in after a reset
// has neither yet, so it waits (HandoverWait) for another device.
func (s *Service) receiveHandover(st *state) error {
	if s.bundle != nil {
		return nil
	}
	var resp bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
		if codeOf(err) == "bundle_not_found" {
			return nil
		}
		return err
	}
	var key []byte
	switch {
	case st.BundleKey != nil:
		key = append([]byte(nil), st.BundleKey...)
	case resp.DeviceCopy != nil:
		k, err := openFromDevice(st.WrappingPrivateKey, resp.DeviceCopy.WrappedKey)
		if err != nil {
			return fail("bundle_tampered")
		}
		key = k
	default:
		return s.noteHandoverExpiry(st, resp.Handover)
	}
	if err := s.adoptBundle(st, key, resp, false); err != nil {
		return err
	}
	return s.finishHandoverWait(st)
}

// noteHandoverExpiry stores the expiry the server gives for this device's
// handover, when it changed.
func (s *Service) noteHandoverExpiry(st *state, h *handoverExpiry) error {
	if st.HandoverWait == nil || h == nil || (h.ID == st.HandoverWait.ID && h.ExpiresAt == st.HandoverWait.ExpiresAt) {
		return nil
	}
	st.HandoverWait.ID = h.ID
	st.HandoverWait.ExpiresAt = h.ExpiresAt
	return s.saveState(st)
}

// finishHandoverWait makes the password copy from the key kept at sign-in, now
// that the bundle is open. A failed write keeps the key for the next pass.
func (s *Service) finishHandoverWait(st *state) error {
	w := st.HandoverWait
	if w == nil {
		return nil
	}
	sealed, err := sealAEAD(w.PasswordKey, aadPasswordCopy, s.bundle.key)
	if err != nil {
		return err
	}
	if err := s.authedWith(st, "PUT", "/accounts/keys/copies", map[string]any{
		"kind":       "password",
		"wrappedKey": sealed,
		"kdf":        w.KDF,
	}, nil); err != nil {
		return err
	}
	zero(w.PasswordKey)
	st.HandoverWait = nil
	return s.saveState(st)
}

// HandoverNotMe answers "This wasn't me" for a handover. The device that
// received the keys is signed out and wiped on its next connection. The
// answering device must be another device of the account.
func (s *Service) HandoverNotMe(id string) (string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var resp struct {
		DeviceID string `json:"deviceId"`
	}
	if err := s.authed("POST", "/accounts/key-handovers/"+escape(id)+"/not-me", nil, &resp); err != nil {
		return "", err
	}
	return resp.DeviceID, nil
}
