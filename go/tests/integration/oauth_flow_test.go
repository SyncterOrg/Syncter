package integration

import (
	"bytes"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

func TestServerManagedOAuthAgainstRealHTTPMock(t *testing.T) {
	helpers.EnsureService(t, "syncserver", "oauthmock")

	baseURL := "http://localhost:18080/api/v1"
	email := fmt.Sprintf("%s@syncter.invalid", helpers.RandomName("oauth"))
	auth := postTargetJSON(t, baseURL+"/accounts/signup", "", map[string]any{
		"email":     email,
		"signInKey": randomBase64(t, 32),
		"kdf": map[string]any{
			"algorithm": "argon2id", "salt": randomBase64(t, 16),
			"memoryKiB": 19456, "iterations": 2, "parallelism": 1,
		},
		"device": map[string]any{
			"name": "integration", "platform": "macos",
			"signingPublicKey":  randomBase64(t, 32),
			"wrappingPublicKey": randomBase64(t, 32),
		},
	}, http.StatusCreated)
	session, _ := auth["session"].(map[string]any)
	jwt, _ := session["accessToken"].(string)
	if jwt == "" {
		t.Fatal("signup did not return an access token")
	}

	started := postTargetJSON(t, baseURL+"/oauth/start", jwt, map[string]any{
		"provider":    "onedrive",
		"redirectUri": "syncter://oauth/callback",
	}, http.StatusOK)
	authorizationURL, _ := started["authorizationUrl"].(string)
	state, _ := started["state"].(string)
	if authorizationURL == "" || state == "" {
		t.Fatalf("OAuth start response is incomplete: %#v", started)
	}

	response, err := http.Get(authorizationURL)
	if err != nil {
		t.Fatal(err)
	}
	consentBody, err := io.ReadAll(response.Body)
	response.Body.Close()
	if err != nil {
		t.Fatal(err)
	}
	if response.StatusCode != http.StatusOK ||
		!strings.Contains(string(consentBody), "Authorize Syncter test access") {
		t.Fatalf("expected realistic consent page, status=%d body=%s", response.StatusCode, consentBody)
	}

	authURL, err := url.Parse(authorizationURL)
	if err != nil {
		t.Fatal(err)
	}
	decisionForm := authURL.Query()
	decisionForm.Set("decision", "approve")
	noRedirectClient := &http.Client{
		CheckRedirect: func(_ *http.Request, _ []*http.Request) error {
			return http.ErrUseLastResponse
		},
	}
	decision, err := noRedirectClient.PostForm(
		"http://localhost:18081/oauth/decision",
		decisionForm,
	)
	if err != nil {
		t.Fatal(err)
	}
	decision.Body.Close()
	if decision.StatusCode != http.StatusFound {
		t.Fatalf("expected callback redirect, got %d", decision.StatusCode)
	}
	callback, err := url.Parse(decision.Header.Get("Location"))
	if err != nil {
		t.Fatal(err)
	}
	if callback.Scheme != "syncter" || callback.Host != "oauth" || callback.Path != "/callback" {
		t.Fatalf("unexpected native callback: %s", callback)
	}
	if callback.Query().Get("state") != state || callback.Query().Get("code") == "" {
		t.Fatalf("callback did not preserve state and code: %s", callback)
	}

	tokens := postTargetJSON(t, baseURL+"/oauth/exchange", jwt, map[string]any{
		"provider": "onedrive",
		"state":    state,
		"code":     callback.Query().Get("code"),
	}, http.StatusOK)
	accessToken, _ := tokens["accessToken"].(string)
	refreshToken, _ := tokens["refreshToken"].(string)
	if accessToken == "" || refreshToken == "" {
		t.Fatalf("expected access and refresh tokens: %#v", tokens)
	}

	request, err := http.NewRequest(http.MethodGet, "http://localhost:18081/v1.0/me/drive", nil)
	if err != nil {
		t.Fatal(err)
	}
	request.Header.Set("Authorization", "Bearer "+accessToken)
	driveResponse, err := http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	driveResponse.Body.Close()
	if driveResponse.StatusCode != http.StatusOK {
		t.Fatalf("mock provider API rejected exchanged token: %d", driveResponse.StatusCode)
	}

	assertMockFolderAPIs(t, "onedrive", accessToken)

	refreshed := postTargetJSON(t, baseURL+"/oauth/refresh", jwt, map[string]any{
		"provider":     "onedrive",
		"refreshToken": refreshToken,
	}, http.StatusOK)
	if refreshed["refreshToken"] == refreshToken {
		t.Fatal("refresh token was not rotated")
	}

	postTargetJSON(t, baseURL+"/oauth/exchange", jwt, map[string]any{
		"provider": "onedrive",
		"state":    state,
		"code":     callback.Query().Get("code"),
	}, http.StatusBadRequest)
}

func assertMockFolderAPIs(t *testing.T, provider, accessToken string) {
	t.Helper()
	cases := []struct {
		name        string
		method      string
		path        string
		body        string
		wantField   string
		wantCreated int
	}{
		{
			name:      "Google Drive list",
			method:    http.MethodGet,
			path:      "/drive/v3/files?fields=files%28id%2Cname%29",
			wantField: "files",
		},
		{
			name:        "Google Drive create",
			method:      http.MethodPost,
			path:        "/drive/v3/files",
			body:        `{"name":"OAuth Test","mimeType":"application/vnd.google-apps.folder"}`,
			wantField:   "id",
			wantCreated: http.StatusOK,
		},
		{
			name:      "OneDrive list",
			method:    http.MethodGet,
			path:      "/v1.0/me/drive/root/children",
			wantField: "value",
		},
		{
			name:        "OneDrive create",
			method:      http.MethodPost,
			path:        "/v1.0/me/drive/root/children",
			body:        `{"name":"OAuth Test","folder":{}}`,
			wantField:   "id",
			wantCreated: http.StatusCreated,
		},
		{
			name:      "Dropbox list",
			method:    http.MethodPost,
			path:      "/2/files/list_folder",
			body:      `{"path":""}`,
			wantField: "entries",
		},
		{
			name:        "Dropbox create",
			method:      http.MethodPost,
			path:        "/2/files/create_folder_v2",
			body:        `{"path":"/OAuth Test","autorename":false}`,
			wantField:   "metadata",
			wantCreated: http.StatusOK,
		},
	}

	for _, testCase := range cases {
		if !strings.HasPrefix(strings.ToLower(testCase.name), strings.ToLower(provider)) {
			continue
		}
		t.Run(testCase.name, func(t *testing.T) {
			var body io.Reader
			if testCase.body != "" {
				body = strings.NewReader(testCase.body)
			}
			request, err := http.NewRequest(
				testCase.method,
				"http://localhost:18081"+testCase.path,
				body,
			)
			if err != nil {
				t.Fatal(err)
			}
			request.Header.Set("Authorization", "Bearer "+accessToken)
			if testCase.body != "" {
				request.Header.Set("Content-Type", "application/json")
			}
			response, err := http.DefaultClient.Do(request)
			if err != nil {
				t.Fatal(err)
			}
			defer response.Body.Close()
			responseBody, err := io.ReadAll(response.Body)
			if err != nil {
				t.Fatal(err)
			}
			wantStatus := http.StatusOK
			if testCase.wantCreated != 0 {
				wantStatus = testCase.wantCreated
			}
			if response.StatusCode != wantStatus {
				t.Fatalf("status=%d want=%d body=%s", response.StatusCode, wantStatus, responseBody)
			}
			var decoded map[string]any
			if err := json.Unmarshal(responseBody, &decoded); err != nil {
				t.Fatal(err)
			}
			if _, ok := decoded[testCase.wantField]; !ok {
				t.Fatalf("response missing %q: %s", testCase.wantField, responseBody)
			}
		})
	}
}

// randomBase64 returns n random bytes, base64 encoded, for sign-up fields.
func randomBase64(t *testing.T, n int) string {
	t.Helper()
	raw := make([]byte, n)
	if _, err := rand.Read(raw); err != nil {
		t.Fatal(err)
	}
	return base64.StdEncoding.EncodeToString(raw)
}

func postTargetJSON(
	t *testing.T,
	endpoint string,
	token string,
	body any,
	wantStatus int,
) map[string]any {
	t.Helper()
	payload, err := json.Marshal(body)
	if err != nil {
		t.Fatal(err)
	}
	request, err := http.NewRequest(http.MethodPost, endpoint, bytes.NewReader(payload))
	if err != nil {
		t.Fatal(err)
	}
	request.Header.Set("Content-Type", "application/json")
	if token != "" {
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	responseBody, err := io.ReadAll(response.Body)
	if err != nil {
		t.Fatal(err)
	}
	if response.StatusCode != wantStatus {
		t.Fatalf("POST %s returned %d, want %d: %s", endpoint, response.StatusCode, wantStatus, responseBody)
	}
	if len(responseBody) == 0 {
		return nil
	}
	var decoded map[string]any
	if err := json.Unmarshal(responseBody, &decoded); err != nil {
		t.Fatalf("decode POST %s response: %v (%s)", endpoint, err, responseBody)
	}
	return decoded
}
