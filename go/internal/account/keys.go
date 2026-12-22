package account

import (
	"encoding/json"
	"math"
	"sort"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// settingUnreadCopies is the vault setting that keeps bundle copies this device can
// no longer open and that still held unsent changes. Nothing reads it; it exists so
// that such a copy is never deleted.
const settingUnreadCopies = "bundleCopiesUnread"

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

// unsent reports whether the copy holds changes that the server's bundle at
// generation may lack: changes made while the server could not be reached, or, when
// the server is behind the copy, everything since the backup it was restored from.
func (cp *bundleCopy) unsent(generation int) bool {
	return cp != nil && (cp.Pending || cp.Generation > generation)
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

// offerCopy marks the bundle copy in d as unsent after a new sign-in on top of an ended
// session, so that the next open of the keys merges it into the server's bundle. The
// session may have ended because the server was restored from an older backup, and other
// devices may have written to it since: its generation does not tell what it lacks. A
// copy the server confirmed longer ago than deletion markers live stays as it is, because
// it would bring back entries whose marker is gone. madeAgain is set when the server lost
// the whole account: the copy is ahead of anything there, whatever its age.
func offerCopy(d *vault.Data, madeAgain bool) error {
	cp, err := decodeCopy(d.Settings[settingBundleCopy])
	if err != nil || cp == nil {
		return err
	}
	if madeAgain {
		cp.Generation = math.MaxInt32
	}
	if madeAgain || time.Since(time.UnixMilli(cp.FetchedAt)) < keystore.MarkerTTL {
		cp.Pending = true
	}
	return putCopy(d, *cp)
}

// copyLoad reads the bundle copy. It returns nil when none is kept.
func (s *Service) copyLoad() (*bundleCopy, error) {
	v, err := s.openedVault()
	if err != nil {
		return nil, err
	}
	raw, _ := v.Setting(settingBundleCopy)
	return decodeCopy(raw)
}

// decodeCopy reads the bundle copy setting's value. It returns nil when there is none.
func decodeCopy(raw any) (*bundleCopy, error) {
	if raw == nil {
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

// putCopy writes the bundle copy into d.
func putCopy(d *vault.Data, cp bundleCopy) error {
	raw, err := json.Marshal(cp)
	if err != nil {
		return err
	}
	d.Settings[settingBundleCopy] = json.RawMessage(raw)
	return nil
}

// rememberPersonalLocked keeps a bundle the server holds as this device's copy,
// and as the open bundle when one is open. sent is the ciphertext of the copy whose
// changes saved already has, or "". A copy with other unsent changes stays as it
// is: the next write to the server takes them along.
func (s *Service) rememberPersonalLocked(saved bundleSave, sent string) error {
	if s.bundle != nil {
		s.bundle.bundle = saved.Bundle
		s.bundle.generation = saved.Generation
	}
	v, err := s.openedVault()
	if err != nil {
		return err
	}
	return v.EditData(func(d *vault.Data) error {
		cur, err := decodeCopy(d.Settings[settingBundleCopy])
		if err != nil {
			return err
		}
		if cur.unsent(saved.Generation) && cur.Ciphertext != sent {
			return vault.ErrNoChange
		}
		if cur != nil && !cur.Pending && cur.Generation == saved.Generation && cur.Ciphertext == saved.Ciphertext && copyFresh(cur.FetchedAt) {
			return vault.ErrNoChange
		}
		return putCopy(d, bundleCopy{
			Generation: saved.Generation,
			Ciphertext: saved.Ciphertext,
			FetchedAt:  time.Now().UnixMilli(),
		})
	})
}

// addUnsentLocked merges the unsent changes of cp into b, the server's bundle at
// generation. A copy that key does not open was sealed under keys this account no
// longer uses; it is put aside, not deleted.
func (s *Service) addUnsentLocked(st *state, key []byte, cp *bundleCopy, generation int, b *Bundle) error {
	local, err := decodeBundle(key, cp.Ciphertext)
	if err != nil {
		return s.setCopyAside(cp)
	}
	if cp.Generation > generation {
		if err := s.addRestoredTeamsLocked(st, local, b); err != nil {
			return err
		}
	}
	return mergeInto(local)(b)
}

// addRestoredTeamsLocked keeps the workspace keys this device knows when the server
// was restored from an older backup. local is this device's bundle and b the
// server's older one. A workspace whose team key changed since then goes back to the
// server's key, so its copy here is sealed again under that one. A workspace the
// server no longer knows has no bundle to write to, so its backups' keys move into
// the personal bundle.
func (s *Service) addRestoredTeamsLocked(st *state, local Bundle, b *Bundle) error {
	for id, old := range local.TeamKeys {
		cached, ok := st.WorkspaceCache[id]
		now := b.TeamKeys[id]
		if !ok || now == old {
			continue
		}
		if now != "" {
			if err := s.resealTeamCopyLocked(st, id, unb64(old), unb64(now)); err != nil {
				return err
			}
			continue
		}
		team, err := decodeBundle(unb64(old), cached.Ciphertext)
		if err != nil {
			continue
		}
		if err := mergeInto(Bundle{
			BackupKeys:     team.BackupKeys,
			StorageLogins:  team.StorageLogins,
			BackupSettings: team.BackupSettings,
		})(b); err != nil {
			return err
		}
	}
	return nil
}

// resealTeamCopyLocked seals this device's copy of workspace id under next, when it
// was sealed under old.
func (s *Service) resealTeamCopyLocked(st *state, id string, old, next []byte) error {
	cached, ok := st.WorkspaceCache[id]
	if !ok {
		return nil
	}
	team, err := decodeBundle(old, cached.Ciphertext)
	if err != nil {
		return nil
	}
	if cached.Ciphertext, err = encodeBundle(next, team); err != nil {
		return err
	}
	st.WorkspaceCache[id] = cached
	return s.saveState(st)
}

// setCopyAside moves the bundle copy cp out of the way without deleting it.
func (s *Service) setCopyAside(cp *bundleCopy) error {
	v, err := s.openedVault()
	if err != nil {
		return err
	}
	return v.EditData(func(d *vault.Data) error {
		cur, err := decodeCopy(d.Settings[settingBundleCopy])
		if err != nil || cur == nil || cur.Ciphertext != cp.Ciphertext {
			return vault.ErrNoChange
		}
		var aside []any
		if raw, err := json.Marshal(d.Settings[settingUnreadCopies]); err == nil {
			_ = json.Unmarshal(raw, &aside)
		}
		d.Settings[settingUnreadCopies] = append(aside, d.Settings[settingBundleCopy])
		delete(d.Settings, settingBundleCopy)
		return nil
	})
}

// hasCopyLocked reports whether this device keeps a copy of the bundle of scope (""
// personal) that can answer without the server.
func (s *Service) hasCopyLocked(st *state, scope string) bool {
	if scope != "" {
		_, ok := st.WorkspaceCache[scope]
		return ok
	}
	cp, err := s.copyLoad()
	return err == nil && cp != nil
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

// copyStandsIn reports whether this device's copies answer for the server after a failed
// call: the server could not be reached, this device's session is over, or the account
// was made again and its address is not confirmed yet.
func copyStandsIn(err error) bool {
	return unreachable(err) || sessionOver(err) || codeOf(err) == "email_unconfirmed"
}

// fromCopyLocked answers a read that got nothing from the server from the copy. A
// failure that the copy does not stand in for is returned as it is.
func (s *Service) fromCopyLocked(key []byte, cause error) (Bundle, error) {
	if !copyStandsIn(cause) {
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
// pending it does nothing. A failure leaves the changes pending.
func (s *Service) flushLocked(st *state, key []byte) error {
	cp, err := s.copyLoad()
	if err != nil || cp == nil || !cp.Pending {
		return err
	}
	_, err = s.casBundleLocked(st, key, nil)
	return err
}

// readPersonalLocked returns the personal bundle from the server, with the changes
// of this device that the server lacks. When the server gives no answer, it returns
// the copy this device kept.
func (s *Service) readPersonalLocked(st *state) (Bundle, error) {
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return Bundle{}, err
	}
	var resp bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
		return s.fromCopyLocked(key, err)
	}
	return s.takePersonalLocked(st, key, resp)
}

// takePersonalLocked opens the bundle the server answered with and keeps it as this
// device's copy. Changes the server lacks are written back first. While that fails
// they stay in the copy, and the result has them all the same.
func (s *Service) takePersonalLocked(st *state, key []byte, resp bundleResp) (Bundle, error) {
	b, err := decodeBundle(key, resp.Bundle.Ciphertext)
	if err != nil {
		return Bundle{}, err
	}
	cp, err := s.copyLoad()
	if err != nil {
		return Bundle{}, err
	}
	if !cp.unsent(resp.Bundle.Generation) {
		// A copy that cannot be saved only costs offline reads; the read still succeeds.
		_ = s.rememberPersonalLocked(bundleSave{Bundle: b, Generation: resp.Bundle.Generation, Ciphertext: resp.Bundle.Ciphertext}, "")
		return b, nil
	}
	saved, err := s.casBundleLocked(st, key, nil)
	if err == nil {
		return saved.Bundle, nil
	}
	if wiped(err) {
		return Bundle{}, err
	}
	if local, derr := decodeBundle(key, cp.Ciphertext); derr == nil {
		if err := mergeInto(local)(&b); err != nil {
			return Bundle{}, err
		}
	}
	if s.bundle != nil {
		s.bundle.bundle = b
		s.bundle.generation = resp.Bundle.Generation
	}
	return b, nil
}

// changePersonalLocked applies mutate to the personal bundle. While the copy stands in
// for the server, the change is applied to the copy and kept as pending, to be written
// back later.
func (s *Service) changePersonalLocked(st *state, mutate func(*Bundle) error) error {
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return err
	}
	_, cause := s.casBundleLocked(st, key, mutate)
	if cause == nil || !copyStandsIn(cause) {
		return cause
	}
	v, err := s.openedVault()
	if err != nil {
		return err
	}
	return v.EditData(func(d *vault.Data) error {
		cp, err := decodeCopy(d.Settings[settingBundleCopy])
		if err != nil {
			return err
		}
		if cp == nil {
			return cause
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
		if s.bundle != nil {
			s.bundle.bundle = b
		}
		return putCopy(d, bundleCopy{Generation: cp.Generation, Ciphertext: sealed, Pending: true, FetchedAt: cp.FetchedAt})
	})
}

// fetchWorkspaceLocked reads a workspace bundle from the server and opens it. It
// never answers from the copy kept on this device.
func (s *Service) fetchWorkspaceLocked(st *state, id string) (Bundle, error) {
	teamKey, err := s.teamKeyFor(st, id)
	if err != nil {
		return Bundle{}, err
	}
	wk, err := s.workspaceKeysLocked(st, id)
	if err != nil {
		return Bundle{}, err
	}
	b, _, err := openWorkspaceBundle(teamKey, wk.Bundle)
	return b, err
}

// readWorkspaceLocked reads a workspace bundle with the team key. When the server
// gives no answer, it uses the ciphertext kept on this device.
func (s *Service) readWorkspaceLocked(st *state, id string) (Bundle, error) {
	teamKey, err := s.teamKeyFor(st, id)
	if err != nil {
		return Bundle{}, err
	}
	wk, err := s.workspaceKeysLocked(st, id)
	if err != nil {
		cached, ok := st.WorkspaceCache[id]
		if ok && copyStandsIn(err) {
			return decodeBundle(teamKey, cached.Ciphertext)
		}
		return Bundle{}, err
	}
	return s.takeWorkspaceLocked(st, id, teamKey, wk.Bundle)
}

// openWorkspaceBundle opens a workspace bundle and returns its generation. A
// workspace without one yet has an empty bundle at generation 0.
func openWorkspaceBundle(teamKey []byte, wb *workspaceBundle) (Bundle, int64, error) {
	if wb == nil {
		return emptyTeamBundle(), 0, nil
	}
	b, err := decodeBundle(teamKey, wb.Ciphertext)
	return b, wb.Generation, err
}

// takeWorkspaceLocked opens the workspace bundle the server answered with and keeps
// it for offline reads. A bundle that does not open is not kept, so the last good one
// stays. A copy here that is ahead of the server means that the server was restored
// from an older backup: the copy is written back when this account's role may, and
// until then it stays and the result has its entries.
func (s *Service) takeWorkspaceLocked(st *state, id string, teamKey []byte, wb *workspaceBundle) (Bundle, error) {
	b, generation, err := openWorkspaceBundle(teamKey, wb)
	if err != nil {
		return Bundle{}, err
	}
	if cached, ok := st.WorkspaceCache[id]; ok && cached.Generation > generation {
		local, err := decodeBundle(teamKey, cached.Ciphertext)
		if err != nil {
			return b, nil
		}
		if err := s.changeWorkspaceLocked(st, id, nil); wiped(err) {
			return Bundle{}, err
		}
		return b, mergeInto(local)(&b)
	}
	if wb == nil {
		return b, nil
	}
	return b, s.cacheWorkspaceLocked(st, id, wb)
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
// online. A copy on this device that is ahead of the server is merged in first
// (see takeWorkspaceLocked). mutate may be nil.
func (s *Service) changeWorkspaceLocked(st *state, id string, mutate func(*Bundle) error) error {
	teamKey, err := s.teamKeyFor(st, id)
	if err != nil {
		return err
	}
	for attempt := 0; ; attempt++ {
		wk, err := s.workspaceKeysLocked(st, id)
		if err != nil {
			return err
		}
		b, generation, err := openWorkspaceBundle(teamKey, wk.Bundle)
		if err != nil {
			return err
		}
		if cached, ok := st.WorkspaceCache[id]; ok && cached.Generation > generation {
			if local, err := decodeBundle(teamKey, cached.Ciphertext); err == nil {
				if err := mergeInto(local)(&b); err != nil {
					return err
				}
			}
		}
		if mutate != nil {
			if err := mutate(&b); err != nil {
				return err
			}
		}
		sealed, err := encodeBundle(teamKey, b)
		if err != nil {
			return err
		}
		var put workspaceBundle
		err = s.authedWith(st, "PUT", wsPath(id, "/keys"), map[string]any{
			"ciphertext": sealed,
			"generation": generation,
		}, &put)
		if err == nil {
			// The server has the change. A failed save here only leaves the offline
			// copy older.
			put.Ciphertext = sealed
			_ = s.cacheWorkspaceLocked(st, id, &put)
			return nil
		}
		if codeOf(err) != "generation_conflict" || attempt >= bundleWriteRetries {
			return err
		}
	}
}

// keysAvailable reports whether the key store can use the account bundle: this
// device has an account, with the bundle open or its key kept here. That is still so
// after the session ended.
func (s *Service) keysAvailable() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil {
		// Only a closed vault means there is no account to ask. When the vault cannot
		// be read now, the call must fail: a key kept beside the account's keys would
		// be a second one.
		return codeOf(err) != "vault_not_open"
	}
	return st != nil && (s.bundle != nil || len(st.BundleKey) > 0)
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
	if err != nil || st == nil {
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
	st, err := s.requireAccount()
	if err != nil {
		return Bundle{}, false, err
	}
	defer s.answerFromCopy(s.hasCopyLocked(st, scope))()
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
	if err != nil || st == nil {
		return nil
	}
	defer s.answerFromCopy(len(st.DeviceNames) > 0)()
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
	st, err := s.requireAccount()
	if err != nil {
		return err
	}
	if scope == "" {
		defer s.answerFromCopy(s.hasCopyLocked(st, scope))()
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
		return keystore.Keys{}, k.keysError(scope, err)
	}
	keys := keysOf(b)
	keys.Cached = cached
	return keys, nil
}

func (k keySource) Change(scope string, mutate func(*keystore.Keys) error) error {
	return k.keysError(scope, k.s.changeKeys(scope, func(b *Bundle) error {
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

// keysError maps a server that gave no answer to the key store's offline error, and
// marks a workspace that wants two-step sign-in. Other errors pass through.
func (k keySource) keysError(scope string, err error) error {
	switch {
	case unreachable(err):
		return keystore.ErrOffline
	case scope != "" && codeOf(err) == "two_factor_required":
		return &keystore.ClosedError{BackupIDs: k.s.knownTeamBackups(scope), Err: err}
	}
	return err
}
