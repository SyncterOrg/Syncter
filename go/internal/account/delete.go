package account

import (
	"crypto/ed25519"
	"encoding/base64"
)

// deleteSignContext prefixes the bytes a device signs to delete its account. It
// matches the server's accountDeleteDomain.
const deleteSignContext = "syncter-account-delete-v1"

// deleteSignature signs one account deletion challenge with the device key.
func deleteSignature(priv ed25519.PrivateKey, deviceID, challenge string) string {
	msg := deleteSignContext + "\n" + deviceID + "\n" + challenge
	return base64.StdEncoding.EncodeToString(ed25519.Sign(priv, []byte(msg)))
}

// BlockingWorkspaces lists the workspaces this account owns that another active
// member still uses. The account cannot be deleted until ownership is handed over.
func (s *Service) BlockingWorkspaces() ([]Workspace, error) {
	list, err := s.ListWorkspaces()
	if err != nil {
		return nil, err
	}
	var userID string
	if err := s.withSession(func(st *state) error { userID = st.UserID; return nil }); err != nil {
		return nil, err
	}
	var blocking []Workspace
	for _, ws := range list {
		if ws.Role != "owner" {
			continue
		}
		members, err := s.ListMembers(ws.ID)
		if err != nil {
			return nil, err
		}
		for _, m := range members {
			if m.Status == "active" && m.UserID != userID {
				blocking = append(blocking, ws)
				break
			}
		}
	}
	return blocking, nil
}

// DeleteAccount deletes the account on the server and clears this device. The
// server needs a fresh challenge signed by this device's key, so a stolen access
// token alone cannot delete the account. Keys stored on this device go with it.
func (s *Service) DeleteAccount() error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	var ch struct {
		Challenge string `json:"challenge"`
	}
	if err := s.api(st.ServerURL).do("POST", "/accounts/session/challenge", "",
		map[string]string{"deviceId": st.DeviceID}, &ch); err != nil {
		return err
	}
	err = s.authedWith(st, "POST", "/accounts/delete", map[string]string{
		"challenge": ch.Challenge,
		"signature": deleteSignature(ed25519.PrivateKey(st.SigningPrivateKey), st.DeviceID, ch.Challenge),
	}, nil)
	if err != nil {
		return err
	}
	return s.clearLocal()
}
