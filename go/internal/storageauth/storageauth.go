// Package storageauth signs in at Google Drive, OneDrive and Dropbox with OAuth. The
// Syncter server uses it with the server's app. The engine uses it with an app a person
// registered themselves, straight from their device.
package storageauth

import (
	"context"
	"crypto/rand"
	"errors"
	"fmt"
	"net/http"
	"os"
	"strings"
	"time"

	"golang.org/x/oauth2"
)

// App is an OAuth app registered at a provider.
type App struct {
	ClientID     string
	ClientSecret string
	// Own is set for the person's own app, not the server's.
	Own bool
}

// Tokens are what a provider gives for a code or a refresh token.
type Tokens struct {
	AccessToken  string `json:"accessToken"`
	RefreshToken string `json:"refreshToken,omitempty"`
	ExpiresAt    int64  `json:"expiresAt,omitempty"` // Unix seconds
	ClientID     string `json:"clientId"`
}

// Spec is how a provider signs people in.
type Spec struct {
	AuthEndpoint  string
	TokenEndpoint string
	Scopes        string
	// OwnAppScopes replaces Scopes when the person signs in with their own app.
	OwnAppScopes string
	ExtraParams  map[string]string
}

// SpecFor returns the spec of google, onedrive or dropbox.
func SpecFor(provider string) (Spec, error) {
	switch provider {
	case "google":
		return Spec{
			AuthEndpoint: endpointFromEnv(
				"GOOGLE_OAUTH_AUTH_ENDPOINT",
				"https://accounts.google.com/o/oauth2/v2/auth",
			),
			TokenEndpoint: endpointFromEnv(
				"GOOGLE_OAUTH_TOKEN_ENDPOINT",
				"https://oauth2.googleapis.com/token",
			),
			// Access to all files is a restricted scope: Google wants a paid yearly
			// audit for it and caps an unverified app at 100 people. The server's app
			// sees only the files it makes. A person's own app needs no audit.
			Scopes:       "https://www.googleapis.com/auth/drive.file",
			OwnAppScopes: "https://www.googleapis.com/auth/drive",
			ExtraParams: map[string]string{
				"access_type": "offline",
				"prompt":      "consent",
			},
		}, nil
	case "onedrive":
		return Spec{
			AuthEndpoint: endpointFromEnv(
				"ONEDRIVE_OAUTH_AUTH_ENDPOINT",
				"https://login.microsoftonline.com/common/oauth2/v2.0/authorize",
			),
			TokenEndpoint: endpointFromEnv(
				"ONEDRIVE_OAUTH_TOKEN_ENDPOINT",
				"https://login.microsoftonline.com/common/oauth2/v2.0/token",
			),
			Scopes: "Files.ReadWrite offline_access User.Read",
		}, nil
	case "dropbox":
		return Spec{
			AuthEndpoint: endpointFromEnv(
				"DROPBOX_OAUTH_AUTH_ENDPOINT",
				"https://www.dropbox.com/oauth2/authorize",
			),
			TokenEndpoint: endpointFromEnv(
				"DROPBOX_OAUTH_TOKEN_ENDPOINT",
				"https://api.dropboxapi.com/oauth2/token",
			),
			Scopes: "account_info.read files.metadata.read files.metadata.write " +
				"files.content.read files.content.write sharing.read sharing.write",
			ExtraParams: map[string]string{
				"token_access_type":      "offline",
				"include_granted_scopes": "user",
			},
		}, nil
	default:
		return Spec{}, fmt.Errorf("unsupported oauth provider: %s", provider)
	}
}

func endpointFromEnv(key, fallback string) string {
	if value := strings.TrimSpace(os.Getenv(key)); value != "" {
		return value
	}
	return fallback
}

// TakesSecret reports whether the provider wants the app's secret. Microsoft takes a
// public client and rejects a secret from one.
func TakesSecret(provider string) bool { return provider != "onedrive" }

// SignIn is a sign-in that waits for the browser.
type SignIn struct {
	AuthorizationURL string `json:"authorizationUrl"`
	State            string `json:"state"`
	// Verifier proves at Exchange that the code goes to whoever started the sign-in.
	Verifier string `json:"verifier"`
}

// Start makes the address to open in the browser. The provider answers at redirectURI.
func Start(provider string, app App, redirectURI string) (SignIn, error) {
	config, spec, err := configFor(provider, app, redirectURI)
	if err != nil {
		return SignIn{}, err
	}
	state, verifier := rand.Text(), oauth2.GenerateVerifier()
	options := []oauth2.AuthCodeOption{oauth2.S256ChallengeOption(verifier)}
	for key, value := range spec.ExtraParams {
		options = append(options, oauth2.SetAuthURLParam(key, value))
	}
	return SignIn{AuthorizationURL: config.AuthCodeURL(state, options...), State: state, Verifier: verifier}, nil
}

// Exchange turns the code of a finished sign-in into tokens.
func Exchange(ctx context.Context, provider string, app App, code, redirectURI, verifier string) (Tokens, error) {
	config, _, err := configFor(provider, app, redirectURI)
	if err != nil {
		return Tokens{}, err
	}
	token, err := config.Exchange(withClient(ctx), code, oauth2.VerifierOption(verifier))
	return tokensOf(token, app, err)
}

// Renew gets a new access token. A provider that keeps its refresh token gives none
// back: the returned one is then the one sent.
func Renew(ctx context.Context, provider string, app App, refreshToken string) (Tokens, error) {
	config, _, err := configFor(provider, app, "")
	if err != nil {
		return Tokens{}, err
	}
	token, err := config.TokenSource(withClient(ctx), &oauth2.Token{RefreshToken: refreshToken}).Token()
	return tokensOf(token, app, err)
}

func configFor(provider string, app App, redirectURI string) (*oauth2.Config, Spec, error) {
	spec, err := SpecFor(provider)
	if err != nil {
		return nil, Spec{}, err
	}
	config := &oauth2.Config{
		ClientID:     app.ClientID,
		ClientSecret: app.ClientSecret,
		Endpoint:     oauth2.Endpoint{AuthURL: spec.AuthEndpoint, TokenURL: spec.TokenEndpoint, AuthStyle: oauth2.AuthStyleInParams},
		RedirectURL:  redirectURI,
		Scopes:       []string{spec.Scopes},
	}
	if app.Own && spec.OwnAppScopes != "" {
		config.Scopes = []string{spec.OwnAppScopes}
	}
	if !TakesSecret(provider) {
		config.ClientSecret = ""
	}
	return config, spec, nil
}

// httpClient calls the providers. One that does not answer must not hold a request open.
var httpClient = &http.Client{Timeout: 30 * time.Second}

func withClient(ctx context.Context) context.Context {
	return context.WithValue(ctx, oauth2.HTTPClient, httpClient)
}

// Refused is a provider's refusal of a code, a refresh token or an app.
type Refused struct {
	Code   string // OAuth's error code, such as invalid_client
	Reason string
}

func (e *Refused) Error() string { return strings.TrimSuffix(e.Code+": "+e.Reason, ": ") }

// WrongApp reports that the provider does not know the app or its secret.
func (e *Refused) WrongApp() bool {
	return strings.HasPrefix(e.Code, "invalid_client") || e.Code == "unauthorized_client"
}

// tokensOf is what the caller gets from a token request. A refusal becomes the
// provider's own code and reason, without the rest of its answer.
func tokensOf(token *oauth2.Token, app App, err error) (Tokens, error) {
	var refused *oauth2.RetrieveError
	if errors.As(err, &refused) {
		if refused.ErrorCode == "" {
			return Tokens{}, fmt.Errorf("the provider answered %s", refused.Response.Status)
		}
		return Tokens{}, &Refused{Code: refused.ErrorCode, Reason: refused.ErrorDescription}
	}
	if err != nil {
		return Tokens{}, err
	}
	tokens := Tokens{AccessToken: token.AccessToken, RefreshToken: token.RefreshToken, ClientID: app.ClientID}
	if !token.Expiry.IsZero() {
		tokens.ExpiresAt = token.Expiry.Unix()
	}
	return tokens, nil
}
