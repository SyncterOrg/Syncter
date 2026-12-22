// Package oauthrefresh ports the app's silent OAuth refresh
// (OAuthService in frontend/lib/src/features/setup/data/oauth_service.dart)
// to Go so the syncter CLI can renew expired cloud remote tokens without
// the Flutter app.
package oauthrefresh

import (
	"bytes"
	"context"
	"encoding/json"
	"io"
	"net/http"
	"strings"
	"time"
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

// Refresh asks the Syncter server to exchange cfg's refresh token for new
// tokens and returns a copy of cfg with them applied. The input cfg is never
// modified. accountToken is the access token of the account signed in at that
// server, or empty; the server uses it to find the account's own OAuth app.
// Failures are returned as *Error.
func Refresh(ctx context.Context, client *http.Client, serverURL, accountToken string, cfg map[string]string) (map[string]string, error) {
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

	request := refreshRequest{Provider: provider, RefreshToken: refreshToken}
	// The server needs the hint only when the remote pins a client id.
	if hint := strings.TrimSpace(cfg["client_id"]); hint != "" {
		request.ClientIDHint = hint
	}
	payload, err := json.Marshal(request)
	if err != nil {
		return nil, &Error{Message: "token refresh failed: " + err.Error()}
	}

	if client == nil {
		client = &http.Client{Timeout: defaultTimeout}
	}
	endpoint := strings.TrimRight(serverURL, "/") + "/api/v1/oauth/refresh"
	req, err := http.NewRequestWithContext(ctx, http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		return nil, &Error{Message: "token refresh failed: " + err.Error()}
	}
	req.Header.Set("Content-Type", "application/json")
	if accountToken != "" {
		req.Header.Set("Authorization", "Bearer "+accountToken)
	}

	resp, err := client.Do(req)
	if err != nil {
		return nil, &Error{Message: "token refresh failed: " + err.Error()}
	}
	defer resp.Body.Close()

	body, err := io.ReadAll(resp.Body)
	if err != nil {
		return nil, &Error{Message: "token refresh failed: " + err.Error()}
	}
	if resp.StatusCode < 200 || resp.StatusCode > 299 {
		message := responseError(body, resp)
		return nil, &Error{
			Message:             "token refresh failed: " + message,
			InteractionRequired: interactionRequired(message),
		}
	}

	var refreshed map[string]any
	_ = json.Unmarshal(body, &refreshed)
	accessToken, _ := refreshed["accessToken"].(string)
	accessToken = strings.TrimSpace(accessToken) // the app trims it too
	if accessToken == "" {
		return nil, &Error{Message: "token refresh returned no access token"}
	}
	nextRefreshToken, _ := refreshed["refreshToken"].(string)
	// Providers may not rotate the refresh token on every exchange.
	if trimmed := strings.TrimSpace(nextRefreshToken); trimmed != "" {
		nextRefreshToken = trimmed
	} else {
		nextRefreshToken = refreshToken
	}
	nextClientID, _ := refreshed["clientId"].(string)

	token := decodeToken(cfg)
	if token == nil {
		token = map[string]any{}
	}
	token["access_token"] = accessToken
	tokenType, _ := token["token_type"].(string)
	if trimmed := strings.TrimSpace(tokenType); trimmed != "" {
		token["token_type"] = trimmed
	} else {
		token["token_type"] = "Bearer"
	}
	token["refresh_token"] = nextRefreshToken
	token["expiry"] = expiryString(refreshed["expiresAt"])

	encoded, err := json.Marshal(token)
	if err != nil {
		return nil, &Error{Message: "token refresh failed: " + err.Error()}
	}

	result := make(map[string]string, len(cfg)+2)
	for key, value := range cfg {
		result[key] = value
	}
	result["token"] = string(encoded)
	if trimmed := strings.TrimSpace(nextClientID); trimmed != "" {
		result["client_id"] = trimmed
	}
	return result, nil
}

// refreshRequest mirrors the server's oauthRefreshRequest. The hint is
// omitted entirely when empty so the server falls back to its managed app.
type refreshRequest struct {
	Provider     string `json:"provider"`
	RefreshToken string `json:"refreshToken"`
	ClientIDHint string `json:"clientIdHint,omitempty"`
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
func expiryString(raw any) string {
	seconds, ok := raw.(float64)
	if !ok || seconds <= 0 {
		return ""
	}
	return time.Unix(int64(seconds), 0).UTC().Format("2006-01-02T15:04:05.000Z")
}
