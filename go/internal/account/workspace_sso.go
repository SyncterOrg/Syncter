package account

import "time"

// WorkspaceSSO is a workspace's company sign-in set-up. The client secret is
// never part of it: the server reports only whether one is stored.
type WorkspaceSSO struct {
	Issuer          string `json:"issuer"`
	ClientID        string `json:"clientId"`
	ClientSecretSet bool   `json:"clientSecretSet"`
	RequireSignIn   bool   `json:"requireSignIn"`
	RedirectURI     string `json:"redirectUri"`
}

// WorkspaceDomain is one domain a workspace claims for company sign-in. DNSName
// and DNSValue are the TXT record to publish before the domain can be verified.
type WorkspaceDomain struct {
	Domain     string     `json:"domain"`
	Verified   bool       `json:"verified"`
	VerifiedAt *time.Time `json:"verifiedAt"`
	CheckedAt  *time.Time `json:"checkedAt"`
	DNSName    string     `json:"dnsName"`
	DNSValue   string     `json:"dnsValue"`
}

// WorkspaceSSOGet returns the company sign-in set-up of workspace id, or nil
// when there is none.
func (s *Service) WorkspaceSSOGet(id string) (*WorkspaceSSO, error) {
	var out *WorkspaceSSO
	err := s.withSession(func(st *state) error {
		var resp struct {
			SSO *WorkspaceSSO `json:"sso"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/sso"), nil, &resp); err != nil {
			return err
		}
		out = resp.SSO
		return nil
	})
	return out, err
}

// WorkspaceSSOSave stores the company sign-in set-up of workspace id. An empty
// clientSecret keeps the stored one; the first save needs it.
func (s *Service) WorkspaceSSOSave(id, issuer, clientID, clientSecret string, requireSignIn bool) (WorkspaceSSO, error) {
	var out WorkspaceSSO
	err := s.withSession(func(st *state) error {
		var resp struct {
			SSO WorkspaceSSO `json:"sso"`
		}
		body := map[string]any{
			"issuer":        issuer,
			"clientId":      clientID,
			"clientSecret":  clientSecret,
			"requireSignIn": requireSignIn,
		}
		if err := s.authedWith(st, "PUT", wsPath(id, "/sso"), body, &resp); err != nil {
			return err
		}
		out = resp.SSO
		return nil
	})
	return out, err
}

// WorkspaceSSODelete turns company sign-in off for workspace id.
func (s *Service) WorkspaceSSODelete(id string) error {
	return s.withSession(func(st *state) error {
		return s.authedWith(st, "DELETE", wsPath(id, "/sso"), nil, nil)
	})
}

// WorkspaceDomains lists the domains workspace id claims.
func (s *Service) WorkspaceDomains(id string) ([]WorkspaceDomain, error) {
	var out []WorkspaceDomain
	err := s.withSession(func(st *state) error {
		var resp struct {
			Domains []WorkspaceDomain `json:"domains"`
		}
		if err := s.authedWith(st, "GET", wsPath(id, "/domains"), nil, &resp); err != nil {
			return err
		}
		out = resp.Domains
		return nil
	})
	return out, err
}

// WorkspaceDomainAdd claims a domain for workspace id. The reply holds the TXT
// record to publish; the domain is not verified until a check finds it.
func (s *Service) WorkspaceDomainAdd(id, domain string) (WorkspaceDomain, error) {
	var out WorkspaceDomain
	err := s.withSession(func(st *state) error {
		var resp struct {
			Domain WorkspaceDomain `json:"domain"`
		}
		if err := s.authedWith(st, "POST", wsPath(id, "/domains"), map[string]string{"domain": domain}, &resp); err != nil {
			return err
		}
		out = resp.Domain
		return nil
	})
	return out, err
}

// WorkspaceDomainVerify checks the TXT record of a claimed domain and verifies it
// when the record is there.
func (s *Service) WorkspaceDomainVerify(id, domain string) (WorkspaceDomain, error) {
	var out WorkspaceDomain
	err := s.withSession(func(st *state) error {
		var resp struct {
			Domain WorkspaceDomain `json:"domain"`
		}
		if err := s.authedWith(st, "POST", wsPath(id, "/domains/"+escape(domain)+"/verify"), nil, &resp); err != nil {
			return err
		}
		out = resp.Domain
		return nil
	})
	return out, err
}

// WorkspaceDomainRemove gives up a claimed domain of workspace id.
func (s *Service) WorkspaceDomainRemove(id, domain string) error {
	return s.withSession(func(st *state) error {
		return s.authedWith(st, "DELETE", wsPath(id, "/domains/"+escape(domain)), nil, nil)
	})
}
