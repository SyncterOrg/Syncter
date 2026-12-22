package account

import (
	"sort"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// StartOverCode asks the server to email the code Start over needs.
func (s *Service) StartOverCode() (CodeSentResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	var resp CodeSentResult
	if err := s.authed("POST", "/accounts/keys/start-over/code", nil, &resp); err != nil {
		return CodeSentResult{}, err
	}
	return resp, nil
}

// StartOverInput is the Start over request. MFAMethod and MFACode are sent when
// two-factor sign-in is on.
type StartOverInput struct {
	Code, MFAMethod, MFACode string
}

// StartOverResult carries the new recovery key. It is shown once, and it stays
// unconfirmed until ConfirmRecoveryKeySaved runs.
type StartOverResult struct {
	RecoveryKey            string `json:"recoveryKey"`
	RecoveryKeyUnconfirmed bool   `json:"recoveryKeyUnconfirmed"`
}

// StartOver makes fresh keys beside the old ones, for a device where no way to
// open the keys is left. The server keeps the old bundle and copies as previous
// keys. The device refuses when a key already opens here, so Start over cannot
// replace keys that still work. Whether the other ways are gone (password,
// passkey, recovery key) is the caller's check.
func (s *Service) StartOver(in StartOverInput) (StartOverResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return StartOverResult{}, err
	}
	code := strings.TrimSpace(in.Code)
	if code == "" {
		return StartOverResult{}, fail("code_required")
	}
	var cur bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &cur); err != nil {
		return StartOverResult{}, err
	}
	if cur.DeviceCopy != nil {
		return StartOverResult{}, fail("start_over_not_needed")
	}
	// A key left from before another device started over opens nothing any more.
	if own, err := s.bundleKeyLocked(st); err == nil {
		if _, err := decodeBundle(own, cur.Bundle.Ciphertext); err == nil {
			return StartOverResult{}, fail("start_over_not_needed")
		}
	}

	key, err := randomBytes(32)
	if err != nil {
		return StartOverResult{}, err
	}
	b, err := newBundle()
	if err != nil {
		zero(key)
		return StartOverResult{}, err
	}
	sealed, err := encodeBundle(key, b)
	if err != nil {
		zero(key)
		return StartOverResult{}, err
	}
	recovery, wrapped, err := recoveryCopyFor(key)
	if err != nil {
		zero(key)
		return StartOverResult{}, err
	}
	sealedDevice, err := sealForDevice(st.WrappingPublicKey, key)
	if err != nil {
		zero(key)
		return StartOverResult{}, err
	}

	// Keep the key and the unconfirmed flag before the upload, as createBundle
	// does. After a lost reply the device copy opens the new bundle, and the flag
	// stays: nobody has seen its recovery key.
	prevKey, prevFlag := st.BundleKey, st.RecoveryUnconfirmed
	st.BundleKey = append([]byte(nil), key...)
	st.RecoveryUnconfirmed = true
	if err := s.saveState(st); err != nil {
		zero(key)
		return StartOverResult{}, err
	}
	body := map[string]any{
		"code":             code,
		"ciphertext":       sealed,
		"accountPublicKey": b.Account.PublicKey,
		"recoveryCopy":     map[string]string{"wrappedKey": wrapped},
		"copies": []map[string]string{{
			"kind":       "device",
			"subject":    st.DeviceID,
			"wrappedKey": sealedDevice,
		}},
	}
	if in.MFAMethod != "" {
		body["mfaMethod"] = in.MFAMethod
	}
	if in.MFACode != "" {
		body["mfaCode"] = strings.TrimSpace(in.MFACode)
	}
	var put struct {
		Generation int `json:"generation"`
	}
	if err := s.authedWith(st, "POST", "/accounts/keys/start-over", body, &put); err != nil {
		zero(key)
		st.BundleKey = prevKey
		if !transient(err) {
			st.RecoveryUnconfirmed = prevFlag
		}
		_ = s.saveState(st)
		return StartOverResult{}, err
	}
	if s.bundle != nil {
		zero(s.bundle.key)
	}
	s.bundle = &openBundle{key: key, generation: put.Generation, bundle: b}
	_ = s.rememberPersonalLocked(bundleSave{Bundle: b, Generation: put.Generation, Ciphertext: sealed}, "")
	return StartOverResult{RecoveryKey: recovery, RecoveryKeyUnconfirmed: true}, nil
}

// PreviousKeys describes an earlier bundle that the recovery key opens. The
// bundle itself stays out of this result: it holds secrets. RestoredBackups
// lists the backups whose keys were moved into the current bundle.
type PreviousKeys struct {
	ArchiveID       string   `json:"archiveId"`
	ArchivedAt      string   `json:"archivedAt"`
	BackupCount     int      `json:"backupCount"`
	RestoredBackups []string `json:"restoredBackups"`
}

// TryPreviousRecoveryKey checks a recovery key against the bundles kept by
// Start over. For the first bundle the key opens, it moves the backups it
// holds into the current bundle: their access keys and settings, and any
// storage login the current bundle lacks. Backups the current bundle already
// has keep their current keys. It returns previous_keys_not_found when no
// bundle opens. The bundle must be open, since the merge writes it.
func (s *Service) TryPreviousRecoveryKey(recoveryKey string) (PreviousKeys, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	normalized, err := parseRecoveryKey(recoveryKey)
	if err != nil {
		return PreviousKeys{}, err
	}
	defer zero(normalized)
	st, err := s.requireSession()
	if err != nil {
		return PreviousKeys{}, err
	}
	ck, err := recoveryCopyKey(normalized)
	if err != nil {
		return PreviousKeys{}, err
	}
	defer zero(ck)
	var resp struct {
		Previous []struct {
			ID         string       `json:"id"`
			ArchivedAt string       `json:"archivedAt"`
			Ciphertext string       `json:"ciphertext"`
			Copies     []copyObject `json:"copies"`
		} `json:"previous"`
	}
	if err := s.authedWith(st, "GET", "/accounts/keys/previous", nil, &resp); err != nil {
		return PreviousKeys{}, err
	}
	if s.bundle == nil {
		return PreviousKeys{}, fail("bundle_locked")
	}
	for _, prev := range resp.Previous {
		for _, cp := range prev.Copies {
			if cp.Kind != "recovery" {
				continue
			}
			key, err := openAEAD(ck, aadRecoveryCopy, cp.WrappedKey)
			if err != nil {
				continue
			}
			b, err := decodeBundle(key, prev.Ciphertext)
			zero(key)
			if err != nil {
				return PreviousKeys{}, err
			}
			restored, err := s.mergePreviousLocked(st, b)
			if err != nil {
				return PreviousKeys{}, err
			}
			return PreviousKeys{
				ArchiveID:       prev.ID,
				ArchivedAt:      prev.ArchivedAt,
				BackupCount:     len(keystore.Live(b.BackupKeys)),
				RestoredBackups: restored,
			}, nil
		}
	}
	return PreviousKeys{}, fail("previous_keys_not_found")
}

// mergePreviousLocked copies the backups of an earlier bundle that the current
// bundle lacks into the current bundle. It returns the backup ids it moved. An
// id the current bundle has, live or deleted, keeps its current entry.
func (s *Service) mergePreviousLocked(st *state, old Bundle) ([]string, error) {
	var restored []string
	err := s.updateBundleLocked(st, func(cur *Bundle) error {
		restored = restored[:0]
		for id, entry := range old.BackupKeys {
			if _, ok := cur.BackupKeys[id]; ok || entry.Deleted {
				continue
			}
			cur.BackupKeys[id] = entry
			if setting, ok := old.BackupSettings[id]; ok && !setting.Deleted {
				cur.BackupSettings[id] = setting
			}
			restored = append(restored, id)
		}
		for id, login := range old.StorageLogins {
			if _, ok := cur.StorageLogins[id]; ok || login.Deleted {
				continue
			}
			cur.StorageLogins[id] = login
		}
		return nil
	})
	sort.Strings(restored)
	return restored, err
}
