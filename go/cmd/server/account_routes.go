package main

import "net/http"

// registerAccountRoutes wires the account, vault, MFA, email, and social
// endpoints. Login itself stays in main so the existing route contract is
// unchanged; handleLogin optionally returns an MFA challenge.
func (s *SyncServer) registerAccountRoutes(mux *http.ServeMux) {
	s.registerAccountEmailRoutes(mux)
	s.registerAccountMFARoutes(mux)
	s.registerVaultRoutes(mux)
	s.registerSocialRoutes(mux)
}
