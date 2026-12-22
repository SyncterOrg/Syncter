package main

import (
	"context"
	"crypto/rsa"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"

	"github.com/golang-jwt/jwt/v4"
)

var socialHTTPClient = &http.Client{Timeout: 15 * time.Second}

type socialOIDCDiscovery struct {
	Issuer                string `json:"issuer"`
	AuthorizationEndpoint string `json:"authorization_endpoint"`
	TokenEndpoint         string `json:"token_endpoint"`
	JWKSURI               string `json:"jwks_uri"`
	UserinfoEndpoint      string `json:"userinfo_endpoint"`
}

type socialTokenSet struct {
	AccessToken  string
	RefreshToken string
	IDToken      string
	TokenType    string
}

type socialExternalIdentity struct {
	Subject       string
	Email         string
	EmailVerified bool
}

type socialJWKS struct {
	Keys []socialJWK `json:"keys"`
}

type socialJWK struct {
	Kty string `json:"kty"`
	Kid string `json:"kid"`
	N   string `json:"n"`
	E   string `json:"e"`
}

func socialDiscoverOIDC(ctx context.Context, issuer string) (*socialOIDCDiscovery, error) {
	discoveryURL := strings.TrimRight(strings.TrimSpace(issuer), "/") + "/.well-known/openid-configuration"
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, discoveryURL, nil)
	if err != nil {
		return nil, fmt.Errorf("create discovery request: %w", err)
	}
	req.Header.Set("Accept", "application/json")
	resp, err := socialHTTPClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("fetch oidc discovery: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("oidc discovery returned %d", resp.StatusCode)
	}

	var discovery socialOIDCDiscovery
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&discovery); err != nil {
		return nil, fmt.Errorf("decode oidc discovery: %w", err)
	}
	if discovery.AuthorizationEndpoint == "" || discovery.TokenEndpoint == "" || discovery.JWKSURI == "" {
		return nil, errors.New("oidc discovery is missing required endpoints")
	}
	return &discovery, nil
}

func socialExchangeCode(
	ctx context.Context,
	cfg socialProviderConfig,
	discovery *socialOIDCDiscovery,
	code, redirectURI, codeVerifier string,
) (socialTokenSet, error) {
	tokenEndpoint := cfg.TokenEndpoint
	if discovery != nil {
		tokenEndpoint = discovery.TokenEndpoint
	}
	if tokenEndpoint == "" {
		return socialTokenSet{}, errors.New("token endpoint is not configured")
	}

	form := url.Values{}
	form.Set("client_id", cfg.ClientID)
	form.Set("client_secret", cfg.ClientSecret)
	form.Set("grant_type", "authorization_code")
	form.Set("code", code)
	form.Set("redirect_uri", redirectURI)
	form.Set("code_verifier", codeVerifier)

	req, err := http.NewRequestWithContext(ctx, http.MethodPost, tokenEndpoint, strings.NewReader(form.Encode()))
	if err != nil {
		return socialTokenSet{}, fmt.Errorf("create token request: %w", err)
	}
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	req.Header.Set("Accept", "application/json")

	resp, err := socialHTTPClient.Do(req)
	if err != nil {
		return socialTokenSet{}, fmt.Errorf("exchange authorization code: %w", err)
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return socialTokenSet{}, fmt.Errorf("read token response: %w", err)
	}
	var payload map[string]any
	_ = json.Unmarshal(body, &payload)

	if resp.StatusCode != http.StatusOK {
		if providerError, _ := payload["error"].(string); providerError != "" {
			return socialTokenSet{}, fmt.Errorf("token exchange failed: %s", providerError)
		}
		return socialTokenSet{}, fmt.Errorf("token exchange returned %d", resp.StatusCode)
	}

	accessToken, _ := payload["access_token"].(string)
	refreshToken, _ := payload["refresh_token"].(string)
	idToken, _ := payload["id_token"].(string)
	tokenType, _ := payload["token_type"].(string)
	if accessToken == "" && idToken == "" {
		return socialTokenSet{}, errors.New("token response did not contain a token")
	}
	return socialTokenSet{
		AccessToken:  accessToken,
		RefreshToken: refreshToken,
		IDToken:      idToken,
		TokenType:    tokenType,
	}, nil
}

func socialVerifyIDToken(
	ctx context.Context,
	cfg socialProviderConfig,
	discovery *socialOIDCDiscovery,
	rawToken, expectedNonce string,
) (socialExternalIdentity, error) {
	if strings.TrimSpace(rawToken) == "" {
		return socialExternalIdentity{}, errors.New("id_token is missing")
	}

	claims := jwt.MapClaims{}
	token, err := jwt.ParseWithClaims(
		rawToken,
		claims,
		func(token *jwt.Token) (interface{}, error) {
			if token.Method.Alg() != jwt.SigningMethodRS256.Alg() {
				return nil, fmt.Errorf("unexpected signing method %q", token.Method.Alg())
			}
			kid, _ := token.Header["kid"].(string)
			return socialFetchJWK(ctx, discovery.JWKSURI, kid)
		},
		jwt.WithValidMethods([]string{jwt.SigningMethodRS256.Alg()}),
	)
	if err != nil || !token.Valid {
		return socialExternalIdentity{}, fmt.Errorf("invalid id_token: %w", err)
	}

	issuer := socialClaimString(claims, "iss")
	if !socialIssuerMatches(cfg, issuer) {
		return socialExternalIdentity{}, fmt.Errorf("unexpected id_token issuer")
	}
	if !socialAudienceContains(claims, cfg.ClientID) {
		return socialExternalIdentity{}, fmt.Errorf("unexpected id_token audience")
	}
	if socialClaimString(claims, "nonce") != expectedNonce {
		return socialExternalIdentity{}, fmt.Errorf("id_token nonce mismatch")
	}
	exp, ok := socialClaimInt64(claims, "exp")
	if !ok || time.Now().Unix() >= exp {
		return socialExternalIdentity{}, fmt.Errorf("id_token is expired")
	}
	if iat, ok := socialClaimInt64(claims, "iat"); ok && iat > time.Now().Add(5*time.Minute).Unix() {
		return socialExternalIdentity{}, fmt.Errorf("id_token issued in the future")
	}

	subject := socialClaimString(claims, "sub")
	if subject == "" {
		return socialExternalIdentity{}, fmt.Errorf("id_token is missing subject")
	}
	email := socialClaimString(claims, "email")
	if email == "" {
		email = socialClaimString(claims, "preferred_username")
	}
	if email == "" {
		email = socialClaimString(claims, "upn")
	}
	if email != "" && !strings.Contains(email, "@") {
		email = ""
	}

	return socialExternalIdentity{
		Subject:       subject,
		Email:         strings.TrimSpace(email),
		EmailVerified: socialEmailVerified(claims),
	}, nil
}

func socialFetchJWK(ctx context.Context, jwksURI, kid string) (*rsa.PublicKey, error) {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, jwksURI, nil)
	if err != nil {
		return nil, fmt.Errorf("create jwks request: %w", err)
	}
	req.Header.Set("Accept", "application/json")
	resp, err := socialHTTPClient.Do(req)
	if err != nil {
		return nil, fmt.Errorf("fetch jwks: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("jwks returned %d", resp.StatusCode)
	}

	var jwks socialJWKS
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&jwks); err != nil {
		return nil, fmt.Errorf("decode jwks: %w", err)
	}
	for _, key := range jwks.Keys {
		if key.Kty != "RSA" {
			continue
		}
		if kid != "" && key.Kid != kid {
			continue
		}
		publicKey, err := socialRSAKey(key)
		if err != nil {
			return nil, err
		}
		return publicKey, nil
	}
	return nil, errors.New("no matching RSA key in jwks")
}

func socialRSAKey(key socialJWK) (*rsa.PublicKey, error) {
	modulus, err := base64.RawURLEncoding.DecodeString(key.N)
	if err != nil {
		return nil, fmt.Errorf("decode jwk modulus: %w", err)
	}
	exponent, err := base64.RawURLEncoding.DecodeString(key.E)
	if err != nil {
		return nil, fmt.Errorf("decode jwk exponent: %w", err)
	}
	if len(modulus) == 0 || len(exponent) == 0 {
		return nil, errors.New("invalid jwk")
	}
	e := 0
	for _, b := range exponent {
		e = e<<8 + int(b)
	}
	if e <= 1 {
		return nil, errors.New("invalid jwk exponent")
	}
	return &rsa.PublicKey{
		N: new(big.Int).SetBytes(modulus),
		E: e,
	}, nil
}

func socialFetchUserInfo(ctx context.Context, discovery *socialOIDCDiscovery, accessToken string) (socialExternalIdentity, error) {
	if discovery.UserinfoEndpoint == "" || accessToken == "" {
		return socialExternalIdentity{}, errors.New("userinfo is not available")
	}
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, discovery.UserinfoEndpoint, nil)
	if err != nil {
		return socialExternalIdentity{}, fmt.Errorf("create userinfo request: %w", err)
	}
	req.Header.Set("Authorization", "Bearer "+accessToken)
	req.Header.Set("Accept", "application/json")
	resp, err := socialHTTPClient.Do(req)
	if err != nil {
		return socialExternalIdentity{}, fmt.Errorf("fetch userinfo: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return socialExternalIdentity{}, fmt.Errorf("userinfo returned %d", resp.StatusCode)
	}

	var payload map[string]any
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(&payload); err != nil {
		return socialExternalIdentity{}, fmt.Errorf("decode userinfo: %w", err)
	}
	email := socialMapString(payload, "email")
	if email == "" {
		email = socialMapString(payload, "preferred_username")
	}
	verified := false
	if raw, ok := payload["email_verified"]; ok {
		verified = socialBoolValue(raw)
	}
	return socialExternalIdentity{
		Subject:       socialMapString(payload, "sub"),
		Email:         strings.TrimSpace(email),
		EmailVerified: verified,
	}, nil
}

func socialFetchGitHubIdentity(ctx context.Context, cfg socialProviderConfig, accessToken string) (socialExternalIdentity, error) {
	if accessToken == "" {
		return socialExternalIdentity{}, errors.New("github access token is missing")
	}
	base := strings.TrimRight(cfg.APIBase, "/")

	var user struct {
		ID    int64  `json:"id"`
		Login string `json:"login"`
	}
	if err := socialGitHubGet(ctx, base+"/user", accessToken, &user); err != nil {
		return socialExternalIdentity{}, err
	}

	var emails []struct {
		Email    string `json:"email"`
		Primary  bool   `json:"primary"`
		Verified bool   `json:"verified"`
	}
	if err := socialGitHubGet(ctx, base+"/user/emails", accessToken, &emails); err != nil {
		return socialExternalIdentity{}, err
	}

	email := ""
	for _, candidate := range emails {
		if candidate.Verified && candidate.Primary {
			email = candidate.Email
			break
		}
	}
	if email == "" {
		for _, candidate := range emails {
			if candidate.Verified {
				email = candidate.Email
				break
			}
		}
	}
	subject := ""
	if user.ID != 0 {
		subject = strconv.FormatInt(user.ID, 10)
	} else {
		subject = user.Login
	}
	if subject == "" {
		return socialExternalIdentity{}, errors.New("github user has no stable subject")
	}
	// No verified address is not an error here: a returning identity signs in
	// without one. A new account needs an email; the completion call refuses it.
	return socialExternalIdentity{
		Subject:       subject,
		Email:         strings.TrimSpace(email),
		EmailVerified: email != "",
	}, nil
}

func socialGitHubGet(ctx context.Context, endpoint, accessToken string, target any) error {
	req, err := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
	if err != nil {
		return fmt.Errorf("create github request: %w", err)
	}
	req.Header.Set("Authorization", "Bearer "+accessToken)
	req.Header.Set("Accept", "application/vnd.github+json")
	req.Header.Set("User-Agent", "Syncter")
	resp, err := socialHTTPClient.Do(req)
	if err != nil {
		return fmt.Errorf("github request failed: %w", err)
	}
	defer resp.Body.Close()
	if resp.StatusCode != http.StatusOK {
		return fmt.Errorf("github request returned %d", resp.StatusCode)
	}
	if err := json.NewDecoder(io.LimitReader(resp.Body, 1<<20)).Decode(target); err != nil {
		return fmt.Errorf("decode github response: %w", err)
	}
	return nil
}

func socialIssuerMatches(cfg socialProviderConfig, issuer string) bool {
	issuer = strings.TrimRight(strings.TrimSpace(issuer), "/")
	expected := strings.TrimRight(strings.TrimSpace(cfg.Issuer), "/")
	if issuer == expected {
		return true
	}
	// Microsoft's "common" discovery returns a tenant-specific issuer.
	if cfg.Provider == socialProviderMicrosoft {
		return strings.HasPrefix(issuer, "https://login.microsoftonline.com/") &&
			strings.HasSuffix(issuer, "/v2.0")
	}
	return false
}

// socialEmailVerified is true only when the provider states the email is
// verified. A missing claim is not verified: Microsoft tokens usually omit it,
// and a tenant can put any address in the email field.
func socialEmailVerified(claims jwt.MapClaims) bool {
	raw, ok := claims["email_verified"]
	return ok && socialBoolValue(raw)
}

func socialBoolValue(raw any) bool {
	switch value := raw.(type) {
	case bool:
		return value
	case string:
		return strings.EqualFold(strings.TrimSpace(value), "true")
	default:
		return false
	}
}

func socialClaimString(claims jwt.MapClaims, key string) string {
	value, _ := claims[key].(string)
	return strings.TrimSpace(value)
}

func socialClaimInt64(claims jwt.MapClaims, key string) (int64, bool) {
	switch value := claims[key].(type) {
	case float64:
		return int64(value), true
	case int64:
		return value, true
	case json.Number:
		parsed, err := value.Int64()
		return parsed, err == nil
	default:
		return 0, false
	}
}

func socialAudienceContains(claims jwt.MapClaims, audience string) bool {
	switch value := claims["aud"].(type) {
	case string:
		return value == audience
	case []any:
		for _, item := range value {
			if itemString, ok := item.(string); ok && itemString == audience {
				return true
			}
		}
	case []string:
		for _, item := range value {
			if item == audience {
				return true
			}
		}
	}
	return false
}

func socialMapString(payload map[string]any, key string) string {
	value, _ := payload[key].(string)
	return strings.TrimSpace(value)
}
