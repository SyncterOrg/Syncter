package main

import (
	"bytes"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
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
	if err := db.AutoMigrate(&User{}, &Device{}, &Share{}, &UserShareKey{}); err != nil {
		t.Fatal(err)
	}
	server := &SyncServer{db: db, jwtSecret: "share-test-secret"}
	mux := http.NewServeMux()
	server.registerShareRoutes(mux)
	return httptest.NewServer(mux), server
}

// shareToken signs an access token for a device session of the user. Every bearer
// token carries a device id, so the test creates the device row it names.
func shareToken(t *testing.T, server *SyncServer, userID string) string {
	t.Helper()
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
		"kind": "public", "snapshot_id": "snap", "file_path": "report.pdf",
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
		"kind": "account", "snapshot_id": "snap", "file_path": "report.pdf",
		"recipient_email": "missing@example.test", "wrapped_key": "x",
	})
	response := shareRequest(t, "POST", server.URL+"/api/v1/shares", owner, payload)
	_ = response.Body.Close()
	if response.StatusCode != http.StatusNotFound {
		t.Fatalf("missing recipient status = %d", response.StatusCode)
	}
	_ = other
}
