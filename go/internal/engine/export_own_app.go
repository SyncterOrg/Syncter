//go:build !js

package engine

import (
	"context"

	"github.com/SyncterOrg/Syncter/go/internal/logins"
)

// StorageOwnApp says which app of the person's own is saved for a storage provider.
// See logins.OwnApp for the input and the output.
func StorageOwnApp(inputJSON string) string {
	out, err := logins.OwnApp(keyStore(), inputJSON)
	if err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, out, "", "")
}

// StorageOwnAppStart starts a browser sign-in with an own app. The Syncter server has no
// part in it. See logins.StartOwnApp for the input.
// Output: {"authorizationUrl", "state", "verifier"}.
func StorageOwnAppStart(inputJSON string) string {
	out, err := logins.StartOwnApp(keyStore(), accountService().CheckWorkspaceStorage, inputJSON)
	if err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, out, "", "")
}

// StorageOwnAppFinish turns the code the provider sent back into a login's tokens. See
// logins.FinishOwnApp for the input.
// Output: {"accessToken", "refreshToken"?, "expiresAt"?, "clientId", "app"}.
func StorageOwnAppFinish(inputJSON string) string {
	out, err := logins.FinishOwnApp(context.Background(), keyStore(), inputJSON)
	if err != nil {
		return keyFail(err)
	}
	return encodeResponse(true, out, "", "")
}
