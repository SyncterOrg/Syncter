package main

import (
	"bytes"
	"crypto/aes"
	"crypto/cipher"
	"crypto/ecdh"
	"crypto/hkdf"
	"crypto/rand"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/recoverykms"
	"github.com/google/uuid"
	"gorm.io/driver/sqlite"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"
)

// ============================================================================
// TEST HARNESS
// ============================================================================

type recoveryTestEnv struct {
	server *SyncServer
	mux    *http.ServeMux
	kms    *recoverykms.KMS
}

func newRecoveryTestEnv(t *testing.T) *recoveryTestEnv {
	t.Helper()
	t.Setenv("APP_ENV", "test")

	dsn := "file:recovery-test-" + uuid.NewString() + "?mode=memory&cache=shared"
	db, err := gorm.Open(sqlite.Open(dsn), &gorm.Config{
		Logger: logger.Default.LogMode(logger.Silent),
	})
	if err != nil {
		t.Fatalf("open in-memory sqlite: %v", err)
	}
	sqlDB, err := db.DB()
	if err != nil {
		t.Fatalf("sqlite handle: %v", err)
	}
	sqlDB.SetMaxOpenConns(1)
	t.Cleanup(func() { _ = sqlDB.Close() })

	if err := db.AutoMigrate(&User{}); err != nil {
		t.Fatalf("migrate user table: %v", err)
	}

	server := &SyncServer{
		db:        db,
		jwtSecret: "recovery-test-jwt-secret",
	}
	if err := server.autoMigrateRecovery(); err != nil {
		t.Fatalf("autoMigrateRecovery: %v", err)
	}

	kms, err := recoverykms.NewGenerated()
	if err != nil {
		t.Fatalf("generate KMS: %v", err)
	}
	restoreKMS := installRecoveryKMSForTest(kms)
	t.Cleanup(restoreKMS)
	resetRecoveryRateLimiterForTest(server)

	resetRecoveryDevCaptureForTest()
	t.Cleanup(resetRecoveryDevCaptureForTest)

	mux := http.NewServeMux()
	server.registerRecoveryRoutes(mux)

	return &recoveryTestEnv{server: server, mux: mux, kms: kms}
}

func (env *recoveryTestEnv) createUser(t *testing.T, email string) *User {
	t.Helper()
	user := &User{
		ID:       uuid.NewString(),
		Email:    email,
		Password: "not-used-by-recovery-tests",
	}
	if err := env.server.db.Create(user).Error; err != nil {
		t.Fatalf("create user: %v", err)
	}
	return user
}

func (env *recoveryTestEnv) authToken(t *testing.T, user *User) string {
	t.Helper()
	token, err := env.server.generateToken(user)
	if err != nil {
		t.Fatalf("generate auth token: %v", err)
	}
	return token
}

func (env *recoveryTestEnv) do(t *testing.T, method, path, bearer string, body any) *httptest.ResponseRecorder {
	t.Helper()
	var reader io.Reader
	if body != nil {
		encoded, err := json.Marshal(body)
		if err != nil {
			t.Fatalf("marshal request body: %v", err)
		}
		reader = bytes.NewReader(encoded)
	}
	request := httptest.NewRequest(method, path, reader)
	request.Header.Set("Content-Type", "application/json")
	if bearer != "" {
		request.Header.Set("Authorization", "Bearer "+bearer)
	}
	recorder := httptest.NewRecorder()
	env.mux.ServeHTTP(recorder, request)
	return recorder
}

func assertRecoveryStatus(t *testing.T, recorder *httptest.ResponseRecorder, want int) {
	t.Helper()
	if recorder.Code != want {
		t.Fatalf("status = %d, want %d; body: %s", recorder.Code, want, recorder.Body.String())
	}
}

func decodeRecoveryBody[T any](t *testing.T, recorder *httptest.ResponseRecorder) T {
	t.Helper()
	var value T
	if err := json.Unmarshal(recorder.Body.Bytes(), &value); err != nil {
		t.Fatalf("decode response %q: %v", recorder.Body.String(), err)
	}
	return value
}

func recoveryTestDeriveKey(t *testing.T, sharedSecret []byte, info string) []byte {
	t.Helper()
	key, err := hkdf.Key(sha256.New, sharedSecret, nil, info, 32)
	if err != nil {
		t.Fatalf("derive key: %v", err)
	}
	return key
}

func recoveryTestSealEscrow(t *testing.T, kms *recoverykms.KMS, vaultKey []byte) string {
	t.Helper()
	publicRaw, err := base64.StdEncoding.DecodeString(kms.PublicKey())
	if err != nil {
		t.Fatalf("decode KMS public key: %v", err)
	}
	publicKey, err := ecdh.X25519().NewPublicKey(publicRaw)
	if err != nil {
		t.Fatalf("parse KMS public key: %v", err)
	}
	ephemeral, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatalf("generate ephemeral key: %v", err)
	}
	sharedSecret, err := ephemeral.ECDH(publicKey)
	if err != nil {
		t.Fatalf("escrow ECDH: %v", err)
	}
	key := recoveryTestDeriveKey(t, sharedSecret, recoverykms.EscrowInfo)
	block, err := aes.NewCipher(key)
	if err != nil {
		t.Fatalf("escrow cipher: %v", err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatalf("escrow GCM: %v", err)
	}
	nonce := make([]byte, gcm.NonceSize())
	if _, err := rand.Read(nonce); err != nil {
		t.Fatalf("escrow nonce: %v", err)
	}
	envelope := recoverykms.Envelope{
		EphemeralPublicKey: base64.StdEncoding.EncodeToString(ephemeral.PublicKey().Bytes()),
		Nonce:              base64.StdEncoding.EncodeToString(nonce),
		Ciphertext:         base64.StdEncoding.EncodeToString(gcm.Seal(nil, nonce, vaultKey, nil)),
	}
	encoded, err := json.Marshal(envelope)
	if err != nil {
		t.Fatalf("marshal escrow envelope: %v", err)
	}
	return string(encoded)
}

func recoveryTestOpenReturn(t *testing.T, envelope string, clientPrivate *ecdh.PrivateKey) []byte {
	t.Helper()
	var parsed recoverykms.Envelope
	if err := json.Unmarshal([]byte(envelope), &parsed); err != nil {
		t.Fatalf("decode return envelope: %v", err)
	}
	ephemeralRaw, err := base64.StdEncoding.DecodeString(parsed.EphemeralPublicKey)
	if err != nil {
		t.Fatalf("decode return ephemeral key: %v", err)
	}
	ephemeralPublic, err := ecdh.X25519().NewPublicKey(ephemeralRaw)
	if err != nil {
		t.Fatalf("parse return ephemeral key: %v", err)
	}
	sharedSecret, err := clientPrivate.ECDH(ephemeralPublic)
	if err != nil {
		t.Fatalf("return ECDH: %v", err)
	}
	key := recoveryTestDeriveKey(t, sharedSecret, recoverykms.ReturnInfo)
	nonce, err := base64.StdEncoding.DecodeString(parsed.Nonce)
	if err != nil {
		t.Fatalf("decode return nonce: %v", err)
	}
	ciphertext, err := base64.StdEncoding.DecodeString(parsed.Ciphertext)
	if err != nil {
		t.Fatalf("decode return ciphertext: %v", err)
	}
	block, err := aes.NewCipher(key)
	if err != nil {
		t.Fatalf("return cipher: %v", err)
	}
	gcm, err := cipher.NewGCM(block)
	if err != nil {
		t.Fatalf("return GCM: %v", err)
	}
	plaintext, err := gcm.Open(nil, nonce, ciphertext, nil)
	if err != nil {
		t.Fatalf("open return envelope: %v", err)
	}
	return plaintext
}

func (env *recoveryTestEnv) enroll(t *testing.T, user *User, vaultKey []byte, delayHours int) *httptest.ResponseRecorder {
	t.Helper()
	escrow := recoveryTestSealEscrow(t, env.kms, vaultKey)
	return env.do(t, http.MethodPost, "/api/v1/recovery/enroll", env.authToken(t, user), map[string]any{
		"escrowBlob": escrow,
		"delayHours": delayHours,
	})
}

type recoveryIssued struct {
	requestID string
	token     string
	otp       string
	body      recoveryRequestIssuedResponse
}

func (env *recoveryTestEnv) startRequest(t *testing.T, email string) recoveryIssued {
	t.Helper()
	resetRecoveryDevCaptureForTest()
	recorder := env.do(t, http.MethodPost, "/api/v1/recovery/request", "", map[string]string{"email": email})
	assertRecoveryStatus(t, recorder, http.StatusAccepted)
	body := decodeRecoveryBody[recoveryRequestIssuedResponse](t, recorder)
	if body.RequestID == "" || body.RequestToken == "" {
		t.Fatalf("issued request is missing identifiers: %+v", body)
	}

	for _, captured := range recoveryDevCaptureSnapshotForTest() {
		if captured.RequestID == body.RequestID {
			return recoveryIssued{
				requestID: body.RequestID,
				token:     body.RequestToken,
				otp:       captured.OTP,
				body:      body,
			}
		}
	}
	t.Fatalf("no dev email captured for request %s", body.RequestID)
	return recoveryIssued{}
}

func (env *recoveryTestEnv) verify(t *testing.T, requestID, token, otp, deviceID string) *httptest.ResponseRecorder {
	t.Helper()
	return env.do(t, http.MethodPost, "/api/v1/recovery/verify-otp", "", map[string]string{
		"requestId":    requestID,
		"requestToken": token,
		"otp":          otp,
		"deviceId":     deviceID,
	})
}

func (env *recoveryTestEnv) complete(t *testing.T, requestID, token string, clientPublic *ecdh.PublicKey) *httptest.ResponseRecorder {
	t.Helper()
	return env.do(t, http.MethodPost, "/api/v1/recovery/complete", "", map[string]string{
		"requestId":                requestID,
		"requestToken":             token,
		"clientEphemeralPublicKey": base64.StdEncoding.EncodeToString(clientPublic.Bytes()),
	})
}

func (env *recoveryTestEnv) loadRequest(t *testing.T, requestID string) RecoveryRequest {
	t.Helper()
	var request RecoveryRequest
	if err := env.server.db.Where("id = ?", requestID).First(&request).Error; err != nil {
		t.Fatalf("load request %s: %v", requestID, err)
	}
	return request
}

func (env *recoveryTestEnv) makeRequestCompletable(t *testing.T, requestID string) {
	t.Helper()
	if err := env.server.db.Model(&RecoveryRequest{}).
		Where("id = ?", requestID).
		Update("execute_after", time.Now().Add(-time.Minute)).Error; err != nil {
		t.Fatalf("move execute_after into the past: %v", err)
	}
}

func (env *recoveryTestEnv) auditEvents(t *testing.T, requestID string) []string {
	t.Helper()
	var audits []RecoveryAudit
	if err := env.server.db.Where("request_id = ?", requestID).Order("created_at ASC").Find(&audits).Error; err != nil {
		t.Fatalf("load audit events: %v", err)
	}
	events := make([]string, 0, len(audits))
	for _, audit := range audits {
		events = append(events, audit.Event)
	}
	return events
}

func containsRecoveryString(values []string, want string) bool {
	for _, value := range values {
		if value == want {
			return true
		}
	}
	return false
}

// ============================================================================
// ENROLLMENT
// ============================================================================

func TestRecoveryEnrollmentStatusAndDelete(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "enroll@example.com")
	auth := env.authToken(t, user)

	statusRecorder := env.do(t, http.MethodGet, "/api/v1/recovery/status", auth, nil)
	assertRecoveryStatus(t, statusRecorder, http.StatusOK)
	initial := decodeRecoveryBody[recoveryStatusResponse](t, statusRecorder)
	if initial.Enrolled {
		t.Fatal("new account is enrolled")
	}
	if initial.DelayHours != RecoveryDefaultDelayHours {
		t.Fatalf("initial delay = %d, want %d", initial.DelayHours, RecoveryDefaultDelayHours)
	}

	vaultKey := []byte("enrollment-vault-key-32-bytes!!!")
	assertRecoveryStatus(t, env.enroll(t, user, vaultKey, 1), http.StatusOK)

	var enrollment RecoveryEnrollment
	if err := env.server.db.Where("user_id = ?", user.ID).First(&enrollment).Error; err != nil {
		t.Fatalf("load enrollment: %v", err)
	}
	if enrollment.DelayHours != RecoveryMinDelayHours {
		t.Fatalf("delay = %d, want clamped %d", enrollment.DelayHours, RecoveryMinDelayHours)
	}
	if !enrollment.Enabled || enrollment.EscrowBlob == "" {
		t.Fatalf("enrollment was not stored enabled: %+v", enrollment)
	}
	if enrollment.PolicyVersion != RecoveryPolicyVersion {
		t.Fatalf("policy version = %q", enrollment.PolicyVersion)
	}

	statusRecorder = env.do(t, http.MethodGet, "/api/v1/recovery/status", auth, nil)
	assertRecoveryStatus(t, statusRecorder, http.StatusOK)
	status := decodeRecoveryBody[recoveryStatusResponse](t, statusRecorder)
	if !status.Enrolled || status.DelayHours != RecoveryMinDelayHours {
		t.Fatalf("unexpected enrolled status: %+v", status)
	}
	if status.ActiveRequest != nil {
		t.Fatalf("unexpected active request: %+v", status.ActiveRequest)
	}

	// Upsert clamps above the maximum and keeps a single enrollment row.
	assertRecoveryStatus(t, env.enroll(t, user, vaultKey, 200), http.StatusOK)
	var count int64
	env.server.db.Model(&RecoveryEnrollment{}).Where("user_id = ?", user.ID).Count(&count)
	if count != 1 {
		t.Fatalf("enrollment rows = %d, want 1", count)
	}
	if err := env.server.db.Where("user_id = ?", user.ID).First(&enrollment).Error; err != nil {
		t.Fatal(err)
	}
	if enrollment.DelayHours != RecoveryMaxDelayHours {
		t.Fatalf("delay = %d, want clamped %d", enrollment.DelayHours, RecoveryMaxDelayHours)
	}

	// Missing delay means the default, not zero or the minimum.
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/enroll", auth, map[string]any{
		"escrowBlob": recoveryTestSealEscrow(t, env.kms, vaultKey),
	}), http.StatusOK)
	env.server.db.Where("user_id = ?", user.ID).First(&enrollment)
	if enrollment.DelayHours != RecoveryDefaultDelayHours {
		t.Fatalf("omitted delay = %d, want %d", enrollment.DelayHours, RecoveryDefaultDelayHours)
	}

	// Empty and oversized blobs are rejected.
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/enroll", auth, map[string]any{
		"escrowBlob": " ",
	}), http.StatusBadRequest)
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/enroll", auth, map[string]any{
		"escrowBlob": strings.Repeat("x", RecoveryMaxEscrowBlobBytes+1),
	}), http.StatusRequestEntityTooLarge)

	assertRecoveryStatus(t, env.do(t, http.MethodDelete, "/api/v1/recovery/enrollment", auth, nil), http.StatusNoContent)
	env.server.db.Model(&RecoveryEnrollment{}).Where("user_id = ?", user.ID).Count(&count)
	if count != 0 {
		t.Fatalf("enrollment rows after delete = %d, want 0", count)
	}
	assertRecoveryStatus(t, env.do(t, http.MethodDelete, "/api/v1/recovery/enrollment", auth, nil), http.StatusNoContent)

	statusRecorder = env.do(t, http.MethodGet, "/api/v1/recovery/status", auth, nil)
	assertRecoveryStatus(t, statusRecorder, http.StatusOK)
	status = decodeRecoveryBody[recoveryStatusResponse](t, statusRecorder)
	if status.Enrolled {
		t.Fatal("account is still enrolled after delete")
	}

	var audits []RecoveryAudit
	env.server.db.Where("user_id = ?", user.ID).Find(&audits)
	events := make([]string, 0, len(audits))
	for _, audit := range audits {
		events = append(events, audit.Event)
	}
	for _, want := range []string{"enrollment_created", "enrollment_updated", "enrollment_deleted"} {
		if !containsRecoveryString(events, want) {
			t.Fatalf("missing audit event %q in %v", want, events)
		}
	}
}

func TestRecoveryEnrollmentRequiresAuth(t *testing.T) {
	env := newRecoveryTestEnv(t)
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/enroll", "", map[string]any{
		"escrowBlob": "blob",
	}), http.StatusUnauthorized)
	assertRecoveryStatus(t, env.do(t, http.MethodGet, "/api/v1/recovery/status", "", nil), http.StatusUnauthorized)
	assertRecoveryStatus(t, env.do(t, http.MethodDelete, "/api/v1/recovery/enrollment", "", nil), http.StatusUnauthorized)
}

func TestRecoveryPublicKeyRoute(t *testing.T) {
	env := newRecoveryTestEnv(t)
	recorder := env.do(t, http.MethodGet, "/api/v1/recovery/kms/public-key", "", nil)
	assertRecoveryStatus(t, recorder, http.StatusOK)
	body := decodeRecoveryBody[map[string]string](t, recorder)
	if body["publicKey"] != env.kms.PublicKey() {
		t.Fatalf("publicKey = %q, want %q", body["publicKey"], env.kms.PublicKey())
	}
}

// ============================================================================
// FULL FLOW
// ============================================================================

func TestRecoveryRequestVerifyDelayAndComplete(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "recover@example.com")
	vaultKey := []byte("vault-key-for-complete-flow-123")
	assertRecoveryStatus(t, env.enroll(t, user, vaultKey, 24), http.StatusOK)

	issued := env.startRequest(t, "recover@example.com")
	if issued.body.RequestToken == "" || issued.body.Status != RecoveryStatusRequested {
		t.Fatalf("unexpected issued response: %+v", issued.body)
	}

	statusRecorder := env.do(t, http.MethodGet, "/api/v1/recovery/status", env.authToken(t, user), nil)
	assertRecoveryStatus(t, statusRecorder, http.StatusOK)
	activeStatus := decodeRecoveryBody[recoveryStatusResponse](t, statusRecorder)
	if activeStatus.ActiveRequest == nil || activeStatus.ActiveRequest.RequestID != issued.requestID {
		t.Fatalf("status did not show active request: %+v", activeStatus.ActiveRequest)
	}

	request := env.loadRequest(t, issued.requestID)
	if request.Status != RecoveryStatusRequested {
		t.Fatalf("request status = %q, want requested", request.Status)
	}
	if request.OTPHash == "" || request.OTPSalt == "" {
		t.Fatal("OTP hash/salt not stored")
	}
	if request.Email != "recover@example.com" {
		t.Fatalf("request email = %q", request.Email)
	}
	if request.OTPHash == issued.otp {
		t.Fatal("OTP stored in plaintext")
	}
	if request.RequestTokenHash == "" || request.RequestTokenHash == issued.token {
		t.Fatal("request token not hashed at rest")
	}
	if expected := request.RequestedAt.Add(24 * time.Hour); !request.ExecuteAfter.Equal(expected) {
		t.Fatalf("executeAfter = %s, want %s", request.ExecuteAfter, expected)
	}

	// Status requires the request token.
	statusPath := "/api/v1/recovery/request/" + issued.requestID + "/status"
	assertRecoveryStatus(t, env.do(t, http.MethodGet, statusPath, "", nil), http.StatusUnauthorized)
	assertRecoveryStatus(t, env.do(t, http.MethodGet, statusPath+"?token=wrong", "", nil), http.StatusNotFound)

	// A bad request token is indistinguishable from a missing request.
	assertRecoveryStatus(t, env.verify(t, issued.requestID, "wrong-token", "00000000", "device-a"), http.StatusNotFound)

	// Wrong OTP is rejected and counted.
	wrongOTP := "00000000"
	if wrongOTP == issued.otp {
		wrongOTP = "11111111"
	}
	verifyRecorder := env.verify(t, issued.requestID, issued.token, wrongOTP, "device-a")
	assertRecoveryStatus(t, verifyRecorder, http.StatusUnauthorized)
	request = env.loadRequest(t, issued.requestID)
	if request.Attempts != 1 {
		t.Fatalf("attempts = %d, want 1", request.Attempts)
	}

	// Correct OTP moves the request to waiting and clears the OTP verifier.
	verifyRecorder = env.verify(t, issued.requestID, issued.token, issued.otp, "device-a")
	assertRecoveryStatus(t, verifyRecorder, http.StatusOK)
	if strings.Contains(verifyRecorder.Body.String(), issued.otp) {
		t.Fatal("verify response echoed the OTP")
	}
	verified := decodeRecoveryBody[recoveryVerifyOTPResponse](t, verifyRecorder)
	if verified.Status != RecoveryStatusWaiting {
		t.Fatalf("verify status = %q, want waiting", verified.Status)
	}
	if verified.ExecuteAfter == "" {
		t.Fatal("verify did not return executeAfter")
	}
	request = env.loadRequest(t, issued.requestID)
	if request.Status != RecoveryStatusWaiting || request.VerifiedAt == nil {
		t.Fatalf("verified request = %+v", request)
	}
	if request.OTPHash != "" || request.OTPSalt != "" {
		t.Fatal("OTP verifier was not cleared after successful verification")
	}
	if request.DeviceID != "device-a" {
		t.Fatalf("device id = %q, want device-a", request.DeviceID)
	}

	// Replaying the OTP must not succeed.
	assertRecoveryStatus(t, env.verify(t, issued.requestID, issued.token, issued.otp, "device-a"), http.StatusConflict)

	// Early completion is rejected and releases nothing.
	clientPrivate, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	early := env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey())
	assertRecoveryStatus(t, early, http.StatusConflict)
	if strings.Contains(early.Body.String(), "escrowEnvelope") {
		t.Fatalf("early completion leaked an envelope: %s", early.Body.String())
	}
	if got := env.loadRequest(t, issued.requestID).Status; got != RecoveryStatusWaiting {
		t.Fatalf("request status after early completion = %q, want waiting", got)
	}

	// Simulate the waiting period elapsing (tests cannot wait 24h).
	env.makeRequestCompletable(t, issued.requestID)
	completeRecorder := env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey())
	assertRecoveryStatus(t, completeRecorder, http.StatusOK)
	completed := decodeRecoveryBody[recoveryCompleteResponse](t, completeRecorder)
	if completed.Status != RecoveryStatusCompleted || completed.EscrowEnvelope == "" {
		t.Fatalf("unexpected completion response: %+v", completed)
	}
	if strings.Contains(completeRecorder.Body.String(), string(vaultKey)) {
		t.Fatal("completion response contains the plaintext vault key")
	}
	returned := recoveryTestOpenReturn(t, completed.EscrowEnvelope, clientPrivate)
	if !bytes.Equal(returned, vaultKey) {
		t.Fatalf("returned vault key = %x, want %x", returned, vaultKey)
	}

	request = env.loadRequest(t, issued.requestID)
	if request.Status != RecoveryStatusCompleted || request.CompletedAt == nil {
		t.Fatalf("completed request = %+v", request)
	}

	// A completed request cannot release the vault key twice.
	secondComplete := env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey())
	assertRecoveryStatus(t, secondComplete, http.StatusConflict)
	if strings.Contains(secondComplete.Body.String(), "escrowEnvelope") {
		t.Fatal("repeat completion returned another envelope")
	}

	// Public status endpoint reflects completion.
	statusRecorder = env.do(t, http.MethodGet, statusPath+"?token="+issued.token, "", nil)
	assertRecoveryStatus(t, statusRecorder, http.StatusOK)
	requestStatus := decodeRecoveryBody[recoveryRequestStatusResponse](t, statusRecorder)
	if requestStatus.Status != RecoveryStatusCompleted || requestStatus.CompletedAt == "" {
		t.Fatalf("unexpected public status: %+v", requestStatus)
	}
	if requestStatus.CanComplete {
		t.Fatal("completed request still reports canComplete")
	}

	events := env.auditEvents(t, issued.requestID)
	for _, want := range []string{"request_created", "otp_failed", "otp_verified", "request_completed"} {
		if !containsRecoveryString(events, want) {
			t.Fatalf("missing audit event %q in %v", want, events)
		}
	}
}

func TestRecoveryDelaySnapshotCannotBeShortened(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "snapshot@example.com")
	vaultKey := []byte("snapshot-vault-key-32-bytes-ok")
	assertRecoveryStatus(t, env.enroll(t, user, vaultKey, 72), http.StatusOK)

	issued := env.startRequest(t, "snapshot@example.com")
	before := env.loadRequest(t, issued.requestID)
	if snapshotDelay := before.ExecuteAfter.Sub(before.RequestedAt); snapshotDelay != 72*time.Hour {
		t.Fatalf("snapshot delay = %s, want 72h", snapshotDelay)
	}

	// Shorten the account policy after the request exists.
	assertRecoveryStatus(t, env.enroll(t, user, vaultKey, 12), http.StatusOK)
	statusRecorder := env.do(t, http.MethodGet, "/api/v1/recovery/status", env.authToken(t, user), nil)
	assertRecoveryStatus(t, statusRecorder, http.StatusOK)
	status := decodeRecoveryBody[recoveryStatusResponse](t, statusRecorder)
	if status.DelayHours != 12 {
		t.Fatalf("status delay = %d, want 12", status.DelayHours)
	}

	after := env.loadRequest(t, issued.requestID)
	if !after.ExecuteAfter.Equal(before.ExecuteAfter) {
		t.Fatalf("pending executeAfter changed from %s to %s", before.ExecuteAfter, after.ExecuteAfter)
	}

	clientPrivate, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	assertRecoveryStatus(t, env.verify(t, issued.requestID, issued.token, issued.otp, "device-b"), http.StatusOK)
	assertRecoveryStatus(t, env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey()), http.StatusConflict)

	// The snapshot, not the new policy, still governs the eventual release.
	env.makeRequestCompletable(t, issued.requestID)
	completeRecorder := env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey())
	assertRecoveryStatus(t, completeRecorder, http.StatusOK)
	completed := decodeRecoveryBody[recoveryCompleteResponse](t, completeRecorder)
	if !bytes.Equal(recoveryTestOpenReturn(t, completed.EscrowEnvelope, clientPrivate), vaultKey) {
		t.Fatal("snapshot completion returned the wrong vault key")
	}
}

// ============================================================================
// OTP ATTEMPTS / EXPIRY
// ============================================================================

func TestRecoveryOTPAttemptsLockRequest(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "attempts@example.com")
	assertRecoveryStatus(t, env.enroll(t, user, []byte("attempts-vault-key-32-bytes-ok"), 24), http.StatusOK)
	issued := env.startRequest(t, "attempts@example.com")

	wrongOTP := "00000000"
	if wrongOTP == issued.otp {
		wrongOTP = "11111111"
	}
	for attempt := 1; attempt <= RecoveryMaxOTPAttempts; attempt++ {
		recorder := env.verify(t, issued.requestID, issued.token, wrongOTP, "device-c")
		if attempt < RecoveryMaxOTPAttempts {
			assertRecoveryStatus(t, recorder, http.StatusUnauthorized)
			continue
		}
		assertRecoveryStatus(t, recorder, http.StatusGone)
	}

	request := env.loadRequest(t, issued.requestID)
	if request.Attempts != RecoveryMaxOTPAttempts {
		t.Fatalf("attempts = %d, want %d", request.Attempts, RecoveryMaxOTPAttempts)
	}
	if request.Status != RecoveryStatusExpired {
		t.Fatalf("status = %q, want expired", request.Status)
	}
	if request.OTPHash != "" || request.OTPSalt != "" {
		t.Fatal("OTP verifier was not cleared after lock")
	}

	// Even the correct OTP cannot revive a locked request.
	assertRecoveryStatus(t, env.verify(t, issued.requestID, issued.token, issued.otp, "device-c"), http.StatusGone)
	events := env.auditEvents(t, issued.requestID)
	if !containsRecoveryString(events, "otp_locked") {
		t.Fatalf("missing otp_locked audit: %v", events)
	}
}

func TestRecoveryOTPExpiry(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "expiry@example.com")
	assertRecoveryStatus(t, env.enroll(t, user, []byte("expiry-vault-key-32-bytes-ok!!"), 12), http.StatusOK)
	issued := env.startRequest(t, "expiry@example.com")

	if err := env.server.db.Model(&RecoveryRequest{}).
		Where("id = ?", issued.requestID).
		Update("otp_expires_at", time.Now().Add(-time.Minute)).Error; err != nil {
		t.Fatal(err)
	}
	assertRecoveryStatus(t, env.verify(t, issued.requestID, issued.token, issued.otp, "device-d"), http.StatusGone)
	request := env.loadRequest(t, issued.requestID)
	if request.Status != RecoveryStatusExpired {
		t.Fatalf("status = %q, want expired", request.Status)
	}
	if request.OTPHash != "" || request.OTPSalt != "" {
		t.Fatal("expired OTP verifier was not cleared")
	}
	if !containsRecoveryString(env.auditEvents(t, issued.requestID), "otp_expired") {
		t.Fatal("missing otp_expired audit event")
	}
}

// ============================================================================
// CANCEL
// ============================================================================

func TestRecoveryCancelWithTokenAndSession(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "cancel@example.com")
	auth := env.authToken(t, user)
	assertRecoveryStatus(t, env.enroll(t, user, []byte("cancel-vault-key-32-bytes-ok!!!"), 24), http.StatusOK)
	issued := env.startRequest(t, "cancel@example.com")

	cancelBody := func(token string) map[string]string {
		return map[string]string{"requestId": issued.requestID, "requestToken": token}
	}
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/cancel", "", map[string]string{
		"requestId": issued.requestID,
	}), http.StatusUnauthorized)
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/cancel", "", cancelBody("wrong")), http.StatusNotFound)
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/cancel", "", cancelBody(issued.token)), http.StatusNoContent)

	request := env.loadRequest(t, issued.requestID)
	if request.Status != RecoveryStatusCancelled || request.CancelledAt == nil {
		t.Fatalf("cancelled request = %+v", request)
	}
	if request.OTPHash != "" || request.OTPSalt != "" {
		t.Fatal("cancel did not clear OTP verifier")
	}

	statusPath := "/api/v1/recovery/request/" + issued.requestID + "/status?token=" + issued.token
	statusRecorder := env.do(t, http.MethodGet, statusPath, "", nil)
	assertRecoveryStatus(t, statusRecorder, http.StatusOK)
	if body := decodeRecoveryBody[recoveryRequestStatusResponse](t, statusRecorder); body.Status != RecoveryStatusCancelled {
		t.Fatalf("public status = %q, want cancelled", body.Status)
	}

	clientPrivate, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	env.makeRequestCompletable(t, issued.requestID)
	assertRecoveryStatus(t, env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey()), http.StatusGone)

	// A signed-in session can cancel without the request token.
	second := env.startRequest(t, "cancel@example.com")
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/cancel", auth, map[string]string{
		"requestId": second.requestID,
	}), http.StatusNoContent)
	if got := env.loadRequest(t, second.requestID).Status; got != RecoveryStatusCancelled {
		t.Fatalf("session cancellation status = %q", got)
	}

	// A different signed-in account cannot cancel someone else's request.
	third := env.startRequest(t, "cancel@example.com")
	other := env.createUser(t, "other@example.com")
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/cancel", env.authToken(t, other), map[string]string{
		"requestId": third.requestID,
	}), http.StatusNotFound)

	// A completed request cannot be cancelled.
	assertRecoveryStatus(t, env.verify(t, third.requestID, third.token, third.otp, "device-e"), http.StatusOK)
	env.makeRequestCompletable(t, third.requestID)
	assertRecoveryStatus(t, env.complete(t, third.requestID, third.token, clientPrivate.PublicKey()), http.StatusOK)
	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/cancel", "", map[string]string{
		"requestId": third.requestID, "requestToken": third.token,
	}), http.StatusConflict)
}

// ============================================================================
// KMS FAILURE / VALIDATION / ENUMERATION / RATE LIMIT
// ============================================================================

func TestRecoveryKMSUnavailableFailsClosed(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "kms@example.com")
	vaultKey := []byte("kms-vault-key-32-bytes-ok!!!!")
	assertRecoveryStatus(t, env.enroll(t, user, vaultKey, 12), http.StatusOK)
	issued := env.startRequest(t, "kms@example.com")
	assertRecoveryStatus(t, env.verify(t, issued.requestID, issued.token, issued.otp, "device-f"), http.StatusOK)
	env.makeRequestCompletable(t, issued.requestID)

	restore := installRecoveryKMSForTest(nil)
	assertRecoveryStatus(t, env.do(t, http.MethodGet, "/api/v1/recovery/kms/public-key", "", nil), http.StatusServiceUnavailable)

	clientPrivate, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	completeRecorder := env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey())
	assertRecoveryStatus(t, completeRecorder, http.StatusServiceUnavailable)
	if strings.Contains(completeRecorder.Body.String(), "escrowEnvelope") {
		t.Fatal("KMS outage leaked an envelope")
	}
	if got := env.loadRequest(t, issued.requestID).Status; got != RecoveryStatusWaiting {
		t.Fatalf("request status during KMS outage = %q, want waiting", got)
	}
	if !containsRecoveryString(env.auditEvents(t, issued.requestID), "complete_kms_unavailable") {
		t.Fatal("missing KMS-unavailable audit event")
	}

	// Restoring the KMS allows the same request to complete.
	restore()
	completeRecorder = env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey())
	assertRecoveryStatus(t, completeRecorder, http.StatusOK)
	completed := decodeRecoveryBody[recoveryCompleteResponse](t, completeRecorder)
	if !bytes.Equal(recoveryTestOpenReturn(t, completed.EscrowEnvelope, clientPrivate), vaultKey) {
		t.Fatal("vault key mismatch after KMS restore")
	}
}

func TestRecoveryKMSEndpointsFailClosedWithoutConfiguredKey(t *testing.T) {
	env := newRecoveryTestEnv(t)
	resetRecoveryKMSForTest()
	t.Setenv(recoverykms.EnvPrivateKey, "")

	assertRecoveryStatus(t, env.do(t, http.MethodGet, "/api/v1/recovery/kms/public-key", "", nil), http.StatusServiceUnavailable)
	if _, err := env.server.recoveryKMS(); err == nil {
		t.Fatal("recoveryKMS generated a key instead of failing closed")
	}
}

func TestRecoveryCompleteRejectsInvalidClientKey(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "badkey@example.com")
	assertRecoveryStatus(t, env.enroll(t, user, []byte("badkey-vault-key-32-bytes-ok!!"), 12), http.StatusOK)
	issued := env.startRequest(t, "badkey@example.com")
	assertRecoveryStatus(t, env.verify(t, issued.requestID, issued.token, issued.otp, "device-g"), http.StatusOK)
	env.makeRequestCompletable(t, issued.requestID)

	assertRecoveryStatus(t, env.do(t, http.MethodPost, "/api/v1/recovery/complete", "", map[string]string{
		"requestId":                issued.requestID,
		"requestToken":             issued.token,
		"clientEphemeralPublicKey": "not-base64",
	}), http.StatusBadRequest)
	if got := env.loadRequest(t, issued.requestID).Status; got != RecoveryStatusWaiting {
		t.Fatalf("invalid client key changed request status to %q", got)
	}

	// Wrong request token never reaches the KMS.
	clientPrivate, err := ecdh.X25519().GenerateKey(rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	assertRecoveryStatus(t, env.complete(t, issued.requestID, "wrong-token", clientPrivate.PublicKey()), http.StatusNotFound)

	// A valid retry still works.
	assertRecoveryStatus(t, env.complete(t, issued.requestID, issued.token, clientPrivate.PublicKey()), http.StatusOK)
}

func TestRecoveryRequestDoesNotEnumerate(t *testing.T) {
	env := newRecoveryTestEnv(t)
	user := env.createUser(t, "known@example.com")
	assertRecoveryStatus(t, env.enroll(t, user, []byte("enumeration-vault-key-32-bytes"), 48), http.StatusOK)

	known := env.startRequest(t, "known@example.com")

	resetRecoveryDevCaptureForTest()
	unknownRecorder := env.do(t, http.MethodPost, "/api/v1/recovery/request", "", map[string]string{
		"email": "unknown@example.com",
	})
	assertRecoveryStatus(t, unknownRecorder, http.StatusAccepted)
	unknown := decodeRecoveryBody[recoveryRequestIssuedResponse](t, unknownRecorder)
	if unknown.Message != known.body.Message || unknown.RequestID == "" || unknown.RequestToken == "" {
		t.Fatalf("unknown-email response differs: %+v", unknown)
	}
	if got := len(recoveryDevCaptureSnapshotForTest()); got != 0 {
		t.Fatalf("unknown email captured %d emails, want 0", got)
	}

	var requestCount int64
	env.server.db.Model(&RecoveryRequest{}).Count(&requestCount)
	if requestCount != 1 {
		t.Fatalf("request rows = %d, want 1 (no decoy rows)", requestCount)
	}

	// The decoy token does not authorize anything.
	decoyStatus := "/api/v1/recovery/request/" + unknown.RequestID + "/status?token=" + unknown.RequestToken
	assertRecoveryStatus(t, env.do(t, http.MethodGet, decoyStatus, "", nil), http.StatusNotFound)

	// Malformed email gets the same accepted status and generic wording.
	invalidRecorder := env.do(t, http.MethodPost, "/api/v1/recovery/request", "", map[string]string{
		"email": "not-an-email",
	})
	assertRecoveryStatus(t, invalidRecorder, http.StatusAccepted)
	invalid := decodeRecoveryBody[recoveryRequestIssuedResponse](t, invalidRecorder)
	if invalid.Message != recoveryGenericRequestMessage {
		t.Fatalf("invalid-email message = %q", invalid.Message)
	}
}

func TestRecoveryRequestRateLimitPerEmail(t *testing.T) {
	env := newRecoveryTestEnv(t)
	for attempt := 0; attempt < recoveryRequestEmailLimit; attempt++ {
		recorder := env.do(t, http.MethodPost, "/api/v1/recovery/request", "", map[string]string{
			"email": "ratelimit@example.com",
		})
		assertRecoveryStatus(t, recorder, http.StatusAccepted)
	}
	limited := env.do(t, http.MethodPost, "/api/v1/recovery/request", "", map[string]string{
		"email": "ratelimit@example.com",
	})
	assertRecoveryStatus(t, limited, http.StatusTooManyRequests)
}

// ============================================================================
// LOWER-LEVEL SECURITY HELPERS
// ============================================================================

func TestRecoveryOTPHelpersUseSaltAndConstantTimeComparison(t *testing.T) {
	otp, err := newRecoveryOTP()
	if err != nil {
		t.Fatal(err)
	}
	if !isRecoveryOTP(otp) {
		t.Fatalf("generated OTP %q is not 8 numeric digits", otp)
	}

	firstSalt, firstHash, err := hashRecoveryOTP(otp)
	if err != nil {
		t.Fatal(err)
	}
	secondSalt, secondHash, err := hashRecoveryOTP(otp)
	if err != nil {
		t.Fatal(err)
	}
	if firstSalt == secondSalt || firstHash == secondHash {
		t.Fatal("OTP hashes are not independently salted")
	}
	if !verifyRecoveryOTP(firstSalt, firstHash, otp) {
		t.Fatal("correct OTP did not verify")
	}
	if verifyRecoveryOTP(firstSalt, firstHash, "00000000") && otp != "00000000" {
		t.Fatal("wrong OTP verified")
	}
	if verifyRecoveryOTP(secondSalt, firstHash, otp) {
		t.Fatal("hash verified under the wrong salt")
	}
}

func TestRecoveryRequestTokenHashing(t *testing.T) {
	token, err := newRecoveryRequestToken()
	if err != nil {
		t.Fatal(err)
	}
	hash := hashRecoveryRequestToken(token)
	if hash == token {
		t.Fatal("request token stored in plaintext")
	}
	if !recoveryRequestTokenMatches(token, hash) {
		t.Fatal("valid request token did not match")
	}
	if recoveryRequestTokenMatches(token+"x", hash) {
		t.Fatal("modified request token matched")
	}
	if recoveryRequestTokenMatches("", hash) {
		t.Fatal("empty request token matched")
	}
}

func TestRecoveryDelayClamping(t *testing.T) {
	cases := map[int]int{
		0:  RecoveryDefaultDelayHours,
		-1: RecoveryMinDelayHours,
		1:  RecoveryMinDelayHours,
		12: 12,
		24: 24,
		72: 72,
		73: RecoveryMaxDelayHours,
	}
	for input, want := range cases {
		if got := clampRecoveryDelayHours(input); got != want {
			t.Fatalf("clampRecoveryDelayHours(%d) = %d, want %d", input, got, want)
		}
	}
}
