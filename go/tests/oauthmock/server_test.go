package oauthmock

import (
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"net/url"
	"strings"
	"testing"
	"time"
)

func TestAuthorizationCodePKCEAndRefreshRotation(t *testing.T) {
	server := httptest.NewServer(NewServer().Handler())
	t.Cleanup(server.Close)
	client := server.Client()
	client.CheckRedirect = func(_ *http.Request, _ []*http.Request) error {
		return http.ErrUseLastResponse
	}

	verifier := "test-verifier-with-enough-entropy-for-the-flow"
	digest := sha256.Sum256([]byte(verifier))
	challenge := base64.RawURLEncoding.EncodeToString(digest[:])
	decision := url.Values{
		"response_type":         {"code"},
		"decision":              {"approve"},
		"client_id":             {"syncter-test-client"},
		"redirect_uri":          {"http://127.0.0.1:49152/oauth/callback"},
		"state":                 {"csrf-state"},
		"code_challenge":        {challenge},
		"code_challenge_method": {"S256"},
	}
	authorize, err := client.Get(server.URL + "/oauth/authorize?" + decision.Encode())
	if err != nil {
		t.Fatal(err)
	}
	authorize.Body.Close()
	if authorize.StatusCode != http.StatusOK {
		t.Fatalf("consent page returned %d", authorize.StatusCode)
	}
	response, err := client.PostForm(server.URL+"/oauth/decision", decision)
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	location, err := url.Parse(response.Header.Get("Location"))
	if err != nil {
		t.Fatal(err)
	}
	code := location.Query().Get("code")
	if response.StatusCode != http.StatusFound || code == "" || location.Query().Get("state") != "csrf-state" {
		t.Fatalf("unexpected authorization redirect: status=%d location=%s", response.StatusCode, location)
	}

	tokenForm := url.Values{
		"grant_type":    {"authorization_code"},
		"client_id":     {"syncter-test-client"},
		"redirect_uri":  {"http://127.0.0.1:49152/oauth/callback"},
		"code":          {code},
		"code_verifier": {verifier},
	}
	tokens := postFormJSON(t, client, server.URL+"/oauth/token", tokenForm, http.StatusOK)
	refreshToken, _ := tokens["refresh_token"].(string)
	if refreshToken == "" || tokens["access_token"] == "" {
		t.Fatalf("expected access and refresh tokens: %#v", tokens)
	}

	postFormJSON(t, client, server.URL+"/oauth/token", tokenForm, http.StatusBadRequest)

	refreshForm := url.Values{
		"grant_type":    {"refresh_token"},
		"client_id":     {"syncter-test-client"},
		"refresh_token": {refreshToken},
	}
	refreshed := postFormJSON(t, client, server.URL+"/oauth/token", refreshForm, http.StatusOK)
	if refreshed["refresh_token"] == refreshToken {
		t.Fatal("expected refresh-token rotation")
	}
	postFormJSON(t, client, server.URL+"/oauth/token", refreshForm, http.StatusBadRequest)
}

func TestAuthorizationDenialPreservesState(t *testing.T) {
	server := NewServer()
	handler := server.Handler()
	authorize := httptest.NewRequest(
		http.MethodGet,
		"/oauth/authorize?"+url.Values{
			"response_type":         {"code"},
			"client_id":             {"syncter-test-client"},
			"redirect_uri":          {"syncter://oauth/callback"},
			"state":                 {"csrf-state"},
			"code_challenge":        {"test-challenge"},
			"code_challenge_method": {"S256"},
		}.Encode(),
		nil,
	)
	consent := httptest.NewRecorder()
	handler.ServeHTTP(consent, authorize)
	if consent.Code != http.StatusOK {
		t.Fatalf("consent page returned %d", consent.Code)
	}
	form := url.Values{
		"decision":              {"deny"},
		"client_id":             {"syncter-test-client"},
		"redirect_uri":          {"syncter://oauth/callback"},
		"state":                 {"csrf-state"},
		"code_challenge":        {"test-challenge"},
		"code_challenge_method": {"S256"},
	}
	request := httptest.NewRequest(http.MethodPost, "/oauth/decision", strings.NewReader(form.Encode()))
	request.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	recorder := httptest.NewRecorder()
	handler.ServeHTTP(recorder, request)

	location, err := url.Parse(recorder.Header().Get("Location"))
	if err != nil {
		t.Fatal(err)
	}
	if location.Query().Get("error") != "access_denied" || location.Query().Get("state") != "csrf-state" {
		t.Fatalf("unexpected denial redirect: %s", location)
	}
}

func TestDecisionRejectsMissingAuthorizationRequest(t *testing.T) {
	form := url.Values{
		"decision":              {"approve"},
		"client_id":             {"syncter-test-client"},
		"redirect_uri":          {"syncter://oauth/callback"},
		"state":                 {"unknown-state"},
		"code_challenge":        {"test-challenge"},
		"code_challenge_method": {"S256"},
	}
	request := httptest.NewRequest(http.MethodPost, "/oauth/decision", strings.NewReader(form.Encode()))
	request.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	recorder := httptest.NewRecorder()
	NewServer().Handler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusBadRequest {
		t.Fatalf("expected missing authorization request to be rejected, got %d", recorder.Code)
	}
}

func TestDecisionRejectsUnknownChoice(t *testing.T) {
	server := NewServer()
	query := url.Values{
		"response_type":         {"code"},
		"client_id":             {"syncter-test-client"},
		"redirect_uri":          {"syncter://oauth/callback"},
		"state":                 {"choice-state"},
		"code_challenge":        {"test-challenge"},
		"code_challenge_method": {"S256"},
	}
	consent := httptest.NewRecorder()
	server.Handler().ServeHTTP(
		consent,
		httptest.NewRequest(http.MethodGet, "/oauth/authorize?"+query.Encode(), nil),
	)
	if consent.Code != http.StatusOK {
		t.Fatalf("consent page returned %d", consent.Code)
	}
	form := query
	form.Set("decision", "maybe")
	request := httptest.NewRequest(http.MethodPost, "/oauth/decision", strings.NewReader(form.Encode()))
	request.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	recorder := httptest.NewRecorder()
	server.Handler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusBadRequest {
		t.Fatalf("expected unknown decision to be rejected, got %d", recorder.Code)
	}
}

func TestAuthorizeRejectsRequestsWithoutPKCES256(t *testing.T) {
	request := httptest.NewRequest(
		http.MethodGet,
		"/oauth/authorize?response_type=code&client_id=test&redirect_uri=http://127.0.0.1/callback&state=state",
		nil,
	)
	recorder := httptest.NewRecorder()
	NewServer().Handler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusBadRequest {
		t.Fatalf("expected 400, got %d", recorder.Code)
	}
}

func TestProviderAPIsRejectUnissuedAccessTokens(t *testing.T) {
	server := httptest.NewServer(NewServer().Handler())
	t.Cleanup(server.Close)

	request, err := http.NewRequest(http.MethodGet, server.URL+"/v1.0/me/drive", nil)
	if err != nil {
		t.Fatal(err)
	}
	request.Header.Set("Authorization", "Bearer access_not_issued_by_mock")
	response, err := server.Client().Do(request)
	if err != nil {
		t.Fatal(err)
	}
	response.Body.Close()
	if response.StatusCode != http.StatusUnauthorized {
		t.Fatalf("expected unissued token to be rejected, got %d", response.StatusCode)
	}
}

func TestProviderAPIsRejectExpiredAccessTokens(t *testing.T) {
	server := NewServer()
	token := server.issueAccessToken("syncter-test-client")
	server.now = func() time.Time { return time.Now().Add(2 * time.Hour) }

	request := httptest.NewRequest(http.MethodGet, "/v1.0/me/drive", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	recorder := httptest.NewRecorder()
	server.Handler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusUnauthorized {
		t.Fatalf("expected expired token to be rejected, got %d", recorder.Code)
	}
}

func TestProviderAPIsRejectTokensIssuedForAnotherProvider(t *testing.T) {
	server := NewServer()
	token := server.issueAccessToken("syncter-onedrive-test-client")

	request := httptest.NewRequest(http.MethodGet, "/drive/v3/files", nil)
	request.Header.Set("Authorization", "Bearer "+token)
	recorder := httptest.NewRecorder()
	server.Handler().ServeHTTP(recorder, request)
	if recorder.Code != http.StatusUnauthorized {
		t.Fatalf("expected cross-provider token to be rejected, got %d", recorder.Code)
	}
}

func TestProviderFolderEndpointsAcceptOnlyTheirIssuedTokens(t *testing.T) {
	server := NewServer()
	tests := []struct {
		name     string
		clientID string
		requests []struct {
			method string
			path   string
			body   string
		}
	}{
		{
			name:     "Google Drive",
			clientID: "syncter-google-test-client",
			requests: []struct {
				method string
				path   string
				body   string
			}{
				{method: http.MethodGet, path: "/drive/v3/files"},
				{method: http.MethodPost, path: "/drive/v3/files", body: `{"name":"Syncter","mimeType":"application/vnd.google-apps.folder"}`},
			},
		},
		{
			name:     "OneDrive",
			clientID: "syncter-onedrive-test-client",
			requests: []struct {
				method string
				path   string
				body   string
			}{
				{method: http.MethodGet, path: "/v1.0/me/drive/root/children"},
				{method: http.MethodPost, path: "/v1.0/me/drive/root/children", body: `{"name":"Syncter","folder":{}}`},
			},
		},
		{
			name:     "Dropbox",
			clientID: "syncter-dropbox-test-client",
			requests: []struct {
				method string
				path   string
				body   string
			}{
				{method: http.MethodPost, path: "/2/files/list_folder", body: `{"path":""}`},
				{method: http.MethodPost, path: "/2/files/create_folder_v2", body: `{"path":"/Syncter"}`},
			},
		},
	}

	for _, testCase := range tests {
		t.Run(testCase.name, func(t *testing.T) {
			token := server.issueAccessToken(testCase.clientID)
			for _, requestSpec := range testCase.requests {
				var body io.Reader
				if requestSpec.body != "" {
					body = strings.NewReader(requestSpec.body)
				}
				request := httptest.NewRequest(requestSpec.method, requestSpec.path, body)
				request.Header.Set("Authorization", "Bearer "+token)
				if requestSpec.body != "" {
					request.Header.Set("Content-Type", "application/json")
				}
				recorder := httptest.NewRecorder()
				server.Handler().ServeHTTP(recorder, request)
				if recorder.Code != http.StatusOK && recorder.Code != http.StatusCreated {
					t.Fatalf("%s %s returned %d: %s", requestSpec.method, requestSpec.path, recorder.Code, recorder.Body.String())
				}
			}
		})
	}
}

func postFormJSON(
	t *testing.T,
	client *http.Client,
	endpoint string,
	form url.Values,
	wantStatus int,
) map[string]any {
	t.Helper()
	response, err := client.PostForm(endpoint, form)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	body, err := io.ReadAll(response.Body)
	if err != nil {
		t.Fatal(err)
	}
	if response.StatusCode != wantStatus {
		t.Fatalf("status=%d want=%d body=%s", response.StatusCode, wantStatus, body)
	}
	result := make(map[string]any)
	if err := json.Unmarshal(body, &result); err != nil {
		t.Fatal(err)
	}
	return result
}
