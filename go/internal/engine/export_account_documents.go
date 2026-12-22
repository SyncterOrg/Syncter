//go:build !js

package engine

import (
	"encoding/json"
	"time"
)

// ============================================================================
// ACCOUNT EXPORTS — synced documents and the sign-in email code
// ============================================================================

// AccountDocumentGet returns one synced document from the key bundle. Kinds are
// settings, sync_preferences, appearance_settings, global_backup_defaults and
// folder_sync_pairs. exists is false when the document was never set.
func AccountDocumentGet(inputJSON string) string {
	var in struct {
		Key string `json:"key"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	value, ok, err := accountService().DocumentGet(in.Key)
	if err != nil {
		return accountFail(err)
	}
	if !ok {
		return accountOK(map[string]any{"exists": false})
	}
	return accountOK(map[string]any{"exists": true, "value": value})
}

// AccountDocumentSet stores one synced document in the key bundle. value must be
// a JSON object. The newer change wins when devices merge.
func AccountDocumentSet(inputJSON string) string {
	var in struct {
		Key   string          `json:"key"`
		Value json.RawMessage `json:"value"`
	}
	if err := accountInput(inputJSON, &in); err != nil {
		return accountFail(err)
	}
	if err := accountService().DocumentSet(in.Key, in.Value, time.Now()); err != nil {
		return accountFail(err)
	}
	return accountOK(map[string]any{"success": true})
}

// AccountSignInSendEmailCode emails the second-step code of a pending sign-in
// when the account uses email as a second factor.
func AccountSignInSendEmailCode(inputJSON string) string {
	if err := accountInput(inputJSON, &struct{}{}); err != nil {
		return accountFail(err)
	}
	res, err := accountService().SignInSendEmailCode()
	if err != nil {
		return accountFail(err)
	}
	return accountOK(res)
}
