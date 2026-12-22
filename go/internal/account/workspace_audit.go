package account

import (
	"encoding/json"
	"net/url"
	"slices"
	"strconv"
	"strings"
	"time"
)

// Audit kinds, as the server stores them and as the chips filter them.
const (
	auditRestore = "restore"
	auditDelete  = "delete"
	auditMember  = "member"
	auditOther   = "other"
)

// Action codes. The engine never writes English: the app words each code.
const (
	actWorkspaceCreated    = "workspace_created"
	actWorkspaceRenamed    = "workspace_renamed"
	actWorkspaceLeft       = "workspace_left"
	actOwnershipHandedOver = "ownership_handed_over"
	actMemberInvited       = "member_invited"
	actInviteLinkMade      = "invite_link_made"
	actMemberJoined        = "member_joined"
	actMemberApproved      = "member_approved"
	actMemberRoleChanged   = "member_role_changed"
	actMemberRemoved       = "member_removed"
	actRoleSaved           = "role_saved"
	actRoleDeleted         = "role_deleted"
	actPoliciesSaved       = "policies_saved"
	actRestoreRequested    = "restore_requested"
	actRestoreApproved     = "restore_approved"
	actRestoreDenied       = "restore_denied"
	actRestoreUsed         = "restore_used"
)

// maxAuditFiles is how many file names an entry keeps. FileCount still counts
// them all.
const maxAuditFiles = 50

// aadRecipients binds a recipient blob to its use.
const aadRecipients = "syncter-recipients-v1"

// recipientBlob is a value sealed for a set of accounts. The data is sealed
// under one random key. That key is locked to each reader's account public
// key, so each reader opens it with their own private key. No reader holds
// another reader's copy. Restore details use it.
type recipientBlob struct {
	Recipients map[string]string `json:"recipients"`
	Data       string            `json:"data"`
}

// sealForReaders returns the recipient blob for plain as standard base64 text.
// pubs maps a user id to that account's public key.
func sealForReaders(plain []byte, pubs map[string]string) (string, error) {
	if len(pubs) == 0 {
		return "", fail("recipients_missing")
	}
	key, err := randomBytes(32)
	if err != nil {
		return "", err
	}
	defer zero(key)
	data, err := sealAEAD(key, aadRecipients, plain)
	if err != nil {
		return "", err
	}
	blob := recipientBlob{Recipients: make(map[string]string, len(pubs)), Data: data}
	for userID, pub := range pubs {
		wrapped, err := sealForDevice(unb64(pub), key)
		if err != nil {
			return "", err
		}
		blob.Recipients[userID] = wrapped
	}
	raw, err := json.Marshal(blob)
	if err != nil {
		return "", err
	}
	return b64(raw), nil
}

// openForReader opens a recipient blob for userID with that account's private key.
// A blob that names no reader for userID is refused.
func openForReader(sealed, userID string, private []byte) ([]byte, error) {
	raw := unb64(sealed)
	var blob recipientBlob
	if len(raw) == 0 || json.Unmarshal(raw, &blob) != nil {
		return nil, errOpen
	}
	wrapped, ok := blob.Recipients[userID]
	if !ok {
		return nil, fail("not_recipient")
	}
	key, err := openFromDevice(private, wrapped)
	if err != nil {
		return nil, err
	}
	defer zero(key)
	return openAEAD(key, aadRecipients, blob.Data)
}

// auditActor names who did an action.
type auditActor struct {
	UserID string `json:"userId"`
	Email  string `json:"email"`
}

// auditTarget names what an action touched. Only the fields that apply are set.
type auditTarget struct {
	UserID     string `json:"userId,omitempty"`
	Email      string `json:"email,omitempty"`
	Role       string `json:"role,omitempty"`
	BackupID   string `json:"backupId,omitempty"`
	BackupName string `json:"backupName,omitempty"`
}

// auditEntry is the plaintext of one entry: what happened, when, by whom and to
// what. It never holds a key. Files keeps the first maxAuditFiles names and
// FileCount counts all of them.
type auditEntry struct {
	Kind      string       `json:"kind"`
	Action    string       `json:"action"`
	At        time.Time    `json:"at"`
	Actor     auditActor   `json:"actor"`
	Target    *auditTarget `json:"target,omitempty"`
	VersionAt *time.Time   `json:"versionAt,omitempty"`
	Scope     string       `json:"scope,omitempty"`
	Files     []string     `json:"files,omitempty"`
	FileCount int          `json:"fileCount"`
}

// setFiles stores the first maxAuditFiles names and the total count.
func (e *auditEntry) setFiles(paths []string) {
	e.FileCount = len(paths)
	e.Files = nil
	if len(paths) > maxAuditFiles {
		paths = paths[:maxAuditFiles]
	}
	if len(paths) > 0 {
		e.Files = append([]string(nil), paths...)
	}
}

// AuditRecord is one entry as the admin's device shows it. AuditKeyGeneration
// is the audit key generation the entry was sealed to.
type AuditRecord struct {
	ID                 uint  `json:"id"`
	AuditKeyGeneration int64 `json:"auditKeyGeneration"`
	auditEntry
}

// AuditQuery picks entries. Kind is empty (all), restore, delete, member or
// other. Text is matched without case against the action code, actor and
// target fields, backup id and name, and file names. Before pages back from an
// earlier entry. Limit is 1 to 200.
type AuditQuery struct {
	Before uint
	Kind   string
	Text   string
	Limit  int
}

// AuditPage is one result. NextBefore is set when older entries remain.
type AuditPage struct {
	Entries    []AuditRecord `json:"entries"`
	NextBefore uint          `json:"nextBefore"`
}

// queuedAudit is an entry waiting to be posted to one workspace.
type queuedAudit struct {
	WorkspaceID string     `json:"workspaceId"`
	Entry       auditEntry `json:"entry"`
}

// recordAuditLocked queues an entry for an action this device just performed,
// then posts the queue. The action already happened, so a failed post does not
// fail the call: the entry stays queued for the next team pass.
func (s *Service) recordAuditLocked(st *state, id string, e auditEntry) {
	e.At = time.Now().UTC()
	e.Actor = auditActor{UserID: st.UserID, Email: st.Email}
	st.AuditQueue = append(st.AuditQueue, queuedAudit{WorkspaceID: id, Entry: e})
	if err := s.saveState(st); err != nil {
		return
	}
	_ = s.flushAuditLocked(st, id)
}

// flushAuditLocked posts the queued entries of one workspace, oldest first.
func (s *Service) flushAuditLocked(st *state, id string) error {
	queue, err := flushQueue(st.AuditQueue, id, func(q queuedAudit) error {
		return s.postAuditLocked(st, id, q.Entry)
	})
	st.AuditQueue = queue
	if serr := s.saveState(st); serr != nil && err == nil {
		err = serr
	}
	return err
}

// flushQueue posts the entries of workspace id in order and returns the queue
// that is left. It stops at the first failed post, so later entries never pass
// an earlier one. Entries the workspace no longer takes are dropped: the
// workspace has no audit log, or the workspace is gone. Other entries stay.
func flushQueue(queue []queuedAudit, id string, post func(queuedAudit) error) ([]queuedAudit, error) {
	for {
		i := slices.IndexFunc(queue, func(q queuedAudit) bool { return q.WorkspaceID == id })
		if i < 0 {
			return queue, nil
		}
		err := post(queue[i])
		if err != nil && !droppableAudit(err) {
			return queue, err
		}
		queue = slices.Delete(queue, i, i+1)
	}
}

// droppableAudit reports the post failures that end an entry for good: the log
// is off for the workspace, the workspace is gone, or the server refuses the
// entry's size or shape.
func droppableAudit(err error) bool {
	switch codeOf(err) {
	case "audit_log_off", "workspace_not_found", "entry_invalid":
		return true
	}
	return false
}

// postAuditLocked seals one entry to the current audit public key and posts it.
// A workspace with no audit key yet gets one from this device when it may
// read the log; otherwise the entry waits.
func (s *Service) postAuditLocked(st *state, id string, e auditEntry) error {
	gen, pub, err := s.auditPublicKeyLocked(st, id)
	if err != nil {
		return err
	}
	if gen == 0 {
		if err := s.createAuditKeyLocked(st, id); err != nil {
			return fail("audit_key_missing")
		}
		if gen, pub, err = s.auditPublicKeyLocked(st, id); err != nil {
			return err
		}
		if gen == 0 {
			return fail("audit_key_missing")
		}
	}
	raw, err := json.Marshal(e)
	if err != nil {
		return err
	}
	defer zero(raw)
	sealed, err := sealForDevice(unb64(pub), raw)
	if err != nil {
		return err
	}
	return s.authedWith(st, "POST", wsPath(id, "/audit"), map[string]any{
		"kind":               e.Kind,
		"ciphertext":         sealed,
		"auditKeyGeneration": gen,
	}, nil)
}

// openAuditEntry opens one entry with the private key of its generation. An
// entry this account holds no key for is skipped.
func openAuditEntry(sealed string, priv []byte) (auditEntry, bool) {
	plain, err := openFromDevice(priv, sealed)
	if err != nil {
		return auditEntry{}, false
	}
	defer zero(plain)
	var e auditEntry
	if err := json.Unmarshal(plain, &e); err != nil {
		return auditEntry{}, false
	}
	return e, true
}

// ListAudit reads entries newest first. It opens each page and keeps the
// entries that match q, until q.Limit matches are found or the log ends. The
// kind filter runs on the server; the text filter runs here, on this device.
// Opening needs the bundle and this account's audit key copy.
func (s *Service) ListAudit(id string, q AuditQuery) (AuditPage, error) {
	if q.Limit < 1 || q.Limit > 200 {
		q.Limit = 50
	}
	var out AuditPage
	err := s.withSession(func(st *state) error {
		keys, _, err := s.auditCopyLocked(st, id)
		if err != nil {
			return err
		}
		if keys == nil {
			return fail("audit_key_missing")
		}
		defer zeroKeys(keys)
		before := q.Before
		for {
			path := wsPath(id, "/audit?limit=200")
			if before > 0 {
				path += "&before=" + strconv.FormatUint(uint64(before), 10)
			}
			if q.Kind != "" {
				path += "&kind=" + url.QueryEscape(q.Kind)
			}
			var resp struct {
				Entries []struct {
					ID                 uint   `json:"id"`
					Ciphertext         string `json:"ciphertext"`
					AuditKeyGeneration int64  `json:"auditKeyGeneration"`
				} `json:"entries"`
				NextBefore uint `json:"nextBefore"`
			}
			if err := s.authedWith(st, "GET", path, nil, &resp); err != nil {
				return err
			}
			for _, row := range resp.Entries {
				priv, ok := keys[row.AuditKeyGeneration]
				if !ok {
					continue
				}
				e, ok := openAuditEntry(row.Ciphertext, priv)
				if !ok || !matchesAudit(e, q.Text) {
					continue
				}
				out.Entries = append(out.Entries, AuditRecord{ID: row.ID, AuditKeyGeneration: row.AuditKeyGeneration, auditEntry: e})
				if len(out.Entries) == q.Limit {
					out.NextBefore = row.ID
					return nil
				}
			}
			if resp.NextBefore == 0 {
				return nil
			}
			before = resp.NextBefore
		}
	})
	return out, err
}

// matchesAudit reports whether an entry contains text, without case. An empty
// text matches every entry.
func matchesAudit(e auditEntry, text string) bool {
	text = strings.ToLower(strings.TrimSpace(text))
	if text == "" {
		return true
	}
	parts := []string{e.Action, e.Actor.Email}
	if e.Target != nil {
		parts = append(parts, e.Target.Email, e.Target.BackupID, e.Target.BackupName)
	}
	parts = append(parts, e.Files...)
	return strings.Contains(strings.ToLower(strings.Join(parts, " ")), text)
}
