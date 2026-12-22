package main

import "net/http"

// registerAccountRoutes wires the account, MFA, email, and social
// endpoints. Login itself stays in main so the existing route contract is
// unchanged; handleLogin optionally returns an MFA challenge.
func (s *SyncServer) registerAccountRoutes(mux *http.ServeMux) {
	s.registerAccountMFARoutes(mux)
	s.registerSocialRoutes(mux)
	s.registerAccountSessionRoutes(mux)
	s.registerAccountSignInRoutes(mux)
	s.registerAccountDeviceRoutes(mux)
	s.registerAccountKeyRoutes(mux)
	s.registerDeviceApprovalRoutes(mux)
	s.registerSignInTapRoutes(mux)
	s.registerAccountPasskeyRoutes(mux)
	s.registerWorkspaceRoutes(mux)
	s.registerWorkspaceInviteRoutes(mux)
	s.registerWorkspaceSSORoutes(mux)
	s.registerWorkspaceKeyRoutes(mux)
	s.registerWorkspaceRestoreRoutes(mux)
	s.registerWorkspaceAuditRoutes(mux)
	s.registerAccountStartOverRoutes(mux)
	s.registerAccountPasswordRoutes(mux)
	s.registerKeyHandoverRoutes(mux)
	s.registerAccountAlertRoutes(mux)
	s.registerAccountDeleteRoutes(mux)
}
