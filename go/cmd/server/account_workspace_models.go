package main

import "time"

// Workspace is a shared space with its own backups, members and policies. The
// server stores only opaque key material for it; KeyGeneration counts team key
// changes, so copies and the bundle can say which key they are locked to.
type Workspace struct {
	ID            string `gorm:"primaryKey" json:"-"`
	Name          string `gorm:"not null" json:"-"`
	KeyGeneration int64  `gorm:"not null" json:"-"`
	// KeyChangeNeeded is set when a member leaves or is removed. Any admin or team
	// device runs the team key change, which clears it.
	KeyChangeNeeded bool `gorm:"not null;default:false" json:"-"`
	// AuditKeyGeneration and AuditPublicKey describe the workspace's audit key pair.
	// Generation 0 means no audit key yet. Entries name the generation they use.
	AuditKeyGeneration int64  `gorm:"not null;default:0" json:"-"`
	AuditPublicKey     string `gorm:"not null;default:''" json:"-"`
	// AuditKeyChangeNeeded is set when a reader leaves, is removed, or loses the
	// permission to read the audit log. Any reader's device clears it with a new key.
	AuditKeyChangeNeeded bool      `gorm:"not null;default:false" json:"-"`
	CreatedBy            string    `gorm:"index;not null" json:"-"`
	CreatedAt            time.Time `json:"-"`
	UpdatedAt            time.Time `json:"-"`
}

// WorkspaceMember links an account to a workspace. Role is a preset key or the id
// of a custom role. Status is invited, pending_approval or active.
type WorkspaceMember struct {
	ID          string    `gorm:"primaryKey" json:"-"`
	WorkspaceID string    `gorm:"uniqueIndex:idx_workspace_member;index;not null" json:"-"`
	UserID      string    `gorm:"uniqueIndex:idx_workspace_member;index;not null" json:"-"`
	Role        string    `gorm:"not null" json:"-"`
	Status      string    `gorm:"index;not null" json:"-"`
	CreatedAt   time.Time `json:"-"`
	UpdatedAt   time.Time `json:"-"`
}

// WorkspaceRole is a custom role built by an admin. Permissions is a JSON array of
// permission names.
type WorkspaceRole struct {
	ID          string    `gorm:"primaryKey" json:"-"`
	WorkspaceID string    `gorm:"uniqueIndex:idx_workspace_role_name;index;not null" json:"-"`
	Name        string    `gorm:"uniqueIndex:idx_workspace_role_name;not null" json:"-"`
	Permissions string    `gorm:"not null" json:"-"`
	CreatedAt   time.Time `json:"-"`
	UpdatedAt   time.Time `json:"-"`
}

// WorkspacePolicy holds the admin controls of one workspace as JSON (see
// workspacePolicy). One row per workspace.
type WorkspacePolicy struct {
	ID          string    `gorm:"primaryKey" json:"-"`
	WorkspaceID string    `gorm:"uniqueIndex;not null" json:"-"`
	Settings    string    `gorm:"not null" json:"-"`
	CreatedAt   time.Time `json:"-"`
	UpdatedAt   time.Time `json:"-"`
}

// WorkspaceKeyCopy is the team key locked to one member's account public key. The
// server cannot open WrappedKey. KeyGeneration is the team key it carries.
type WorkspaceKeyCopy struct {
	ID            string    `gorm:"primaryKey" json:"-"`
	WorkspaceID   string    `gorm:"uniqueIndex:idx_workspace_key_copy_member;not null" json:"-"`
	UserID        string    `gorm:"uniqueIndex:idx_workspace_key_copy_member;index;not null" json:"-"`
	KeyGeneration int64     `gorm:"not null" json:"-"`
	WrappedKey    string    `gorm:"not null" json:"-"`
	CreatedBy     string    `json:"-"`
	CreatedAt     time.Time `json:"-"`
	UpdatedAt     time.Time `json:"-"`
}

// WorkspaceBundle is the workspace key bundle: one opaque ciphertext locked with
// the team key. Generation is the compare-and-set token for writes; KeyGeneration
// is the team key it is locked with.
type WorkspaceBundle struct {
	ID            string    `gorm:"primaryKey" json:"-"`
	WorkspaceID   string    `gorm:"uniqueIndex;not null" json:"-"`
	Ciphertext    []byte    `gorm:"not null" json:"-"`
	Generation    int64     `gorm:"not null" json:"-"`
	KeyGeneration int64     `gorm:"not null" json:"-"`
	CreatedAt     time.Time `json:"-"`
	UpdatedAt     time.Time `json:"-"`
}

// WorkspaceBundleArchive keeps a workspace bundle that a write or a team key change
// replaced, so one bad write cannot destroy the keys of every team backup. Copies is
// a JSON array of the team key copies a key change replaced with it, or empty when
// the team key stayed the same. ReplacedBy is the account that made the write.
type WorkspaceBundleArchive struct {
	ID            string    `gorm:"primaryKey" json:"-"`
	WorkspaceID   string    `gorm:"index;not null" json:"-"`
	Ciphertext    []byte    `gorm:"not null" json:"-"`
	Generation    int64     `gorm:"not null" json:"-"`
	KeyGeneration int64     `gorm:"not null" json:"-"`
	Copies        string    `json:"-"`
	ReplacedBy    string    `json:"-"`
	ArchivedAt    time.Time `gorm:"index;not null" json:"-"`
}

// WorkspaceRemoval remembers that somebody removed a person from a workspace, so an
// invite link or company sign-in does not bring them back. Only a hash of the address
// is stored. The row goes when the person accepts a new email invite.
type WorkspaceRemoval struct {
	ID          string    `gorm:"primaryKey" json:"-"`
	WorkspaceID string    `gorm:"uniqueIndex:idx_workspace_removal;not null" json:"-"`
	EmailHash   string    `gorm:"uniqueIndex:idx_workspace_removal;not null" json:"-"`
	CreatedAt   time.Time `json:"-"`
}

// WorkspaceInvite is an invite by email or by link. Only the hash of the token is
// stored. Status is pending, accepted or revoked.
type WorkspaceInvite struct {
	ID          string    `gorm:"primaryKey" json:"-"`
	WorkspaceID string    `gorm:"index;not null" json:"-"`
	Kind        string    `gorm:"not null" json:"-"`
	Email       string    `json:"-"`
	Role        string    `gorm:"not null" json:"-"`
	TokenHash   string    `gorm:"uniqueIndex;not null" json:"-"`
	Status      string    `gorm:"index;not null" json:"-"`
	ExpiresAt   time.Time `gorm:"index;not null" json:"-"`
	InvitedBy   string    `gorm:"not null" json:"-"`
	CreatedAt   time.Time `json:"-"`
	UpdatedAt   time.Time `json:"-"`
}

// WorkspaceRestoreRequest asks the approvers for a restore, a bulk download or a
// copy out of a team backup. Details is opaque base64 for the approvers. Lifetime
// and GrantExpiresAt are set when the request is approved; a one-use grant is
// marked Consumed by its first use.
type WorkspaceRestoreRequest struct {
	ID             string     `gorm:"primaryKey" json:"-"`
	WorkspaceID    string     `gorm:"index;not null" json:"-"`
	RequesterID    string     `gorm:"index;not null" json:"-"`
	BackupID       string     `gorm:"not null" json:"-"`
	Kind           string     `gorm:"not null" json:"-"`
	Details        string     `json:"-"`
	Status         string     `gorm:"index;not null" json:"-"`
	Lifetime       string     `json:"-"`
	GrantExpiresAt *time.Time `json:"-"`
	Consumed       bool       `gorm:"not null;default:false" json:"-"`
	AnsweredBy     string     `json:"-"`
	AnsweredAt     *time.Time `json:"-"`
	CreatedAt      time.Time  `json:"-"`
	UpdatedAt      time.Time  `json:"-"`
}

// WorkspaceAuditKeyCopy is the audit private key (every generation the reader has
// kept, sealed by the engine) locked to one reader's account public key. The server
// cannot open WrappedKey. Generation is the audit key generation it belongs to.
type WorkspaceAuditKeyCopy struct {
	ID          string    `gorm:"primaryKey" json:"-"`
	WorkspaceID string    `gorm:"uniqueIndex:idx_workspace_audit_copy_reader;not null" json:"-"`
	UserID      string    `gorm:"uniqueIndex:idx_workspace_audit_copy_reader;index;not null" json:"-"`
	Generation  int64     `gorm:"not null" json:"-"`
	WrappedKey  string    `gorm:"not null" json:"-"`
	CreatedBy   string    `json:"-"`
	CreatedAt   time.Time `json:"-"`
	UpdatedAt   time.Time `json:"-"`
}

// WorkspaceAuditEntry is one audit log entry written by a member's device. The
// server stores Ciphertext as given; Kind is a coarse, non-secret tag so the
// admins' device can page by filter chip. Entries are paged by ID, newest first.
type WorkspaceAuditEntry struct {
	ID          uint   `gorm:"primaryKey" json:"-"`
	WorkspaceID string `gorm:"index;not null" json:"-"`
	WriterID    string `gorm:"not null" json:"-"`
	Kind        string `gorm:"index;not null" json:"-"`
	Ciphertext  []byte `gorm:"not null" json:"-"`
	// KeyGeneration is the audit key generation the entry is sealed to.
	KeyGeneration int64     `gorm:"not null;default:0" json:"-"`
	CreatedAt     time.Time `gorm:"index" json:"-"`
}
