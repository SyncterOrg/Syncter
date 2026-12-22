package account

import (
	"encoding/json"
	"slices"
	"time"
)

// Restore scopes. The approval rule covers whole-backup restores and bulk
// downloads; copy out follows it too, and so does a new password key, which opens
// the whole backup outside Syncter. The server kind is derived from the scope.
const (
	ScopeRestore      = "restore"
	ScopeWholeBackup  = "whole_backup"
	ScopeBulkDownload = "bulk_download"
	ScopeCopyOut      = "copy_out"
	ScopePasswordKey  = "password_key"
)

// RestoreDetails is what a requester asks an approver to allow. It is
// structured: the app words it. Paths holds the first maxAuditFiles paths of a
// request; ItemCount counts them all.
type RestoreDetails struct {
	BackupID   string    `json:"backupId"`
	BackupName string    `json:"backupName"`
	VersionAt  time.Time `json:"versionAt"`
	Scope      string    `json:"scope"`
	Paths      []string  `json:"paths"`
	ItemCount  int       `json:"itemCount"`
	TotalSize  int64     `json:"totalSize"`
}

// RestoreRequest is a restore request. Details is set for a named approver and
// for the requester when the request is made here; nil for anyone else.
type RestoreRequest struct {
	ID             string          `json:"id"`
	BackupID       string          `json:"backupId"`
	Kind           string          `json:"kind"`
	Status         string          `json:"status"`
	RequesterEmail string          `json:"requesterEmail"`
	RequestedAt    time.Time       `json:"requestedAt"`
	Lifetime       string          `json:"lifetime,omitempty"`
	GrantExpiresAt *time.Time      `json:"grantExpiresAt"`
	Consumed       bool            `json:"consumed"`
	Details        *RestoreDetails `json:"details,omitempty"`
}

// RestoreApprover is a member who may approve restore requests. The account
// key stays inside the engine.
type RestoreApprover struct {
	UserID string `json:"userId"`
	Email  string `json:"email"`
}

// restoreRequestWire is the server view. Details there is sealed for the approvers.
type restoreRequestWire struct {
	ID             string     `json:"id"`
	BackupID       string     `json:"backupId"`
	Kind           string     `json:"kind"`
	Details        string     `json:"details"`
	Status         string     `json:"status"`
	RequesterEmail string     `json:"requesterEmail"`
	RequestedAt    time.Time  `json:"requestedAt"`
	Lifetime       string     `json:"lifetime,omitempty"`
	GrantExpiresAt *time.Time `json:"grantExpiresAt"`
	Consumed       bool       `json:"consumed"`
}

// approverWire is one entry of GET .../restore-approvers.
type approverWire struct {
	UserID           string `json:"userId"`
	Email            string `json:"email"`
	AccountPublicKey string `json:"accountPublicKey"`
}

// checkRestoreDetails checks the scope and counts the paths. Paths stay whole;
// the sealed copy keeps only the first maxAuditFiles.
func checkRestoreDetails(d RestoreDetails) (RestoreDetails, error) {
	switch d.Scope {
	case ScopeRestore, ScopeWholeBackup, ScopeBulkDownload, ScopeCopyOut, ScopePasswordKey:
	default:
		return RestoreDetails{}, fail("scope_invalid")
	}
	d.ItemCount = len(d.Paths)
	return d, nil
}

// serverKind maps a scope to the kind the server stores and approves.
func serverKind(scope string) string {
	switch scope {
	case ScopeBulkDownload, ScopeCopyOut, ScopePasswordKey:
		return scope
	}
	return ScopeRestore
}

// sentDetails returns the copy of d that is sealed for approvers.
func sentDetails(d RestoreDetails) RestoreDetails {
	out := d
	out.Paths = nil
	if len(d.Paths) > 0 {
		n := min(len(d.Paths), maxAuditFiles)
		out.Paths = slices.Clone(d.Paths[:n])
	}
	return out
}

// RestoreApprovers lists the members who approve restores for a workspace. Any
// member who may restore can read the list, so the requester knows whom to
// seal the details for. It is empty when restore approval is off.
func (s *Service) RestoreApprovers(id string) ([]RestoreApprover, error) {
	out, _, err := s.RestoreApproval(id)
	return out, err
}

// RestoreApproval is RestoreApprovers plus whether the workspace requires
// approval. Required with no approver means nobody can approve a restore now,
// which must stop the restore rather than let it through.
func (s *Service) RestoreApproval(id string) ([]RestoreApprover, bool, error) {
	var out []RestoreApprover
	var required bool
	err := s.withSession(func(st *state) error {
		var resp struct {
			Approvers []approverWire `json:"approvers"`
			Required  bool           `json:"required"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/restore-approvers"), nil, &resp); err != nil {
			return err
		}
		for _, a := range resp.Approvers {
			out = append(out, RestoreApprover{UserID: a.UserID, Email: a.Email})
		}
		required = resp.Required
		return nil
	})
	return out, required, err
}

// RequestRestore asks the approvers to allow a restore, a bulk download or a
// copy out. The details are sealed for the approvers only, so the server cannot
// read them.
func (s *Service) RequestRestore(id string, in RestoreDetails) (RestoreRequest, error) {
	d, err := checkRestoreDetails(in)
	if err != nil {
		return RestoreRequest{}, err
	}
	var out RestoreRequest
	err = s.withSession(func(st *state) error {
		var resp struct {
			Approvers []approverWire `json:"approvers"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/restore-approvers"), nil, &resp); err != nil {
			return err
		}
		if len(resp.Approvers) == 0 {
			return fail("approver_missing")
		}
		readers := map[string]string{}
		for _, a := range resp.Approvers {
			if a.AccountPublicKey == "" {
				return fail("approver_key_missing")
			}
			readers[a.UserID] = a.AccountPublicKey
		}
		plain, err := json.Marshal(sentDetails(d))
		if err != nil {
			return err
		}
		sealed, err := sealForReaders(plain, readers)
		if err != nil {
			return err
		}
		var posted struct {
			Request restoreRequestWire `json:"request"`
		}
		if err := s.authedWith(st, "POST", wsPath(id, "/restore-requests"), map[string]string{
			"backupId": d.BackupID,
			"kind":     serverKind(d.Scope),
			"details":  sealed,
		}, &posted); err != nil {
			return err
		}
		mine := sentDetails(d)
		out = requestFromWire(posted.Request, &mine)
		s.recordAuditLocked(st, id, restoreEntry(actRestoreRequested, d))
		return nil
	})
	return out, err
}

// restoreEntry builds the audit entry of a restore action from its details.
func restoreEntry(action string, d RestoreDetails) auditEntry {
	versionAt := d.VersionAt
	e := auditEntry{
		Kind:      auditRestore,
		Action:    action,
		Target:    &auditTarget{BackupID: d.BackupID, BackupName: d.BackupName},
		VersionAt: &versionAt,
		Scope:     d.Scope,
	}
	e.setFiles(d.Paths)
	if d.ItemCount > e.FileCount {
		e.FileCount = d.ItemCount
	}
	return e
}

// RestoreRequests lists the pending requests this account may decide on. The
// server returns none to anyone who is not a named approver.
func (s *Service) RestoreRequests(id string) ([]RestoreRequest, error) {
	var out []RestoreRequest
	err := s.withSession(func(st *state) error {
		var resp struct {
			Requests []restoreRequestWire `json:"requests"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/restore-requests"), nil, &resp); err != nil {
			return err
		}
		for _, w := range resp.Requests {
			out = append(out, s.requestWithDetails(st, w))
		}
		return nil
	})
	return out, err
}

// RestoreRequest reads one request. The requester and the approvers may read it.
func (s *Service) RestoreRequest(id, requestID string) (RestoreRequest, error) {
	var out RestoreRequest
	err := s.withSession(func(st *state) error {
		var resp struct {
			Request restoreRequestWire `json:"request"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/restore-requests/"+escape(requestID)), nil, &resp); err != nil {
			return err
		}
		out = s.requestWithDetails(st, resp.Request)
		return nil
	})
	return out, err
}

// AnswerRestoreRequest approves or denies a request. Only a named approver gets
// through; the server refuses the requester's own request.
func (s *Service) AnswerRestoreRequest(id, requestID string, approve bool) (RestoreRequest, error) {
	var out RestoreRequest
	err := s.withSession(func(st *state) error {
		action, code := "/deny", actRestoreDenied
		if approve {
			action, code = "/approve", actRestoreApproved
		}
		// Read the request first: the audit entry names what the approver decided on.
		var before struct {
			Request restoreRequestWire `json:"request"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/restore-requests/"+escape(requestID)), nil, &before); err != nil {
			return err
		}
		seen := s.requestWithDetails(st, before.Request)
		var resp struct {
			Request restoreRequestWire `json:"request"`
		}
		if err := s.authedWith(st, "POST", wsPath(id, "/restore-requests/"+escape(requestID)+action), nil, &resp); err != nil {
			return err
		}
		out = requestFromWire(resp.Request, seen.Details)
		if seen.Details != nil {
			s.recordAuditLocked(st, id, restoreEntry(code, *seen.Details))
		} else {
			s.recordAuditLocked(st, id, auditEntry{Kind: auditRestore, Action: code, Target: &auditTarget{BackupID: out.BackupID}})
		}
		return nil
	})
	return out, err
}

// UseRestoreGrant is the check a restore runs first. The server consumes a one
// use approval here and enforces its lifetime. A failure keeps the restore from
// starting. Call it once per restore.
func (s *Service) UseRestoreGrant(id, requestID string) (RestoreRequest, error) {
	var out RestoreRequest
	err := s.withSession(func(st *state) error {
		var before struct {
			Request restoreRequestWire `json:"request"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/restore-requests/"+escape(requestID)), nil, &before); err != nil {
			return err
		}
		if err := s.authedWith(st, "POST", wsPath(id, "/restore-requests/"+escape(requestID)+"/use"), nil, nil); err != nil {
			return restoreUseError(err)
		}
		out = requestFromWire(before.Request, nil)
		s.recordAuditLocked(st, id, auditEntry{Kind: auditRestore, Action: actRestoreUsed, Target: &auditTarget{BackupID: out.BackupID}})
		return nil
	})
	return out, err
}

// requestWithDetails converts a server view and opens its details when this
// account is a named approver. Other accounts get no details.
func (s *Service) requestWithDetails(st *state, w restoreRequestWire) RestoreRequest {
	r := requestFromWire(w, nil)
	if s.bundle == nil || w.Details == "" {
		return r
	}
	priv := unb64(s.bundle.bundle.Account.PrivateKey)
	defer zero(priv)
	plain, err := openForReader(w.Details, st.UserID, priv)
	if err != nil {
		return r
	}
	defer zero(plain)
	var d RestoreDetails
	if json.Unmarshal(plain, &d) == nil {
		r.Details = &d
	}
	return r
}

func requestFromWire(w restoreRequestWire, details *RestoreDetails) RestoreRequest {
	return RestoreRequest{
		ID:             w.ID,
		BackupID:       w.BackupID,
		Kind:           w.Kind,
		Status:         w.Status,
		RequesterEmail: w.RequesterEmail,
		RequestedAt:    w.RequestedAt,
		Lifetime:       w.Lifetime,
		GrantExpiresAt: w.GrantExpiresAt,
		Consumed:       w.Consumed,
		Details:        details,
	}
}

// restoreUseError gives the grant codes their restore wording. The shared
// messages for grant_expired and grant_used are about a password change.
func restoreUseError(err error) error {
	ae, ok := err.(*Error)
	if !ok {
		return err
	}
	switch ae.Code {
	case "grant_expired":
		return &Error{Code: ae.Code, Message: "This approval has expired. Ask for approval again.", Status: ae.Status}
	case "grant_used":
		return &Error{Code: ae.Code, Message: "This one-time approval was already used. Ask for approval again.", Status: ae.Status}
	}
	return err
}
