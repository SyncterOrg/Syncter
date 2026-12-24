package main

import (
	"encoding/json"
	"errors"
	"net/http"
	"strings"
	"time"
	"unicode"
	"unicode/utf8"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// Preset role keys. A custom role is referenced by its id instead.
const (
	workspaceRoleOwner   = "owner"
	workspaceRoleAdmin   = "admin"
	workspaceRoleMember  = "member"
	workspaceRoleRestore = "restore_only"
)

// Membership status. An invited member has not accepted yet. A pending approval
// member accepted an invite and waits for an admin.
const (
	workspaceStatusInvited = "invited"
	workspaceStatusPending = "pending_approval"
	workspaceStatusActive  = "active"
)

// Workspace permissions. Presets and custom roles are built from these names.
const (
	permCreateBackup      = "create_backup"
	permRestore           = "restore"
	permShare             = "share"
	permDeleteOwnVersions = "delete_own_versions"
	permDeleteVersions    = "delete_versions"
	permRenameWorkspace   = "rename_workspace"
	permViewAuditLog      = "view_audit_log"
	permManageMembers     = "manage_members"
	permManageRoles       = "manage_roles"
	permManagePolicies    = "manage_policies"
)

const (
	maxWorkspaceNameRunes = 64
	maxRoleNameRunes      = 40
	workspaceInviteLimit  = 10 // invites, invite links and accepts, per IP per minute
	// workspaceInvitesPerDay is how many invite emails one account sends: they go to any
	// address, with a workspace name of the sender's choice.
	workspaceInvitesPerDay = 200
	workspaceInviteTTL     = 7 * 24 * time.Hour
)

var workspacePermissionNames = []string{
	permCreateBackup, permRestore, permShare, permDeleteOwnVersions, permDeleteVersions,
	permRenameWorkspace, permViewAuditLog, permManageMembers, permManageRoles, permManagePolicies,
}

var workspacePresetLabels = map[string]string{
	workspaceRoleOwner:   "Owner",
	workspaceRoleAdmin:   "Admin",
	workspaceRoleMember:  "Member",
	workspaceRoleRestore: "Restore only",
}

// workspacePresetPermissions lists what each preset may do. Owner-only actions
// (delete the workspace, hand over ownership) are not permissions: only the
// Owner role does them.
var workspacePresetPermissions = map[string][]string{
	workspaceRoleOwner:   workspacePermissionNames,
	workspaceRoleAdmin:   workspacePermissionNames,
	workspaceRoleMember:  {permCreateBackup, permRestore, permShare, permDeleteOwnVersions},
	workspaceRoleRestore: {permRestore},
}

var workspacePermissionSet = func() map[string]bool {
	set := make(map[string]bool, len(workspacePermissionNames))
	for _, name := range workspacePermissionNames {
		set[name] = true
	}
	return set
}()

type workspaceView struct {
	ID            string   `json:"id"`
	Name          string   `json:"name"`
	Role          string   `json:"role"`
	RoleName      string   `json:"roleName"`
	Status        string   `json:"status"`
	Permissions   []string `json:"permissions"`
	KeyGeneration int64    `json:"keyGeneration"`
	// KeyChangeNeeded is true after a member left or was removed, until the team
	// key change runs.
	KeyChangeNeeded bool `json:"keyChangeNeeded"`
	// AuditKeyChangeNeeded is true after a reader left or lost the audit log permission,
	// until the audit key changes.
	AuditKeyChangeNeeded bool      `json:"auditKeyChangeNeeded"`
	CreatedAt            time.Time `json:"createdAt"`
}

type workspaceMemberView struct {
	UserID           string    `json:"userId"`
	Email            string    `json:"email"`
	Role             string    `json:"role"`
	RoleName         string    `json:"roleName"`
	Status           string    `json:"status"`
	AccountPublicKey string    `json:"accountPublicKey"`
	HasTeamKey       bool      `json:"hasTeamKey"`
	CreatedAt        time.Time `json:"createdAt"`
}

// workspacePolicy is the admin control set. Values the server cannot enforce (the
// rest are checked on devices) are stored as given. Zero means "no limit".
type workspacePolicy struct {
	// Version goes up with every save. A save that names an older one is refused.
	Version             int64                 `json:"version"`
	Require2FA          bool                  `json:"require2FA"`
	WhoCanDelete        string                `json:"whoCanDelete"` // owner, admin or members
	RetentionLockDays   int                   `json:"retentionLockDays"`
	AuditLog            bool                  `json:"auditLog"`
	Sharing             string                `json:"sharing"` // public, no_public_links or inside_workspace
	AllowedStorageTypes []string              `json:"allowedStorageTypes"`
	RestoreApproval     restoreApprovalPolicy `json:"restoreApproval"`
	Devices             devicePolicy          `json:"devices"`
	BlockWebApp         bool                  `json:"blockWebApp"`
	TeamKeyMode         string                `json:"teamKeyMode"` // company_sign_in, admin_signed_invites or admin_approval
	SSOAutoJoin         string                `json:"ssoAutoJoin"` // off, approve_once or automatic
}

type restoreApprovalPolicy struct {
	Required    bool     `json:"required"`
	ApproverIDs []string `json:"approverIds"`
	Lifetime    string   `json:"lifetime"` // one_use, 24h, 7d or unlimited
}

type devicePolicy struct {
	Limit         int  `json:"limit"`
	AdminApproval bool `json:"adminApproval"`
	SignInDays    int  `json:"signInDays"`
}

// defaultWorkspacePolicy is the open default for a new workspace.
func defaultWorkspacePolicy() workspacePolicy {
	return workspacePolicy{
		Version:             1,
		WhoCanDelete:        "members",
		AuditLog:            true,
		Sharing:             "public",
		AllowedStorageTypes: []string{},
		RestoreApproval:     restoreApprovalPolicy{ApproverIDs: []string{}, Lifetime: "24h"},
		TeamKeyMode:         "company_sign_in",
		SSOAutoJoin:         "approve_once",
	}
}

// validateWorkspacePolicy checks each value's range and choices. It returns a
// message for the first bad field, or an empty string.
func validateWorkspacePolicy(p *workspacePolicy) string {
	switch p.WhoCanDelete {
	case "owner", "admin", "members":
	default:
		return "whoCanDelete must be owner, admin or members"
	}
	if p.RetentionLockDays < 0 || p.RetentionLockDays > 3650 {
		return "retentionLockDays must be 0 to 3650"
	}
	switch p.Sharing {
	case "public", "no_public_links", "inside_workspace":
	default:
		return "sharing must be public, no_public_links or inside_workspace"
	}
	if len(p.AllowedStorageTypes) > 32 {
		return "allowedStorageTypes allows 32 entries at most"
	}
	for _, storage := range p.AllowedStorageTypes {
		if !workspaceStorageTypeValid(storage) {
			return "allowedStorageTypes entries must be 1 to 32 lowercase letters, digits, - or _"
		}
	}
	switch p.RestoreApproval.Lifetime {
	case "one_use", "24h", "7d", "unlimited":
	default:
		return "restoreApproval.lifetime must be one_use, 24h, 7d or unlimited"
	}
	if p.Devices.Limit < 0 || p.Devices.Limit > 1000 {
		return "devices.limit must be 0 to 1000"
	}
	if p.Devices.SignInDays < 0 || p.Devices.SignInDays > 365 {
		return "devices.signInDays must be 0 to 365"
	}
	switch p.TeamKeyMode {
	case "company_sign_in", "admin_signed_invites", "admin_approval":
	default:
		return "teamKeyMode must be company_sign_in, admin_signed_invites or admin_approval"
	}
	switch p.SSOAutoJoin {
	case "off", "approve_once", "automatic":
	default:
		return "ssoAutoJoin must be off, approve_once or automatic"
	}
	return ""
}

func workspaceStorageTypeValid(value string) bool {
	if value == "" || len(value) > 32 {
		return false
	}
	for _, r := range value {
		if !(r >= 'a' && r <= 'z' || r >= '0' && r <= '9' || r == '-' || r == '_') {
			return false
		}
	}
	return true
}

func (s *SyncServer) registerWorkspaceRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/workspaces", s.corsMiddleware(s.requireAuth(s.handleCreateWorkspace)))
	mux.HandleFunc("GET /api/v1/workspaces", s.corsMiddleware(s.requireAuth(s.handleListWorkspaces)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}", s.corsMiddleware(s.requireAuth(s.handleGetWorkspace)))
	mux.HandleFunc("PATCH /api/v1/workspaces/{id}", s.corsMiddleware(s.requireAuth(s.handleRenameWorkspace)))
	mux.HandleFunc("DELETE /api/v1/workspaces/{id}", s.corsMiddleware(s.requireAuth(s.handleDeleteWorkspace)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/leave", s.corsMiddleware(s.requireAuth(s.handleLeaveWorkspace)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/owner", s.corsMiddleware(s.requireAuth(s.handleHandOverWorkspace)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/members", s.corsMiddleware(s.requireAuth(s.handleListWorkspaceMembers)))
	mux.HandleFunc("PATCH /api/v1/workspaces/{id}/members/{userId}", s.corsMiddleware(s.requireAuth(s.handleChangeWorkspaceMemberRole)))
	mux.HandleFunc("DELETE /api/v1/workspaces/{id}/members/{userId}", s.corsMiddleware(s.requireAuth(s.handleRemoveWorkspaceMember)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/members/{userId}/approve", s.corsMiddleware(s.requireAuth(s.handleApproveWorkspaceMember)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/roles", s.corsMiddleware(s.requireAuth(s.handleListWorkspaceRoles)))
	mux.HandleFunc("POST /api/v1/workspaces/{id}/roles", s.corsMiddleware(s.requireAuth(s.handleCreateWorkspaceRole)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/roles/{roleId}", s.corsMiddleware(s.requireAuth(s.handleUpdateWorkspaceRole)))
	mux.HandleFunc("DELETE /api/v1/workspaces/{id}/roles/{roleId}", s.corsMiddleware(s.requireAuth(s.handleDeleteWorkspaceRole)))
	mux.HandleFunc("GET /api/v1/workspaces/{id}/policies", s.corsMiddleware(s.requireAuth(s.handleGetWorkspacePolicies)))
	mux.HandleFunc("PUT /api/v1/workspaces/{id}/policies", s.corsMiddleware(s.requireAuth(s.handlePutWorkspacePolicies)))
}

// workspaceAccess is the calling member of one workspace, with the permissions
// its role gives.
type workspaceAccess struct {
	user        *User
	workspace   Workspace
	member      WorkspaceMember
	permissions map[string]bool
	policy      workspacePolicy
}

func (a *workspaceAccess) isOwner() bool {
	return a.member.Role == workspaceRoleOwner
}

// grantsAll reports whether the caller holds every permission in names. A role
// can only be given to someone who could already do everything it allows.
func (a *workspaceAccess) grantsAll(names []string) bool {
	for _, name := range names {
		if !a.permissions[name] {
			return false
		}
	}
	return true
}

func (s *SyncServer) loadWorkspacePolicy(workspaceID string) (workspacePolicy, error) {
	return s.loadWorkspacePolicyFrom(s.db, workspaceID)
}

// loadWorkspacePolicyFrom reads the policy inside db, so it can run in a transaction.
func (s *SyncServer) loadWorkspacePolicyFrom(db *gorm.DB, workspaceID string) (workspacePolicy, error) {
	policy := defaultWorkspacePolicy()
	var row WorkspacePolicy
	err := db.First(&row, "workspace_id = ?", workspaceID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return policy, nil
	}
	if err != nil {
		return policy, err
	}
	if err := json.Unmarshal([]byte(row.Settings), &policy); err != nil {
		return policy, err
	}
	return policy, nil
}

func (s *SyncServer) saveWorkspacePolicy(tx *gorm.DB, workspaceID string, policy workspacePolicy) error {
	raw, err := json.Marshal(policy)
	if err != nil {
		return err
	}
	var row WorkspacePolicy
	err = tx.First(&row, "workspace_id = ?", workspaceID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return tx.Create(&WorkspacePolicy{ID: uuid.NewString(), WorkspaceID: workspaceID, Settings: string(raw)}).Error
	}
	if err != nil {
		return err
	}
	return tx.Model(&row).Update("settings", string(raw)).Error
}

// workspacePermissions returns the permission set of a preset or custom role.
// A role id that no longer exists gives no permissions.
func (s *SyncServer) workspacePermissions(db *gorm.DB, workspaceID, role string) (map[string]bool, error) {
	names, preset := workspacePresetPermissions[role]
	if !preset {
		var row WorkspaceRole
		err := db.First(&row, "id = ? AND workspace_id = ?", role, workspaceID).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			return map[string]bool{}, nil
		}
		if err != nil {
			return nil, err
		}
		if err := json.Unmarshal([]byte(row.Permissions), &names); err != nil {
			return nil, err
		}
	}
	set := make(map[string]bool, len(names))
	for _, name := range names {
		set[name] = true
	}
	return set, nil
}

// workspaceRoleName returns the label of a preset or custom role.
func (s *SyncServer) workspaceRoleName(workspaceID, role string) string {
	if label, ok := workspacePresetLabels[role]; ok {
		return label
	}
	var row WorkspaceRole
	if err := s.db.First(&row, "id = ? AND workspace_id = ?", role, workspaceID).Error; err != nil {
		return ""
	}
	return row.Name
}

// loadWorkspaceMembership returns the caller's membership of a workspace, or false
// when the caller is not a member. Non-members get the same answer as unknown ids.
func (s *SyncServer) loadWorkspaceMembership(workspaceID, userID string) (WorkspaceMember, bool, error) {
	return loadWorkspaceMembershipFrom(s.db, workspaceID, userID)
}

// loadWorkspaceMembershipFrom reads the membership inside db, so it can run in a
// transaction.
func loadWorkspaceMembershipFrom(db *gorm.DB, workspaceID, userID string) (WorkspaceMember, bool, error) {
	var member WorkspaceMember
	err := db.First(&member, "workspace_id = ? AND user_id = ?", workspaceID, userID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return member, false, nil
	}
	return member, err == nil, err
}

// workspaceFor loads a workspace the caller belongs to with the given status. It
// writes the error response itself and returns false when the caller may not
// continue.
func (s *SyncServer) workspaceFor(w http.ResponseWriter, r *http.Request, user *User, status string) (*workspaceAccess, bool) {
	workspaceID := r.PathValue("id")
	member, found, err := s.loadWorkspaceMembership(workspaceID, user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspace")
		return nil, false
	}
	if !found || (status != "" && member.Status != status) {
		accountWriteError(w, http.StatusNotFound, "workspace_not_found", "Workspace not found")
		return nil, false
	}
	// A device forgets a workspace that is not found, so only a missing row says so.
	var workspace Workspace
	err = s.db.First(&workspace, "id = ?", workspaceID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusNotFound, "workspace_not_found", "Workspace not found")
		return nil, false
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspace")
		return nil, false
	}
	policy, err := s.loadWorkspacePolicy(workspaceID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspace")
		return nil, false
	}
	if policy.Require2FA && member.Status == workspaceStatusActive {
		factor, err := s.accountLoadMFAFactor(user.ID)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return nil, false
		}
		on, err := s.accountTwoStepOn(user.ID, factor)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return nil, false
		}
		if !on {
			accountWriteError(w, http.StatusForbidden, "two_factor_required", "This workspace requires two-factor sign-in. Turn it on first.")
			return nil, false
		}
	}
	permissions, err := s.workspacePermissions(s.db, workspaceID, member.Role)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspace")
		return nil, false
	}
	return &workspaceAccess{user: user, workspace: workspace, member: member, permissions: permissions, policy: policy}, true
}

// workspaceAccessFor checks the device session, then the membership and the
// permission named by perm. An empty perm needs only an active membership.
func (s *SyncServer) workspaceAccessFor(w http.ResponseWriter, r *http.Request, perm string) (*workspaceAccess, bool) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return nil, false
	}
	access, ok := s.workspaceFor(w, r, user, workspaceStatusActive)
	if !ok {
		return nil, false
	}
	if perm != "" && !access.permissions[perm] {
		accountWriteError(w, http.StatusForbidden, "permission_denied", "Your role does not allow this")
		return nil, false
	}
	return access, true
}

// workspaceKeyHandoutAccess gates the team key calls that hand out copies, the
// waiting list and the team key change. Under company sign-in, the default team
// key mode, any active member's device may do them. Other modes need manage
// members.
func (s *SyncServer) workspaceKeyHandoutAccess(w http.ResponseWriter, r *http.Request) (*workspaceAccess, bool) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return nil, false
	}
	if access.policy.TeamKeyMode == "company_sign_in" || access.permissions[permManageMembers] {
		return access, true
	}
	accountWriteError(w, http.StatusForbidden, "permission_denied", "Your role does not allow this")
	return nil, false
}

func (s *SyncServer) workspaceViewOf(access *workspaceAccess) workspaceView {
	permissions := make([]string, 0, len(access.permissions))
	for _, name := range workspacePermissionNames {
		if access.permissions[name] {
			permissions = append(permissions, name)
		}
	}
	return workspaceView{
		ID:                   access.workspace.ID,
		Name:                 access.workspace.Name,
		Role:                 access.member.Role,
		RoleName:             s.workspaceRoleName(access.workspace.ID, access.member.Role),
		Status:               access.member.Status,
		Permissions:          permissions,
		KeyGeneration:        access.workspace.KeyGeneration,
		KeyChangeNeeded:      access.workspace.KeyChangeNeeded,
		AuditKeyChangeNeeded: access.workspace.AuditKeyChangeNeeded,
		CreatedAt:            access.workspace.CreatedAt,
	}
}

// accountNameValid trims a name that a person chose for a workspace, role, device or
// passkey, and checks its length in characters. Names appear in mail, so control
// characters such as line breaks are refused.
func accountNameValid(value string, max int) (string, bool) {
	name := strings.TrimSpace(value)
	return name, name != "" && utf8.RuneCountInString(name) <= max && !strings.ContainsFunc(name, unicode.IsControl)
}

func (s *SyncServer) handleCreateWorkspace(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var req struct {
		Name string `json:"name"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	name, valid := accountNameValid(req.Name, maxWorkspaceNameRunes)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "workspace_name_invalid", "workspace name must be 1 to 64 characters")
		return
	}
	raw, err := json.Marshal(defaultWorkspacePolicy())
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_create_failed", "Failed to create workspace")
		return
	}

	workspace := Workspace{ID: uuid.NewString(), Name: name, KeyGeneration: 1, CreatedBy: user.ID}
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Create(&workspace).Error; err != nil {
			return err
		}
		if err := tx.Create(&WorkspaceMember{
			ID:          uuid.NewString(),
			WorkspaceID: workspace.ID,
			UserID:      user.ID,
			Role:        workspaceRoleOwner,
			Status:      workspaceStatusActive,
		}).Error; err != nil {
			return err
		}
		return tx.Create(&WorkspacePolicy{ID: uuid.NewString(), WorkspaceID: workspace.ID, Settings: string(raw)}).Error
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_create_failed", "Failed to create workspace")
		return
	}
	s.logAction(user.ID, "workspace_created", "Created a workspace")

	access := &workspaceAccess{
		user:        user,
		workspace:   workspace,
		member:      WorkspaceMember{UserID: user.ID, Role: workspaceRoleOwner, Status: workspaceStatusActive},
		permissions: workspacePermissionSetOf(workspacePresetPermissions[workspaceRoleOwner]),
		policy:      defaultWorkspacePolicy(),
	}
	accountWriteJSON(w, http.StatusCreated, map[string]any{"workspace": s.workspaceViewOf(access)})
}

func workspacePermissionSetOf(names []string) map[string]bool {
	set := make(map[string]bool, len(names))
	for _, name := range names {
		set[name] = true
	}
	return set
}

func (s *SyncServer) handleListWorkspaces(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var members []WorkspaceMember
	if err := s.db.Where("user_id = ?", user.ID).Find(&members).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspaces")
		return
	}
	views := make([]workspaceView, 0, len(members))
	for _, member := range members {
		// A device drops every workspace that is missing from this list, so a failed
		// read answers an error, never a shorter list.
		var workspace Workspace
		err := s.db.First(&workspace, "id = ?", member.WorkspaceID).Error
		if errors.Is(err, gorm.ErrRecordNotFound) {
			continue
		}
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspaces")
			return
		}
		views = append(views, workspaceView{
			ID:                   workspace.ID,
			Name:                 workspace.Name,
			Role:                 member.Role,
			RoleName:             s.workspaceRoleName(workspace.ID, member.Role),
			Status:               member.Status,
			KeyGeneration:        workspace.KeyGeneration,
			KeyChangeNeeded:      workspace.KeyChangeNeeded,
			AuditKeyChangeNeeded: workspace.AuditKeyChangeNeeded,
			CreatedAt:            workspace.CreatedAt,
		})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"workspaces": views})
}

func (s *SyncServer) handleGetWorkspace(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"workspace": s.workspaceViewOf(access)})
}

func (s *SyncServer) handleRenameWorkspace(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permRenameWorkspace)
	if !ok {
		return
	}
	var req struct {
		Name string `json:"name"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	name, valid := accountNameValid(req.Name, maxWorkspaceNameRunes)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "workspace_name_invalid", "workspace name must be 1 to 64 characters")
		return
	}
	if err := s.db.Model(&Workspace{}).Where("id = ?", access.workspace.ID).Update("name", name).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_rename_failed", "Failed to rename workspace")
		return
	}
	access.workspace.Name = name
	accountWriteJSON(w, http.StatusOK, map[string]any{"workspace": s.workspaceViewOf(access)})
}

// handleLeaveWorkspace ends the caller's membership, or declines an invite. The
// Owner must hand over first. A member who held the team key leaves the workspace
// flagged for a team key change.
func (s *SyncServer) handleLeaveWorkspace(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	workspaceID := r.PathValue("id")
	member, found, err := s.loadWorkspaceMembership(workspaceID, user.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read workspace")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "workspace_not_found", "Workspace not found")
		return
	}
	if member.Role == workspaceRoleOwner {
		accountWriteError(w, http.StatusConflict, "owner_must_hand_over", "Hand over ownership before leaving this workspace")
		return
	}
	err = s.db.Transaction(func(tx *gorm.DB) error {
		return s.endWorkspaceMembership(tx, workspaceID, member)
	})
	if errors.Is(err, errWorkspaceMemberGone) {
		accountWriteError(w, http.StatusNotFound, "workspace_not_found", "Workspace not found")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_leave_failed", "Failed to leave workspace")
		return
	}
	s.logAction(user.ID, "workspace_left", "Left a workspace")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// deleteWorkspaceRowsTx removes a workspace and every row that belongs to it.
// Account deletion uses it for an Owner's workspace with no other active member.
func deleteWorkspaceRowsTx(tx *gorm.DB, id string) error {
	for _, model := range []any{
		&WorkspaceInvite{}, &WorkspaceRemoval{}, &WorkspaceKeyCopy{}, &WorkspaceAuditKeyCopy{}, &WorkspaceAuditEntry{},
		&WorkspaceBundle{}, &WorkspaceBundleArchive{}, &WorkspacePolicy{},
		&WorkspaceRole{}, &WorkspaceMember{}, &WorkspaceSSOConfig{}, &WorkspaceDomain{},
		&WorkspaceSSOFlow{}, &WorkspaceRestoreRequest{},
	} {
		if err := tx.Delete(model, "workspace_id = ?", id).Error; err != nil {
			return err
		}
	}
	return tx.Delete(&Workspace{}, "id = ?", id).Error
}

var errWorkspaceHasMembers = errors.New("workspace has other active members")

// handleDeleteWorkspace removes the workspace and everything in it. Only the Owner
// may do this, and only when no other active member is left: the team's keys go with
// the workspace, and nobody could open its backups again.
func (s *SyncServer) handleDeleteWorkspace(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	if !access.isOwner() {
		accountWriteError(w, http.StatusForbidden, "owner_required", "Only the Owner can delete this workspace")
		return
	}
	id := access.workspace.ID
	err := s.db.Transaction(func(tx *gorm.DB) error {
		if _, err := lockWorkspace(tx, id); err != nil {
			return err
		}
		var others int64
		if err := tx.Model(&WorkspaceMember{}).
			Where("workspace_id = ? AND status = ? AND user_id <> ?", id, workspaceStatusActive, access.user.ID).
			Count(&others).Error; err != nil {
			return err
		}
		if others > 0 {
			return errWorkspaceHasMembers
		}
		return deleteWorkspaceRowsTx(tx, id)
	})
	if errors.Is(err, errWorkspaceHasMembers) {
		accountWriteError(w, http.StatusConflict, "workspace_has_members", "Remove the other members or hand over ownership first")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_delete_failed", "Failed to delete workspace")
		return
	}
	s.logAction(access.user.ID, "workspace_deleted", "Deleted a workspace")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// handleHandOverWorkspace makes another active member the Owner. The Owner
// becomes an Admin.
func (s *SyncServer) handleHandOverWorkspace(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	if !access.isOwner() {
		accountWriteError(w, http.StatusForbidden, "owner_required", "Only the Owner can hand over ownership")
		return
	}
	var req struct {
		UserID string `json:"userId"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.UserID == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "userId is required")
		return
	}
	target, found, err := s.loadWorkspaceMembership(access.workspace.ID, req.UserID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	if !found || target.Status != workspaceStatusActive || target.UserID == access.user.ID {
		accountWriteError(w, http.StatusNotFound, "member_not_found", "Active member not found")
		return
	}
	// Each update names the state it was decided on, so two hand-overs at once cannot
	// leave two Owners.
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if _, err := lockWorkspace(tx, access.workspace.ID); err != nil {
			return err
		}
		for _, change := range []struct{ id, from, to string }{
			{access.member.ID, workspaceRoleOwner, workspaceRoleAdmin},
			{target.ID, target.Role, workspaceRoleOwner},
		} {
			result := tx.Model(&WorkspaceMember{}).
				Where("id = ? AND role = ? AND status = ?", change.id, change.from, workspaceStatusActive).
				Update("role", change.to)
			if result.Error != nil {
				return result.Error
			}
			if result.RowsAffected != 1 {
				return errWorkspaceMemberChanged
			}
		}
		return nil
	})
	if errors.Is(err, errWorkspaceMemberChanged) {
		writeWorkspaceMemberChanged(w)
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "owner_handover_failed", "Failed to hand over ownership")
		return
	}
	s.logAction(access.user.ID, "workspace_owner_changed", "Handed over workspace ownership")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "owner": target.UserID})
}

// workspaceMemberViews builds the member list. Emails come from the users table
// and team key state from the copies table.
func (s *SyncServer) workspaceMemberViews(workspaceID string) ([]workspaceMemberView, error) {
	var members []WorkspaceMember
	if err := s.db.Where("workspace_id = ?", workspaceID).Order("created_at ASC").Find(&members).Error; err != nil {
		return nil, err
	}
	userIDs := make([]string, 0, len(members))
	for _, member := range members {
		userIDs = append(userIDs, member.UserID)
	}
	emails := map[string]string{}
	publicKeys := map[string]string{}
	copies := map[string]int64{}
	if len(userIDs) > 0 {
		var users []User
		if err := s.db.Where("id IN ?", userIDs).Find(&users).Error; err != nil {
			return nil, err
		}
		for _, user := range users {
			emails[user.ID] = user.Email
		}
		var bundles []KeyBundle
		if err := s.db.Select("user_id", "account_public_key").Where("user_id IN ?", userIDs).Find(&bundles).Error; err != nil {
			return nil, err
		}
		for _, bundle := range bundles {
			publicKeys[bundle.UserID] = bundle.AccountPublicKey
		}
		var keyCopies []WorkspaceKeyCopy
		if err := s.db.Where("workspace_id = ? AND user_id IN ?", workspaceID, userIDs).Find(&keyCopies).Error; err != nil {
			return nil, err
		}
		for _, row := range keyCopies {
			copies[row.UserID] = row.KeyGeneration
		}
	}
	var workspace Workspace
	if err := s.db.First(&workspace, "id = ?", workspaceID).Error; err != nil {
		return nil, err
	}
	views := make([]workspaceMemberView, 0, len(members))
	for _, member := range members {
		generation, hasCopy := copies[member.UserID]
		views = append(views, workspaceMemberView{
			UserID:           member.UserID,
			Email:            emails[member.UserID],
			Role:             member.Role,
			RoleName:         s.workspaceRoleName(workspaceID, member.Role),
			Status:           member.Status,
			AccountPublicKey: publicKeys[member.UserID],
			HasTeamKey:       hasCopy && generation == workspace.KeyGeneration,
			CreatedAt:        member.CreatedAt,
		})
	}
	return views, nil
}

func (s *SyncServer) handleListWorkspaceMembers(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	views, err := s.workspaceMemberViews(access.workspace.ID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"members": views})
}

// workspaceAssignableRole resolves a role key sent by the client to its
// permissions. The Owner role is never assigned this way.
func (s *SyncServer) workspaceAssignableRole(workspaceID, key string) ([]string, bool, error) {
	if key == workspaceRoleOwner {
		return nil, false, nil
	}
	if names, ok := workspacePresetPermissions[key]; ok {
		return names, true, nil
	}
	var row WorkspaceRole
	err := s.db.First(&row, "id = ? AND workspace_id = ?", key, workspaceID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return nil, false, nil
	}
	if err != nil {
		return nil, false, err
	}
	var names []string
	if err := json.Unmarshal([]byte(row.Permissions), &names); err != nil {
		return nil, false, err
	}
	return names, true, nil
}

func (s *SyncServer) handleChangeWorkspaceMemberRole(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManageMembers)
	if !ok {
		return
	}
	var req struct {
		Role string `json:"role"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	target, found, err := s.loadWorkspaceMembership(access.workspace.ID, r.PathValue("userId"))
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "member_not_found", "Member not found")
		return
	}
	if target.Role == workspaceRoleOwner {
		accountWriteError(w, http.StatusForbidden, "owner_role_locked", "The Owner's role changes only by hand-over")
		return
	}
	// A role that no longer exists gives nothing, so anybody who manages members may
	// replace it.
	held, _, err := s.workspaceAssignableRole(access.workspace.ID, target.Role)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	if !access.grantsAll(held) {
		accountWriteError(w, http.StatusForbidden, "permission_denied", "You cannot change the role of a member with permissions you do not have")
		return
	}
	names, valid, err := s.workspaceAssignableRole(access.workspace.ID, req.Role)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "role_invalid", "Role not found in this workspace")
		return
	}
	if !access.grantsAll(names) {
		accountWriteError(w, http.StatusForbidden, "permission_denied", "You cannot give a role with permissions you do not have")
		return
	}
	wasReader, err := s.workspaceReader(s.db, access.workspace.ID, target)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	err = s.db.Transaction(func(tx *gorm.DB) error {
		result := tx.Model(&WorkspaceMember{}).Where("id = ? AND role = ?", target.ID, target.Role).Update("role", req.Role)
		if result.Error != nil {
			return result.Error
		}
		if result.RowsAffected != 1 {
			return errWorkspaceMemberChanged
		}
		if wasReader && !accountContainsString(names, permViewAuditLog) {
			return tx.Model(&Workspace{}).Where("id = ?", access.workspace.ID).Update("audit_key_change_needed", true).Error
		}
		return nil
	})
	if errors.Is(err, errWorkspaceMemberChanged) {
		writeWorkspaceMemberChanged(w)
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "member_update_failed", "Failed to change role")
		return
	}
	s.logAction(access.user.ID, "workspace_member_role", "Changed a member's role")
	target.Role = req.Role
	accountWriteJSON(w, http.StatusOK, map[string]any{"member": map[string]any{
		"userId":   target.UserID,
		"role":     target.Role,
		"roleName": s.workspaceRoleName(access.workspace.ID, target.Role),
		"status":   target.Status,
	}})
}

// handleApproveWorkspaceMember lets an admin accept a member who joined by an
// invite that needs approval. Team key copies come after this, from any team device.
func (s *SyncServer) handleApproveWorkspaceMember(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManageMembers)
	if !ok {
		return
	}
	target, found, err := s.loadWorkspaceMembership(access.workspace.ID, r.PathValue("userId"))
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read members")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "member_not_found", "Member not found")
		return
	}
	if target.Status != workspaceStatusPending {
		accountWriteError(w, http.StatusConflict, "not_pending_approval", "This member is not waiting for approval")
		return
	}
	if err := s.db.Model(&WorkspaceMember{}).Where("id = ?", target.ID).Update("status", workspaceStatusActive).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "member_update_failed", "Failed to approve member")
		return
	}
	s.logAction(access.user.ID, "workspace_member_approved", "Approved a member")
	target.Status = workspaceStatusActive
	accountWriteJSON(w, http.StatusOK, map[string]any{"member": map[string]any{
		"userId": target.UserID,
		"role":   target.Role,
		"status": target.Status,
	}})
}

func (s *SyncServer) handleListWorkspaceRoles(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, "")
	if !ok {
		return
	}
	presets := make([]map[string]any, 0, len(workspacePresetLabels))
	for _, key := range []string{workspaceRoleOwner, workspaceRoleAdmin, workspaceRoleMember, workspaceRoleRestore} {
		presets = append(presets, map[string]any{
			"id":          key,
			"name":        workspacePresetLabels[key],
			"permissions": workspacePresetPermissions[key],
		})
	}
	var rows []WorkspaceRole
	if err := s.db.Where("workspace_id = ?", access.workspace.ID).Order("name ASC").Find(&rows).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	custom := make([]map[string]any, 0, len(rows))
	for _, row := range rows {
		var names []string
		if err := json.Unmarshal([]byte(row.Permissions), &names); err != nil {
			accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
			return
		}
		custom = append(custom, map[string]any{"id": row.ID, "name": row.Name, "permissions": names})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"presets": presets, "custom": custom})
}

// workspaceRoleRequest is the body for creating or replacing a custom role.
type workspaceRoleRequest struct {
	Name        string   `json:"name"`
	Permissions []string `json:"permissions"`
}

// validateWorkspaceRoleRequest checks a role's name and permissions and returns
// the clean values, or an error code and message.
func (s *SyncServer) validateWorkspaceRoleRequest(access *workspaceAccess, req workspaceRoleRequest, selfID string) (string, []string, string, string) {
	name, valid := accountNameValid(req.Name, maxRoleNameRunes)
	if !valid {
		return "", nil, "role_name_invalid", "role name must be 1 to 40 characters"
	}
	for _, preset := range workspacePresetLabels {
		if strings.EqualFold(preset, name) {
			return "", nil, "role_name_taken", "That name belongs to a preset role"
		}
	}
	seen := map[string]bool{}
	permissions := make([]string, 0, len(req.Permissions))
	for _, permission := range req.Permissions {
		if !workspacePermissionSet[permission] {
			return "", nil, "permission_invalid", "Unknown permission: " + permission
		}
		if !seen[permission] {
			seen[permission] = true
			permissions = append(permissions, permission)
		}
	}
	if !access.grantsAll(permissions) {
		return "", nil, "permission_denied", "You cannot give a role permissions you do not have"
	}
	return name, permissions, "", ""
}

// workspaceRoleNameTaken reports whether another custom role in the workspace has
// this name, ignoring the role with selfID.
func (s *SyncServer) workspaceRoleNameTaken(workspaceID, name, selfID string) (bool, error) {
	var count int64
	err := s.db.Model(&WorkspaceRole{}).
		Where("workspace_id = ? AND name = ? AND id <> ?", workspaceID, name, selfID).
		Count(&count).Error
	return count > 0, err
}

func (s *SyncServer) handleCreateWorkspaceRole(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManageRoles)
	if !ok {
		return
	}
	var req workspaceRoleRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	name, permissions, code, message := s.validateWorkspaceRoleRequest(access, req, "")
	if code != "" {
		accountWriteError(w, roleValidationStatus(code), code, message)
		return
	}
	taken, err := s.workspaceRoleNameTaken(access.workspace.ID, name, "")
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	if taken {
		accountWriteError(w, http.StatusConflict, "role_name_taken", "A role with this name already exists")
		return
	}
	raw, err := json.Marshal(permissions)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "role_write_failed", "Failed to save role")
		return
	}
	row := WorkspaceRole{ID: uuid.NewString(), WorkspaceID: access.workspace.ID, Name: name, Permissions: string(raw)}
	if err := s.db.Create(&row).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "role_write_failed", "Failed to save role")
		return
	}
	s.logAction(access.user.ID, "workspace_role_created", "Created a custom role")
	accountWriteJSON(w, http.StatusCreated, map[string]any{"role": map[string]any{"id": row.ID, "name": name, "permissions": permissions}})
}

func (s *SyncServer) handleUpdateWorkspaceRole(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManageRoles)
	if !ok {
		return
	}
	roleID := r.PathValue("roleId")
	var row WorkspaceRole
	err := s.db.First(&row, "id = ? AND workspace_id = ?", roleID, access.workspace.ID).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusNotFound, "role_not_found", "Role not found")
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	var before []string
	if err := json.Unmarshal([]byte(row.Permissions), &before); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	if !access.grantsAll(before) {
		accountWriteError(w, http.StatusForbidden, "permission_denied", "You cannot change a role with permissions you do not have")
		return
	}
	var req workspaceRoleRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	name, permissions, code, message := s.validateWorkspaceRoleRequest(access, req, roleID)
	if code != "" {
		accountWriteError(w, roleValidationStatus(code), code, message)
		return
	}
	taken, err := s.workspaceRoleNameTaken(access.workspace.ID, name, roleID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read roles")
		return
	}
	if taken {
		accountWriteError(w, http.StatusConflict, "role_name_taken", "A role with this name already exists")
		return
	}
	raw, err := json.Marshal(permissions)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "role_write_failed", "Failed to save role")
		return
	}
	// One transaction: a role saved without the mark below would leave former readers of
	// the audit log with a working key, and a second try would not set the mark.
	err = s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Model(&row).Updates(map[string]any{"name": name, "permissions": string(raw)}).Error; err != nil {
			return err
		}
		// Members of the role who could read the audit log lose that with the edit, so
		// the audit key must change, as when a member's role changes.
		if !accountContainsString(before, permViewAuditLog) || accountContainsString(permissions, permViewAuditLog) {
			return nil
		}
		var holders int64
		if err := tx.Model(&WorkspaceMember{}).Where("workspace_id = ? AND role = ?", access.workspace.ID, roleID).Count(&holders).Error; err != nil {
			return err
		}
		if holders == 0 {
			return nil
		}
		return tx.Model(&Workspace{}).Where("id = ?", access.workspace.ID).Update("audit_key_change_needed", true).Error
	})
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "role_write_failed", "Failed to save role")
		return
	}
	s.logAction(access.user.ID, "workspace_role_updated", "Changed a custom role")
	accountWriteJSON(w, http.StatusOK, map[string]any{"role": map[string]any{"id": row.ID, "name": name, "permissions": permissions}})
}

func (s *SyncServer) handleDeleteWorkspaceRole(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManageRoles)
	if !ok {
		return
	}
	roleID := r.PathValue("roleId")
	var inUse, invited int64
	if err := s.db.Model(&WorkspaceMember{}).Where("workspace_id = ? AND role = ?", access.workspace.ID, roleID).Count(&inUse).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "role_delete_failed", "Failed to delete role")
		return
	}
	// Somebody who accepted an invite to a deleted role would join with no rights.
	if err := s.db.Model(&WorkspaceInvite{}).
		Where("workspace_id = ? AND role = ? AND status = ? AND expires_at > ?", access.workspace.ID, roleID, workspaceInvitePending, time.Now()).
		Count(&invited).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "role_delete_failed", "Failed to delete role")
		return
	}
	if inUse+invited > 0 {
		accountWriteError(w, http.StatusConflict, "role_in_use", "Move the members of this role to another role first, and turn off its open invites")
		return
	}
	result := s.db.Delete(&WorkspaceRole{}, "id = ? AND workspace_id = ?", roleID, access.workspace.ID)
	if result.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "role_delete_failed", "Failed to delete role")
		return
	}
	if result.RowsAffected == 0 {
		accountWriteError(w, http.StatusNotFound, "role_not_found", "Role not found")
		return
	}
	s.logAction(access.user.ID, "workspace_role_deleted", "Deleted a custom role")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

func (s *SyncServer) handleGetWorkspacePolicies(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManagePolicies)
	if !ok {
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"policies": access.policy})
}

var errWorkspacePolicyChanged = errors.New("workspace policy version changed")

// handlePutWorkspacePolicies replaces the whole policy set. Restore approvers who are
// not active members are left out. Turning on 2FA requires the caller to have 2FA
// too. The client sends the version it read and is refused when somebody saved in
// between.
func (s *SyncServer) handlePutWorkspacePolicies(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManagePolicies)
	if !ok {
		return
	}
	var policy workspacePolicy
	if err := json.NewDecoder(r.Body).Decode(&policy); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if message := validateWorkspacePolicy(&policy); message != "" {
		accountWriteError(w, http.StatusBadRequest, "policy_invalid", message)
		return
	}
	if policy.AllowedStorageTypes == nil {
		policy.AllowedStorageTypes = []string{}
	}
	if policy.RestoreApproval.ApproverIDs == nil {
		policy.RestoreApproval.ApproverIDs = []string{}
	}
	if policy.Require2FA && !access.policy.Require2FA {
		factor, err := s.accountLoadMFAFactor(access.user.ID)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return
		}
		on, err := s.accountTwoStepOn(access.user.ID, factor)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "mfa_read_failed", "Failed to read MFA status")
			return
		}
		if !on {
			accountWriteError(w, http.StatusConflict, "two_factor_not_enabled", "Turn on two-factor sign-in for your account before requiring it")
			return
		}
	}
	current := access.policy
	err := s.db.Transaction(func(tx *gorm.DB) error {
		if _, err := lockWorkspace(tx, access.workspace.ID); err != nil {
			return err
		}
		var err error
		if current, err = s.loadWorkspacePolicyFrom(tx, access.workspace.ID); err != nil {
			return err
		}
		if policy.Version != current.Version {
			return errWorkspacePolicyChanged
		}
		// Read once: a query for each ID of the list would hold SQLite's only write lock
		// for as long as the list is.
		var active []string
		if err := tx.Model(&WorkspaceMember{}).Where("workspace_id = ? AND status = ?", access.workspace.ID, workspaceStatusActive).
			Pluck("user_id", &active).Error; err != nil {
			return err
		}
		left := make(map[string]bool, len(active))
		for _, id := range active {
			left[id] = true
		}
		approvers := make([]string, 0, len(active))
		for _, id := range policy.RestoreApproval.ApproverIDs {
			if left[id] {
				delete(left, id)
				approvers = append(approvers, id)
			}
		}
		policy.RestoreApproval.ApproverIDs = approvers
		policy.Version = current.Version + 1
		return s.saveWorkspacePolicy(tx, access.workspace.ID, policy)
	})
	if errors.Is(err, errWorkspacePolicyChanged) {
		accountWriteJSON(w, http.StatusConflict, map[string]any{
			"error":    "Somebody changed the policies; reload them and try again",
			"code":     "policy_changed",
			"policies": current,
		})
		return
	}
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "policy_write_failed", "Failed to save policies")
		return
	}
	s.logAction(access.user.ID, "workspace_policies_changed", "Changed workspace policies")
	accountWriteJSON(w, http.StatusOK, map[string]any{"policies": policy})
}

// roleValidationStatus maps a role validation code to its HTTP status: a taken name
// is a conflict, a role beyond the caller's own permissions is forbidden, and
// everything else is a bad request.
func roleValidationStatus(code string) int {
	switch code {
	case "role_name_taken":
		return http.StatusConflict
	case "permission_denied":
		return http.StatusForbidden
	}
	return http.StatusBadRequest
}
