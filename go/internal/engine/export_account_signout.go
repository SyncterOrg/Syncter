//go:build !js

package engine

import (
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// AccountSignOutCheck says what signing out does on this device, so the app
// can warn before the person confirms. Input: {}. Output: {"signedIn": bool,
// "backupsStopping": int, "keysNotMoved": int}. backupsStopping counts this
// device's backups whose keys leave the device. keysNotMoved counts keys, logins
// and settings still held only here: sign-out is refused until it is 0.
func AccountSignOutCheck(inputJSON string) string {
	st, err := accountService().Status()
	if err != nil {
		return accountFail(err)
	}
	out := map[string]any{"signedIn": st.SignedIn, "backupsStopping": 0, "keysNotMoved": 0}
	if !st.SignedIn {
		return accountOK(out)
	}
	repos, err := backupRepositories()
	if err != nil {
		return accountFail(err)
	}
	s := keyStore()
	stopping := 0
	for _, r := range repos {
		if s.Has(r.ID) {
			stopping++
		}
	}
	out["backupsStopping"] = stopping
	if v := currentKeyVault(); v != nil && v.Unlocked() {
		out["keysNotMoved"] = keystore.Count(keystore.NoAccountKeys(v))
	}
	return accountOK(out)
}
