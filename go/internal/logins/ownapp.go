package logins

import (
	"context"
	"encoding/json"
	"errors"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/storageauth"
)

// OwnAppKey marks a login made with an app the person registered at the provider
// themselves. The login then holds the app's client_id and client_secret, and every
// device renews it at the provider without the Syncter server.
const OwnAppKey = "ownApp"

// AppOf returns the own app a login was made with.
func AppOf(login map[string]string) (app storageauth.App, ok bool) {
	if login[OwnAppKey] == "" {
		return storageauth.App{}, false
	}
	return storageauth.App{ClientID: login["client_id"], ClientSecret: login["client_secret"], Own: true}, true
}

func ownAppFields(app storageauth.App) map[string]string {
	fields := map[string]string{OwnAppKey: "true", "client_id": app.ClientID}
	if app.ClientSecret != "" {
		fields["client_secret"] = app.ClientSecret
	}
	return fields
}

// OwnAppError is a sign-in with an own app that did not work.
type OwnAppError struct{ Code, Message string }

func (e *OwnAppError) Error() string { return e.Message }

var errNoOwnApp = &OwnAppError{Code: "OWN_APP_MISSING", Message: "Enter the client ID and the client secret of your own app."}

// ownAppInput is what the three calls below take as JSON.
type ownAppInput struct {
	Provider string `json:"provider"`
	// WorkspaceID names the workspace whose storage signs in. A workspace has apps of its
	// own: its members can read them, so a personal app never goes there.
	WorkspaceID string `json:"workspaceId"`
	RedirectURI string `json:"redirectUri"`
	// Login is a stored login to ask about.
	Login string `json:"login"`
	// ClientID and ClientSecret are typed. Without an ID the saved app is used.
	ClientID     string `json:"clientId"`
	ClientSecret string `json:"clientSecret"`
	// Code and Verifier end a sign-in.
	Code     string `json:"code"`
	Verifier string `json:"verifier"`
}

func readOwnAppInput(inputJSON string) (in ownAppInput, err error) {
	if err := json.Unmarshal([]byte(inputJSON), &in); err != nil {
		return in, &OwnAppError{Code: "INVALID_INPUT", Message: "invalid JSON"}
	}
	if _, err := storageauth.SpecFor(in.Provider); err != nil {
		return in, &OwnAppError{Code: "INVALID_INPUT", Message: err.Error()}
	}
	return in, nil
}

// place is where the key store keeps the app: beside the logins, so it is encrypted
// and reaches the person's other devices the same way.
func (in ownAppInput) place() string {
	return strings.TrimSuffix("own-app:"+in.Provider+":"+in.WorkspaceID, ":")
}

func (in ownAppInput) saved(keys *keystore.Store) (storageauth.App, error) {
	space, err := keys.LoginSpace(in.place())
	if errors.Is(err, keystore.ErrNoLogin) || err == nil && space != in.WorkspaceID {
		return storageauth.App{}, errNoOwnApp
	}
	if err != nil {
		return storageauth.App{}, err
	}
	login, err := keys.Login(in.place())
	if err != nil {
		return storageauth.App{}, err
	}
	app, ok := AppOf(login)
	if !ok {
		return storageauth.App{}, errNoOwnApp
	}
	return app, nil
}

// OwnApp says which own app is saved for a provider, by a shortened client ID that is
// empty without one. With a stored login it looks in the login's workspace and says
// whether that login was made with an own app.
// Input: {"provider", "workspaceId"?, "login"?}. Output: {"clientId", "workspaceId", "used"}.
func OwnApp(keys *keystore.Store, inputJSON string) (map[string]any, error) {
	in, err := readOwnAppInput(inputJSON)
	if err != nil {
		return nil, err
	}
	used := false
	if in.Login != "" {
		login, err := keys.Login(in.Login)
		if err == nil {
			_, used = AppOf(login)
			in.WorkspaceID, err = keys.LoginSpace(in.Login)
		}
		if err != nil && !errors.Is(err, keystore.ErrNoLogin) {
			return nil, err
		}
	}
	app, err := in.saved(keys)
	if err != nil && err != errNoOwnApp {
		return nil, err
	}
	id := app.ClientID
	if len(id) > 8 {
		id = id[:4] + "..." + id[len(id)-4:]
	}
	return map[string]any{"clientId": id, "workspaceId": in.WorkspaceID, "used": used}, nil
}

// StartOwnApp keeps a typed app and makes the address where the browser signs in with
// it. mayStore refuses somebody who may not manage a workspace's storage.
// Input: {"provider", "redirectUri", "workspaceId"?, "clientId"?, "clientSecret"?}.
func StartOwnApp(keys *keystore.Store, mayStore func(workspaceID string) error, inputJSON string) (storageauth.SignIn, error) {
	in, err := readOwnAppInput(inputJSON)
	if err != nil {
		return storageauth.SignIn{}, err
	}
	if in.WorkspaceID != "" {
		if err := mayStore(in.WorkspaceID); err != nil {
			return storageauth.SignIn{}, err
		}
	}
	var app storageauth.App
	if id := strings.TrimSpace(in.ClientID); id == "" {
		if app, err = in.saved(keys); err != nil {
			return storageauth.SignIn{}, err
		}
	} else {
		app = storageauth.App{ClientID: id, Own: true}
		if storageauth.TakesSecret(in.Provider) {
			if app.ClientSecret = strings.TrimSpace(in.ClientSecret); app.ClientSecret == "" {
				return storageauth.SignIn{}, errNoOwnApp
			}
		}
		if err := keys.PutLoginIn(in.place(), ownAppFields(app), in.WorkspaceID); err != nil {
			return storageauth.SignIn{}, err
		}
	}
	return storageauth.Start(in.Provider, app, in.RedirectURI)
}

// OwnAppTokens are the tokens of a finished sign-in. App holds the fields its login
// keeps to be renewed.
type OwnAppTokens struct {
	storageauth.Tokens
	App map[string]string `json:"app"`
}

// FinishOwnApp exchanges the code the provider sent back, at the provider.
// Input: {"provider", "redirectUri", "code", "verifier", "workspaceId"?}.
func FinishOwnApp(ctx context.Context, keys *keystore.Store, inputJSON string) (OwnAppTokens, error) {
	in, err := readOwnAppInput(inputJSON)
	if err != nil {
		return OwnAppTokens{}, err
	}
	app, err := in.saved(keys)
	if err != nil {
		return OwnAppTokens{}, err
	}
	tokens, err := storageauth.Exchange(ctx, in.Provider, app, in.Code, in.RedirectURI, in.Verifier)
	var refused *storageauth.Refused
	if errors.As(err, &refused) && refused.WrongApp() {
		return OwnAppTokens{}, &OwnAppError{Code: "OWN_APP_REFUSED", Message: "The provider does not accept your own app. Check its client ID and client secret. (" + refused.Error() + ")"}
	}
	if err != nil {
		return OwnAppTokens{}, &OwnAppError{Code: "SIGN_IN_FAILED", Message: "The provider did not finish the sign-in: " + err.Error()}
	}
	return OwnAppTokens{Tokens: tokens, App: ownAppFields(app)}, nil
}
