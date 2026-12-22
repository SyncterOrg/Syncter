package account

import (
	"encoding/json"
	"slices"
)

// auditKeys holds the private audit key of each generation, keyed by
// generation. A reader's copy holds all of them, so a reader added later opens
// the whole history. The copy is sealed to the reader's account public key.
type auditKeys map[int64][]byte

// auditKeyWire is the workspace's current audit key on the server: its public
// half and generation. Null at generation 0.
type auditKeyWire struct {
	Generation int64  `json:"generation"`
	PublicKey  string `json:"publicKey"`
}

// zeroKeys wipes every private key in keys.
func zeroKeys(keys auditKeys) {
	for _, k := range keys {
		zero(k)
	}
}

// sealAuditKeys locks a set of audit private keys to one account public key.
func sealAuditKeys(accountPublicKey string, keys auditKeys) (string, error) {
	raw, err := json.Marshal(keys)
	if err != nil {
		return "", err
	}
	defer zero(raw)
	return sealForDevice(unb64(accountPublicKey), raw)
}

// openAuditKeys opens a reader's copy with this account's private key.
func openAuditKeys(private []byte, wrapped string) (auditKeys, error) {
	raw, err := openFromDevice(private, wrapped)
	if err != nil {
		return nil, err
	}
	defer zero(raw)
	var keys auditKeys
	if err := json.Unmarshal(raw, &keys); err != nil {
		return nil, fail("open_failed")
	}
	return keys, nil
}

// auditPublicKeyLocked reads the workspace's current audit key. Any active
// member may read it, so any device can seal an entry. Generation 0 means
// there is no key yet.
func (s *Service) auditPublicKeyLocked(st *state, id string) (int64, string, error) {
	var resp struct {
		AuditKey *auditKeyWire `json:"auditKey"`
	}
	if err := s.authedWith(st, "GET", wsPath(id, "/audit-key"), nil, &resp); err != nil {
		return 0, "", err
	}
	if resp.AuditKey == nil {
		return 0, "", nil
	}
	return resp.AuditKey.Generation, resp.AuditKey.PublicKey, nil
}

// auditCopyLocked opens this account's audit key copy with the bundle. It
// returns the keys and the copy's generation. A permission_denied error means
// this account may not read the log. A nil result means no copy yet.
func (s *Service) auditCopyLocked(st *state, id string) (auditKeys, int64, error) {
	var resp struct {
		Copy *struct {
			Generation int64  `json:"generation"`
			WrappedKey string `json:"wrappedKey"`
		} `json:"copy"`
	}
	if err := s.authedWith(st, "GET", wsPath(id, "/audit-key/copy"), nil, &resp); err != nil {
		return nil, 0, err
	}
	if resp.Copy == nil {
		return nil, 0, nil
	}
	if s.bundle == nil {
		return nil, 0, fail("bundle_locked")
	}
	priv := unb64(s.bundle.bundle.Account.PrivateKey)
	defer zero(priv)
	keys, err := openAuditKeys(priv, resp.Copy.WrappedKey)
	if err != nil {
		return nil, 0, err
	}
	return keys, resp.Copy.Generation, nil
}

// createAuditKeyLocked makes the workspace's first audit key pair and this
// account's copy of it. Another device that was first wins: a conflict is not
// an error here. A member who may not read the log makes no key.
func (s *Service) createAuditKeyLocked(st *state, id string) error {
	if s.bundle == nil {
		return fail("bundle_locked")
	}
	pub, priv, err := newX25519()
	if err != nil {
		return err
	}
	defer zero(priv)
	copyKeys := auditKeys{1: priv}
	wrapped, err := sealAuditKeys(s.bundle.bundle.Account.PublicKey, copyKeys)
	if err != nil {
		return err
	}
	err = s.authedWith(st, "POST", wsPath(id, "/audit-key"), map[string]string{
		"publicKey":  b64(pub),
		"wrappedKey": wrapped,
	}, nil)
	switch codeOf(err) {
	case "", "generation_conflict", "permission_denied":
		return nil
	}
	return err
}

// roleHoldsLocked returns the role ids of a workspace that hold perm, presets
// and custom roles alike.
func (s *Service) roleHoldsLocked(st *state, id, perm string) (map[string]bool, error) {
	var roles RoleList
	if err := s.authedWith(st, "GET", wsPath(id, "/roles"), nil, &roles); err != nil {
		return nil, err
	}
	out := map[string]bool{}
	for _, r := range append(roles.Presets, roles.Custom...) {
		if slices.Contains(r.Permissions, perm) {
			out[r.ID] = true
		}
	}
	return out, nil
}

// auditReadersLocked lists the active members whose role holds view_audit_log,
// the same set the server counts as readers.
func (s *Service) auditReadersLocked(st *state, id string) ([]Member, error) {
	members, err := s.membersLocked(st, id)
	if err != nil {
		return nil, err
	}
	holders, err := s.roleHoldsLocked(st, id, permViewAuditLog)
	if err != nil {
		return nil, err
	}
	var out []Member
	for _, m := range members {
		if m.Status == workspaceActive && holders[m.Role] {
			out = append(out, m)
		}
	}
	return out, nil
}

// changeAuditKeyLocked makes a new audit key for the current readers. Each
// copy holds every older private key too. A conflict starts again from fresh
// state. A reader without an account key yet, or a device that may not change
// the key, leaves the change for later.
func (s *Service) changeAuditKeyLocked(st *state, id string) error {
	for attempt := 0; ; attempt++ {
		err := s.changeAuditKeyOnce(st, id)
		if codeOf(err) == "generation_conflict" && attempt < keyChangeRetries {
			continue
		}
		switch codeOf(err) {
		case "permission_denied", "member_key_missing":
			return nil
		}
		return err
	}
}

// changeAuditKeyOnce runs one attempt of changeAuditKeyLocked. It does nothing
// unless this device holds the current audit key.
func (s *Service) changeAuditKeyOnce(st *state, id string) error {
	gen, _, err := s.auditPublicKeyLocked(st, id)
	if err != nil || gen == 0 {
		return err
	}
	mine, cur, err := s.auditCopyLocked(st, id)
	if err != nil || mine == nil || cur != gen {
		return err
	}
	defer zeroKeys(mine)
	readers, err := s.auditReadersLocked(st, id)
	if err != nil {
		return err
	}
	pub, priv, err := newX25519()
	if err != nil {
		return err
	}
	defer zero(priv)
	next := auditKeys{gen + 1: priv}
	for g, k := range mine {
		next[g] = slices.Clone(k)
	}
	defer zeroKeys(next)
	copies := make([]map[string]string, 0, len(readers))
	for _, m := range readers {
		if m.AccountPublicKey == "" {
			return fail("member_key_missing")
		}
		wrapped, err := sealAuditKeys(m.AccountPublicKey, next)
		if err != nil {
			return err
		}
		copies = append(copies, map[string]string{"userId": m.UserID, "wrappedKey": wrapped})
	}
	return s.authedWith(st, "PUT", wsPath(id, "/audit-key"), map[string]any{
		"publicKey":  b64(pub),
		"generation": gen,
		"copies":     copies,
	}, nil)
}

// handOutAuditKeysLocked gives every waiting reader a copy of the current audit
// keys. keys must hold the current generation. A reader without an account key
// waits for its first bundle write.
func (s *Service) handOutAuditKeysLocked(st *state, id string, keys auditKeys) error {
	var resp struct {
		Readers []Member `json:"readers"`
	}
	if err := s.authedWith(st, "GET", wsPath(id, "/audit-key/waiting"), nil, &resp); err != nil {
		return err
	}
	for _, r := range resp.Readers {
		if r.AccountPublicKey == "" {
			continue
		}
		wrapped, err := sealAuditKeys(r.AccountPublicKey, keys)
		if err != nil {
			return err
		}
		err = s.authedWith(st, "PUT", wsPath(id, "/audit-key/copies"), map[string]string{
			"userId":     r.UserID,
			"wrappedKey": wrapped,
		}, nil)
		switch codeOf(err) {
		case "":
		case "member_key_missing", "not_reader", "audit_key_missing", "member_not_found":
		default:
			return err
		}
	}
	return nil
}

// syncAuditLocked runs the audit part of a team pass for one active workspace:
// the first reader makes the key, a flagged change runs, waiting readers get
// copies, and queued entries are posted. Only a device that holds the current
// key changes it or hands out copies.
func (s *Service) syncAuditLocked(st *state, ws Workspace) error {
	gen, _, err := s.auditPublicKeyLocked(st, ws.ID)
	if err != nil {
		return err
	}
	if gen == 0 {
		if err := s.createAuditKeyLocked(st, ws.ID); err != nil {
			return err
		}
		if gen, _, err = s.auditPublicKeyLocked(st, ws.ID); err != nil {
			return err
		}
	}
	if gen > 0 {
		mine, cur, err := s.auditCopyLocked(st, ws.ID)
		switch {
		case codeOf(err) == "permission_denied":
			// Not a reader: nothing to hand out or change here.
		case err != nil:
			return err
		case mine != nil && cur == gen:
			if ws.AuditKeyChangeNeeded {
				err = s.changeAuditKeyLocked(st, ws.ID)
			} else {
				err = s.handOutAuditKeysLocked(st, ws.ID, mine)
			}
			zeroKeys(mine)
			if err != nil {
				return err
			}
		default:
			zeroKeys(mine)
		}
	}
	err = s.flushAuditLocked(st, ws.ID)
	if codeOf(err) == "audit_key_missing" {
		// This device cannot post yet; the entries wait for a later pass.
		return nil
	}
	return err
}
