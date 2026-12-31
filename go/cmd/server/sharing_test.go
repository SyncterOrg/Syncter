package main

import (
	"bytes"
	"encoding/json"
	"fmt"
	"io"
	"maps"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"

	"github.com/golang-jwt/jwt/v4"
	"github.com/google/uuid"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
)

func shareTestServer(t *testing.T) (*httptest.Server, *SyncServer) {
	t.Helper()
	t.Setenv("SHARE_STORAGE_DIR", t.TempDir())
	db, err := gorm.Open(sqlite.Open("file:shares-"+t.Name()+"?mode=memory&cache=shared"), &gorm.Config{})
	if err != nil {
		t.Fatal(err)
	}
	if err := createTables(db); err != nil {
		t.Fatal(err)
	}
	server := &SyncServer{db: db, jwtSecret: "share-test-secret"}
	mux := http.NewServeMux()
	server.registerShareRoutes(mux)
	return httptest.NewServer(mux), server
}

// shareToken signs an access token for a new device of the user, whose address is
// confirmed. Every bearer token carries a device id, so the test creates the rows.
func shareToken(t *testing.T, server *SyncServer, userID string) string {
	t.Helper()
	agreed := time.Now()
	user := User{ID: userID, Email: userID + "@example.test", EmailVerified: true, ShareTermsAt: &agreed}
	if err := server.db.FirstOrCreate(&user, "id = ?", userID).Error; err != nil {
		t.Fatal(err)
	}
	device := Device{ID: uuid.NewString(), UserID: userID, Platform: "macos", RefreshTokenHash: "test-hash"}
	if err := server.db.Create(&device).Error; err != nil {
		t.Fatal(err)
	}
	token := jwt.NewWithClaims(jwt.SigningMethodHS256, Claims{
		UserID:   userID,
		Email:    userID + "@example.test",
		DeviceID: device.ID,
		RegisteredClaims: jwt.RegisteredClaims{
			ExpiresAt: jwt.NewNumericDate(time.Now().Add(time.Hour)),
		},
	})
	signed, err := token.SignedString([]byte(server.jwtSecret))
	if err != nil {
		t.Fatal(err)
	}
	return signed
}

func shareRequest(t *testing.T, method, url, token string, body []byte) *http.Response {
	t.Helper()
	request, err := http.NewRequest(method, url, bytes.NewReader(body))
	if err != nil {
		t.Fatal(err)
	}
	if token != "" {
		request.Header.Set("Authorization", "Bearer "+token)
	}
	response, err := http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	return response
}

func TestPublicShareCreateUploadDownload(t *testing.T) {
	server, syncServer := shareTestServer(t)
	defer server.Close()
	token := shareToken(t, syncServer, "owner")
	payload, _ := json.Marshal(map[string]any{
		"kind": "public", "file_path": "report.pdf",
	})
	response := shareRequest(t, "POST", server.URL+"/api/v1/shares", token, payload)
	var created map[string]any
	_ = json.NewDecoder(response.Body).Decode(&created)
	_ = response.Body.Close()
	if response.StatusCode != http.StatusCreated {
		t.Fatalf("create status = %d", response.StatusCode)
	}
	id := created["id"].(string)
	response = shareRequest(t, "PUT", server.URL+"/api/v1/shares/"+id+"/content", token, []byte("ciphertext"))
	_ = response.Body.Close()
	if response.StatusCode != http.StatusOK {
		t.Fatalf("upload status = %d", response.StatusCode)
	}
	response = shareRequest(t, "GET", server.URL+"/api/v1/shares/"+id+"/download", "", nil)
	body, _ := io.ReadAll(response.Body)
	_ = response.Body.Close()
	if response.StatusCode != http.StatusOK || string(body) != "ciphertext" {
		t.Fatalf("download status=%d body=%q", response.StatusCode, body)
	}
}

func TestAccountShareRequiresRecipient(t *testing.T) {
	server, syncServer := shareTestServer(t)
	defer server.Close()
	owner := shareToken(t, syncServer, "owner")
	other := shareToken(t, syncServer, "other")
	payload, _ := json.Marshal(map[string]any{
		"kind": "account", "file_path": "report.pdf",
		"recipient_email": "missing@example.test", "wrapped_key": "x",
	})
	response := shareRequest(t, "POST", server.URL+"/api/v1/shares", owner, payload)
	_ = response.Body.Close()
	if response.StatusCode != http.StatusNotFound {
		t.Fatalf("missing recipient status = %d", response.StatusCode)
	}
	_ = other
}

func newShareAPITestServer(t *testing.T) *accountTestServer {
	t.Helper()
	t.Setenv("SHARE_STORAGE_DIR", t.TempDir())
	s := newAccountTestServer(t)
	s.registerShareRoutes(s.mux)
	return s
}

func (s *accountTestServer) publishShareKeyForTest(t *testing.T, token, key string) {
	t.Helper()
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/shares/key", map[string]any{"public_key": key}, token), http.StatusOK)
}

func (s *accountTestServer) createShareForTest(t *testing.T, token string, body map[string]any) string {
	t.Helper()
	s.agreeToShareTermsForTest(t, token)
	recorder := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares", body, token)
	accountTestExpectStatus(t, recorder, http.StatusCreated)
	return accountTestMap(t, recorder)["id"].(string)
}

func (s *accountTestServer) agreeToShareTermsForTest(t *testing.T, token string) {
	t.Helper()
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/shares/terms", nil, token), http.StatusOK)
}

func (s *accountTestServer) uploadShareForTest(t *testing.T, token, id string, body io.Reader) *httptest.ResponseRecorder {
	t.Helper()
	request := httptest.NewRequest(http.MethodPut, "/api/v1/shares/"+id+"/content", body)
	request.Header.Set("Authorization", "Bearer "+token)
	recorder := httptest.NewRecorder()
	s.mux.ServeHTTP(recorder, request)
	return recorder
}

func (s *accountTestServer) sharesForTest(t *testing.T, token string) []map[string]any {
	t.Helper()
	recorder := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares", nil, token)
	accountTestExpectStatus(t, recorder, http.StatusOK)
	return mapList(t, accountTestMap(t, recorder), "shares")
}

// Anybody can sign up with somebody else's address. Until it is confirmed the account
// publishes no key, receives no share and reads none.
func TestSharesGoOnlyToConfirmedAddresses(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "share-owner@example.com")
	s.forgetSignUpLimit()
	early := sessionString(t, s.signUpForTest(t, "friend@example.com", newSessionTestDevice(t, "Early"), sessionTestSignInKey(t)), "accessToken")

	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPut, "/api/v1/shares/key", map[string]any{"public_key": "EARLY"}, early), http.StatusForbidden)
	// A key that is stored for it is not handed out either.
	friend, err := s.accountFindUserByEmail("friend@example.com")
	if err != nil {
		t.Fatal(err)
	}
	if err := s.db.Create(&DeviceShareKey{DeviceID: "early", UserID: friend.ID, PublicKey: "EARLY"}).Error; err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares/key?email=friend@example.com", nil, owner.token), http.StatusNotFound)
	s.agreeToShareTermsForTest(t, owner.token)
	refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares", map[string]any{
		"kind": "account", "file_path": "tax.pdf", "recipient_email": "friend@example.com", "wrapped_key": "sealed"}, owner.token)
	accountTestExpectStatus(t, refused, http.StatusNotFound)
	if accountTestMap(t, refused)["code"] != "recipient_not_found" {
		t.Fatalf("share to an unconfirmed address: %s", refused.Body.String())
	}

	// A share made earlier to such an account stays closed to it.
	now := time.Now()
	if err := s.db.Create(&Share{ID: "earlier", OwnerID: owner.userID, Kind: "account", RecipientID: friend.ID, ObjectName: "earlier.bin", Size: 1, UploadedAt: &now}).Error; err != nil {
		t.Fatal(err)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares", nil, early), http.StatusForbidden)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares/earlier/download", nil, early), http.StatusForbidden)
}

func TestShareKeysAreKeptForEachDevice(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "keys-owner@example.com")
	friend := s.workspaceTestUser(t, "keys-friend@example.com")
	laptop := s.loginForTest(t, friend.email, newSessionTestDevice(t, "Laptop"), friend.key)
	laptopToken := sessionString(t, laptop, "accessToken")
	lookUp := func() map[string]any {
		t.Helper()
		recorder := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares/key?email="+friend.email, nil, owner.token)
		accountTestExpectStatus(t, recorder, http.StatusOK)
		return accountTestMap(t, recorder)
	}

	s.publishShareKeyForTest(t, friend.token, "PHONE")
	s.publishShareKeyForTest(t, laptopToken, "LAPTOP")
	s.publishShareKeyForTest(t, friend.token, "PHONE") // the app publishes at every start
	if got := lookUp(); stringsJoinAny(got["public_keys"]) != "PHONE,LAPTOP" {
		t.Fatalf("keys = %v, want both devices, the newest first", got)
	}

	// A device that is signed out no longer gets new shares.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost,
		"/api/v1/accounts/devices/"+sessionDeviceID(t, laptop)+"/sign-out", nil, friend.token), http.StatusOK)
	if got := stringsJoinAny(lookUp()["public_keys"]); got != "PHONE" {
		t.Fatalf("keys after the laptop signed out = %s", got)
	}
}

func TestWrappedShareKeyComesBackUnchanged(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "wrap-owner@example.com")
	friend := s.workspaceTestUser(t, "wrap-friend@example.com")
	wrapped := `{"v":2,"keys":["` + strings.Repeat("a", 2500) + `"]}`
	id := s.createShareForTest(t, owner.token, map[string]any{
		"kind": "account", "file_path": "tax.pdf", "recipient_email": friend.email, "wrapped_key": wrapped})
	accountTestExpectStatus(t, s.uploadShareForTest(t, owner.token, id, strings.NewReader("ciphertext")), http.StatusOK)
	shares := s.sharesForTest(t, friend.token)
	if len(shares) != 1 || shares[0]["wrapped_key"] != wrapped {
		t.Fatalf("received shares = %v", shares)
	}
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares/"+id+"/download", nil, friend.token), http.StatusOK)
}

type brokenShareBody struct{}

func (brokenShareBody) Read([]byte) (int, error) { return 0, io.ErrUnexpectedEOF }

func TestUnfinishedUploadIsNotAnActiveShare(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "unfinished-owner@example.com")
	friend := s.workspaceTestUser(t, "unfinished-friend@example.com")
	id := s.createShareForTest(t, owner.token, map[string]any{
		"kind": "account", "file_path": "a.pdf", "recipient_email": friend.email, "wrapped_key": "sealed"})
	upload := s.uploadShareForTest(t, owner.token, id, io.MultiReader(strings.NewReader("half"), brokenShareBody{}))
	if upload.Code < 400 {
		t.Fatalf("a broken upload answers %d", upload.Code)
	}

	if mine := s.sharesForTest(t, owner.token); len(mine) != 1 || mine[0]["ready"] != false {
		t.Fatalf("the owner's list = %v, want one share that is not ready", mine)
	}
	if received := s.sharesForTest(t, friend.token); len(received) != 0 {
		t.Fatalf("the recipient sees %v", received)
	}
	download := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares/"+id+"/download", nil, friend.token)
	accountTestExpectStatus(t, download, http.StatusNotFound)
	if left, _ := filepath.Glob(filepath.Join(shareStorageDir(), "*")); len(left) != 0 {
		t.Fatalf("files left: %v", left)
	}

	// The owner can send it again, and then it is there.
	accountTestExpectStatus(t, s.uploadShareForTest(t, owner.token, id, strings.NewReader("ciphertext")), http.StatusOK)
	if received := s.sharesForTest(t, friend.token); len(received) != 1 || received[0]["ready"] != true {
		t.Fatalf("the recipient sees %v after the upload", received)
	}
}

func TestShareListNamesTheEndOfAShare(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "ended-owner@example.com")
	past := time.Now().Add(-time.Hour).Unix()
	expired := s.createShareForTest(t, owner.token, map[string]any{"kind": "public", "file_path": "expired.pdf", "expires_at": past})
	revoked := s.createShareForTest(t, owner.token, map[string]any{"kind": "public", "file_path": "revoked.pdf"})
	accountTestExpectStatus(t, s.uploadShareForTest(t, owner.token, revoked, strings.NewReader("ciphertext")), http.StatusOK)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/shares/"+revoked, nil, owner.token), http.StatusOK)
	for _, share := range s.sharesForTest(t, owner.token) {
		switch share["id"] {
		case expired:
			if share["expires_at"] == nil {
				t.Errorf("the expired share has no end: %v", share)
			}
		case revoked:
			if share["revoked_at"] == nil {
				t.Errorf("the revoked share does not say so: %v", share)
			}
		}
		accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, "/api/v1/shares/"+share["id"].(string)+"/download", nil, ""), http.StatusGone)
	}
}

func TestShareQuotaCountsUploadsInProgress(t *testing.T) {
	t.Setenv("SHARE_MAX_BYTES", "100")
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "quota-owner@example.com")
	share := func() string {
		return s.createShareForTest(t, owner.token, map[string]any{"kind": "public", "file_path": "a"})
	}

	// While one upload of 60 bytes runs, another of 60 finds no room.
	first := share()
	second := share()
	reader, writer := io.Pipe()
	done := make(chan int, 1)
	go func() {
		request := httptest.NewRequest(http.MethodPut, "/api/v1/shares/"+first+"/content", reader)
		request.ContentLength = 60
		request.Header.Set("Authorization", "Bearer "+owner.token)
		recorder := httptest.NewRecorder()
		s.mux.ServeHTTP(recorder, request)
		done <- recorder.Code
	}()
	if _, err := writer.Write(bytes.Repeat([]byte("a"), 30)); err != nil {
		t.Fatal(err)
	}
	refused := s.uploadShareForTest(t, owner.token, second, strings.NewReader(strings.Repeat("b", 60)))
	accountTestExpectStatus(t, refused, http.StatusRequestEntityTooLarge)
	if accountTestMap(t, refused)["code"] != "quota_exceeded" {
		t.Fatalf("second upload: %s", refused.Body.String())
	}
	if _, err := writer.Write(bytes.Repeat([]byte("a"), 30)); err != nil {
		t.Fatal(err)
	}
	_ = writer.Close()
	if code := <-done; code != http.StatusOK {
		t.Fatalf("first upload = %d", code)
	}

	// Without an announced size the rest of the quota is the limit.
	accountTestExpectStatus(t, s.uploadShareForTest(t, owner.token, second, io.MultiReader(strings.NewReader(strings.Repeat("b", 41)))), http.StatusRequestEntityTooLarge)
	accountTestExpectStatus(t, s.uploadShareForTest(t, owner.token, second, io.MultiReader(strings.NewReader(strings.Repeat("b", 40)))), http.StatusOK)
	if len(s.uploads) != 0 {
		t.Fatalf("space still set aside: %v", s.uploads)
	}
}

func TestCleanUpRemovesEndedShares(t *testing.T) {
	s := newShareAPITestServer(t)
	now := time.Now()
	old, soon, justNow := now.Add(-48*time.Hour), now.Add(time.Hour), now.Add(-time.Hour)
	keep := []Share{
		{ID: "active", UploadedAt: &old, CreatedAt: old},
		{ID: "ends-later", UploadedAt: &old, CreatedAt: old, ExpiresAt: &soon},
		{ID: "just-expired", UploadedAt: &old, CreatedAt: old, ExpiresAt: &justNow},
		{ID: "uploading", CreatedAt: now.Add(-time.Hour)},
	}
	drop := []Share{
		{ID: "expired", UploadedAt: &old, CreatedAt: old, ExpiresAt: &old},
		{ID: "revoked", UploadedAt: &old, CreatedAt: old, RevokedAt: &old},
		{ID: "never-uploaded", CreatedAt: old},
	}
	for _, share := range append(append([]Share{}, keep...), drop...) {
		share.ObjectName = share.ID + ".bin"
		if err := s.db.Create(&share).Error; err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(filepath.Join(shareStorageDir(), share.ObjectName), []byte("abc"), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	stale := filepath.Join(shareStorageDir(), "share-1.upload")
	if err := os.WriteFile(stale, []byte("abc"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(stale, old, old); err != nil {
		t.Fatal(err)
	}

	s.sweepShares(now)

	var left []string
	if err := s.db.Model(&Share{}).Order("id").Pluck("id", &left).Error; err != nil {
		t.Fatal(err)
	}
	if strings.Join(left, ",") != "active,ends-later,just-expired,uploading" {
		t.Fatalf("shares left = %v", left)
	}
	if files, _ := filepath.Glob(filepath.Join(shareStorageDir(), "*")); len(files) != len(keep) {
		t.Fatalf("files left = %v", files)
	}
}

// The recipient's list carries the text of every share, so its size has a limit.
func TestShareTextIsLimited(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "text-owner@example.com")
	friend := s.workspaceTestUser(t, "text-friend@example.com")
	fits := map[string]any{
		"kind": "account", "recipient_email": friend.email,
		"file_path": strings.Repeat("n", maxShareNameBytes), "wrapped_key": strings.Repeat("k", maxShareKeyBytes)}
	s.createShareForTest(t, owner.token, fits)
	for field, limit := range map[string]int{"file_path": maxShareNameBytes, "recipient_email": maxShareEmailBytes, "wrapped_key": maxShareKeyBytes} {
		body := maps.Clone(fits)
		body["kind"] = "public"
		body[field] = strings.Repeat("x", limit+1)
		refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares", body, owner.token)
		accountTestExpectStatus(t, refused, http.StatusBadRequest)
		if code := accountTestMap(t, refused)["code"]; code != "invalid_body" {
			t.Fatalf("%s: code = %v", field, code)
		}
	}
}

// A person cannot remove what they receive, so one account can only have so many
// active shares with them.
func TestActiveSharesWithOnePersonHaveALimit(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "limit-owner@example.com")
	friend := s.workspaceTestUser(t, "limit-friend@example.com")
	other := s.workspaceTestUser(t, "limit-other@example.com")
	past, later := time.Now().Add(-time.Minute), time.Now().Add(time.Hour)
	rows := []Share{
		{ID: "ended", ExpiresAt: &past},
		{ID: "off", RevokedAt: &past},
		{ID: "timed", ExpiresAt: &later},
	}
	for i := 1; i < shareRecipientLimit; i++ {
		rows = append(rows, Share{ID: fmt.Sprintf("open-%d", i)})
	}
	for i := range rows {
		rows[i].OwnerID, rows[i].RecipientID, rows[i].Kind = owner.userID, friend.userID, "account"
	}
	if err := s.db.CreateInBatches(rows, 50).Error; err != nil {
		t.Fatal(err)
	}
	body := func(email string) map[string]any {
		return map[string]any{"kind": "account", "file_path": "a.pdf", "recipient_email": email, "wrapped_key": "sealed"}
	}

	s.agreeToShareTermsForTest(t, owner.token)
	refused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/shares", body(friend.email), owner.token)
	accountTestExpectStatus(t, refused, http.StatusConflict)
	if accountTestMap(t, refused)["code"] != "share_limit" {
		t.Fatalf("share above the limit: %s", refused.Body.String())
	}
	s.createShareForTest(t, owner.token, body(other.email))
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodDelete, "/api/v1/shares/open-1", nil, owner.token), http.StatusOK)
	s.createShareForTest(t, owner.token, body(friend.email))
}

func TestAccountShareDownloadTellsNoSessionFromNoRight(t *testing.T) {
	s := newShareAPITestServer(t)
	owner := s.workspaceTestUser(t, "download-owner@example.com")
	friend := s.workspaceTestUser(t, "download-friend@example.com")
	stranger := s.workspaceTestUser(t, "download-stranger@example.com")
	id := s.createShareForTest(t, owner.token, map[string]any{
		"kind": "account", "file_path": "a.pdf", "recipient_email": friend.email, "wrapped_key": "sealed"})
	path := "/api/v1/shares/" + id + "/download"
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, path, nil, "expired"), http.StatusUnauthorized)
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodGet, path, nil, stranger.token), http.StatusForbidden)
}
