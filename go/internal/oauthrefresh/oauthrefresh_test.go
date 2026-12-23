package oauthrefresh

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"sync/atomic"
	"testing"
	"time"
)

func encodeTokenFixture(t *testing.T, fields map[string]any) string {
	t.Helper()
	raw, err := json.Marshal(fields)
	if err != nil {
		t.Fatalf("encode token fixture: %v", err)
	}
	return string(raw)
}

func decodeTokenFixture(t *testing.T, raw string) map[string]any {
	t.Helper()
	var fields map[string]any
	if err := json.Unmarshal([]byte(raw), &fields); err != nil {
		t.Fatalf("decode token %q: %v", raw, err)
	}
	return fields
}

func TestProvider(t *testing.T) {
	cases := []struct {
		backend string
		want    string
	}{
		{"drive", "google"},
		{"  drive  ", "google"},
		{"onedrive", "onedrive"},
		{"dropbox", "dropbox"},
		{"s3", ""},
		{"", ""},
	}
	for _, tc := range cases {
		cfg := map[string]string{"type": tc.backend}
		if got := Provider(cfg); got != tc.want {
			t.Errorf("Provider(%q) = %q, want %q", tc.backend, got, tc.want)
		}
	}
}

func TestCanRefresh(t *testing.T) {
	cases := []struct {
		name string
		cfg  map[string]string
		want bool
	}{
		{
			name: "drive with refresh token",
			cfg: map[string]string{
				"type":  "drive",
				"token": encodeTokenFixture(t, map[string]any{"refresh_token": " rt "}),
			},
			want: true,
		},
		{
			name: "drive without refresh token",
			cfg: map[string]string{
				"type":  "drive",
				"token": encodeTokenFixture(t, map[string]any{"access_token": "at"}),
			},
			want: false,
		},
		{
			name: "unsupported backend",
			cfg: map[string]string{
				"type":  "s3",
				"token": encodeTokenFixture(t, map[string]any{"refresh_token": "rt"}),
			},
			want: false,
		},
		{
			name: "malformed token json",
			cfg:  map[string]string{"type": "drive", "token": "not-json"},
			want: false,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := CanRefresh(tc.cfg); got != tc.want {
				t.Fatalf("CanRefresh = %v, want %v", got, tc.want)
			}
		})
	}
}

func TestNeedsRefresh(t *testing.T) {
	now := time.Date(2026, 12, 13, 10, 0, 0, 0, time.UTC)
	cases := []struct {
		name string
		cfg  map[string]string
		want bool
	}{
		{
			name: "drive expiring in one minute",
			cfg: map[string]string{
				"type": "drive",
				"token": encodeTokenFixture(t, map[string]any{
					"refresh_token": "rt",
					"expiry":        now.Add(time.Minute).Format(time.RFC3339Nano),
				}),
			},
			want: true,
		},
		{
			name: "drive expiring in one hour",
			cfg: map[string]string{
				"type": "drive",
				"token": encodeTokenFixture(t, map[string]any{
					"refresh_token": "rt",
					"expiry":        now.Add(time.Hour).Format(time.RFC3339Nano),
				}),
			},
			want: false,
		},
		{
			name: "missing expiry",
			cfg: map[string]string{
				"type":  "drive",
				"token": encodeTokenFixture(t, map[string]any{"refresh_token": "rt"}),
			},
			want: false,
		},
		{
			name: "unparseable expiry",
			cfg: map[string]string{
				"type": "drive",
				"token": encodeTokenFixture(t, map[string]any{
					"refresh_token": "rt",
					"expiry":        "yesterday",
				}),
			},
			want: false,
		},
		{
			name: "unsupported s3 backend",
			cfg: map[string]string{
				"type": "s3",
				"token": encodeTokenFixture(t, map[string]any{
					"refresh_token": "rt",
					"expiry":        now.Add(time.Minute).Format(time.RFC3339Nano),
				}),
			},
			want: false,
		},
		{
			name: "no refresh token",
			cfg: map[string]string{
				"type": "drive",
				"token": encodeTokenFixture(t, map[string]any{
					"expiry": now.Add(time.Minute).Format(time.RFC3339Nano),
				}),
			},
			want: false,
		},
		{
			// 11:00:00.123456789+01:00 is 10:00:00.123456789Z: inside the
			// window, and only parses with offset and nanoseconds support.
			name: "expiry with offset and nanoseconds",
			cfg: map[string]string{
				"type": "drive",
				"token": encodeTokenFixture(t, map[string]any{
					"refresh_token": "rt",
					"expiry":        "2026-12-13T11:00:00.123456789+01:00",
				}),
			},
			want: true,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			if got := NeedsRefresh(tc.cfg, now); got != tc.want {
				t.Fatalf("NeedsRefresh = %v, want %v", got, tc.want)
			}
		})
	}
}

func TestRefreshSuccess(t *testing.T) {
	var method, path, contentType, authorization string
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		method = r.Method
		path = r.URL.Path
		contentType = r.Header.Get("Content-Type")
		authorization = r.Header.Get("Authorization")
		raw, err := io.ReadAll(r.Body)
		if err != nil {
			t.Errorf("read request body: %v", err)
			return
		}
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Errorf("decode request body %q: %v", raw, err)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"accessToken":"new-access-token","refreshToken":"rotated-refresh-token","expiresAt":1767225600,"clientId":"rotated-client-id"}`)
	}))
	defer server.Close()

	cfg := map[string]string{
		"type":      " drive ",
		"remote":    "gdrive:",
		"client_id": "old-client-id",
		"token": `{"access_token":"old-access","refresh_token":"old-refresh-token",` +
			`"expiry":"2026-12-13T10:02:00.000Z","extra_key":"kept"}`,
	}
	originalToken := cfg["token"]

	out, err := Refresh(context.Background(), server.Client(), server.URL+"/", cfg)
	if err != nil {
		t.Fatalf("Refresh: %v", err)
	}

	if method != http.MethodPost {
		t.Errorf("method = %q, want POST", method)
	}
	if path != "/api/v1/oauth/refresh" {
		t.Errorf("path = %q, want /api/v1/oauth/refresh", path)
	}
	if contentType != "application/json" {
		t.Errorf("Content-Type = %q, want application/json", contentType)
	}
	if authorization != "" {
		t.Errorf("Authorization = %q, want empty", authorization)
	}
	if got := body["provider"]; got != "google" {
		t.Errorf("provider = %v, want google", got)
	}
	if got := body["refreshToken"]; got != "old-refresh-token" {
		t.Errorf("refreshToken = %v, want old-refresh-token", got)
	}

	if cfg["token"] != originalToken {
		t.Errorf("input cfg token was modified: %q", cfg["token"])
	}
	if cfg["client_id"] != "old-client-id" {
		t.Errorf("input cfg client_id was modified: %q", cfg["client_id"])
	}
	if out["type"] != " drive " || out["remote"] != "gdrive:" {
		t.Errorf("unrelated keys lost: %v", out)
	}
	if out["client_id"] != "rotated-client-id" {
		t.Errorf("client_id = %q, want rotated-client-id", out["client_id"])
	}

	token := decodeTokenFixture(t, out["token"])
	if got := token["access_token"]; got != "new-access-token" {
		t.Errorf("access_token = %v, want new-access-token", got)
	}
	if got := token["refresh_token"]; got != "rotated-refresh-token" {
		t.Errorf("refresh_token = %v, want rotated-refresh-token", got)
	}
	if got := token["token_type"]; got != "Bearer" {
		t.Errorf("token_type = %v, want Bearer fallback", got)
	}
	if got := token["extra_key"]; got != "kept" {
		t.Errorf("extra_key = %v, want kept", got)
	}
	// 1767225600 is 2026-01-01T00:00:00Z; rclone wants millisecond "Z".
	if got := token["expiry"]; got != "2026-01-01T00:00:00.000Z" {
		t.Errorf("expiry = %v, want 2026-01-01T00:00:00.000Z", got)
	}
}

func TestRefreshKeepsOldRefreshToken(t *testing.T) {
	var body map[string]any
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		raw, err := io.ReadAll(r.Body)
		if err != nil {
			t.Errorf("read request body: %v", err)
			return
		}
		if err := json.Unmarshal(raw, &body); err != nil {
			t.Errorf("decode request body %q: %v", raw, err)
			return
		}
		w.Header().Set("Content-Type", "application/json")
		_, _ = io.WriteString(w, `{"accessToken":"fresh-access-token"}`)
	}))
	defer server.Close()

	cfg := map[string]string{
		"type":  "dropbox",
		"token": `{"access_token":"old","refresh_token":"keep-me","token_type":"  macaroon  "}`,
	}
	out, err := Refresh(context.Background(), server.Client(), server.URL, cfg)
	if err != nil {
		t.Fatalf("Refresh: %v", err)
	}
	if got := body["provider"]; got != "dropbox" {
		t.Errorf("provider = %v, want dropbox", got)
	}
	if got := body["refreshToken"]; got != "keep-me" {
		t.Errorf("refreshToken = %v, want keep-me", got)
	}
	if _, ok := out["client_id"]; ok {
		t.Errorf("client_id set although response had none: %q", out["client_id"])
	}

	token := decodeTokenFixture(t, out["token"])
	if got := token["access_token"]; got != "fresh-access-token" {
		t.Errorf("access_token = %v, want fresh-access-token", got)
	}
	if got := token["refresh_token"]; got != "keep-me" {
		t.Errorf("refresh_token = %v, want keep-me", got)
	}
	if got := token["token_type"]; got != "macaroon" {
		t.Errorf("token_type = %v, want trimmed macaroon", got)
	}
	if got := token["expiry"]; got != "" {
		t.Errorf("expiry = %v, want empty", got)
	}
}

func TestRefreshInvalidGrant(t *testing.T) {
	const leakedRefresh = "super-secret-refresh-token"
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(http.StatusBadRequest)
		_, _ = io.WriteString(w, `{"error":"invalid_grant: bad"}`)
	}))
	defer server.Close()

	cfg := map[string]string{
		"type":  "drive",
		"token": encodeTokenFixture(t, map[string]any{"refresh_token": leakedRefresh}),
	}
	_, err := Refresh(context.Background(), server.Client(), server.URL, cfg)
	if err == nil {
		t.Fatal("Refresh succeeded, want error")
	}
	var refreshErr *Error
	if !errors.As(err, &refreshErr) {
		t.Fatalf("error type = %T, want *Error", err)
	}
	if !refreshErr.InteractionRequired {
		t.Error("InteractionRequired = false, want true")
	}
	if strings.Contains(err.Error(), leakedRefresh) {
		t.Error("error message leaked the refresh token")
	}
	if !strings.Contains(err.Error(), "invalid_grant") {
		t.Errorf("error message %q missing server error text", err.Error())
	}
}

func TestRefreshServerError(t *testing.T) {
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		w.WriteHeader(http.StatusInternalServerError)
		_, _ = io.WriteString(w, "upstream exploded")
	}))
	defer server.Close()

	cfg := map[string]string{
		"type":  "onedrive",
		"token": encodeTokenFixture(t, map[string]any{"refresh_token": "rt"}),
	}
	_, err := Refresh(context.Background(), server.Client(), server.URL, cfg)
	if err == nil {
		t.Fatal("Refresh succeeded, want error")
	}
	var refreshErr *Error
	if !errors.As(err, &refreshErr) {
		t.Fatalf("error type = %T, want *Error", err)
	}
	if refreshErr.InteractionRequired {
		t.Error("InteractionRequired = true, want false")
	}
	if !strings.Contains(err.Error(), "upstream exploded") {
		t.Errorf("error message %q missing body text", err.Error())
	}
	if !strings.HasPrefix(err.Error(), "token refresh failed: ") {
		t.Errorf("error message %q missing prefix", err.Error())
	}
}

func TestRefreshUnsupportedTypeMakesNoCall(t *testing.T) {
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
	}))
	defer server.Close()

	cfg := map[string]string{
		"type":  "s3",
		"token": encodeTokenFixture(t, map[string]any{"refresh_token": "rt"}),
	}
	_, err := Refresh(context.Background(), server.Client(), server.URL, cfg)
	if err == nil {
		t.Fatal("Refresh succeeded, want error")
	}
	if got := calls.Load(); got != 0 {
		t.Errorf("server called %d times, want 0", got)
	}
	if got, want := err.Error(), "silent refresh is not supported for this remote"; got != want {
		t.Errorf("error = %q, want %q", got, want)
	}
}

func TestRefreshMissingRefreshTokenMakesNoCall(t *testing.T) {
	var calls atomic.Int32
	server := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		calls.Add(1)
	}))
	defer server.Close()

	cfg := map[string]string{
		"type": "drive",
		"token": encodeTokenFixture(t, map[string]any{
			"expiry": time.Now().Add(time.Minute).Format(time.RFC3339Nano),
		}),
	}
	_, err := Refresh(context.Background(), server.Client(), server.URL, cfg)
	if err == nil {
		t.Fatal("Refresh succeeded, want error")
	}
	if got := calls.Load(); got != 0 {
		t.Errorf("server called %d times, want 0", got)
	}
	var refreshErr *Error
	if !errors.As(err, &refreshErr) {
		t.Fatalf("error type = %T, want *Error", err)
	}
	if !refreshErr.InteractionRequired {
		t.Error("InteractionRequired = false, want true")
	}
	if got, want := err.Error(), "no refresh token is available for this remote"; got != want {
		t.Errorf("error = %q, want %q", got, want)
	}
}

// A login made with the person's own app is renewed at the provider. The Syncter server
// never sees its keys.
func TestRefreshWithAnOwnAppGoesToTheProvider(t *testing.T) {
	var got url.Values
	status, answer := http.StatusOK, `{"access_token":"fresh","expires_in":3600}`
	provider := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		_ = r.ParseForm()
		got = r.PostForm
		w.Header().Set("Content-Type", "application/json")
		w.WriteHeader(status)
		_, _ = io.WriteString(w, answer)
	}))
	defer provider.Close()
	syncter := httptest.NewServer(http.HandlerFunc(func(http.ResponseWriter, *http.Request) {
		t.Error("the Syncter server was asked")
	}))
	defer syncter.Close()
	t.Setenv("GOOGLE_OAUTH_TOKEN_ENDPOINT", provider.URL)

	cfg := map[string]string{
		"type": "drive", "ownApp": "true", "client_id": "own-id", "client_secret": "own-secret",
		"token": `{"access_token":"old","refresh_token":"keep-me"}`,
	}
	out, err := Refresh(context.Background(), nil, syncter.URL, cfg)
	if err != nil {
		t.Fatal(err)
	}
	if got.Get("client_id") != "own-id" || got.Get("client_secret") != "own-secret" || got.Get("refresh_token") != "keep-me" {
		t.Errorf("sent %v", got)
	}
	token := decodeTokenFixture(t, out["token"])
	if token["access_token"] != "fresh" || token["refresh_token"] != "keep-me" || token["expiry"] == "" ||
		out["client_id"] != "own-id" || out["client_secret"] != "own-secret" || out["ownApp"] != "true" {
		t.Error("the renewed login misses a field")
	}

	// A refusal that only a new sign-in clears is told apart, without any secret in it.
	status, answer = http.StatusBadRequest, `{"error":"invalid_grant","error_description":"Token has been revoked."}`
	_, err = Refresh(context.Background(), nil, syncter.URL, cfg)
	var refused *Error
	if !errors.As(err, &refused) || !refused.InteractionRequired || strings.Contains(err.Error(), "own-secret") || strings.Contains(err.Error(), "keep-me") {
		t.Errorf("a revoked sign-in: %v", err)
	}
}
