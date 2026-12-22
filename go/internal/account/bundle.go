package account

import (
	"encoding/json"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// bundleVersion is the plaintext layout this build writes. Version 1 (values
// without change times) is still read; each value becomes an entry at time 0.
const bundleVersion = 2

// Bundle is the decrypted key bundle: everything the account keeps on the
// server in locked form. Backup keys, storage logins and backup settings are
// entries with a change time, so offline copies can be merged.
type Bundle struct {
	Version        int               `json:"version"`
	Account        KeyPair           `json:"account"`
	BackupKeys     keystore.Entries  `json:"backupKeys"`
	StorageLogins  keystore.Entries  `json:"storageLogins"`
	BackupSettings keystore.Entries  `json:"backupSettings"`
	TeamKeys       map[string]string `json:"teamKeys"`
	// Documents holds the app's synced documents (settings and sync documents),
	// each one an entry keyed by its document kind. See documents.go.
	Documents keystore.Entries `json:"documents"`
	// SignedOutAt is when another device of the account was last signed out, Unix
	// milliseconds. Personal backup keys older than it are replaced. It merges by
	// the newer time.
	SignedOutAt int64 `json:"signedOutAt,omitempty"`
}

// KeyPair is an X25519 key pair in standard base64.
type KeyPair struct {
	PublicKey  string `json:"publicKey"`
	PrivateKey string `json:"privateKey"`
}

// bundleV1 is the version 1 layout: plain values, no change times.
type bundleV1 struct {
	Version        int                        `json:"version"`
	Account        KeyPair                    `json:"account"`
	BackupKeys     map[string]json.RawMessage `json:"backupKeys"`
	StorageLogins  map[string]json.RawMessage `json:"storageLogins"`
	BackupSettings map[string]json.RawMessage `json:"backupSettings"`
	TeamKeys       map[string]string          `json:"teamKeys"`
}

// entriesOf turns version 1 values into entries at time 0, so any change from
// another device wins over them.
func entriesOf(values map[string]json.RawMessage) keystore.Entries {
	out := keystore.Entries{}
	for id, raw := range values {
		out.Put(id, raw, 0)
	}
	return out
}

// newBundle makes an empty version 1 bundle with a new account key pair.
func newBundle() (Bundle, error) {
	// The account key pair is random, not derived: a copy of the bundle can
	// never reveal it without the bundle key.
	pub, priv, err := newX25519()
	if err != nil {
		return Bundle{}, err
	}
	b := Bundle{
		Version: bundleVersion,
		Account: KeyPair{PublicKey: b64(pub), PrivateKey: b64(priv)},
	}
	b.normalize()
	return b, nil
}

// normalize makes every map non-nil so callers can write without checks.
func (b *Bundle) normalize() {
	if b.BackupKeys == nil {
		b.BackupKeys = keystore.Entries{}
	}
	if b.StorageLogins == nil {
		b.StorageLogins = keystore.Entries{}
	}
	if b.BackupSettings == nil {
		b.BackupSettings = keystore.Entries{}
	}
	if b.TeamKeys == nil {
		b.TeamKeys = map[string]string{}
	}
	if b.Documents == nil {
		b.Documents = keystore.Entries{}
	}
}

// clone returns a deep copy through the JSON form.
func (b Bundle) clone() (Bundle, error) {
	raw, err := json.Marshal(b)
	if err != nil {
		return Bundle{}, err
	}
	var out Bundle
	if err := json.Unmarshal(raw, &out); err != nil {
		return Bundle{}, err
	}
	out.normalize()
	return out, nil
}

// encodeBundle seals the bundle under the bundle key.
func encodeBundle(key []byte, b Bundle) (string, error) {
	plain, err := json.Marshal(b)
	if err != nil {
		return "", err
	}
	defer zero(plain)
	return sealAEAD(key, aadBundle, plain)
}

// decodeBundle opens and parses a sealed bundle. A wrong key, a changed byte
// or a malformed payload is bundle_tampered. A version other than 1 or 2 is
// refused before any field is read.
func decodeBundle(key []byte, sealed string) (Bundle, error) {
	plain, err := openAEAD(key, aadBundle, sealed)
	if err != nil {
		return Bundle{}, fail("bundle_tampered")
	}
	defer zero(plain)
	var probe struct {
		Version int `json:"version"`
	}
	if err := json.Unmarshal(plain, &probe); err != nil {
		return Bundle{}, fail("bundle_tampered")
	}
	var b Bundle
	switch probe.Version {
	case 1:
		var v1 bundleV1
		if err := json.Unmarshal(plain, &v1); err != nil {
			return Bundle{}, fail("bundle_tampered")
		}
		b = Bundle{
			Version:        bundleVersion,
			Account:        v1.Account,
			BackupKeys:     entriesOf(v1.BackupKeys),
			StorageLogins:  entriesOf(v1.StorageLogins),
			BackupSettings: entriesOf(v1.BackupSettings),
			TeamKeys:       v1.TeamKeys,
		}
	case bundleVersion:
		if err := json.Unmarshal(plain, &b); err != nil {
			return Bundle{}, fail("bundle_tampered")
		}
	default:
		return Bundle{}, fail("bundle_version_unsupported")
	}
	b.normalize()
	return b, nil
}

// bundleWriteRetries is how often UpdateBundle re-reads after a conflict.
const bundleWriteRetries = 3

// UpdateBundle applies mutate to the open bundle and writes it back. The write
// is a compare-and-set on the generation: after a conflict the bundle is read
// again and mutate runs on the fresh copy.
func (s *Service) UpdateBundle(mutate func(*Bundle) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.bundle == nil {
		return fail("bundle_locked")
	}
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	return s.updateBundleLocked(st, mutate)
}

// updateBundleLocked is UpdateBundle for callers that hold the service lock and
// an open bundle.
func (s *Service) updateBundleLocked(st *state, mutate func(*Bundle) error) error {
	_, err := s.casBundleLocked(st, s.bundle.key, mutate)
	return err
}

// bundleSave is a bundle as the server now holds it.
type bundleSave struct {
	Bundle     Bundle
	Generation int
	Ciphertext string
}

// casBundleLocked reads the server bundle, applies mutate to a fresh decode and
// writes it back. A generation conflict reads again, up to bundleWriteRetries.
// Changes this device has not sent yet go along with every write, before mutate
// runs, so no write can lose them. The result is kept as this device's copy and as
// the open bundle. mutate may be nil.
func (s *Service) casBundleLocked(st *state, key []byte, mutate func(*Bundle) error) (bundleSave, error) {
	cp, err := s.copyLoad()
	if err != nil {
		return bundleSave{}, err
	}
	for attempt := 0; ; attempt++ {
		var cur bundleResp
		if err := s.authedWith(st, "GET", "/accounts/keys", nil, &cur); err != nil {
			return bundleSave{}, err
		}
		b, err := decodeBundle(key, cur.Bundle.Ciphertext)
		if err != nil {
			return bundleSave{}, err
		}
		sent := ""
		if cp.unsent(cur.Bundle.Generation) {
			if err := s.addUnsentLocked(st, key, cp, cur.Bundle.Generation, &b); err != nil {
				return bundleSave{}, err
			}
			sent = cp.Ciphertext
		}
		if mutate != nil {
			if err := mutate(&b); err != nil {
				return bundleSave{}, err
			}
		}
		sealed, err := encodeBundle(key, b)
		if err != nil {
			return bundleSave{}, err
		}
		var put struct {
			Generation int `json:"generation"`
		}
		err = s.authedWith(st, "PUT", "/accounts/keys", map[string]any{
			"ciphertext": sealed,
			"generation": cur.Bundle.Generation,
		}, &put)
		if err == nil {
			saved := bundleSave{Bundle: b, Generation: put.Generation, Ciphertext: sealed}
			// The server has the change. A copy that cannot be saved only costs
			// offline reads.
			_ = s.rememberPersonalLocked(saved, sent)
			return saved, nil
		}
		if codeOf(err) != "generation_conflict" || attempt >= bundleWriteRetries {
			return bundleSave{}, err
		}
	}
}
