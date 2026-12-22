package account

import "slices"

// ForgetWorkspace drops a workspace's team key from this device when the
// server says the account is no longer in that workspace. The personal bundle
// is written at once when it is open. Otherwise the removal waits in the
// account setting and applies the next time the bundle opens. Other workspaces
// and the personal space stay. A device that is not signed in has nothing to
// drop.
func (s *Service) ForgetWorkspace(id string) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.loadState()
	if err != nil {
		return err
	}
	if st == nil {
		return nil
	}
	return s.forgetWorkspaceLocked(st, id)
}

// forgetWorkspaceLocked is ForgetWorkspace for callers that hold the lock and
// the stored state. It also drops the cached workspace bundle. The caller
// drops the workspace's backups list and settings in the app.
func (s *Service) forgetWorkspaceLocked(st *state, id string) error {
	// Entries still queued for a workspace this device left have nowhere to go.
	st.AuditQueue = slices.DeleteFunc(st.AuditQueue, func(q queuedAudit) bool { return q.WorkspaceID == id })
	if s.bundle == nil {
		if !slices.Contains(st.ForgottenWorkspaces, id) {
			st.ForgottenWorkspaces = append(st.ForgottenWorkspaces, id)
		}
	} else if _, ok := s.bundle.bundle.TeamKeys[id]; ok {
		// The cached bundle goes last: when the server lost the workspace, this write moves
		// its backup keys to the personal bundle.
		err := s.updateBundleLocked(st, func(b *Bundle) error {
			delete(b.TeamKeys, id)
			return nil
		})
		if err != nil {
			return err
		}
	}
	delete(st.WorkspaceCache, id)
	return s.saveState(st)
}
