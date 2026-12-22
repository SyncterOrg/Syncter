package keystore

import (
	"encoding/json"
	"errors"
	"strings"
)

// ErrPasswordField is returned for a payload that carries its own "password".
// A caller names the backup by "backupId" and never sends the key.
var ErrPasswordField = errors.New("payload carries a password; send backupId instead")

// FillBackupPassword returns payload with "password" set from the access key
// the store holds for its "backupId". This is how the ID-based operations of the
// web build reach a backup's key. A payload that names no backup comes back
// unchanged. A payload with its own "password" is refused with ErrPasswordField.
// create makes a key first when the backup has none, for a new repository. A
// payload that is not a JSON object comes back unchanged, so the operation
// reports the bad input itself.
func (s *Store) FillBackupPassword(payload string, create bool) (string, error) {
	if strings.TrimSpace(payload) == "" {
		return payload, nil
	}
	var fields map[string]json.RawMessage
	if err := json.Unmarshal([]byte(payload), &fields); err != nil {
		return payload, nil
	}
	if _, has := fields["password"]; has {
		return "", ErrPasswordField
	}
	var id string
	if raw, ok := fields["backupId"]; !ok || json.Unmarshal(raw, &id) != nil || id == "" {
		return payload, nil
	}
	if create && !s.Has(id) {
		if err := s.CreatePassword(id); err != nil {
			return "", err
		}
	}
	pw, err := s.Password(id)
	if err != nil {
		return "", err
	}
	fields["password"], _ = json.Marshal(pw)
	out, err := json.Marshal(fields)
	if err != nil {
		return "", err
	}
	return string(out), nil
}
