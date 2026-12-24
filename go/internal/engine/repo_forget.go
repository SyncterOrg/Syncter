//go:build !js

package engine

// ForgetRepositories drops every connected and parked repository, with its
// browse caches, as a new process starts with none. A test that acts as two
// devices in one process calls it between them, so the second device opens each
// repository cold. Extracted files stay cached, as after a connection switch.
func ForgetRepositories() {
	repoStateMu.Lock()
	parkedRepos = map[string]parkedRepo{}
	parkedOrder = nil
	setCurrentLocked("", "", parkedRepo{})
	repoStateMu.Unlock()
	clearBrowseCaches()
}

// closeBackupsOfAccount runs after the account's keys left this device: the
// WebDAV server stops, and no repository stays open or keeps its password. The
// current connection stays, without its repository; a backup whose key is still
// in the vault opens again with the next request.
func closeBackupsOfAccount() {
	WebDAVStop()
	repoStateMu.Lock()
	repoForgets++
	parkedRepos = map[string]parkedRepo{}
	parkedOrder = nil
	setCurrentLocked(currentBackendRemote, currentBackendPath, parkedRepo{backend: currentRcloneBackend})
	repoStateMu.Unlock()
	clearBrowseCaches()
}
