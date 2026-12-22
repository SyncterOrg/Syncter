package account

// permCreateBackup is the permission that may manage a workspace's storage
// logins. No permission is named for storage, so the one for backups is used:
// whoever may create a team backup may add the login it needs.
const permCreateBackup = "create_backup"

// permManageMembers may also write the workspace's keys: the server lets a
// role with either permission change the workspace bundle.
const permManageMembers = "manage_members"

// CheckWorkspaceStorage returns nil when this account's role in workspace id may
// add, change or remove the workspace's storage logins. Otherwise it returns
// permission_denied. The server enforces the same rule on the bundle write; this
// check gives the answer before anything is sent.
func (s *Service) CheckWorkspaceStorage(id string) error {
	return s.withSession(func(st *state) error {
		return s.checkWorkspaceStorageLocked(st, id)
	})
}

// checkWorkspaceStorageLocked is CheckWorkspaceStorage for a caller that holds
// the lock and a session.
func (s *Service) checkWorkspaceStorageLocked(st *state, id string) error {
	list, err := s.listWorkspacesLocked(st)
	if err != nil {
		return err
	}
	for _, ws := range list {
		if ws.ID != id {
			continue
		}
		if ws.Status != workspaceActive {
			return fail("permission_denied")
		}
		holds, err := s.roleHoldsLocked(st, id, permCreateBackup)
		if err != nil {
			return err
		}
		if !holds[ws.Role] {
			return fail("permission_denied")
		}
		return nil
	}
	return fail("workspace_not_found")
}

// mayWriteTeamKeysLocked reports whether this account's role in workspace id
// may write the workspace's keys, as the server's bundle write requires. Only
// such a device replaces the access keys of team backups; any other would add
// and undo a key at every pass. A failed lookup counts as no.
func (s *Service) mayWriteTeamKeysLocked(st *state, id string) bool {
	list, err := s.listWorkspacesLocked(st)
	if err != nil {
		return false
	}
	for _, ws := range list {
		if ws.ID != id || ws.Status != workspaceActive {
			continue
		}
		for _, perm := range []string{permCreateBackup, permManageMembers} {
			if holds, err := s.roleHoldsLocked(st, id, perm); err == nil && holds[ws.Role] {
				return true
			}
		}
	}
	return false
}
