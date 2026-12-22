package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"strconv"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/spf13/cobra"
)

// workspaceClient is the part of account.Service the workspace commands use.
type workspaceClient interface {
	ListWorkspaces() ([]account.Workspace, error)
	CreateWorkspace(name string) (account.Workspace, error)
	RenameWorkspace(id, name string) (account.Workspace, error)
	LeaveWorkspace(id string) error
	DeleteWorkspace(id string) error
	HandOverWorkspace(id, userID string) error
	ListMembers(id string) ([]account.Member, error)
	SetMemberRole(id, userID, role string) error
	ApproveMember(id, userID string) error
	RemoveMember(id, userID string) (account.MemberRemoval, error)
	ListRoles(id string) (account.RoleList, error)
	SaveRole(id, roleID, name string, permissions []string) (account.Role, error)
	DeleteRole(id, roleID string) error
	GetPolicies(id string) (json.RawMessage, error)
	SavePolicies(id string, policies json.RawMessage) (json.RawMessage, error)
	InviteByEmail(id, email, role string) (account.InviteResult, error)
	InviteLink(id, role string) (string, error)
	ListInvites(id string) ([]account.Invite, error)
	RevokeInvite(id, inviteID string) error
	AcceptInvite(token string) (account.AcceptedWorkspace, error)
	SyncWorkspaces() (account.TeamSyncResult, error)
	ListAudit(id string, q account.AuditQuery) (account.AuditPage, error)
	RestoreApprovers(id string) ([]account.RestoreApprover, error)
	RequestRestore(id string, in account.RestoreDetails) (account.RestoreRequest, error)
	RestoreRequests(id string) ([]account.RestoreRequest, error)
	RestoreRequest(id, requestID string) (account.RestoreRequest, error)
	AnswerRestoreRequest(id, requestID string, approve bool) (account.RestoreRequest, error)
	UseRestoreGrant(id, requestID string) (account.RestoreRequest, error)
	WorkspaceSSOGet(id string) (*account.WorkspaceSSO, error)
	WorkspaceSSOSave(id, issuer, clientID, clientSecret string, requireSignIn bool) (account.WorkspaceSSO, error)
	WorkspaceSSODelete(id string) error
	WorkspaceDomains(id string) ([]account.WorkspaceDomain, error)
	WorkspaceDomainAdd(id, domain string) (account.WorkspaceDomain, error)
	WorkspaceDomainVerify(id, domain string) (account.WorkspaceDomain, error)
	WorkspaceDomainRemove(id, domain string) error
}

var workspaceCmd = &cobra.Command{
	Use:   "workspace",
	Short: "Manage workspaces: members, roles, policies, invites, restores and the audit log",
	Long: `Manage the workspaces this account belongs to. Ids come from 'workspace list'.
Keys are never printed. The invite token is shown once, by 'workspace invite-link'.`,
	Args: cobra.NoArgs,
}

// workspaceRun opens the vault and runs fn with the workspace client.
func workspaceRun(fn func(workspaceClient) error) error {
	return accountCommand(func(svc *account.Service) error { return fn(svc) })
}

// simpleWS builds a command that takes exactly args and runs fn.
func simpleWS(use, short string, args int, fn func(c workspaceClient, a []string, out io.Writer) error) *cobra.Command {
	return &cobra.Command{
		Use:   use,
		Short: short,
		Args:  cobra.ExactArgs(args),
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error { return fn(c, a, os.Stdout) })
		},
	}
}

// writeRows prints v as JSON with --json, else one row per item.
func writeRows(out io.Writer, v any, rows []string) error {
	if jsonFlag {
		enc := json.NewEncoder(out)
		enc.SetIndent("", "  ")
		return enc.Encode(v)
	}
	for _, r := range rows {
		if _, err := fmt.Fprintln(out, r); err != nil {
			return err
		}
	}
	return nil
}

// workspaceName finds the name of a workspace for a question about it.
func workspaceName(c workspaceClient, id string) (string, error) {
	list, err := c.ListWorkspaces()
	if err != nil {
		return "", err
	}
	for _, ws := range list {
		if ws.ID == id {
			return ws.Name, nil
		}
	}
	return "", fmt.Errorf("no workspace %q; see: syncter workspace list", id)
}

// confirmWorkspaceLoss asks before a workspace change that cannot be taken
// back. lost gets the workspace's name and says what is lost. With typeName the
// person types that name instead of "yes".
func confirmWorkspaceLoss(c workspaceClient, id string, yes, typeName bool, lost func(name string) (string, error)) error {
	if yes {
		return nil
	}
	name, err := workspaceName(c, id)
	if err != nil {
		return err
	}
	text, err := lost(name)
	if err != nil {
		return err
	}
	if !typeName {
		name = ""
	}
	return confirmLoss(false, text, name)
}

// memberEmail finds the email of a member for a question about them.
func memberEmail(c workspaceClient, id, userID string) (string, error) {
	members, err := c.ListMembers(id)
	if err != nil {
		return "", err
	}
	for _, m := range members {
		if m.UserID == userID {
			return m.Email, nil
		}
	}
	return "", fmt.Errorf("no member %q in this workspace; see: syncter workspace members %s", userID, id)
}

func runWorkspaceLeave(c workspaceClient, id string, yes bool, out io.Writer) error {
	if err := confirmWorkspaceLoss(c, id, yes, false, func(name string) (string, error) {
		return "you leave " + name + " and lose access to its backups on this device", nil
	}); err != nil {
		return err
	}
	if err := c.LeaveWorkspace(id); err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"success": true, "workspaceId": id}, [][2]string{{"left", id}})
}

func runWorkspaceDelete(c workspaceClient, id string, yes bool, out io.Writer) error {
	if err := confirmWorkspaceLoss(c, id, yes, true, func(name string) (string, error) {
		return name + " is deleted with its members, invites, audit log and backup keys, and this cannot be undone", nil
	}); err != nil {
		return err
	}
	if err := c.DeleteWorkspace(id); err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"success": true, "workspaceId": id}, [][2]string{{"deleted", id}})
}

func runWorkspaceHandOver(c workspaceClient, id, userID string, yes bool, out io.Writer) error {
	if err := confirmWorkspaceLoss(c, id, yes, true, func(name string) (string, error) {
		email, err := memberEmail(c, id, userID)
		return email + " becomes the owner of " + name + ", and only they can hand it back", err
	}); err != nil {
		return err
	}
	if err := c.HandOverWorkspace(id, userID); err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"success": true}, [][2]string{{"ownership handed over", "yes"}})
}

func runWorkspaceRemoveMember(c workspaceClient, id, userID string, yes bool, out io.Writer) error {
	if err := confirmWorkspaceLoss(c, id, yes, false, func(name string) (string, error) {
		email, err := memberEmail(c, id, userID)
		return email + " loses access to " + name + " backups", err
	}); err != nil {
		return err
	}
	removal, err := c.RemoveMember(id, userID)
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{
		"success":              true,
		"keyChangeNeeded":      removal.KeyChangeNeeded,
		"inviteLinksTurnedOff": removal.InviteLinksTurnedOff,
	}, [][2]string{
		{"removed", "yes"},
		{"team key change needed", yesNo(removal.KeyChangeNeeded)},
		{"invite links turned off", strconv.Itoa(removal.InviteLinksTurnedOff)},
	})
}

func runWorkspaceRoleDelete(c workspaceClient, id, roleID string, yes bool, out io.Writer) error {
	if err := confirmWorkspaceLoss(c, id, yes, false, func(name string) (string, error) {
		roles, err := c.ListRoles(id)
		if err != nil {
			return "", err
		}
		for _, r := range roles.Custom {
			if r.ID == roleID {
				return "the role " + r.Name + " is deleted from " + name, nil
			}
		}
		return "", fmt.Errorf("no custom role %q in this workspace; see: syncter workspace roles %s", roleID, id)
	}); err != nil {
		return err
	}
	if err := c.DeleteRole(id, roleID); err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"success": true}, [][2]string{{"deleted", "yes"}})
}

func runWorkspaceList(c workspaceClient, out io.Writer) error {
	list, err := c.ListWorkspaces()
	if err != nil {
		return err
	}
	rows := make([]string, 0, len(list))
	for _, ws := range list {
		rows = append(rows, fmt.Sprintf("%s  %-24s %-16s %s", ws.ID, ws.Name, ws.Status, ws.RoleName))
	}
	return writeRows(out, map[string]any{"workspaces": list}, rows)
}

func runWorkspaceMembers(c workspaceClient, id string, out io.Writer) error {
	members, err := c.ListMembers(id)
	if err != nil {
		return err
	}
	rows := make([]string, 0, len(members))
	for _, m := range members {
		rows = append(rows, fmt.Sprintf("%s  %-30s %-16s %s", m.UserID, m.Email, m.Status, m.RoleName))
	}
	return writeRows(out, map[string]any{"members": members}, rows)
}

func runWorkspaceRoles(c workspaceClient, id string, out io.Writer) error {
	roles, err := c.ListRoles(id)
	if err != nil {
		return err
	}
	rows := []string{}
	for _, r := range roles.Presets {
		rows = append(rows, fmt.Sprintf("%s  %-20s preset  %s", r.ID, r.Name, strings.Join(r.Permissions, ",")))
	}
	for _, r := range roles.Custom {
		rows = append(rows, fmt.Sprintf("%s  %-20s custom  %s", r.ID, r.Name, strings.Join(r.Permissions, ",")))
	}
	return writeRows(out, roles, rows)
}

func runWorkspaceInvites(c workspaceClient, id string, out io.Writer) error {
	invites, err := c.ListInvites(id)
	if err != nil {
		return err
	}
	rows := make([]string, 0, len(invites))
	for _, in := range invites {
		target := in.Email
		if in.Kind == "link" {
			target = "invite link"
		}
		rows = append(rows, fmt.Sprintf("%s  %-8s %-30s %-12s expires %s", in.ID, in.Kind, target, in.RoleName, in.ExpiresAt.UTC().Format("2006-01-02")))
	}
	return writeRows(out, map[string]any{"invites": invites}, rows)
}

func runWorkspaceAudit(c workspaceClient, id string, q account.AuditQuery, out io.Writer) error {
	page, err := c.ListAudit(id, q)
	if err != nil {
		return err
	}
	rows := make([]string, 0, len(page.Entries))
	for _, e := range page.Entries {
		rows = append(rows, auditRow(e))
	}
	return writeRows(out, page, rows)
}

// auditRow prints one entry: id, kind, action code, actor, target, time and
// the file count when there are files. The app words the codes; the CLI shows
// them as they are.
func auditRow(e account.AuditRecord) string {
	target := "-"
	if t := e.Target; t != nil {
		switch {
		case t.Email != "":
			target = t.Email
		case t.BackupName != "":
			target = t.BackupName
		case t.BackupID != "":
			target = t.BackupID
		case t.Role != "":
			target = t.Role
		}
	}
	row := fmt.Sprintf("%d  %-8s %-24s %-28s %-28s %s", e.ID, e.Kind, e.Action, e.Actor.Email, target, e.At.UTC().Format(time.RFC3339))
	if e.FileCount > 0 {
		row += fmt.Sprintf("  files %d", e.FileCount)
	}
	return row
}

func runWorkspacePolicies(c workspaceClient, id string, out io.Writer) error {
	p, err := c.GetPolicies(id)
	if err != nil {
		return err
	}
	return writePolicies(out, p)
}

// writePolicies prints the policy object as indented JSON.
func writePolicies(out io.Writer, p json.RawMessage) error {
	var pretty map[string]any
	if err := json.Unmarshal(p, &pretty); err != nil {
		return err
	}
	enc := json.NewEncoder(out)
	enc.SetIndent("", "  ")
	return enc.Encode(pretty)
}

// runWorkspacePoliciesSet saves a policy object read from a file ("-" is stdin).
func runWorkspacePoliciesSet(c workspaceClient, id, file string, stdin io.Reader, out io.Writer) error {
	var raw []byte
	var err error
	if file == "-" {
		raw, err = io.ReadAll(stdin)
	} else {
		raw, err = os.ReadFile(file)
	}
	if err != nil {
		return err
	}
	if !json.Valid(raw) {
		return errors.New("the policies file is not JSON")
	}
	saved, err := c.SavePolicies(id, raw)
	if err != nil {
		return err
	}
	return writePolicies(out, saved)
}

// runWorkspaceInviteLink prints the one-time invite token. The server shows it
// once, so the command prints it exactly once.
func runWorkspaceInviteLink(c workspaceClient, id, role string, out io.Writer) error {
	token, err := c.InviteLink(id, role)
	if err != nil {
		return err
	}
	return writeAccountResult(out, map[string]any{"token": token}, [][2]string{
		{"invite token (shown once)", token},
	})
}

// runWorkspaceAccept joins with an invite token read from stdin, so the token
// never reaches the shell history.
func runWorkspaceAccept(c workspaceClient, stdin io.Reader, out io.Writer) error {
	token, err := readStdinLine(stdin)
	if err != nil {
		return err
	}
	token = strings.TrimSpace(token)
	if token == "" {
		return errors.New("no invite token given on stdin")
	}
	ws, err := c.AcceptInvite(token)
	if err != nil {
		return err
	}
	return writeAccountResult(out, ws, [][2]string{
		{"workspace", ws.Name},
		{"id", ws.ID},
		{"status", ws.Status},
	})
}

func runWorkspaceSync(c workspaceClient, out io.Writer) error {
	res, err := c.SyncWorkspaces()
	if err != nil {
		return err
	}
	return writeAccountResult(out, res, [][2]string{
		{"opened", fmt.Sprint(len(res.Opened))},
		{"handed out", fmt.Sprint(res.HandedOut)},
		{"rotated", fmt.Sprint(len(res.Rotated))},
		{"removed", fmt.Sprint(len(res.Removed))},
	})
}

func runWorkspaceRestoreRequests(c workspaceClient, id string, out io.Writer) error {
	reqs, err := c.RestoreRequests(id)
	if err != nil {
		return err
	}
	rows := make([]string, 0, len(reqs))
	for _, r := range reqs {
		rows = append(rows, fmt.Sprintf("%s  %-14s %-10s %-28s %s", r.ID, r.Kind, r.Status, r.RequesterEmail, detailsName(r)))
	}
	return writeRows(out, map[string]any{"requests": reqs}, rows)
}

// detailsName is the backup name of a request, or "-" when it is not visible.
func detailsName(r account.RestoreRequest) string {
	if r.Details == nil || r.Details.BackupName == "" {
		return "-"
	}
	return r.Details.BackupName
}

// runWorkspaceRestoreApprovers lists who approves restores. Keys are not shown.
func runWorkspaceRestoreApprovers(c workspaceClient, id string, out io.Writer) error {
	list, err := c.RestoreApprovers(id)
	if err != nil {
		return err
	}
	rows := make([]string, 0, len(list))
	for _, a := range list {
		rows = append(rows, fmt.Sprintf("%s  %s", a.UserID, a.Email))
	}
	return writeRows(out, map[string]any{"approvers": list}, rows)
}

// writeRestore prints one restore request. The details are shown only when the
// server opened them for this person: each path on its own line.
func writeRestore(out io.Writer, r account.RestoreRequest) error {
	lines := [][2]string{
		{"request", r.ID},
		{"kind", r.Kind},
		{"backup", r.BackupID},
		{"status", r.Status},
	}
	if d := r.Details; d != nil {
		lines = append(lines,
			[2]string{"backup name", d.BackupName},
			[2]string{"scope", d.Scope},
			[2]string{"version time", d.VersionAt.UTC().Format(time.RFC3339)},
			[2]string{"items", fmt.Sprint(d.ItemCount)},
			[2]string{"total size", fmt.Sprint(d.TotalSize)},
		)
		for _, p := range d.Paths {
			lines = append(lines, [2]string{"path", p})
		}
	}
	return writeAccountResult(out, map[string]any{"request": r}, lines)
}

func init() {
	var roleFlag, kindFlag, scopeFlag, backupNameFlag, versionAtFlag, textFlag, policiesFile, permsFlag, roleIDFlag string
	var pathFlags []string
	var totalSizeFlag int64
	var approveFlag, denyFlag, yesFlag bool
	var beforeFlag uint
	var limitFlag int

	list := simpleWS("list", "List the workspaces this account belongs to", 0, func(c workspaceClient, _ []string, out io.Writer) error {
		return runWorkspaceList(c, out)
	})
	list.Args = cobra.NoArgs

	create := simpleWS("create <name>", "Create a workspace; this account is its owner", 1, func(c workspaceClient, a []string, out io.Writer) error {
		ws, err := c.CreateWorkspace(a[0])
		if err != nil {
			return err
		}
		return writeAccountResult(out, ws, [][2]string{{"workspace", ws.Name}, {"id", ws.ID}})
	})
	rename := simpleWS("rename <id> <name>", "Rename a workspace", 2, func(c workspaceClient, a []string, out io.Writer) error {
		ws, err := c.RenameWorkspace(a[0], a[1])
		if err != nil {
			return err
		}
		return writeAccountResult(out, ws, [][2]string{{"workspace", ws.Name}})
	})
	leave := simpleWS("leave <id>", "Leave a workspace (its team key changes for the others)", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceLeave(c, a[0], yesFlag, out)
	})
	del := simpleWS("delete <id>", "Delete a workspace (owner only)", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceDelete(c, a[0], yesFlag, out)
	})
	handOver := simpleWS("hand-over <id> <user-id>", "Hand workspace ownership to an active member (owner only)", 2, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceHandOver(c, a[0], a[1], yesFlag, out)
	})
	members := simpleWS("members <id>", "List the members of a workspace", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceMembers(c, a[0], out)
	})
	setRole := simpleWS("set-role <id> <user-id> <role>", "Change a member's role (a preset or a custom role id)", 3, func(c workspaceClient, a []string, out io.Writer) error {
		if err := c.SetMemberRole(a[0], a[1], a[2]); err != nil {
			return err
		}
		return writeAccountResult(out, map[string]any{"success": true}, [][2]string{{"role changed", "yes"}})
	})
	approve := simpleWS("approve <id> <user-id>", "Approve a member waiting for approval", 2, func(c workspaceClient, a []string, out io.Writer) error {
		if err := c.ApproveMember(a[0], a[1]); err != nil {
			return err
		}
		return writeAccountResult(out, map[string]any{"success": true}, [][2]string{{"approved", "yes"}})
	})
	remove := simpleWS("remove <id> <user-id>", "Remove a member; the team key changes", 2, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceRemoveMember(c, a[0], a[1], yesFlag, out)
	})
	roles := simpleWS("roles <id>", "List the presets and custom roles of a workspace", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceRoles(c, a[0], out)
	})
	roleSave := simpleWS("role-save <id> <name>", "Create or change a custom role (--role-id to change one)", 2, func(c workspaceClient, a []string, out io.Writer) error {
		perms := []string{}
		for _, p := range strings.Split(permsFlag, ",") {
			if p = strings.TrimSpace(p); p != "" {
				perms = append(perms, p)
			}
		}
		role, err := c.SaveRole(a[0], roleIDFlag, a[1], perms)
		if err != nil {
			return err
		}
		return writeAccountResult(out, role, [][2]string{{"role", role.Name}, {"id", role.ID}})
	})
	roleDelete := simpleWS("role-delete <id> <role-id>", "Delete a custom role", 2, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceRoleDelete(c, a[0], a[1], yesFlag, out)
	})
	policies := &cobra.Command{Use: "policies", Short: "Show or set a workspace's policies", Args: cobra.NoArgs}
	policiesShow := simpleWS("show <id>", "Show the policies of a workspace (admins)", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspacePolicies(c, a[0], out)
	})
	policiesSet := &cobra.Command{
		Use:   "set <id>",
		Short: "Save the policies of a workspace from a JSON file (--file -, or stdin)",
		Args:  cobra.ExactArgs(1),
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error {
				return runWorkspacePoliciesSet(c, a[0], policiesFile, os.Stdin, os.Stdout)
			})
		},
	}
	policiesSet.Flags().StringVar(&policiesFile, "file", "-", "policies JSON file, or - for stdin")
	policies.AddCommand(policiesShow, policiesSet)

	invite := simpleWS("invite <id> <email>", "Invite a person by email", 2, func(c workspaceClient, a []string, out io.Writer) error {
		res, err := c.InviteByEmail(a[0], a[1], roleFlag)
		if err != nil {
			return err
		}
		return writeAccountResult(out, res, [][2]string{
			{"invite", res.Invite.ID},
			{"email sent", yesNo(res.EmailSent)},
			{"member status", res.MemberStatus},
		})
	})
	inviteLink := simpleWS("invite-link <id>", "Make an invite link (the token is shown once)", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceInviteLink(c, a[0], roleFlag, out)
	})
	invites := simpleWS("invites <id>", "List the pending invites", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceInvites(c, a[0], out)
	})
	revoke := simpleWS("revoke-invite <id> <invite-id>", "Turn an invite off", 2, func(c workspaceClient, a []string, out io.Writer) error {
		if err := c.RevokeInvite(a[0], a[1]); err != nil {
			return err
		}
		return writeAccountResult(out, map[string]any{"success": true}, [][2]string{{"invite turned off", "yes"}})
	})
	accept := &cobra.Command{
		Use:   "accept",
		Short: "Join a workspace with an invite token read from stdin",
		Long:  "Join a workspace. The invite token is read from stdin, one line, so it stays out of the shell history.",
		Args:  cobra.NoArgs,
		RunE: func(cmd *cobra.Command, a []string) error {
			return workspaceRun(func(c workspaceClient) error { return runWorkspaceAccept(c, os.Stdin, os.Stdout) })
		},
	}
	syncCmd := simpleWS("sync", "Run the team pass now (keys, copies, key changes)", 0, func(c workspaceClient, _ []string, out io.Writer) error {
		return runWorkspaceSync(c, out)
	})
	syncCmd.Args = cobra.NoArgs

	audit := simpleWS("audit <id>", "Search the audit log (newest first)", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceAudit(c, a[0], account.AuditQuery{Before: beforeFlag, Kind: kindFlag, Text: textFlag, Limit: limitFlag}, out)
	})

	restoreRequest := simpleWS("restore-request <id> <backup-id>", "Ask the approvers for a restore, whole-backup restore, bulk download or copy out", 2, func(c workspaceClient, a []string, out io.Writer) error {
		in := account.RestoreDetails{
			BackupID:   a[1],
			BackupName: backupNameFlag,
			Scope:      scopeFlag,
			Paths:      pathFlags,
			TotalSize:  totalSizeFlag,
		}
		if versionAtFlag != "" {
			t, err := time.Parse(time.RFC3339, versionAtFlag)
			if err != nil {
				return fmt.Errorf("--version-at must be a time such as 2026-12-01T09:00:00Z: %w", err)
			}
			in.VersionAt = t
		}
		r, err := c.RequestRestore(a[0], in)
		if err != nil {
			return err
		}
		return writeRestore(out, r)
	})
	restoreApprovers := simpleWS("restore-approvers <id>", "List the members who approve restores", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceRestoreApprovers(c, a[0], out)
	})
	restoreList := simpleWS("restore-requests <id>", "List restore requests you can see", 1, func(c workspaceClient, a []string, out io.Writer) error {
		return runWorkspaceRestoreRequests(c, a[0], out)
	})
	restoreStatus := simpleWS("restore-status <id> <request-id>", "Show one restore request", 2, func(c workspaceClient, a []string, out io.Writer) error {
		r, err := c.RestoreRequest(a[0], a[1])
		if err != nil {
			return err
		}
		return writeRestore(out, r)
	})
	restoreAnswer := simpleWS("restore-answer <id> <request-id>", "Approve (--approve) or deny (--deny) a restore request", 2, func(c workspaceClient, a []string, out io.Writer) error {
		if approveFlag == denyFlag {
			return errors.New("pass exactly one of --approve or --deny")
		}
		r, err := c.AnswerRestoreRequest(a[0], a[1], approveFlag)
		if err != nil {
			return err
		}
		return writeRestore(out, r)
	})
	restoreUse := simpleWS("restore-use <id> <request-id>", "Use an approved restore grant before a restore", 2, func(c workspaceClient, a []string, out io.Writer) error {
		r, err := c.UseRestoreGrant(a[0], a[1])
		if err != nil {
			return err
		}
		return writeRestore(out, r)
	})

	for _, asks := range []*cobra.Command{leave, del, handOver, remove, roleDelete} {
		asks.Flags().BoolVar(&yesFlag, "yes", false, "do it without asking")
	}
	inviteLink.Flags().StringVar(&roleFlag, "role", "member", "role for the invite: owner is refused, admin, member or restore_only, or a custom role id")
	invite.Flags().StringVar(&roleFlag, "role", "member", "role for the invite: admin, member or restore_only, or a custom role id")
	roleSave.Flags().StringVar(&permsFlag, "permissions", "", "comma-separated permission names")
	roleSave.Flags().StringVar(&roleIDFlag, "role-id", "", "id of the custom role to change (empty creates one)")
	audit.Flags().StringVar(&kindFlag, "kind", "", "restore, delete, member or other (empty: all)")
	audit.Flags().StringVar(&textFlag, "text", "", "search text: action, backup id, actor email or file names")
	audit.Flags().UintVar(&beforeFlag, "before", 0, "only entries older than this id (from nextBefore)")
	audit.Flags().IntVar(&limitFlag, "limit", 50, "entries per page, 1 to 200")
	restoreRequest.Flags().StringVar(&scopeFlag, "scope", "restore", "restore, whole_backup, bulk_download, copy_out or password_key")
	restoreRequest.Flags().StringVar(&backupNameFlag, "backup-name", "", "backup name the approver sees")
	restoreRequest.Flags().StringVar(&versionAtFlag, "version-at", "", "version time (RFC 3339), empty for the latest")
	restoreRequest.Flags().StringArrayVar(&pathFlags, "path", nil, "a path in the request (repeat for each path)")
	restoreRequest.Flags().Int64Var(&totalSizeFlag, "total-size", 0, "total size in bytes")
	restoreAnswer.Flags().BoolVar(&approveFlag, "approve", false, "approve the request")
	restoreAnswer.Flags().BoolVar(&denyFlag, "deny", false, "deny the request")

	restore := &cobra.Command{Use: "restore", Short: "Restore requests that need approval", Args: cobra.NoArgs}
	restore.AddCommand(restoreRequest, restoreApprovers, restoreList, restoreStatus, restoreAnswer, restoreUse)

	workspaceCmd.AddCommand(list, create, rename, leave, del, handOver, members, setRole, approve, remove,
		roles, roleSave, roleDelete, policies, invite, inviteLink, invites, revoke, accept, syncCmd, audit, restore)
}
