package main

import (
	"context"
	"encoding/json"
	"errors"
	"log"
	"net"
	"net/http"
	"regexp"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// Email domain verification: the admin publishes a DNS TXT record with the
// value below. The server checks it when asked and again once a day. A domain
// stops counting as verified after its record is missing at three daily checks
// in a row, so a short DNS hiccup does not switch enforcement off.

const (
	workspaceDomainRecheckEvery  = 24 * time.Hour
	workspaceDomainRecheckTick   = time.Hour
	workspaceDomainLookupTimeout = 10 * time.Second
	workspaceDomainMax           = 253
	workspaceDomainPrefix        = "_syncter-verify."
	workspaceDomainValuePrefix   = "syncter-verify="
	workspaceDomainFailedChecks  = 3
)

var workspaceDomainPattern = regexp.MustCompile(`^([a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$`)

// workspaceDNSResolver looks up TXT records. net.DefaultResolver satisfies it;
// tests inject a fake.
type workspaceDNSResolver interface {
	LookupTXT(ctx context.Context, name string) ([]string, error)
}

type workspaceDomainView struct {
	Domain     string     `json:"domain"`
	Verified   bool       `json:"verified"`
	VerifiedAt *time.Time `json:"verifiedAt"`
	CheckedAt  *time.Time `json:"checkedAt"`
	DNSName    string     `json:"dnsName"`
	DNSValue   string     `json:"dnsValue"`
}

func workspaceDomainViewOf(row WorkspaceDomain) workspaceDomainView {
	return workspaceDomainView{
		Domain:     row.Domain,
		Verified:   row.Verified,
		VerifiedAt: row.VerifiedAt,
		CheckedAt:  row.CheckedAt,
		DNSName:    workspaceDomainPrefix + row.Domain,
		DNSValue:   workspaceDomainValuePrefix + row.Token,
	}
}

// normalizeWorkspaceDomain lowercases and trims a domain and checks its shape.
func normalizeWorkspaceDomain(raw string) (string, bool) {
	domain := strings.ToLower(strings.TrimSpace(strings.TrimPrefix(strings.TrimSpace(raw), "@")))
	domain = strings.TrimSuffix(domain, ".")
	if len(domain) > workspaceDomainMax || !workspaceDomainPattern.MatchString(domain) {
		return "", false
	}
	return domain, true
}

func (s *SyncServer) dnsResolver() workspaceDNSResolver {
	if s.txtResolver != nil {
		return s.txtResolver
	}
	return net.DefaultResolver
}

// domainTXTMatches reports whether the domain's TXT record carries its value.
// A name that does not exist is a clean "no"; other lookup failures are errors,
// so a flaky resolver never unverifies a domain.
func (s *SyncServer) domainTXTMatches(ctx context.Context, row WorkspaceDomain) (bool, error) {
	ctx, cancel := context.WithTimeout(ctx, workspaceDomainLookupTimeout)
	defer cancel()
	records, err := s.dnsResolver().LookupTXT(ctx, workspaceDomainPrefix+row.Domain)
	if err != nil {
		var dnsErr *net.DNSError
		if errors.As(err, &dnsErr) && dnsErr.IsNotFound {
			return false, nil
		}
		return false, err
	}
	want := workspaceDomainValuePrefix + row.Token
	for _, record := range records {
		if record == want {
			return true, nil
		}
	}
	return false, nil
}

func (s *SyncServer) loadWorkspaceDomain(workspaceID, domain string) (WorkspaceDomain, bool, error) {
	var row WorkspaceDomain
	err := s.db.First(&row, "workspace_id = ? AND domain = ?", workspaceID, domain).Error
	if errors.Is(err, gorm.ErrRecordNotFound) {
		return WorkspaceDomain{}, false, nil
	}
	if err != nil {
		return WorkspaceDomain{}, false, err
	}
	return row, true, nil
}

func (s *SyncServer) handleListWorkspaceDomains(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManagePolicies)
	if !ok {
		return
	}
	var rows []WorkspaceDomain
	if err := s.db.Where("workspace_id = ?", access.workspace.ID).Order("domain ASC").Find(&rows).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read domains.")
		return
	}
	views := make([]workspaceDomainView, 0, len(rows))
	for _, row := range rows {
		views = append(views, workspaceDomainViewOf(row))
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"domains": views})
}

func (s *SyncServer) handleAddWorkspaceDomain(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManagePolicies)
	if !ok {
		return
	}
	var req struct {
		Domain string `json:"domain"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	domain, valid := normalizeWorkspaceDomain(req.Domain)
	if !valid {
		accountWriteError(w, http.StatusBadRequest, "domain_invalid", "Enter a domain such as company.com.")
		return
	}
	if _, found, err := s.loadWorkspaceDomain(access.workspace.ID, domain); err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read domains.")
		return
	} else if found {
		accountWriteError(w, http.StatusConflict, "domain_exists", "This domain is already in the workspace.")
		return
	}
	token, err := randomURLSafeToken(24)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "token_failed", "Failed to generate token")
		return
	}
	now := time.Now()
	row := WorkspaceDomain{
		ID:          uuid.NewString(),
		WorkspaceID: access.workspace.ID,
		Domain:      domain,
		Token:       token,
		CreatedAt:   now,
		UpdatedAt:   now,
	}
	if err := s.db.Create(&row).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "domain_save_failed", "Failed to add domain.")
		return
	}
	s.logAction(access.user.ID, "workspace_domain_added", "Added an email domain")
	accountWriteJSON(w, http.StatusCreated, map[string]any{"domain": workspaceDomainViewOf(row)})
}

// handleVerifyWorkspaceDomain checks the TXT record now. A domain verified by
// another workspace cannot be verified here, so one domain has one owner.
func (s *SyncServer) handleVerifyWorkspaceDomain(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManagePolicies)
	if !ok {
		return
	}
	domain, valid := normalizeWorkspaceDomain(r.PathValue("domain"))
	if !valid {
		accountWriteError(w, http.StatusNotFound, "domain_not_found", "Domain not found.")
		return
	}
	row, found, err := s.loadWorkspaceDomain(access.workspace.ID, domain)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read domains.")
		return
	}
	if !found {
		accountWriteError(w, http.StatusNotFound, "domain_not_found", "Domain not found.")
		return
	}
	matches, err := s.domainTXTMatches(r.Context(), row)
	if err != nil {
		accountWriteError(w, http.StatusServiceUnavailable, "dns_lookup_failed", "Could not check DNS right now. Try again.")
		return
	}
	if !matches {
		accountWriteError(w, http.StatusConflict, "domain_not_verified", "The TXT record was not found. DNS changes can take a while.")
		return
	}
	var claimed int64
	if err := s.db.Model(&WorkspaceDomain{}).
		Where("domain = ? AND verified = ? AND workspace_id <> ?", domain, true, access.workspace.ID).
		Count(&claimed).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "workspace_read_failed", "Failed to read domains.")
		return
	}
	if claimed > 0 {
		accountWriteError(w, http.StatusConflict, "domain_claimed", "Another workspace has already verified this domain.")
		return
	}
	now := time.Now()
	if err := s.db.Model(&WorkspaceDomain{}).Where("id = ?", row.ID).Updates(map[string]any{
		"verified":      true,
		"verified_at":   now,
		"checked_at":    now,
		"failed_checks": 0,
	}).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "domain_save_failed", "Failed to verify domain.")
		return
	}
	row.Verified, row.VerifiedAt, row.CheckedAt = true, &now, &now
	s.logAction(access.user.ID, "workspace_domain_verified", "Verified an email domain")
	accountWriteJSON(w, http.StatusOK, map[string]any{"domain": workspaceDomainViewOf(row)})
}

func (s *SyncServer) handleRemoveWorkspaceDomain(w http.ResponseWriter, r *http.Request) {
	access, ok := s.workspaceAccessFor(w, r, permManagePolicies)
	if !ok {
		return
	}
	domain, valid := normalizeWorkspaceDomain(r.PathValue("domain"))
	if !valid {
		accountWriteError(w, http.StatusNotFound, "domain_not_found", "Domain not found.")
		return
	}
	// Without its domain, required company sign-in no longer applies to its members.
	if !access.isOwner() {
		config, found, err := s.loadWorkspaceSSO(s.db, access.workspace.ID)
		if err != nil {
			accountWriteError(w, http.StatusInternalServerError, "domain_save_failed", "Failed to remove domain.")
			return
		}
		if found && config.RequireSignIn {
			accountWriteError(w, http.StatusForbidden, "owner_required", "Only the Owner can remove a domain while company sign-in is required")
			return
		}
	}
	res := s.db.Delete(&WorkspaceDomain{}, "workspace_id = ? AND domain = ?", access.workspace.ID, domain)
	if res.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "domain_save_failed", "Failed to remove domain.")
		return
	}
	if res.RowsAffected == 0 {
		accountWriteError(w, http.StatusNotFound, "domain_not_found", "Domain not found.")
		return
	}
	s.logAction(access.user.ID, "workspace_domain_removed", "Removed an email domain")
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// recheckWorkspaceDomains looks up every verified domain not checked for a day.
// A missing record counts as a failed check; the domain unverifies at the
// workspaceDomainFailedChecks-th failure in a row. A failed lookup leaves the
// state and the count as they were.
func (s *SyncServer) recheckWorkspaceDomains(ctx context.Context, now time.Time) error {
	var rows []WorkspaceDomain
	cutoff := now.Add(-workspaceDomainRecheckEvery)
	if err := s.db.Where("verified = ? AND (checked_at IS NULL OR checked_at < ?)", true, cutoff).Find(&rows).Error; err != nil {
		return err
	}
	for _, row := range rows {
		matches, err := s.domainTXTMatches(ctx, row)
		if err != nil {
			log.Printf("[workspace-domain] recheck lookup failed for %s: %v", row.ID, err)
			continue
		}
		updates := map[string]any{"checked_at": now, "failed_checks": 0}
		if !matches {
			if row.FailedChecks+1 < workspaceDomainFailedChecks {
				updates["failed_checks"] = row.FailedChecks + 1
			} else {
				updates["verified"] = false
				updates["verified_at"] = nil
			}
		}
		if err := s.db.Model(&WorkspaceDomain{}).Where("id = ?", row.ID).Updates(updates).Error; err != nil {
			log.Printf("[workspace-domain] recheck save failed for %s: %v", row.ID, err)
		}
	}
	return nil
}

// startWorkspaceDomainRechecks runs recheckWorkspaceDomains hourly until ctx ends.
func (s *SyncServer) startWorkspaceDomainRechecks(ctx context.Context) {
	go func() {
		ticker := time.NewTicker(workspaceDomainRecheckTick)
		defer ticker.Stop()
		for {
			select {
			case <-ctx.Done():
				return
			case now := <-ticker.C:
				if err := s.recheckWorkspaceDomains(ctx, now); err != nil {
					log.Printf("[workspace-domain] recheck failed: %v", err)
				}
			}
		}
	}()
}
