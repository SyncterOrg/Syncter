//go:build !js

package engine

import "github.com/SyncterOrg/Syncter/go/internal/account"

// AccountService is this process's account service, for the CLI and the headless
// daemon. A second service beside it would hold its own copy of the account's
// keys, and its passes could not replace backup keys, because only this one
// knows how to open a backup's storage.
func AccountService() *account.Service { return accountService() }
