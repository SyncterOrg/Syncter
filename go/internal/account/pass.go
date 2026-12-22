package account

// PassResult is what one account pass did. Skipped is set when another pass
// was already running.
type PassResult struct {
	Skipped    bool           `json:"skipped"`
	HandedOver int            `json:"handedOver"`
	Team       TeamSyncResult `json:"team"`
	// BackupsMoved counts the backups whose keys moved into the account on this pass.
	BackupsMoved int `json:"backupsMoved"`
	// RemovedWorkspaceIDs are the workspaces this pass took off this device because the
	// account is no longer in them, and RemovedBackupIDs are their backups.
	RemovedWorkspaceIDs []string `json:"removedWorkspaceIds"`
	RemovedBackupIDs    []string `json:"removedBackupIds"`
}

// Pass runs one account pass on this device, in this order:
//  1. a device without open keys takes them: from its cached key, from its
//     device copy, or the device copy that another device sends (after a reset).
//     Changes made while the server could not be reached go out;
//  2. with the bundle open, the keys go to every waiting device of the account;
//  3. the workspace team pass runs;
//  4. the access keys that another device's sign-out made old are replaced
//     (access_keys.go). This step runs without the service lock: it calls the
//     engine to open backups, and the engine reads keys through the service.
//
// A pass that finds the bundle closed after step 1 stops with bundle_locked.
// The first failure is returned after the later steps have run.
func (s *Service) Pass() (PassResult, error) {
	if !s.passing.CompareAndSwap(false, true) {
		return PassResult{Skipped: true}, nil
	}
	defer s.passing.Store(false)

	res, err := s.passLocked()
	if rerr := s.rotateAccessKeys(); err == nil {
		err = rerr
	}
	return res, err
}

// passLocked runs steps 1 to 3 of Pass under the service lock.
func (s *Service) passLocked() (PassResult, error) {
	var res PassResult
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return res, err
	}
	var firstErr error
	keep := func(err error) {
		if err != nil && firstErr == nil {
			firstErr = err
		}
	}
	keep(s.finishInterruptedSetup(st))
	keep(s.receiveHandover(st))
	if s.bundle == nil {
		if firstErr != nil {
			return res, firstErr
		}
		return res, fail("bundle_locked")
	}
	// Keys left in the vault from before sign-in move now. A failed move is
	// retried at the next pass.
	res.BackupsMoved, _ = s.moveVaultKeysLocked(st)
	keep(s.sendApprovedCopies(st))
	handed, err := s.sendHandovers(st)
	res.HandedOver = handed
	keep(err)
	team, err := s.syncWorkspacesLocked(st)
	res.Team = team
	res.RemovedWorkspaceIDs, res.RemovedBackupIDs = team.Removed, team.RemovedBackupIDs
	keep(err)
	return res, firstErr
}
