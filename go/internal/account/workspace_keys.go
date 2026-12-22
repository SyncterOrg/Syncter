package account

import (
	"bytes"
	"slices"
	"sort"
	"time"
)

// teamKeyBytes is the size of a workspace team key.
const teamKeyBytes = 32

// keyChangeRetries bounds how often a team key change starts again from fresh
// state after a conflict.
const keyChangeRetries = 3

// workspaceKeys is GET /workspaces/{id}/keys: the workspace bundle and this
// account's team key copy. Either can be null.
type workspaceKeys struct {
	Bundle *workspaceBundle `json:"bundle"`
	Copy   *workspaceCopy   `json:"copy"`
}

type workspaceBundle struct {
	Generation    int64  `json:"generation"`
	KeyGeneration int64  `json:"keyGeneration"`
	Ciphertext    string `json:"ciphertext"`
}

type workspaceCopy struct {
	KeyGeneration int64  `json:"keyGeneration"`
	WrappedKey    string `json:"wrappedKey"`
}

// cachedWorkspace is the last workspace bundle this device read. It holds only
// ciphertext, sealed under the team key. Removal drops it.
type cachedWorkspace struct {
	Generation    int64  `json:"generation"`
	KeyGeneration int64  `json:"keyGeneration"`
	Ciphertext    string `json:"ciphertext"`
	// FetchedAt is when the server last sent this bundle (Unix ms). Key reads
	// use the copy only for a short time after that.
	FetchedAt int64 `json:"fetchedAt,omitempty"`
}

// TeamSyncResult says what one pass over the workspaces changed on this device.
// It holds ids only, never keys.
type TeamSyncResult struct {
	Opened    []string `json:"opened"`
	HandedOut int      `json:"handedOut"`
	Rotated   []string `json:"rotated"`
	Removed   []string `json:"removed"`
	// RemovedBackupIDs are the backups of the removed workspaces that this device knew.
	RemovedBackupIDs []string `json:"removedBackupIds"`
	// Blocked lists the team key changes that cannot run yet. Until they do, a member
	// who was removed could still use the old key.
	Blocked []BlockedKeyChange `json:"blocked"`
}

// BlockedKeyChange is a team key change that waits for members who have not set up
// their keys. Members holds their email addresses.
type BlockedKeyChange struct {
	WorkspaceID string   `json:"workspaceId"`
	Members     []string `json:"members"`
}

func (s *Service) workspaceKeysLocked(st *state, id string) (workspaceKeys, error) {
	var keys workspaceKeys
	err := s.authedWith(st, "GET", wsPath(id, "/keys"), nil, &keys)
	return keys, err
}

func (s *Service) membersLocked(st *state, id string) ([]Member, error) {
	var resp struct {
		Members []Member `json:"members"`
	}
	err := s.authedWith(st, "GET", wsPath(id, "/members"), nil, &resp)
	return resp.Members, err
}

// emptyTeamBundle is the first workspace bundle: no backups, logins or settings.
func emptyTeamBundle() Bundle {
	b := Bundle{Version: bundleVersion}
	b.normalize()
	return b
}

// teamKey returns the team key of a workspace from the open bundle.
func (s *Service) teamKey(id string) ([]byte, error) {
	if s.bundle == nil {
		return nil, fail("bundle_locked")
	}
	key := unb64(s.bundle.bundle.TeamKeys[id])
	if len(key) != teamKeyBytes {
		return nil, fail("team_key_missing")
	}
	return key, nil
}

// setTeamKey stores a workspace team key in the personal bundle.
func (s *Service) setTeamKey(st *state, id string, key []byte) error {
	return s.updateBundleLocked(st, func(b *Bundle) error {
		b.TeamKeys[id] = b64(key)
		return nil
	})
}

// putTeamCopy locks the team key to one member's account public key and uploads
// the copy. The server checks that the member may receive it, and that keyGeneration
// is still the current team key: another device may have changed it meanwhile.
func (s *Service) putTeamCopy(st *state, id, userID, accountPublicKey string, key []byte, keyGeneration int64) error {
	sealed, err := sealForDevice(unb64(accountPublicKey), key)
	if err != nil {
		return err
	}
	return s.authedWith(st, "PUT", wsPath(id, "/keys/copies"), map[string]any{
		"userId":        userID,
		"wrappedKey":    sealed,
		"keyGeneration": keyGeneration,
	}, nil)
}

// setUpTeamKeyLocked makes the first team key of a workspace this account owns: the
// key, the empty bundle and the owner's own copy. It goes on where an earlier attempt
// stopped: keys is what the server has already. A bundle that the key kept here does
// not open belongs to somebody else's key, so nothing is done then.
func (s *Service) setUpTeamKeyLocked(st *state, ws Workspace, keys workspaceKeys) error {
	key, err := s.teamKey(ws.ID)
	if err != nil {
		if keys.Bundle != nil {
			return nil
		}
		if key, err = randomBytes(teamKeyBytes); err != nil {
			return err
		}
		// The key is kept before the upload, so the next attempt finds it here.
		if err := s.setTeamKey(st, ws.ID, key); err != nil {
			return err
		}
	}
	defer zero(key)
	if keys.Bundle != nil {
		if _, err := decodeBundle(key, keys.Bundle.Ciphertext); err != nil {
			return nil
		}
	} else {
		sealed, err := encodeBundle(key, emptyTeamBundle())
		if err != nil {
			return err
		}
		if err := s.authedWith(st, "PUT", wsPath(ws.ID, "/keys"), map[string]any{
			"ciphertext": sealed,
			"generation": 0,
		}, nil); err != nil {
			return err
		}
	}
	return s.putTeamCopy(st, ws.ID, st.UserID, s.bundle.bundle.Account.PublicKey, key, ws.KeyGeneration)
}

// CreateWorkspace makes a workspace and its team key. This account becomes the
// owner, and its own team key copy is made at once. When only the key set-up failed,
// the workspace exists all the same: it is returned as waiting, and the next team
// pass finishes the set-up.
func (s *Service) CreateWorkspace(name string) (Workspace, error) {
	n, err := checkWorkspaceName(name)
	if err != nil {
		return Workspace{}, err
	}
	var out Workspace
	err = s.withSession(func(st *state) error {
		if s.bundle == nil {
			return fail("bundle_locked")
		}
		var resp struct {
			Workspace Workspace `json:"workspace"`
		}
		if err := s.authedWith(st, "POST", "/workspaces", map[string]string{"name": n}, &resp); err != nil {
			return err
		}
		out = resp.Workspace
		if err := s.setUpTeamKeyLocked(st, out, workspaceKeys{}); wiped(err) || sessionOver(err) {
			return err
		} else if err != nil {
			out.WaitingForTeam = true
			return nil
		}
		// The creator reads the log from the start. A failure here is retried by
		// the next pass, which makes the key when it is missing.
		_ = s.createAuditKeyLocked(st, out.ID)
		s.recordAuditLocked(st, out.ID, auditEntry{Kind: auditOther, Action: actWorkspaceCreated})
		return nil
	})
	return out, err
}

// openTeamCopy opens a team key copy with this account's private key.
func (s *Service) openTeamCopy(wrapped string) ([]byte, error) {
	if s.bundle == nil {
		return nil, fail("bundle_locked")
	}
	key, err := openFromDevice(unb64(s.bundle.bundle.Account.PrivateKey), wrapped)
	if err != nil {
		return nil, err
	}
	if len(key) != teamKeyBytes {
		zero(key)
		return nil, fail("open_failed")
	}
	return key, nil
}

// knownWorkspaces lists every workspace this device holds state for.
func (s *Service) knownWorkspaces(st *state) []string {
	seen := map[string]bool{}
	var ids []string
	add := func(id string) {
		if !seen[id] {
			seen[id] = true
			ids = append(ids, id)
		}
	}
	for id := range st.WorkspaceCache {
		add(id)
	}
	if s.bundle != nil {
		for id := range s.bundle.bundle.TeamKeys {
			add(id)
		}
	}
	sort.Strings(ids)
	return ids
}

// SyncWorkspaces runs one pass for this device: it drops removed workspaces,
// opens team keys it has copies for, hands copies to waiting members, and
// changes the team key when the server asks. Any device that is signed in and
// has the bundle open may run it. Each workspace is tried on its own, and the
// first failure is returned after the rest run.
func (s *Service) SyncWorkspaces() (TeamSyncResult, error) {
	res, err := s.syncWorkspaces()
	// The access keys that a member's removal made old are replaced here too, so
	// a team pass finishes what the key change started. It runs without the lock.
	if rerr := s.rotateAccessKeys(); err == nil {
		err = rerr
	}
	return res, err
}

// syncWorkspaces is the locked part of SyncWorkspaces.
func (s *Service) syncWorkspaces() (TeamSyncResult, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return TeamSyncResult{}, err
	}
	if s.bundle == nil {
		return TeamSyncResult{}, fail("bundle_locked")
	}
	return s.syncWorkspacesLocked(st)
}

// syncWorkspacesLocked is SyncWorkspaces for callers that hold the lock and an
// open bundle.
func (s *Service) syncWorkspacesLocked(st *state) (TeamSyncResult, error) {
	var res TeamSyncResult
	list, err := s.listWorkspacesLocked(st)
	if err != nil {
		return res, err
	}
	present := map[string]bool{}
	for _, ws := range list {
		present[ws.ID] = true
	}
	var firstErr error
	drop := func(id string) {
		res.Removed = append(res.Removed, id)
		res.RemovedBackupIDs = append(res.RemovedBackupIDs, s.teamBackupIDs(st, id)...)
		if err := s.forgetWorkspaceLocked(st, id); err != nil && firstErr == nil {
			firstErr = err
		}
	}
	for _, id := range s.knownWorkspaces(st) {
		if present[id] {
			continue
		}
		drop(id)
	}
	for _, ws := range list {
		// A workspace that wants two-step sign-in is closed for this account until it is
		// on. Its keys stay here, and the other workspaces go on.
		if ws.Status != workspaceActive || ws.TwoFactorRequired {
			continue
		}
		err := s.syncWorkspaceLocked(st, ws, &res)
		if aerr := s.syncAuditLocked(st, ws); err == nil {
			err = aerr
		}
		if err != nil {
			if codeOf(err) == "workspace_not_found" {
				// Removed after the list was read.
				drop(ws.ID)
				continue
			}
			if firstErr == nil {
				firstErr = err
			}
		}
	}
	return res, firstErr
}

// teamBackupIDs lists the backups of workspace id in this device's copy of its bundle.
func (s *Service) teamBackupIDs(st *state, id string) []string {
	cached, ok := st.WorkspaceCache[id]
	if !ok {
		return nil
	}
	key, err := s.teamKeyFor(st, id)
	if err != nil {
		return nil
	}
	b, err := decodeBundle(key, cached.Ciphertext)
	if err != nil {
		return nil
	}
	var ids []string
	for backup := range b.BackupKeys {
		if accessKeyOf(b, backup) != "" {
			ids = append(ids, backup)
		}
	}
	for backup := range b.BackupSettings {
		if _, ok := settingsOfBackup(b, backup); ok && !slices.Contains(ids, backup) {
			ids = append(ids, backup)
		}
	}
	sort.Strings(ids)
	return ids
}

// knownTeamBackups is teamBackupIDs for a caller that does not hold the lock.
func (s *Service) knownTeamBackups(id string) []string {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil || st == nil {
		return nil
	}
	return s.teamBackupIDs(st, id)
}

// syncWorkspaceLocked handles one active workspace. Team key work runs only
// with the current key: a device with an old key neither hands out copies nor
// changes the key.
func (s *Service) syncWorkspaceLocked(st *state, ws Workspace, res *TeamSyncResult) error {
	keys, err := s.workspaceKeysLocked(st, ws.ID)
	if err != nil {
		return err
	}
	if keys.Copy == nil && ws.Role == "owner" && ws.KeyGeneration <= 1 {
		// The connection dropped while this account made the workspace.
		return s.setUpTeamKeyLocked(st, ws, keys)
	}
	if keys.Copy == nil || keys.Copy.KeyGeneration != ws.KeyGeneration {
		return nil
	}
	key, err := s.openTeamCopy(keys.Copy.WrappedKey)
	if err != nil {
		return err
	}
	defer zero(key)
	// The bundle is opened before anything here is replaced. A key or a bundle that
	// does not open keeps this device's last good ones.
	if _, _, err := openWorkspaceBundle(key, keys.Bundle); err != nil {
		return err
	}
	if cur, err := s.teamKey(ws.ID); err != nil || !bytes.Equal(cur, key) {
		if err == nil {
			if err := s.resealTeamCopyLocked(st, ws.ID, cur, key); err != nil {
				return err
			}
		}
		if err := s.setTeamKey(st, ws.ID, key); err != nil {
			return err
		}
		res.Opened = append(res.Opened, ws.ID)
	}
	if _, err := s.takeWorkspaceLocked(st, ws.ID, key, keys.Bundle); err != nil {
		return err
	}
	if ws.KeyChangeNeeded {
		err := s.rotateTeamKey(st, ws.ID)
		switch codeOf(err) {
		case "":
			res.Rotated = append(res.Rotated, ws.ID)
			return nil
		case "member_key_missing":
			blocked := BlockedKeyChange{WorkspaceID: ws.ID}
			if members, err := s.membersLocked(st, ws.ID); err == nil {
				for _, m := range members {
					if m.Status == workspaceActive && m.AccountPublicKey == "" {
						blocked.Members = append(blocked.Members, m.Email)
					}
				}
			}
			res.Blocked = append(res.Blocked, blocked)
		case "permission_denied":
			// Another member's device makes the change.
		default:
			return err
		}
		// New members get the key there is, so they do not wait for the change.
	}
	n, err := s.handOutCopies(st, ws.ID, key, ws.KeyGeneration)
	res.HandedOut += n
	return err
}

// handOutCopies makes team key copies for the members who wait for one. A
// member without an account key yet waits for its first bundle write. The
// server refuses this device when its role may not hand out keys, which is
// not an error here, and neither is a team key that another device changed meanwhile:
// the next pass hands out the new one.
func (s *Service) handOutCopies(st *state, id string, key []byte, keyGeneration int64) (int, error) {
	var resp struct {
		Members []Member `json:"members"`
	}
	err := s.authedWith(st, "GET", wsPath(id, "/keys/waiting"), nil, &resp)
	if codeOf(err) == "permission_denied" {
		return 0, nil
	}
	if err != nil {
		return 0, err
	}
	n := 0
	for _, m := range resp.Members {
		if m.AccountPublicKey == "" || m.Status == workspacePendingApproval {
			continue
		}
		err := s.putTeamCopy(st, id, m.UserID, m.AccountPublicKey, key, keyGeneration)
		switch codeOf(err) {
		case "":
			n++
		case "key_generation_conflict":
			return n, nil
		case "approval_pending", "member_key_missing":
			continue
		default:
			return n, err
		}
	}
	return n, nil
}

// rotateTeamKey makes a new team key and retries from fresh state when the
// server reports a conflict.
func (s *Service) rotateTeamKey(st *state, id string) error {
	for attempt := 0; ; attempt++ {
		err := s.rotateOnce(st, id)
		switch codeOf(err) {
		case "generation_conflict", "key_generation_conflict":
			if attempt < keyChangeRetries {
				continue
			}
		}
		return err
	}
}

// applyTeamSignOutLocked writes a sign-out mark that an earlier version left in this
// device's state into workspace id's bundle, and forgets it. The team key change
// writes the mark itself now (rotateOnce).
func (s *Service) applyTeamSignOutLocked(st *state, id string) error {
	at, ok := st.PendingTeamSignOut[id]
	if !ok {
		return nil
	}
	if err := s.changeWorkspaceLocked(st, id, signOutMark(at)); err != nil {
		return err
	}
	delete(st.PendingTeamSignOut, id)
	return s.saveState(st)
}

// rotateOnce re-locks the workspace bundle under a new team key and makes a
// copy for every remaining member, then calls the atomic change. Removed
// members get no copy, so they cannot open the new generation. Members without an
// account key get one from the waiting list later; whether the change may run without
// them is the server's rule. The bundle also gets the workspace's sign-out mark, so
// the access key pass replaces every backup key older than the change (the same rule
// as a device sign-out). The mark goes in the same write as the key, because the
// reply may get lost.
func (s *Service) rotateOnce(st *state, id string) error {
	old, err := s.teamKey(id)
	if err != nil {
		return err
	}
	defer zero(old)
	keys, err := s.workspaceKeysLocked(st, id)
	if err != nil {
		return err
	}
	if keys.Bundle == nil {
		return fail("bundle_not_found")
	}
	team, err := decodeBundle(old, keys.Bundle.Ciphertext)
	if err != nil {
		return err
	}
	if err := signOutMark(time.Now().UnixMilli())(&team); err != nil {
		return err
	}
	next, err := randomBytes(teamKeyBytes)
	if err != nil {
		return err
	}
	defer zero(next)
	sealed, err := encodeBundle(next, team)
	if err != nil {
		return err
	}
	members, err := s.membersLocked(st, id)
	if err != nil {
		return err
	}
	copies := make([]map[string]string, 0, len(members))
	for _, m := range members {
		if (m.Status != workspaceActive && m.Status != workspaceInvited) || m.AccountPublicKey == "" {
			continue
		}
		wrapped, err := sealForDevice(unb64(m.AccountPublicKey), next)
		if err != nil {
			return err
		}
		copies = append(copies, map[string]string{"userId": m.UserID, "wrappedKey": wrapped})
	}
	if err := s.authedWith(st, "POST", wsPath(id, "/keys/rotate"), map[string]any{
		"bundle": map[string]any{"ciphertext": sealed, "generation": keys.Bundle.Generation},
		"copies": copies,
	}, nil); err != nil {
		return err
	}
	// The server now holds the new generation. If this write fails, the next
	// pass opens the new copy and stores the key then.
	return s.setTeamKey(st, id, next)
}

// copyToInvitedLocked makes an invited account's team key copy at invite time
// when this device holds the current key. A failure is not
// reported: a later hand-out pass makes the copy instead.
func (s *Service) copyToInvitedLocked(st *state, id, email, accountPublicKey string) {
	keys, err := s.workspaceKeysLocked(st, id)
	if err != nil || keys.Copy == nil || keys.Bundle == nil || keys.Copy.KeyGeneration != keys.Bundle.KeyGeneration {
		return
	}
	key, err := s.teamKey(id)
	if err != nil {
		return
	}
	defer zero(key)
	members, err := s.membersLocked(st, id)
	if err != nil {
		return
	}
	for _, m := range members {
		if m.Email == email && m.Status == workspaceInvited {
			_ = s.putTeamCopy(st, id, m.UserID, accountPublicKey, key, keys.Copy.KeyGeneration)
		}
	}
}
