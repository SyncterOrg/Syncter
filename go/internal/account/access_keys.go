package account

import (
	"context"
	"encoding/json"
	"errors"
	"slices"
	"sort"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/restic/restic/pkg/client_adapter"
)

// BackupStorage opens a personal backup's repository from its settings. An
// own-disk backup opens from this disk. Another backup opens through this
// device's login for its storage; without the login it fails, and the backup
// waits for a device that has it.
type BackupStorage func(ctx context.Context, settings keystore.BackupSettings) (*backend.RcloneBackend, error)

// SetBackupStorage sets how a pass opens a backup's repository. Without it a
// pass replaces no access keys.
func (s *Service) SetBackupStorage(open BackupStorage) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.storage = open
}

// SetOnWiped sets what runs after the server ordered this device to forget its
// keys and they are gone. It runs on its own, after the call that got the order.
func (s *Service) SetOnWiped(fn func()) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.onWiped = fn
}

// errAccessKeyChanged means the account now holds another access key for the
// backup: another device replaced it first.
var errAccessKeyChanged = errors.New("account: the backup's access key changed")

// accessKeyJob is one backup whose access key a pass must replace. scope is ""
// for a personal backup, else the workspace whose bundle holds the backup.
type accessKeyJob struct {
	scope    string
	id       string
	settings keystore.BackupSettings
	password string // the access key the account holds now
}

// liveValue returns the value of id in e, unless it is missing or deleted.
func liveValue(e keystore.Entries, id string) (json.RawMessage, bool) {
	entry, ok := e[id]
	if !ok || entry.Deleted {
		return nil, false
	}
	return entry.Value, true
}

// accessKeyOf returns backup id's access key in b, or "" when it has none.
func accessKeyOf(b Bundle, id string) string {
	raw, ok := liveValue(b.BackupKeys, id)
	if !ok {
		return ""
	}
	var pw string
	if json.Unmarshal(raw, &pw) != nil {
		return ""
	}
	return pw
}

// settingsOfBackup returns backup id's settings in b. ok is false when it has none.
func settingsOfBackup(b Bundle, id string) (keystore.BackupSettings, bool) {
	raw, ok := liveValue(b.BackupSettings, id)
	if !ok {
		return keystore.BackupSettings{}, false
	}
	var set keystore.BackupSettings
	if json.Unmarshal(raw, &set) != nil {
		return keystore.BackupSettings{}, false
	}
	return set, true
}

// ownDisk reports whether a backup lies on its owner's own disk: it has no
// connection and no cloud or server type.
func ownDisk(set keystore.BackupSettings) bool {
	return set.Connection == "" && (set.StorageType == "" || set.StorageType == "local")
}

// staleAccessKeyIDs lists the personal backups with settings whose access key is
// older than the last sign-out of another device. Only a backup with settings
// counts: without them this device cannot find its storage.
func staleAccessKeyIDs(b Bundle) []string {
	if b.SignedOutAt == 0 {
		return nil
	}
	var ids []string
	for id, entry := range b.BackupKeys {
		if entry.Deleted || entry.At >= b.SignedOutAt {
			continue
		}
		if _, ok := settingsOfBackup(b, id); ok {
			ids = append(ids, id)
		}
	}
	sort.Strings(ids)
	return ids
}

// pendingAccessKeyCount is how many personal backups still wait for a new access key.
func pendingAccessKeyCount(b Bundle) int {
	return len(staleAccessKeyIDs(b))
}

// dueAccessKeys lists the stale backups this device may replace. A backup on
// another device's own disk is left out: that device replaces its key.
func dueAccessKeys(b Bundle, me string) []accessKeyJob {
	return dueScopedAccessKeys(b, me, "")
}

// dueScopedAccessKeys is dueAccessKeys for the bundle of scope ("" personal).
func dueScopedAccessKeys(b Bundle, me, scope string) []accessKeyJob {
	var jobs []accessKeyJob
	for _, id := range staleAccessKeyIDs(b) {
		set, _ := settingsOfBackup(b, id)
		pw := accessKeyOf(b, id)
		if pw == "" {
			continue
		}
		if ownDisk(set) && set.OwnerDeviceID != "" && set.OwnerDeviceID != me {
			continue
		}
		jobs = append(jobs, accessKeyJob{scope: scope, id: id, settings: set, password: pw})
	}
	return jobs
}

// stillStale reports whether job's backup still holds the access key the job
// was made with, and that key is still older than the last sign-out in b.
func (j accessKeyJob) stillStale(b Bundle) bool {
	entry, ok := b.BackupKeys[j.id]
	return ok && !entry.Deleted && entry.At < b.SignedOutAt && accessKeyOf(b, j.id) == j.password
}

// signOutMark raises the account's sign-out time to at. The newer time wins on merge.
func signOutMark(at int64) func(*Bundle) error {
	return func(b *Bundle) error {
		// Device clocks differ, so the mark is also newer than every key the
		// account holds: a key written by a device whose clock runs ahead is
		// replaced too.
		for _, entry := range b.BackupKeys {
			if entry.At >= at {
				at = entry.At + 1
			}
		}
		if at > b.SignedOutAt {
			b.SignedOutAt = at
		}
		return nil
	}
}

// rotateAccessKeys replaces the stale access keys this device can reach, then
// finishes the old-key removals an earlier pass left. A backup that fails stays
// for the next pass; the first failure is returned after the others ran.
func (s *Service) rotateAccessKeys() error {
	s.rotateMu.Lock()
	defer s.rotateMu.Unlock()
	jobs, cleanup, err := s.accessKeyPlan()
	if err != nil {
		return err
	}
	var firstErr error
	keep := func(err error) {
		if err != nil && firstErr == nil {
			firstErr = err
		}
	}
	for _, job := range jobs {
		keep(s.replaceAccessKey(job))
	}
	for _, id := range cleanup {
		keep(s.cleanupAccessKey(id))
	}
	return firstErr
}

// accessKeyPlan reads the account bundle and lists this pass's work. It does
// nothing without a session, a cached or open bundle key, or a BackupStorage.
func (s *Service) accessKeyPlan() ([]accessKeyJob, []string, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.storage == nil {
		return nil, nil, nil
	}
	st, err := s.requireSession()
	if err != nil {
		return nil, nil, nil
	}
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return nil, nil, nil
	}
	if err := s.flushLocked(st, key); err != nil {
		return nil, nil, err
	}
	if at := st.PendingSignOutAt; at > 0 {
		if err := s.changePersonalLocked(st, signOutMark(at)); err == nil {
			st.PendingSignOutAt = 0
			if err := s.saveState(st); err != nil {
				return nil, nil, err
			}
		}
	}
	b, err := s.fetchPersonalLocked(st, key)
	if err != nil {
		return nil, nil, err
	}
	jobs := dueAccessKeys(b, st.DeviceID)
	for _, id := range teamIDs(b) {
		// A workspace this device cannot read now waits for the next pass.
		wb, err := s.readWorkspaceLocked(st, id)
		if err != nil {
			continue
		}
		due := dueScopedAccessKeys(wb, st.DeviceID, id)
		if len(due) == 0 || !s.mayWriteTeamKeysLocked(st, id) {
			continue
		}
		jobs = append(jobs, due...)
	}
	return jobs, slices.Clone(st.AccessKeyCleanup), nil
}

// teamIDs lists the workspaces whose team key the bundle holds, sorted.
func teamIDs(b Bundle) []string {
	ids := make([]string, 0, len(b.TeamKeys))
	for id := range b.TeamKeys {
		ids = append(ids, id)
	}
	sort.Strings(ids)
	return ids
}

// replaceAccessKey gives one backup a new access key and removes its other
// password keys. The new key reaches the account before the old one leaves the
// repository, so the backup always opens with a key the account holds. A
// failure before the account has the new key undoes the new key, or keeps both
// keys when the outcome is unknown. A backup that is locked or cannot be
// reached is left for the next pass; that is not an error.
func (s *Service) replaceAccessKey(job accessKeyJob) error {
	ctx := context.Background()
	be, err := s.openStorage(ctx, job.settings)
	if err != nil {
		return nil
	}
	repo, err := resticops.OpenRepository(ctx, be, job.password, resticops.OpenOptions{})
	if err != nil {
		// Another device may have replaced the key since this pass read the bundle.
		if cur, rerr := s.freshScope(job.scope); rerr == nil && !job.stillStale(cur) {
			return nil
		}
		return err
	}
	unlock, ctx, err := resticops.LockForDelete(ctx, repo)
	if err != nil {
		// A running backup or another device holds the repository.
		return nil
	}
	defer unlock()

	cur, err := s.freshScope(job.scope)
	if err != nil {
		return err
	}
	if !job.stillStale(cur) {
		return nil
	}
	origID := repo.KeyID().String()
	newPw := vault.GenerateBackupKey()
	newID, err := client_adapter.AddRepositoryKey(ctx, repo, newPw, "", "")
	if err != nil {
		return err
	}
	undo := func() {
		// restic refuses to remove the key the repository is open with, so the
		// old key opens it again first.
		if repo.SearchKey(ctx, job.password, 0, origID) == nil {
			_ = client_adapter.RemoveRepositoryKey(ctx, repo, newID)
		}
	}
	// Remembered first: a run that ends before the old key is gone is finished by a later pass.
	if err := s.markAccessKeyCleanup(job.id); err != nil {
		undo()
		return err
	}
	if err := s.storeScopedAccessKey(job.scope, job.id, job.password, newPw); err != nil {
		after, rerr := s.freshScope(job.scope)
		switch {
		case errors.Is(err, errAccessKeyChanged):
			undo()
			return nil
		case rerr == nil && accessKeyOf(after, job.id) == newPw:
			// The account has the new key; only its reply was lost.
		case rerr == nil && accessKeyOf(after, job.id) == job.password:
			undo()
			return err
		default:
			// Unknown: the account may hold the new key, so it stays. Both keys open the backup.
			return err
		}
	}
	if err := keepOnlyAccessKey(ctx, repo, newID); err != nil {
		return err
	}
	s.dropAccessKeyCleanup(job.id)
	return nil
}

// cleanupAccessKey removes the old password keys of backup id that an earlier
// pass could not remove. The backup must open with the access key the account holds.
func (s *Service) cleanupAccessKey(id string) error {
	ctx := context.Background()
	scope, b, err := s.backupScopeOf(id)
	if err != nil {
		return err
	}
	set, ok := settingsOfBackup(b, id)
	pw := accessKeyOf(b, id)
	if !ok || pw == "" {
		s.dropAccessKeyCleanup(id)
		return nil
	}
	be, err := s.openStorage(ctx, set)
	if err != nil {
		return nil
	}
	repo, err := resticops.OpenRepository(ctx, be, pw, resticops.OpenOptions{})
	if err != nil {
		return err
	}
	unlock, ctx, err := resticops.LockForDelete(ctx, repo)
	if err != nil {
		return nil
	}
	defer unlock()
	// Another device may have replaced the key since the account was read.
	if cur, err := s.freshScope(scope); err != nil || accessKeyOf(cur, id) != pw {
		return err
	}
	if err := keepOnlyAccessKey(ctx, repo, repo.KeyID().String()); err != nil {
		return err
	}
	s.dropAccessKeyCleanup(id)
	return nil
}

// keepOnlyAccessKey removes every password key of repo except keepID. The
// repository must be open with keepID: restic refuses to remove the key in use.
func keepOnlyAccessKey(ctx context.Context, repo *client_adapter.Repository, keepID string) error {
	keys, err := client_adapter.ListRepositoryKeys(ctx, repo)
	if err != nil {
		return err
	}
	for _, k := range keys {
		if k.ID == keepID {
			continue
		}
		if err := client_adapter.RemoveRepositoryKey(ctx, repo, k.ID); err != nil {
			return err
		}
	}
	return nil
}

// storeAccessKey stores newPw as backup id's access key, if the account still
// holds oldPw. The write goes to the server only: a copy kept offline would leave
// the old key as the only one the account has.
func (s *Service) storeAccessKey(id, oldPw, newPw string) error {
	return s.storeScopedAccessKey("", id, oldPw, newPw)
}

// storeScopedAccessKey is storeAccessKey for the bundle of scope ("" personal).
// A workspace bundle is written with its own compare-and-set on the generation.
func (s *Service) storeScopedAccessKey(scope, id, oldPw, newPw string) error {
	return s.locked(func(st *state, key []byte) error {
		mutate := func(b *Bundle) error {
			if accessKeyOf(*b, id) != oldPw {
				return errAccessKeyChanged
			}
			raw, err := json.Marshal(newPw)
			if err != nil {
				return err
			}
			// On a device whose clock runs behind, the new key must still count
			// as newer than the sign-out, or every pass would replace it again.
			at := time.Now().UnixMilli()
			if at <= b.SignedOutAt {
				at = b.SignedOutAt + 1
			}
			b.BackupKeys.Put(id, raw, at)
			return nil
		}
		if scope != "" {
			return s.changeWorkspaceLocked(st, scope, mutate)
		}
		_, err := s.casBundleLocked(st, key, mutate)
		return err
	})
}

// markAccessKeyCleanup records that backup id still has old password keys.
func (s *Service) markAccessKeyCleanup(id string) error {
	return s.locked(func(st *state, _ []byte) error {
		if slices.Contains(st.AccessKeyCleanup, id) {
			return nil
		}
		st.AccessKeyCleanup = append(st.AccessKeyCleanup, id)
		return s.saveState(st)
	})
}

// dropAccessKeyCleanup forgets backup id's pending removals.
func (s *Service) dropAccessKeyCleanup(id string) {
	_ = s.locked(func(st *state, _ []byte) error {
		i := slices.Index(st.AccessKeyCleanup, id)
		if i < 0 {
			return nil
		}
		st.AccessKeyCleanup = slices.Delete(st.AccessKeyCleanup, i, i+1)
		return s.saveState(st)
	})
}

// openStorage opens a backup's repository through the storage hook. A failure
// means this device cannot reach the backup now.
func (s *Service) openStorage(ctx context.Context, set keystore.BackupSettings) (*backend.RcloneBackend, error) {
	s.mu.Lock()
	open := s.storage
	s.mu.Unlock()
	if open == nil {
		return nil, errors.New("account: no storage hook")
	}
	return open(ctx, set)
}

// locked runs fn with the service lock, the session and the personal bundle key.
func (s *Service) locked(fn func(st *state, key []byte) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	key, err := s.bundleKeyLocked(st)
	if err != nil {
		return err
	}
	return fn(st, key)
}

// freshScope reads the bundle of scope ("" personal) from the server. It fails when
// the server cannot be reached: a copy kept here says nothing about what the server has.
func (s *Service) freshScope(scope string) (Bundle, error) {
	if scope == "" {
		return s.freshBundle()
	}
	var b Bundle
	err := s.locked(func(st *state, _ []byte) error {
		var err error
		b, err = s.fetchWorkspaceLocked(st, scope)
		return err
	})
	return b, err
}

// backupScopeOf finds the bundle that holds backup id: the personal bundle, else
// a workspace bundle. It returns that bundle, read from the server. When a workspace
// could not be read and no other bundle has the backup, that is the error: the backup
// may be there.
func (s *Service) backupScopeOf(id string) (string, Bundle, error) {
	personal, err := s.freshBundle()
	if err != nil {
		return "", Bundle{}, err
	}
	has := func(b Bundle) bool {
		_, ok := settingsOfBackup(b, id)
		return ok || accessKeyOf(b, id) != ""
	}
	if has(personal) {
		return "", personal, nil
	}
	var unread error
	for _, ws := range teamIDs(personal) {
		wb, err := s.freshScope(ws)
		if err != nil {
			unread = err
			continue
		}
		if has(wb) {
			return ws, wb, nil
		}
	}
	return "", personal, unread
}

// pendingTeamAccessKeysLocked counts the workspace backups that wait for a new
// access key, in the workspace bundles this device holds a copy of. No network.
func (s *Service) pendingTeamAccessKeysLocked(st *state, b Bundle) int {
	n := 0
	for _, id := range teamIDs(b) {
		cached, ok := st.WorkspaceCache[id]
		if !ok {
			continue
		}
		teamKey, err := s.teamKeyFor(st, id)
		if err != nil {
			continue
		}
		wb, err := decodeBundle(teamKey, cached.Ciphertext)
		if err != nil {
			continue
		}
		n += pendingAccessKeyCount(wb)
	}
	return n
}

// freshBundle reads the personal bundle from the server.
func (s *Service) freshBundle() (Bundle, error) {
	var b Bundle
	err := s.locked(func(st *state, key []byte) error {
		var err error
		b, err = s.fetchPersonalLocked(st, key)
		return err
	})
	return b, err
}

// fetchPersonalLocked reads and opens the personal bundle from the server.
func (s *Service) fetchPersonalLocked(st *state, key []byte) (Bundle, error) {
	var resp bundleResp
	if err := s.authedWith(st, "GET", "/accounts/keys", nil, &resp); err != nil {
		return Bundle{}, err
	}
	return decodeBundle(key, resp.Bundle.Ciphertext)
}
