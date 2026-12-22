package account

import (
	"encoding/json"
	"strings"
	"time"
	"unicode/utf8"
)

// Membership states the server reports. Only an active membership reads and
// writes team data.
const (
	workspaceActive          = "active"
	workspaceInvited         = "invited"
	workspacePendingApproval = "pending_approval"
)

// Permission names the audit log and restore approvals check.
const (
	permViewAuditLog  = "view_audit_log"
	maxWorkspaceName  = 64
	maxRoleNameLength = 40
)

// Workspace is one workspace this account belongs to, as the server lists it.
// WaitingForTeam is set by this device: the account has no team key copy at
// the current generation yet.
type Workspace struct {
	ID              string   `json:"id"`
	Name            string   `json:"name"`
	Role            string   `json:"role"`
	RoleName        string   `json:"roleName"`
	Status          string   `json:"status"`
	Permissions     []string `json:"permissions,omitempty"`
	KeyGeneration   int64    `json:"keyGeneration"`
	KeyChangeNeeded bool     `json:"keyChangeNeeded"`
	// AuditKeyChangeNeeded is set when a reader left or lost the audit role. A
	// reader's device then makes a new audit key.
	AuditKeyChangeNeeded bool      `json:"auditKeyChangeNeeded"`
	CreatedAt            time.Time `json:"createdAt"`
	WaitingForTeam       bool      `json:"waitingForTeam"`
	// TwoFactorRequired is set by this device: the workspace asks for two-step sign-in
	// and this account has none, so the server lets it read nothing there.
	TwoFactorRequired bool `json:"twoFactorRequired"`
}

// Member is one member of a workspace. AccountPublicKey is empty until the
// member's first bundle write; no team key copy can be made before that.
type Member struct {
	UserID           string    `json:"userId"`
	Email            string    `json:"email"`
	Role             string    `json:"role"`
	RoleName         string    `json:"roleName"`
	Status           string    `json:"status"`
	AccountPublicKey string    `json:"accountPublicKey"`
	HasTeamKey       bool      `json:"hasTeamKey"`
	CreatedAt        time.Time `json:"createdAt"`
}

// Role is a preset or a custom role with its permission names.
type Role struct {
	ID          string   `json:"id"`
	Name        string   `json:"name"`
	Permissions []string `json:"permissions"`
}

// RoleList is the roles a workspace offers.
type RoleList struct {
	Presets []Role `json:"presets"`
	Custom  []Role `json:"custom"`
}

// Invite is one pending invite. Email is empty for an invite link.
type Invite struct {
	ID        string    `json:"id"`
	Kind      string    `json:"kind"`
	Email     string    `json:"email,omitempty"`
	Role      string    `json:"role"`
	RoleName  string    `json:"roleName"`
	ExpiresAt time.Time `json:"expiresAt"`
	Expired   bool      `json:"expired"`
	CreatedAt time.Time `json:"createdAt"`
}

// InviteResult is the reply to an email invite. AccountPublicKey is set when
// the address already has an account.
type InviteResult struct {
	Invite           Invite `json:"invite"`
	EmailSent        bool   `json:"emailSent"`
	MemberStatus     string `json:"memberStatus,omitempty"`
	AccountPublicKey string `json:"accountPublicKey,omitempty"`
}

// AcceptedWorkspace is the workspace an invite joined. Status is
// pending_approval when the workspace requires admin approval.
type AcceptedWorkspace struct {
	ID     string `json:"id"`
	Name   string `json:"name"`
	Status string `json:"status"`
}

// wsPath returns the server path of a workspace, rest is the path after the id.
func wsPath(id, rest string) string {
	return "/workspaces/" + escape(id) + rest
}

// checkWorkspaceName trims the name and checks its length.
func checkWorkspaceName(raw string) (string, error) {
	n := strings.TrimSpace(raw)
	if l := utf8.RuneCountInString(n); l < 1 || l > maxWorkspaceName {
		return "", fail("workspace_name_invalid")
	}
	return n, nil
}

// withSession runs fn with the stored session under the service lock.
func (s *Service) withSession(fn func(st *state) error) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	st, err := s.requireSession()
	if err != nil {
		return err
	}
	return fn(st)
}

// ListWorkspaces returns the memberships this account holds.
func (s *Service) ListWorkspaces() ([]Workspace, error) {
	var out []Workspace
	err := s.withSession(func(st *state) error {
		var err error
		out, err = s.listWorkspacesLocked(st)
		return err
	})
	return out, err
}

func (s *Service) listWorkspacesLocked(st *state) ([]Workspace, error) {
	var resp struct {
		Workspaces []Workspace `json:"workspaces"`
	}
	if err := s.authedWith(st, "GET", "/workspaces", nil, &resp); err != nil {
		return nil, err
	}
	for i := range resp.Workspaces {
		ws := &resp.Workspaces[i]
		if ws.Status != workspaceActive {
			continue
		}
		keys, err := s.workspaceKeysLocked(st, ws.ID)
		if codeOf(err) == "two_factor_required" {
			ws.TwoFactorRequired = true
			continue
		}
		if err != nil {
			return nil, err
		}
		ws.WaitingForTeam = keys.Copy == nil || keys.Copy.KeyGeneration != ws.KeyGeneration
	}
	return resp.Workspaces, nil
}

// RenameWorkspace changes the workspace name (rename_workspace).
func (s *Service) RenameWorkspace(id, name string) (Workspace, error) {
	n, err := checkWorkspaceName(name)
	if err != nil {
		return Workspace{}, err
	}
	var out Workspace
	err = s.withSession(func(st *state) error {
		var resp struct {
			Workspace Workspace `json:"workspace"`
		}
		if err := s.authedWith(st, "PATCH", wsPath(id, ""), map[string]string{"name": n}, &resp); err != nil {
			return err
		}
		out = resp.Workspace
		s.recordAuditLocked(st, id, auditEntry{Kind: auditOther, Action: actWorkspaceRenamed})
		return nil
	})
	return out, err
}

// LeaveWorkspace ends this account's membership. The team key does not change
// here: the server marks it for a change and an eligible device makes it.
func (s *Service) LeaveWorkspace(id string) error {
	return s.withSession(func(st *state) error {
		s.recordAuditLocked(st, id, auditEntry{Kind: auditMember, Action: actWorkspaceLeft})
		if err := s.authedWith(st, "POST", wsPath(id, "/leave"), nil, nil); err != nil {
			return err
		}
		return s.forgetWorkspaceLocked(st, id)
	})
}

// DeleteWorkspace removes the workspace for everyone (owner only). The audit
// log goes with it, so no entry is written.
func (s *Service) DeleteWorkspace(id string) error {
	return s.withSession(func(st *state) error {
		if err := s.authedWith(st, "DELETE", wsPath(id, ""), nil, nil); err != nil {
			return err
		}
		return s.forgetWorkspaceLocked(st, id)
	})
}

// HandOverWorkspace makes an active member the owner. The caller becomes an admin.
func (s *Service) HandOverWorkspace(id, userID string) error {
	return s.withSession(func(st *state) error {
		target := s.memberTarget(st, id, userID, "")
		if err := s.authedWith(st, "POST", wsPath(id, "/owner"), map[string]string{"userId": userID}, nil); err != nil {
			return err
		}
		s.recordAuditLocked(st, id, auditEntry{Kind: auditMember, Action: actOwnershipHandedOver, Target: target})
		return nil
	})
}

// memberTarget names a member for an audit entry. A non-empty role replaces the
// member's role in the entry, for a role change. The lookup is best effort: the
// entry keeps the user id when the member list cannot be read.
func (s *Service) memberTarget(st *state, id, userID, role string) *auditTarget {
	t := &auditTarget{UserID: userID, Role: role}
	members, err := s.membersLocked(st, id)
	if err != nil {
		return t
	}
	for _, m := range members {
		if m.UserID == userID {
			t.Email = m.Email
			if role == "" {
				t.Role = m.Role
			}
		}
	}
	return t
}

// ListMembers returns the members of a workspace.
func (s *Service) ListMembers(id string) ([]Member, error) {
	var out []Member
	err := s.withSession(func(st *state) error {
		var err error
		out, err = s.membersLocked(st, id)
		return err
	})
	return out, err
}

// SetMemberRole changes a member's role (manage_members).
func (s *Service) SetMemberRole(id, userID, role string) error {
	return s.withSession(func(st *state) error {
		target := s.memberTarget(st, id, userID, role)
		if err := s.authedWith(st, "PATCH", wsPath(id, "/members/"+escape(userID)), map[string]string{"role": role}, nil); err != nil {
			return err
		}
		s.recordAuditLocked(st, id, auditEntry{Kind: auditMember, Action: actMemberRoleChanged, Target: target})
		return nil
	})
}

// ApproveMember admits a member who waits for approval. The team key copy
// follows from the hand-out runner.
func (s *Service) ApproveMember(id, userID string) error {
	return s.withSession(func(st *state) error {
		target := s.memberTarget(st, id, userID, "")
		if err := s.authedWith(st, "POST", wsPath(id, "/members/"+escape(userID)+"/approve"), nil, nil); err != nil {
			return err
		}
		s.recordAuditLocked(st, id, auditEntry{Kind: auditMember, Action: actMemberApproved, Target: target})
		return nil
	})
}

// MemberRemoval is what the server changed besides the membership.
type MemberRemoval struct {
	// KeyChangeNeeded: the team key must change; the next eligible device does it.
	KeyChangeNeeded bool `json:"keyChangeNeeded"`
	// InviteLinksTurnedOff counts the open invite links that stopped working.
	InviteLinksTurnedOff int `json:"inviteLinksTurnedOff"`
}

// RemoveMember takes a member out.
func (s *Service) RemoveMember(id, userID string) (MemberRemoval, error) {
	var resp MemberRemoval
	err := s.withSession(func(st *state) error {
		target := s.memberTarget(st, id, userID, "")
		if err := s.authedWith(st, "DELETE", wsPath(id, "/members/"+escape(userID)), nil, &resp); err != nil {
			return err
		}
		s.recordAuditLocked(st, id, auditEntry{Kind: auditMember, Action: actMemberRemoved, Target: target})
		return nil
	})
	return resp, err
}

// ListRoles returns the presets and the custom roles of a workspace.
func (s *Service) ListRoles(id string) (RoleList, error) {
	var out RoleList
	err := s.withSession(func(st *state) error {
		return s.authedWith(st, "GET", wsPath(id, "/roles"), nil, &out)
	})
	return out, err
}

// SaveRole creates a custom role, or replaces one when roleID is set.
func (s *Service) SaveRole(id, roleID, name string, permissions []string) (Role, error) {
	n := strings.TrimSpace(name)
	if l := utf8.RuneCountInString(n); l < 1 || l > maxRoleNameLength {
		return Role{}, fail("role_name_invalid")
	}
	body := map[string]any{"name": n, "permissions": permissions}
	var out Role
	err := s.withSession(func(st *state) error {
		var resp struct {
			Role Role `json:"role"`
		}
		var err error
		if roleID == "" {
			err = s.authedWith(st, "POST", wsPath(id, "/roles"), body, &resp)
		} else {
			err = s.authedWith(st, "PUT", wsPath(id, "/roles/"+escape(roleID)), body, &resp)
		}
		if err != nil {
			return err
		}
		out = resp.Role
		s.recordAuditLocked(st, id, auditEntry{Kind: auditOther, Action: actRoleSaved, Target: &auditTarget{Role: out.ID}})
		return nil
	})
	return out, err
}

// DeleteRole removes a custom role that no member uses.
func (s *Service) DeleteRole(id, roleID string) error {
	return s.withSession(func(st *state) error {
		if err := s.authedWith(st, "DELETE", wsPath(id, "/roles/"+escape(roleID)), nil, nil); err != nil {
			return err
		}
		s.recordAuditLocked(st, id, auditEntry{Kind: auditOther, Action: actRoleDeleted, Target: &auditTarget{Role: roleID}})
		return nil
	})
}

// GetPolicies returns the policy object as the server sends it
// (manage_policies). The engine reads the restore approval and team key
// fields from it.
func (s *Service) GetPolicies(id string) (json.RawMessage, error) {
	var out json.RawMessage
	err := s.withSession(func(st *state) error {
		var resp struct {
			Policies json.RawMessage `json:"policies"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/policies"), nil, &resp); err != nil {
			return err
		}
		out = resp.Policies
		return nil
	})
	return out, err
}

// SavePolicies replaces the policy object (manage_policies). policies is the
// full object as GetPolicies returns it, changed.
func (s *Service) SavePolicies(id string, policies json.RawMessage) (json.RawMessage, error) {
	var out json.RawMessage
	err := s.withSession(func(st *state) error {
		var resp struct {
			Policies json.RawMessage `json:"policies"`
		}
		if err := s.authedWith(st, "PUT", wsPath(id, "/policies"), policies, &resp); err != nil {
			return err
		}
		out = resp.Policies
		s.recordAuditLocked(st, id, auditEntry{Kind: auditOther, Action: actPoliciesSaved})
		return nil
	})
	return out, err
}

// InviteByEmail invites an address. When the address already has an account
// and this device holds the team key, the device makes the member's copy now,
// so the member does not wait for a hand-out.
func (s *Service) InviteByEmail(id, email, role string) (InviteResult, error) {
	e, err := normalizeEmail(email)
	if err != nil {
		return InviteResult{}, err
	}
	var out InviteResult
	err = s.withSession(func(st *state) error {
		if err := s.authedWith(st, "POST", wsPath(id, "/invites"), map[string]string{"email": e, "role": role}, &out); err != nil {
			return err
		}
		s.recordAuditLocked(st, id, auditEntry{Kind: auditMember, Action: actMemberInvited, Target: &auditTarget{Email: e, Role: role}})
		if out.AccountPublicKey != "" {
			s.copyToInvitedLocked(st, id, e, out.AccountPublicKey)
		}
		return nil
	})
	return out, err
}

// InviteLink makes an invite link and returns its token. The app builds the
// link from the token. The token is shown once.
func (s *Service) InviteLink(id, role string) (string, error) {
	var token string
	err := s.withSession(func(st *state) error {
		var resp struct {
			Token string `json:"token"`
		}
		if err := s.authedWith(st, "POST", wsPath(id, "/invite-links"), map[string]string{"role": role}, &resp); err != nil {
			return err
		}
		token = resp.Token
		s.recordAuditLocked(st, id, auditEntry{Kind: auditMember, Action: actInviteLinkMade, Target: &auditTarget{Role: role}})
		return nil
	})
	return token, err
}

// ListInvites returns the pending invites (admins).
func (s *Service) ListInvites(id string) ([]Invite, error) {
	var out []Invite
	err := s.withSession(func(st *state) error {
		var resp struct {
			Invites []Invite `json:"invites"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/invites"), nil, &resp); err != nil {
			return err
		}
		out = resp.Invites
		return nil
	})
	return out, err
}

// RevokeInvite turns an invite off.
func (s *Service) RevokeInvite(id, inviteID string) error {
	return s.withSession(func(st *state) error {
		return s.authedWith(st, "DELETE", wsPath(id, "/invites/"+escape(inviteID)), nil, nil)
	})
}

// AcceptInvite joins the workspace the token names. The team key arrives later
// through a copy, so the member shows "Waiting for your team" until then.
func (s *Service) AcceptInvite(token string) (AcceptedWorkspace, error) {
	var out AcceptedWorkspace
	err := s.withSession(func(st *state) error {
		var resp struct {
			Workspace AcceptedWorkspace `json:"workspace"`
		}
		if err := s.authedWith(st, "POST", "/workspaces/invites/accept", map[string]string{"token": token}, &resp); err != nil {
			return err
		}
		out = resp.Workspace
		s.recordAuditLocked(st, out.ID, auditEntry{Kind: auditMember, Action: actMemberJoined})
		return nil
	})
	return out, err
}
