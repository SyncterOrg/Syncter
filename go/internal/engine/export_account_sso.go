//go:build !js

package engine

// AccountWorkspaceSSOGet returns a workspace's company sign-in set-up, or null
// when there is none. The client secret is never returned.
// Input: {"workspaceId"}. Output: {"sso": WorkspaceSSO | null}.
func AccountWorkspaceSSOGet(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().WorkspaceSSOGet(in.WorkspaceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"sso": res})
}

// AccountWorkspaceSSOSave stores a workspace's company sign-in set-up. The
// clientSecret is sent only when it changed; an empty one keeps the stored secret.
// Input: {"workspaceId", "issuer", "clientId", "clientSecret"?, "requireSignIn"}.
// Output: {"sso": WorkspaceSSO}.
func AccountWorkspaceSSOSave(inputJSON string) string {
	var in struct {
		WorkspaceID   string `json:"workspaceId"`
		Issuer        string `json:"issuer"`
		ClientID      string `json:"clientId"`
		ClientSecret  string `json:"clientSecret"`
		RequireSignIn bool   `json:"requireSignIn"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().WorkspaceSSOSave(in.WorkspaceID, in.Issuer, in.ClientID, in.ClientSecret, in.RequireSignIn)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"sso": res})
}

// AccountWorkspaceSSODelete turns company sign-in off for a workspace.
// Input: {"workspaceId"}. Output: {"success": true}.
func AccountWorkspaceSSODelete(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().WorkspaceSSODelete(in.WorkspaceID); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountWorkspaceDomains lists the email domains a workspace claims.
// Input: {"workspaceId"}. Output: {"domains": [WorkspaceDomain]}.
func AccountWorkspaceDomains(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().WorkspaceDomains(in.WorkspaceID)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"domains": res})
}

// AccountWorkspaceDomainAdd claims a domain for a workspace. The reply holds the
// TXT record to publish (dnsName, dnsValue).
// Input: {"workspaceId", "domain"}. Output: {"domain": WorkspaceDomain}.
func AccountWorkspaceDomainAdd(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		Domain      string `json:"domain"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().WorkspaceDomainAdd(in.WorkspaceID, in.Domain)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"domain": res})
}

// AccountWorkspaceDomainVerify checks the TXT record of a claimed domain.
// Input: {"workspaceId", "domain"}. Output: {"domain": WorkspaceDomain}.
func AccountWorkspaceDomainVerify(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		Domain      string `json:"domain"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	res, err := accountService().WorkspaceDomainVerify(in.WorkspaceID, in.Domain)
	if err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"domain": res})
}

// AccountWorkspaceDomainRemove gives up a claimed domain of a workspace.
// Input: {"workspaceId", "domain"}. Output: {"success": true}.
func AccountWorkspaceDomainRemove(inputJSON string) string {
	var in struct {
		WorkspaceID string `json:"workspaceId"`
		Domain      string `json:"domain"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().WorkspaceDomainRemove(in.WorkspaceID, in.Domain); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}
