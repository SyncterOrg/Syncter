// Package oauthrefresh renews the expired cloud token of a storage login: at the Syncter
// server for a login made with its app, at the provider for one made with the person's
// own app.
package oauthrefresh

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"maps"
	"net/http"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/logins"
	"github.com/SyncterOrg/Syncter/go/internal/storageauth"
)

// Threshold mirrors the app's OAuthService.silentRefreshThreshold. A token
// expiring inside this window counts as expired, so a request in flight
// never meets a dead access token.
const Threshold = 5 * time.Minute

// defaultTimeout applies when the caller passes no HTTP client.
const defaultTimeout = 30 * time.Second

// interactionMarkers are OAuth error codes that only a fresh user sign-in
// can clear; retrying the same refresh would fail identically.
var interactionMarkers = []string{
	"invalid_grant",
	"interaction_required",
	"invalid_client",
	"unauthorized_client",
}

// Error is a refresh failure. InteractionRequired reports that no retry will
// succeed until the user signs in again.
type Error struct {
	Message             string
	InteractionRequired bool
}

func (e *Error) Error() string { return e.Message }

// Provider maps an rclone backend type to the server's OAuth provider name.
// Unsupported backends return "" so callers can refuse before any network
// call.
func Provider(cfg map[string]string) string {
	switch strings.TrimSpace(cfg["type"]) {
	case "drive":
		return "google"
	case "onedrive":
		return "onedrive"
	case "dropbox":
		return "dropbox"
	default:
		return ""
	}
}

// CanRefresh reports whether cfg looks like a remote whose token the server
// can renew: a supported backend plus a non-empty refresh token.
func CanRefresh(cfg map[string]string) bool {
	if Provider(cfg) == "" {
		return false
	}
	return tokenField(decodeToken(cfg), "refresh_token") != ""
}

// NeedsRefresh reports whether the stored access token expires within
// Threshold of now. A missing or unparseable expiry is never refreshed,
// because guessing would rewrite a healthy token.
func NeedsRefresh(cfg map[string]string, now time.Time) bool {
	if !CanRefresh(cfg) {
		return false
	}
	raw := tokenField(decodeToken(cfg), "expiry")
	if raw == "" {
		return false
	}
	expiry, err := time.Parse(time.RFC3339Nano, raw)
	if err != nil {
		return false
	}
	return !expiry.After(now.Add(Threshold))
}

// Refresh exchanges cfg's refresh token for new tokens and returns a copy of cfg with
// them applied. The input cfg is never modified. A login made with the person's own app
// goes straight to the provider and never to serverURL. Failures are returned as *Error.
func Refresh(ctx context.Context, client *http.Client, serverURL string, cfg map[string]string) (map[string]string, error) {
	provider := Provider(cfg)
	if provider == "" {
		return nil, &Error{Message: "silent refresh is not supported for this remote"}
	}
	refreshToken := tokenField(decodeToken(cfg), "refresh_token")
	if refreshToken == "" {
		return nil, &Error{
			Message:             "no refresh token is available for this remote",
			InteractionRequired: true,
		}
	}

	var tokens storageauth.Tokens
	var err error
	if app, own := logins.AppOf(cfg); own {
		tokens, err = storageauth.Renew(ctx, provider, app, refreshToken)
	} else {
		tokens, err = renewAtServer(ctx, client, serverURL, provider, refreshToken)
	}
	if err != nil {
		return nil, &Error{
			Message:             "token refresh failed: " + err.Error(),
			InteractionRequired: interactionRequired(err.Error()),
		}
	}
	accessToken := strings.TrimSpace(tokens.AccessToken)
	if accessToken == "" {
		return nil, &Error{Message: "token refresh returned no access token"}
	}

	token := decodeToken(cfg)
	token["access_token"] = accessToken
	if token["token_type"] = tokenField(token, "token_type"); token["token_type"] == "" {
		token["token_type"] = "Bearer"
	}
	token["refresh_token"] = refreshToken
	// Providers may not rotate the refresh token on every exchange.
	if next := strings.TrimSpace(tokens.RefreshToken); next != "" {
		token["refresh_token"] = next
	}
	token["expiry"] = expiryString(tokens.ExpiresAt)

	encoded, err := json.Marshal(token)
	if err != nil {
		return nil, &Error{Message: "token refresh failed: " + err.Error()}
	}
	result := maps.Clone(cfg)
	result["token"] = string(encoded)
	if id := strings.TrimSpace(tokens.ClientID); id != "" {
		result["client_id"] = id
	}
	return result, nil
}

// renewAtServer asks the Syncter server, which holds the secret of its own app.
func renewAtServer(ctx context.Context, client *http.Client, serverURL, provider, refreshToken string) (tokens storageauth.Tokens, err error) {
	payload, err := json.Marshal(map[string]string{"provider": provider, "refreshToken": refreshToken})
	if err != nil {
		return tokens, err
	}
	if client == nil {
		client = &http.Client{Timeout: defaultTimeout}
	}
	endpoint := strings.TrimRight(serverURL, "/") + "/api/v1/oauth/refresh"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		return tokens, err
	}
	req.Header.Set("Content-Type", "application/json")
	resp, err := client.Do(req)
	if err != nil {
		return tokens, err
	}
	defer resp.Body.Close()
	body, err := io.ReadAll(io.LimitReader(resp.Body, 1<<20))
	if err != nil {
		return tokens, err
	}
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		return tokens, errors.New(responseError(body, resp))
	}
	_ = json.Unmarshal(body, &tokens) // without an access token, Refresh reports it
	return tokens, nil
}

// decodeToken parses the rclone "token" JSON. Missing or malformed tokens
// decode to nil; callers then treat the remote as having nothing to refresh.
func decodeToken(cfg map[string]string) map[string]any {
	raw := strings.TrimSpace(cfg["token"])
	if raw == "" {
		return nil
	}
	var token map[string]any
	if err := json.Unmarshal([]byte(raw), &token); err != nil {
		return nil
	}
	return token
}

// tokenField reads a trimmed string field from a decoded rclone token;
// non-string values count as absent.
func tokenField(token map[string]any, key string) string {
	value, _ := token[key].(string)
	return strings.TrimSpace(value)
}

// responseError picks the most specific server message: the JSON "error"
// field, then the raw body, then the status line.
func responseError(body []byte, resp *http.Response) string {
	var parsed map[string]any
	if err := json.Unmarshal(body, &parsed); err == nil {
		if message, ok := parsed["error"].(string); ok {
			if trimmed := strings.TrimSpace(message); trimmed != "" {
				return trimmed
			}
		}
	}
	if trimmed := strings.TrimSpace(string(body)); trimmed != "" {
		return trimmed
	}
	return resp.Status
}

// interactionRequired reports whether a server message can only be cleared
// by signing the user in again.
func interactionRequired(message string) bool {
	lowered := strings.ToLower(message)
	for _, marker := range interactionMarkers {
		if strings.Contains(lowered, marker) {
			return true
		}
	}
	return false
}

// expiryString renders unix seconds the way rclone stores expiry: UTC,
// millisecond precision, "Z" suffix. A missing or non-positive value yields
// the empty string the app writes for "no expiry".
func expiryString(seconds int64) string {
	if seconds <= 0 {
		return ""
	}
	return time.Unix(seconds, 0).UTC().Format("2006-01-02T15:04:05.000Z")
}
