package main

import (
	"net/url"
	"testing"
)

func TestBuildOAuthAuthorizationURLUsesEndpointOverrideAndPreservesQuery(t *testing.T) {
	t.Setenv("GOOGLE_OAUTH_AUTH_ENDPOINT", "http://oauth.test/authorize?scenario=consent")

	raw, err := buildOAuthAuthorizationURL(
		"google",
		oauthAppCredentials{ClientID: "test-client"},
		"http://127.0.0.1:49152/oauth/callback",
		"state-value",
		"challenge-value",
	)
	if err != nil {
		t.Fatal(err)
	}

	parsed, err := url.Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	query := parsed.Query()
	if parsed.Scheme != "http" || parsed.Host != "oauth.test" {
		t.Fatalf("unexpected overridden endpoint: %s", parsed)
	}
	if query.Get("scenario") != "consent" {
		t.Fatalf("endpoint query was not preserved: %s", parsed.RawQuery)
	}
	if query.Get("state") != "state-value" || query.Get("code_challenge") != "challenge-value" {
		t.Fatalf("missing state or PKCE challenge: %s", parsed.RawQuery)
	}
	if query.Get("code_challenge_method") != "S256" {
		t.Fatalf("expected S256 PKCE, got %q", query.Get("code_challenge_method"))
	}
}

func TestProviderOAuthSpecUsesProductionDefaults(t *testing.T) {
	t.Setenv("DROPBOX_OAUTH_AUTH_ENDPOINT", "")
	t.Setenv("DROPBOX_OAUTH_TOKEN_ENDPOINT", "")
	spec, err := providerOAuthSpecFor("dropbox")
	if err != nil {
		t.Fatal(err)
	}
	if spec.AuthEndpoint != "https://www.dropbox.com/oauth2/authorize" {
		t.Fatalf("unexpected Dropbox auth endpoint: %s", spec.AuthEndpoint)
	}
	if spec.TokenEndpoint != "https://api.dropboxapi.com/oauth2/token" {
		t.Fatalf("unexpected Dropbox token endpoint: %s", spec.TokenEndpoint)
	}
}
