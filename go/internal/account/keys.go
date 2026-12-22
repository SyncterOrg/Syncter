package account

import (
	"encoding/json"
	"sort"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// settingBundleCopy is the vault setting that holds this device's copy of the
// personal bundle. The copy is sealed under the bundle key and the vault seals
// the setting again.
const settingBundleCopy = "bundleCopy"

// bundleCopy is the last personal bundle this device read or wrote. Pending
// means changes made while the server was unreachable wait to be written back.
// FetchedAt is when the server last confirmed it (Unix ms).
type bundleCopy struct {
	Generation int    `json:"generation"`
	Ciphertext string `json:"ciphertext"`
	Pending    bool   `json:"pending,omitempty"`
	FetchedAt  int64  `json:"fetchedAt,omitempty"`
}

// bundleCopyMaxAge is how old a copy may be and still answer key reads without
// asking the server. A backup run looks up several keys; this keeps it from
// making a network call for each one.
const bundleCopyMaxAge = 5 * time.Minute

// copyFresh reports whether a copy confirmed at fetchedAt (Unix ms) may still
// answer key reads.
func copyFresh(fetchedAt int64) bool {
	return fetchedAt > 0 && time.Since(time.UnixMilli(fetchedAt)) < bundleCopyMaxAge
}

// copyLoad reads the bundle copy. It returns nil when none is kept.
func (s *Service) copyLoad() (*bundleCopy, error) {
	v, err := s.openedVault()
	if err != nil {
		return nil, err
	}
	raw, ok := v.Setting(settingBundleCopy)
	if !ok {
		return nil, nil
	}
	encoded, err := json.Marshal(raw)
	if err != nil {
		return nil, fail("account_state_invalid")
	}
	var cp bundleCopy
	if err := json.Unmarshal(encoded, &cp); err != nil {
		return nil, fail("account_state_invalid")
	}
	return &cp, nil
}

// copySave writes the bundle copy. A nil copy deletes it.
func (s *Service) copySave(cp *bundleCopy) error {
	v, err := s.openedVault()
	if err != nil {
		return err
	}
	if cp == nil {
		return v.SetSetting(settingBundleCopy, nil)
	}
	raw, err := json.Marshal(cp)
	if err != nil {
		return err
	}
	return v.SetSetting(settingBundleCopy, json.RawMessage(raw))
}

// rememberPersonalLocked keeps a bundle the server holds as this device's copy,
// and as the open bundle when one is open.
func (s *Service) rememberPersonalLocked(saved bundleSave, pending bool) error {
	if s.bundle != nil {
		s.bundle.bundle = saved.Bundle
		s.bundle.generation = saved.Generation
	}
	cur, err := s.copyLoad()
	if err != nil {
		return err
	}
	if cur != nil && cur.Generation == saved.Generation && cur.Ciphertext == saved.Ciphertext && cur.Pending == pending && copyFresh(cur.FetchedAt) {
		return nil
	}
	return s.copySave(&bundleCopy{
		Generation: saved.Generation,
		Ciphertext: saved.Ciphertext,
		Pending:    pending,
		FetchedAt:  time.Now().UnixMilli(),
	})
}

// copyIfFreshLocked returns the personal bundle from this device's copy when the
// copy was confirmed recently and has no pending changes.
func (s *Service) copyIfFreshLocked(st *state) (Bundle, bool) {
	cp, err := s.copyLoad()
	if err != nil || cp == nil || cp.Pending || !copyFresh(cp.FetchedAt) {
		return Bundle{}, false
	}
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return Bundle{}, false
	}
	b, err := decodeBundle(key, cp.Ciphertext)
	if err != nil {
		return Bundle{}, false
	}
	return b, true
}

// bundleKeyLocked returns the personal bundle key: the open bundle's, else the
// one cached in the account setting.
func (s *Service) bundleKeyLocked(st *state) ([]byte, error) {
	if s.bundle != nil {
		return s.bundle.key, nil
	}
	if len(st.BundleKey) == 0 {
		return nil, fail("bundle_locked")
	}
	return st.BundleKey, nil
}

// personalBundleLocked returns the personal bundle for lookups that need only
// its contents: the open bundle, else the copy.
func (s *Service) personalBundleLocked(st *state) (Bundle, error) {
	if s.bundle != nil {
		return s.bundle.bundle, nil
	}
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return Bundle{}, err
	}
	cp, err := s.copyLoad()
	if err != nil {
		return Bundle{}, err
	}
	if cp == nil {
		return Bundle{}, fail("bundle_locked")
	}
	return decodeBundle(key, cp.Ciphertext)
}

// fromCopyLocked answers a read that could not reach the server from the copy.
// Any other failure is returned as it is.
func (s *Service) fromCopyLocked(key []byte, cause error) (Bundle, error) {
	if codeOf(cause) != "network_error" {
		return Bundle{}, cause
	}
	cp, err := s.copyLoad()
	if err != nil || cp == nil {
		return Bundle{}, cause
	}
	return decodeBundle(key, cp.Ciphertext)
}

// mergeInto returns the write-back step: the local entries merge into the
// server bundle, newest change wins, and old deletion markers expire.
func mergeInto(local Bundle) func(*Bundle) error {
	return func(b *Bundle) error {
		now := time.Now()
		b.BackupKeys = keystore.Expire(keystore.Merge(local.BackupKeys, b.BackupKeys), now)
		b.StorageLogins = keystore.Expire(keystore.Merge(local.StorageLogins, b.StorageLogins), now)
		b.BackupSettings = keystore.Expire(keystore.Merge(local.BackupSettings, b.BackupSettings), now)
		b.Documents = keystore.Expire(keystore.Merge(local.Documents, b.Documents), now)
		if local.SignedOutAt > b.SignedOutAt {
			b.SignedOutAt = local.SignedOutAt
		}
		return nil
	}
}

// flushLocked writes pending offline changes back to the server. With nothing
// pending it does nothing. A network failure leaves the changes pending.
func (s *Service) flushLocked(st *state, key []byte) error {
	cp, err := s.copyLoad()
	if err != nil {
		return err
	}
	if cp == nil || !cp.Pending {
		return nil
	}
	local, err := decodeBundle(key, cp.Ciphertext)
	if err != nil {
		return err
	}
	saved, err := s.casBundleLocked(st, key, mergeInto(local))
	if err != nil {
		return err
	}
	return s.rememberPersonalLocked(saved, false)
}

// readPersonalLocked returns the personal bundle: written-back changes first,
// then the server's copy. Offline, it returns the copy this device kept.
func (s *Service) readPersonalLocked(st *state) (Bundle, error) {
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return Bundle{}, err
	}
	if err := s.flushLocked(st, key); err != nil {
		return s.fromCopyLocked(key, err)
	}
	var resp bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
		return s.fromCopyLocked(key, err)
	}
	b, err := decodeBundle(key, resp.Bundle.Ciphertext)
	if err != nil {
		return Bundle{}, err
	}
	// A copy that cannot be saved only costs offline reads; the read still succeeds.
	_ = s.rememberPersonalLocked(bundleSave{Bundle: b, Generation: resp.Bundle.Generation, Ciphertext: resp.Bundle.Ciphertext}, false)
	return b, nil
}

// changePersonalLocked applies mutate to the personal bundle. Offline, the
// change is applied to the copy and kept as pending, to be written back later.
func (s *Service) changePersonalLocked(st *state, mutate func(*Bundle) error) error {
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return err
	}
	if err := s.flushLocked(st, key); err != nil && codeOf(err) != "network_error" {
		return err
	}
	saved, err := s.casBundleLocked(st, key, mutate)
	if err == nil {
		// The server has the change. A failed copy save only costs offline reads.
		_ = s.rememberPersonalLocked(saved, false)
		return nil
	}
	if codeOf(err) != "network_error" {
		return err
	}
	cp, cerr := s.copyLoad()
	if cerr != nil {
		return cerr
	}
	if cp == nil {
		return err
	}
	b, err := decodeBundle(key, cp.Ciphertext)
	if err != nil {
		return err
	}
	if err := mutate(&b); err != nil {
		return err
	}
	sealed, err := encodeBundle(key, b)
	if err != nil {
		return err
	}
	return s.copySave(&bundleCopy{Generation: cp.Generation, Ciphertext: sealed, Pending: true})
}

// readWorkspaceLocked reads a workspace bundle with the team key. Offline, it
// uses the ciphertext cached on this device.
func (s *Service) readWorkspaceLocked(st *state, id string) (Bundle, error) {
	teamKey, err := s.teamKeyFor(st, id)
	if err != nil {
		return Bundle{}, err
	}
	var wk workspaceKeys
	if err := s.authedWith(st, "GET", wsPath(id, "/keys"), nil, &wk); err != nil {
		cached, ok := st.WorkspaceCache[id]
		if codeOf(err) == "network_error" && ok {
			return decodeBundle(teamKey, cached.Ciphertext)
		}
		return Bundle{}, err
	}
	if wk.Bundle == nil {
		return emptyTeamBundle(), nil
	}
	b, err := decodeBundle(teamKey, wk.Bundle.Ciphertext)
	if err != nil {
		return Bundle{}, err
	}
	if err := s.cacheWorkspaceLocked(st, id, wk.Bundle); err != nil {
		return Bundle{}, err
	}
	return b, nil
}

// teamKeyFor returns a workspace's team key from the personal bundle.
func (s *Service) teamKeyFor(st *state, id string) ([]byte, error) {
	b, err := s.personalBundleLocked(st)
	if err != nil {
		return nil, err
	}
	key := unb64(b.TeamKeys[id])
	if len(key) != teamKeyBytes {
		return nil, fail("team_key_missing")
	}
	return key, nil
}

// cacheWorkspaceLocked keeps the ciphertext of a workspace bundle for offline
// reads. It holds no plaintext.
func (s *Service) cacheWorkspaceLocked(st *state, id string, wb *workspaceBundle) error {
	cur, ok := st.WorkspaceCache[id]
	if ok && cur.Generation == wb.Generation && cur.KeyGeneration == wb.KeyGeneration && cur.Ciphertext == wb.Ciphertext && copyFresh(cur.FetchedAt) {
		return nil
	}
	if st.WorkspaceCache == nil {
		st.WorkspaceCache = map[string]cachedWorkspace{}
	}
	st.WorkspaceCache[id] = cachedWorkspace{
		Generation:    wb.Generation,
		KeyGeneration: wb.KeyGeneration,
		Ciphertext:    wb.Ciphertext,
		FetchedAt:     time.Now().UnixMilli(),
	}
	return s.saveState(st)
}

// workspaceCopyLocked returns a workspace bundle from the ciphertext kept on this
// device when it was confirmed recently.
func (s *Service) workspaceCopyLocked(st *state, id string) (Bundle, bool) {
	cached, ok := st.WorkspaceCache[id]
	if !ok || !copyFresh(cached.FetchedAt) {
		return Bundle{}, false
	}
	teamKey, err := s.teamKeyFor(st, id)
	if err != nil {
		return Bundle{}, false
	}
	b, err := decodeBundle(teamKey, cached.Ciphertext)
	if err != nil {
		return Bundle{}, false
	}
	return b, true
}

// changeWorkspaceLocked applies mutate to a workspace bundle and writes it with
// a compare-and-set on the generation. Workspace bundles are written only
// online.
func (s *Service) changeWorkspaceLocked(st *state, id string, mutate func(*Bundle) error) error {
	teamKey, err := s.teamKeyFor(st, id)
	if err != nil {
		return err
	}
	for attempt := 0; ; attempt++ {
		var wk workspaceKeys
		if err := s.authedWith(st, "GET", wsPath(id, "/keys"), nil, &wk); err != nil {
			return err
		}
		b := emptyTeamBundle()
		var gen int64
		if wk.Bundle != nil {
			gen = wk.Bundle.Generation
			b, err = decodeBundle(teamKey, wk.Bundle.Ciphertext)
			if err != nil {
				return err
			}
		}
		if err := mutate(&b); err != nil {
			return err
		}
		sealed, err := encodeBundle(teamKey, b)
		if err != nil {
			return err
		}
		err = s.authedWith(st, "PUT", wsPath(id, "/keys"), map[string]any{
			"ciphertext": sealed,
			"generation": gen,
		}, nil)
		if err == nil {
			// The server has the change. Reading it back refreshes the offline
			// cache; a failure there only leaves the cache older.
			_, _ = s.readWorkspaceLocked(st, id)
			return nil
		}
		if codeOf(err) != "generation_conflict" || attempt >= bundleWriteRetries {
			return err
		}
	}
}

// keysAvailable reports whether the key store can use the account bundle:
// signed in, with the bundle open or its key kept on this device.
func (s *Service) keysAvailable() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil || st == nil || st.RefreshToken == "" {
		return false
	}
	return s.bundle != nil || len(st.BundleKey) > 0
}

// keyDeviceID is this device's ID, or "" when no account is set up.
func (s *Service) keyDeviceID() string {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil || st == nil {
		return ""
	}
	return st.DeviceID
}

// keyWorkspaces lists the workspaces whose team key this device holds.
func (s *Service) keyWorkspaces() []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil || st == nil || st.RefreshToken == "" {
		return nil
	}
	b, err := s.personalBundleLocked(st)
	if err != nil {
		return nil
	}
	ids := make([]string, 0, len(b.TeamKeys))
	for id := range b.TeamKeys {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	return ids
}

// readKeys returns a bundle for the key store. scope "" is the personal bundle.
// With fresh false a recent copy on this device answers; cached reports that.
// fresh true asks the server (a copy still answers when the server is unreachable).
func (s *Service) readKeys(scope string, fresh bool) (b Bundle, cached bool, err error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return Bundle{}, false, err
	}
	if !fresh {
		if scope == "" {
			if b, ok := s.copyIfFreshLocked(st); ok {
				return b, true, nil
			}
		} else if b, ok := s.workspaceCopyLocked(st, scope); ok {
			return b, true, nil
		}
	}
	if scope == "" {
		b, err = s.readPersonalLocked(st)
	} else {
		b, err = s.readWorkspaceLocked(st, scope)
	}
	return b, false, err
}

// DeviceNames maps this account's device IDs to device names. It asks the
// server and keeps the answer; offline it returns the names kept last.
func (s *Service) DeviceNames() map[string]string {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil || st == nil || st.RefreshToken == "" {
		return nil
	}
	var resp struct {
		Devices []Device `json:"devices"`
	}
	if err := s.authedWith(st, "GET", "/accounts/devices", nil, &resp); err == nil {
		names := make(map[string]string, len(resp.Devices))
		for _, d := range resp.Devices {
			names[d.ID] = d.Name
		}
		st.DeviceNames = names
		_ = s.saveState(st)
	}
	out := make(map[string]string, len(st.DeviceNames))
	for id, name := range st.DeviceNames {
		out[id] = name
	}
	return out
}

// changeKeys applies mutate to a bundle for the key store. scope "" is the
// personal bundle.
func (s *Service) changeKeys(scope string, mutate func(*Bundle) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	if scope == "" {
		return s.changePersonalLocked(st, mutate)
	}
	return s.changeWorkspaceLocked(st, scope, mutate)
}

// KeySource returns the account bundle as the key store's source. The key
// store reads and writes through it while the account is signed in.
func KeySource(s *Service) keystore.Source {
	return keySource{s: s}
}

type keySource struct {
	s *Service
}

func (k keySource) Available() bool      { return k.s.keysAvailable() }
func (k keySource) DeviceID() string     { return k.s.keyDeviceID() }
func (k keySource) Workspaces() []string { return k.s.keyWorkspaces() }

func (k keySource) Read(scope string, fresh bool) (keystore.Keys, error) {
	b, cached, err := k.s.readKeys(scope, fresh)
	if err != nil {
		return keystore.Keys{}, keysError(err)
	}
	keys := keysOf(b)
	keys.Cached = cached
	return keys, nil
}

func (k keySource) Change(scope string, mutate func(*keystore.Keys) error) error {
	return keysError(k.s.changeKeys(scope, func(b *Bundle) error {
		keys := keysOf(*b)
		if err := mutate(&keys); err != nil {
			return err
		}
		b.BackupKeys = keys.BackupKeys
		b.StorageLogins = keys.StorageLogins
		b.BackupSettings = keys.BackupSettings
		return nil
	}))
}

// keysOf picks the three entry maps the key store uses. The maps are shared,
// not copied.
func keysOf(b Bundle) keystore.Keys {
	return keystore.Keys{BackupKeys: b.BackupKeys, StorageLogins: b.StorageLogins, BackupSettings: b.BackupSettings}
}

// keysError maps an unreachable server to the key store's offline error. Other
// errors pass through.
func keysError(err error) error {
	if codeOf(err) == "network_error" {
		return keystore.ErrOffline
	}
	return err
}
