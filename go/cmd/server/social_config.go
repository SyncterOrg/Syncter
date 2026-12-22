package main

import (
	"errors"
	"fmt"
	"net/url"
	"os"
	"strings"
)

const (
	socialProviderGoogle    = "google"
	socialProviderApple     = "apple"
	socialProviderMicrosoft = "microsoft"
	socialProviderGitHub    = "github"

	socialKindOIDC   = "oidc"
	socialKindGitHub = "github"
)

var (
	errSocialProviderNotConfigured = errors.New("social provider is not configured")
	errSocialProviderUnsupported   = errors.New("unsupported social provider")
)

type socialProviderConfig struct {
	Provider        string
	Kind            string
	ClientID        string
	ClientSecret    string
	Issuer          string
	AuthEndpoint    string
	TokenEndpoint   string
	APIBase         string
	Scopes          []string
	ExtraAuthParams map[string]string
}

// socialConfigFor reads provider configuration from the environment. The
// *_OIDC_ISSUER / GITHUB_*_ENDPOINT overrides exist so tests (and self-host
// deployments with a proxy) can point at a mock or alternate provider.
//
//	Google:    GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET, GOOGLE_OIDC_ISSUER
//	Apple:     APPLE_CLIENT_ID, APPLE_CLIENT_SECRET, APPLE_OIDC_ISSUER
//	Microsoft: MICROSOFT_CLIENT_ID, MICROSOFT_CLIENT_SECRET, MICROSOFT_TENANT,
//	           MICROSOFT_OIDC_ISSUER
//	GitHub:    GITHUB_CLIENT_ID, GITHUB_CLIENT_SECRET,
//	           GITHUB_OAUTH_AUTHORIZE_ENDPOINT, GITHUB_OAUTH_TOKEN_ENDPOINT,
//	           GITHUB_API_BASE
//
// Apple's client secret is the pre-generated JWT supplied by the operator in
// APPLE_CLIENT_SECRET. APPLE_TEAM_ID/APPLE_KEY_ID are intentionally not used
// here: generating Apple's ES256 client secret requires the private key and is
// better done once at deploy time.
func socialConfigFor(provider string) (socialProviderConfig, error) {
	provider = strings.ToLower(strings.TrimSpace(provider))
	var cfg socialProviderConfig
	cfg.Provider = provider

	switch provider {
	case socialProviderGoogle:
		cfg.Kind = socialKindOIDC
		cfg.ClientID = socialEnv("GOOGLE_CLIENT_ID")
		cfg.ClientSecret = socialEnv("GOOGLE_CLIENT_SECRET")
		cfg.Issuer = socialEnvDefault("GOOGLE_OIDC_ISSUER", "https://accounts.google.com")
		cfg.Scopes = []string{"openid", "email", "profile"}
		cfg.ExtraAuthParams = map[string]string{"prompt": "select_account"}
	case socialProviderApple:
		cfg.Kind = socialKindOIDC
		cfg.ClientID = socialEnv("APPLE_CLIENT_ID")
		cfg.ClientSecret = socialEnv("APPLE_CLIENT_SECRET")
		cfg.Issuer = socialEnvDefault("APPLE_OIDC_ISSUER", "https://appleid.apple.com")
		cfg.Scopes = []string{"name", "email"}
		// Apple returns the email and name only through a form POST.
		cfg.ExtraAuthParams = map[string]string{"response_mode": "form_post"}
	case socialProviderMicrosoft:
		cfg.Kind = socialKindOIDC
		cfg.ClientID = socialEnv("MICROSOFT_CLIENT_ID")
		cfg.ClientSecret = socialEnv("MICROSOFT_CLIENT_SECRET")
		tenant := socialEnvDefault("MICROSOFT_TENANT", "common")
		cfg.Issuer = socialEnvDefault(
			"MICROSOFT_OIDC_ISSUER",
			"https://login.microsoftonline.com/"+url.PathEscape(tenant)+"/v2.0",
		)
		cfg.Scopes = []string{"openid", "email", "profile"}
	case socialProviderGitHub:
		cfg.Kind = socialKindGitHub
		cfg.ClientID = socialEnv("GITHUB_CLIENT_ID")
		cfg.ClientSecret = socialEnv("GITHUB_CLIENT_SECRET")
		cfg.AuthEndpoint = socialEnvDefault("GITHUB_OAUTH_AUTHORIZE_ENDPOINT", "https://github.com/login/oauth/authorize")
		cfg.TokenEndpoint = socialEnvDefault("GITHUB_OAUTH_TOKEN_ENDPOINT", "https://github.com/login/oauth/access_token")
		cfg.APIBase = socialEnvDefault("GITHUB_API_BASE", "https://api.github.com")
		cfg.Scopes = []string{"read:user", "user:email"}
	default:
		return cfg, fmt.Errorf("%w: %q", errSocialProviderUnsupported, provider)
	}

	if cfg.ClientID == "" || cfg.ClientSecret == "" {
		return cfg, fmt.Errorf("%w: %s", errSocialProviderNotConfigured, provider)
	}
	return cfg, nil
}

func socialEnv(key string) string {
	return strings.TrimSpace(os.Getenv(key))
}

func socialEnvDefault(key, fallback string) string {
	if value := socialEnv(key); value != "" {
		return value
	}
	return fallback
}

// appleRevokeEndpoint is where Apple's token is revoked at account deletion.
// APPLE_REVOKE_ENDPOINT lets tests and self-hosters point elsewhere.
func appleRevokeEndpoint() string {
	return socialEnvDefault("APPLE_REVOKE_ENDPOINT", "https://appleid.apple.com/auth/revoke")
}

// socialProviderOrder is the order the app lists providers in.
var socialProviderOrder = []string{socialProviderGoogle, socialProviderApple, socialProviderMicrosoft, socialProviderGitHub}

// socialConfiguredProviders lists the providers whose client id and secret are set.
func socialConfiguredProviders() []string {
	configured := make([]string, 0, len(socialProviderOrder))
	for _, provider := range socialProviderOrder {
		if _, err := socialConfigFor(provider); err == nil {
			configured = append(configured, provider)
		}
	}
	return configured
}

// socialCallbackURL is the provider-facing redirect address. It is built from
// SYNC_SERVER_PUBLIC_URL, like the company sign-in callback.
func socialCallbackURL(provider string) (string, error) {
	base, err := accountPublicBaseURL()
	if err != nil {
		return "", err
	}
	return base + "/api/v1/accounts/social/" + url.PathEscape(provider) + "/callback", nil
}
