package main

import (
	"crypto/ed25519"
	"encoding/base64"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"
)

// deleteAccountSigned asks the server to delete the account with a fresh challenge
// signed by the device.
func (s *accountTestServer) deleteAccountSigned(t *testing.T, token, deviceID string, device sessionTestDevice) *httptest.ResponseRecorder {
	t.Helper()
	challenge := s.challengeForTest(t, deviceID)
	signature := base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(accountDeleteDomain+"\n"+deviceID+"\n"+challenge)))
	return accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/delete", map[string]any{
		"challenge": challenge,
		"signature": signature,
	}, token)
}

// deviceIDForUser returns the id of the account's first device.
func deviceIDForUser(t *testing.T, s *accountTestServer, userID string) string {
	t.Helper()
	var device Device
	if err := s.db.First(&device, "user_id = ?", userID).Error; err != nil {
		t.Fatalf("device of user: %v", err)
	}
	return device.ID
}

// seedAccountRows writes one row into each model that belongs to the account, so
// the deletion test can check every one of them is gone afterwards.
// deleteTestServer is newAccountTestServer with the share tables the
// deletion touches, which the account test schema leaves out.
func deleteTestServer(t *testing.T) *accountTestServer {
	t.Helper()
	s := newAccountTestServer(t)
	if err := s.db.AutoMigrate(&Share{}, &DeviceShareKey{}, &ShareBlock{}, &ShareReport{}); err != nil {
		t.Fatalf("migrate share tables: %v", err)
	}
	return s
}

func (s *accountTestServer) seedAccountRows(t *testing.T, user *User, deviceID string, shareDir string, otherWorkspace string) {
	t.Helper()
	now := time.Now()
	later := now.Add(time.Hour)
	userID := user.ID
	rows := []any{
		&MFAFactor{ID: "f-" + userID, UserID: userID, TOTPEnabled: true},
		&MFARecoveryCode{ID: "r-" + userID, UserID: userID, CodeHash: "h", Salt: "s"},
		&AccountOTP{ID: "o-" + userID, UserID: userID, Purpose: "signup_verify", CodeHash: "h", Salt: "s", ExpiresAt: later},
		&SocialIdentity{ID: "si-" + userID, Provider: "google", Subject: "sub-" + userID, UserID: userID, Email: user.Email},
		&KeyCopy{ID: "kc-" + userID, UserID: userID, Kind: "passkey", Subject: "cred-" + userID, WrappedKey: "k", Salt: "salt"},
		&KeyBundleArchive{ID: "ka-" + userID, UserID: userID, Generation: 1, Ciphertext: []byte("old"), Copies: "[]", ArchivedAt: now},
		&DeviceApproval{ID: "da-" + userID, UserID: userID, DeviceID: deviceID, Number: "47", Choices: "[]", Status: "pending", ExpiresAt: later},
		&MFAChallenge{ID: "mc-" + userID, UserID: userID, Email: user.Email, Methods: "[]", ExpiresAt: later},
		&PasswordChangeGrant{ID: "pg-" + userID, UserID: userID, DeviceID: deviceID, ExpiresAt: later},
		&KeyHandover{ID: "kh-" + userID, UserID: userID, Status: "pending", DeviceID: deviceID, ExpiresAt: later},
		&AccountAlert{ID: "al-" + userID, UserID: userID, Kind: "password_changed", CreatedAt: now},
		&AccountAlertRead{AlertID: "al-" + userID, DeviceID: deviceID, ReadAt: now},
		&AccountSignInFailure{ID: "sf-" + userID, UserID: userID, CreatedAt: now},
		&SessionChallenge{ID: "sc-" + userID, DeviceID: deviceID, ExpiresAt: later, CreatedAt: now},
		&DeviceShareKey{DeviceID: "share-key-" + userID, UserID: userID, PublicKey: "pk"},
		&ShareBlock{UserID: userID, BlockedID: "someone-else"},
		&ShareBlock{UserID: "someone-else", BlockedID: userID},
		&ShareReport{ID: "report-by-" + userID, ShareID: "share-recipient-" + userID, ReporterID: userID, OwnerID: "someone-else", Reason: "spam"},
		&ShareReport{ID: "report-about-" + userID, ShareID: "share-" + userID, ReporterID: "someone-else", OwnerID: userID, Reason: "spam"},
		&AccessLog{ID: "log-" + userID, UserID: userID, Action: "login"},
		&WorkspaceInvite{ID: "wi-" + userID, WorkspaceID: otherWorkspace, Kind: "email", Email: user.Email, Role: workspaceRoleMember, TokenHash: "th-" + userID, Status: "pending", ExpiresAt: later, InvitedBy: "someone-else"},
		&WorkspaceRestoreRequest{ID: "rr-" + userID, WorkspaceID: otherWorkspace, RequesterID: userID, BackupID: "b", Kind: "restore", Status: "pending"},
		&WorkspaceAuditKeyCopy{ID: "wa-" + userID, WorkspaceID: otherWorkspace, UserID: userID, Generation: 1, WrappedKey: "w"},
		&SocialSignInFlow{StateHash: "sf-state-" + userID, Provider: "google", Nonce: "n", Verifier: "v", Email: user.Email, ExpiresAt: later},
		&WorkspaceSSOFlow{StateHash: "wf-state-" + userID, WorkspaceID: otherWorkspace, Nonce: "n", Verifier: "v", Email: user.Email, ExpiresAt: later},
		&Share{ID: "share-" + userID, OwnerID: userID, Kind: "account", FilePath: "/a", ObjectName: "share-" + userID + ".bin", CreatedAt: now},
		&Share{ID: "share-recipient-" + userID, OwnerID: "someone-else", RecipientID: userID, RecipientEmail: user.Email, Kind: "account", ObjectName: "share-recipient-" + userID + ".bin", CreatedAt: now},
	}
	for _, row := range rows {
		if err := s.db.Create(row).Error; err != nil {
			t.Fatalf("seed %T: %v", row, err)
		}
	}
	for _, name := range []string{"share-" + userID + ".bin", "share-recipient-" + userID + ".bin"} {
		if err := os.WriteFile(filepath.Join(shareDir, name), []byte("file"), 0o600); err != nil {
			t.Fatalf("write share file: %v", err)
		}
	}
}

// accountRowCounts counts the rows that still point at the account, per model.
func (s *accountTestServer) accountRowCounts(t *testing.T, user *User, deviceIDs []string) map[string]int64 {
	t.Helper()
	userID := user.ID
	counts := map[string]int64{}
	count := func(name string, model any, query string, args ...any) {
		var n int64
		if err := s.db.Model(model).Where(query, args...).Count(&n).Error; err != nil {
			t.Fatalf("count %s: %v", name, err)
		}
		counts[name] = n
	}
	count("User", &User{}, "id = ?", userID)
	count("Device", &Device{}, "user_id = ?", userID)
	count("MFAFactor", &MFAFactor{}, "user_id = ?", userID)
	count("MFARecoveryCode", &MFARecoveryCode{}, "user_id = ?", userID)
	count("AccountOTP", &AccountOTP{}, "user_id = ?", userID)
	count("SocialIdentity", &SocialIdentity{}, "user_id = ?", userID)
	count("KeyBundle", &KeyBundle{}, "user_id = ?", userID)
	count("KeyCopy", &KeyCopy{}, "user_id = ?", userID)
	count("KeyBundleArchive", &KeyBundleArchive{}, "user_id = ?", userID)
	count("DeviceApproval", &DeviceApproval{}, "user_id = ?", userID)
	count("MFAChallenge", &MFAChallenge{}, "user_id = ?", userID)
	count("PasswordChangeGrant", &PasswordChangeGrant{}, "user_id = ?", userID)
	count("KeyHandover", &KeyHandover{}, "user_id = ?", userID)
	count("AccountAlert", &AccountAlert{}, "user_id = ?", userID)
	count("AccountSignInFailure", &AccountSignInFailure{}, "user_id = ?", userID)
	count("DeviceShareKey", &DeviceShareKey{}, "user_id = ?", userID)
	count("ShareBlock", &ShareBlock{}, "user_id = ? OR blocked_id = ?", userID, userID)
	count("ShareReport", &ShareReport{}, "reporter_id = ? OR owner_id = ?", userID, userID)
	count("AccessLog", &AccessLog{}, "user_id = ?", userID)
	count("WorkspaceMember", &WorkspaceMember{}, "user_id = ?", userID)
	count("WorkspaceKeyCopy", &WorkspaceKeyCopy{}, "user_id = ?", userID)
	count("WorkspaceAuditKeyCopy", &WorkspaceAuditKeyCopy{}, "user_id = ?", userID)
	count("WorkspaceRestoreRequest", &WorkspaceRestoreRequest{}, "requester_id = ?", userID)
	count("WorkspaceInvite (email)", &WorkspaceInvite{}, "kind = ? AND email = ?", "email", user.Email)
	count("SocialSignInFlow", &SocialSignInFlow{}, "email = ?", user.Email)
	count("WorkspaceSSOFlow", &WorkspaceSSOFlow{}, "email = ?", user.Email)
	count("Share (owner or recipient)", &Share{}, "owner_id = ? OR recipient_id = ?", userID, userID)
	if len(deviceIDs) > 0 {
		count("SessionChallenge", &SessionChallenge{}, "device_id IN ?", deviceIDs)
		count("AccountAlertRead", &AccountAlertRead{}, "device_id IN ?", deviceIDs)
	}
	return counts
}

func TestDeleteAccountRemovesEveryRowAndSignsUpAgain(t *testing.T) {
	s := deleteTestServer(t)
	shareDir := t.TempDir()
	t.Setenv("SHARE_STORAGE_DIR", shareDir)

	const email = "delete-me@example.test"
	const ownerEmail = "workspace-owner@example.test"
	key, device, session := s.keysTestAccount(t, email)
	token := sessionString(t, session, "accessToken")
	deviceID := sessionDeviceID(t, session)
	accountTestExpectStatus(t, s.putBundleForTest(t, token, 0), http.StatusOK)
	user, err := s.accountFindUserByEmail(email)
	if err != nil {
		t.Fatalf("find user: %v", err)
	}
	// A second device of the account, which must be wiped after the deletion.
	second := newSessionTestDevice(t, "Laptop")
	otherSession := s.loginForTest(t, email, second, key)
	otherToken := sessionString(t, otherSession, "accessToken")
	otherDeviceID := sessionDeviceID(t, otherSession)

	// The account owns a workspace alone, which goes with it, and is a member of a
	// workspace of another owner, which loses the account and is flagged for a key change.
	self := workspaceTestUser{email: email, token: token, userID: user.ID, device: device, key: key}
	owner := s.workspaceTestUser(t, ownerEmail)
	shared := s.workspaceWithTeamKeyForTest(t, owner, "Shared", self)
	soleOwner := s.createWorkspaceForTest(t, self, "Mine")

	s.seedAccountRows(t, user, deviceID, shareDir, shared)

	before := s.accountRowCounts(t, user, []string{deviceID, otherDeviceID})
	if before["Device"] != 2 || before["WorkspaceMember"] < 2 || before["Share (owner or recipient)"] != 2 {
		t.Fatalf("seeded rows not as expected: %v", before)
	}

	accountTestExpectStatus(t, s.deleteAccountSigned(t, token, deviceID, device), http.StatusOK)

	after := s.accountRowCounts(t, user, []string{deviceID, otherDeviceID})
	for name, n := range after {
		if n != 0 {
			t.Errorf("%s: %d rows left after deletion", name, n)
		}
	}
	if _, err := os.Stat(filepath.Join(shareDir, "share-"+user.ID+".bin")); !os.IsNotExist(err) {
		t.Errorf("share file kept after deletion: %v", err)
	}
	if _, err := os.Stat(filepath.Join(shareDir, "share-recipient-"+user.ID+".bin")); !os.IsNotExist(err) {
		t.Errorf("recipient share file kept after deletion: %v", err)
	}

	// The sole workspace is deleted, the shared one keeps its other member and is flagged.
	var n int64
	if err := s.db.Model(&Workspace{}).Where("id = ?", soleOwner).Count(&n).Error; err != nil || n != 0 {
		t.Errorf("sole-member workspace kept: %d, %v", n, err)
	}
	var sharedRow Workspace
	if err := s.db.First(&sharedRow, "id = ?", shared).Error; err != nil {
		t.Fatalf("shared workspace gone: %v", err)
	}
	if !sharedRow.KeyChangeNeeded {
		t.Errorf("shared workspace not flagged for a team key change")
	}

	// The other device gets the wipe answer on its next request.
	wipe := accountTestDo(t, s.mux, http.MethodGet, "/api/v1/accounts/devices", nil, otherToken)
	accountTestExpectStatus(t, wipe, http.StatusUnauthorized)
	if code := accountTestMap(t, wipe)["code"]; code != "device_wipe_required" {
		t.Errorf("other device got %v, want device_wipe_required", code)
	}
	otherDeviceAnswer := func() any {
		renewal := s.refreshForTest(t, otherDeviceID, sessionString(t, otherSession, "refreshToken"), second)
		return accountTestMap(t, renewal)["code"]
	}
	if code := otherDeviceAnswer(); code != "device_wipe_required" {
		t.Errorf("renewal of the other device got %v, want device_wipe_required", code)
	}

	// What stays for that names nobody, and it goes after half a year.
	var kept []DeletedDevice
	if err := s.db.Find(&kept).Error; err != nil || len(kept) != 2 {
		t.Fatalf("records of deleted devices = %d, %v, want 2", len(kept), err)
	}
	for _, row := range kept {
		if row.ID == deviceID || row.ID == otherDeviceID || !row.DeletedAt.Equal(row.DeletedAt.Truncate(24*time.Hour)) {
			t.Errorf("record of a deleted device = %+v, want a hash and a date", row)
		}
	}
	s.sweepDeletedDevices(time.Now().Add(179 * 24 * time.Hour))
	if code := otherDeviceAnswer(); code != "device_wipe_required" {
		t.Errorf("after 179 days the other device got %v, want device_wipe_required", code)
	}
	s.cleanUp(time.Now().Add(182 * 24 * time.Hour))
	if code := otherDeviceAnswer(); code != "session_ended" {
		t.Errorf("after 182 days the other device got %v, want session_ended", code)
	}

	// The deleted account's mail names the deleting device and goes to the address.
	mail := s.mailer.LastAlert(accountDeleteAlertKind)
	if mail == nil {
		t.Fatal("no account deleted mail")
	}
	if mail.To != email || mail.Subject != "Your Syncter account was deleted" {
		t.Errorf("deleted mail to %q with subject %q", mail.To, mail.Subject)
	}

	// The same address signs up again and sees nothing of the old account.
	s.forgetSignUpLimit()
	again := s.signUpForTest(t, email, newSessionTestDevice(t, "Phone"), sessionTestSignInKey(t))
	if again["userId"] == user.ID {
		t.Errorf("signed up again with the old user id")
	}
	if fresh := s.accountRowCounts(t, user, nil)["User"]; fresh != 0 {
		t.Errorf("old user row back after sign-up")
	}
}

func TestDeleteAccountBlockedByWorkspaceWithAnotherMember(t *testing.T) {
	s := deleteTestServer(t)
	t.Setenv("SHARE_STORAGE_DIR", t.TempDir())
	owner := s.workspaceTestUser(t, "blocked-owner@example.test")
	member := s.workspaceTestUser(t, "blocked-member@example.test")
	id := s.createWorkspaceForTest(t, owner, "Acme Design")
	s.joinWorkspaceForTest(t, owner, member, id, workspaceRoleMember)
	deviceID := deviceIDForUser(t, s, owner.userID)

	blocked := s.deleteAccountSigned(t, owner.token, deviceID, owner.device)
	accountTestExpectStatus(t, blocked, http.StatusConflict)
	body := accountTestMap(t, blocked)
	if body["code"] != "owns_workspaces" {
		t.Fatalf("code %v, want owns_workspaces", body["code"])
	}
	list := body["workspaces"].([]any)
	if len(list) != 1 || list[0].(map[string]any)["id"] != id || list[0].(map[string]any)["name"] != "Acme Design" {
		t.Fatalf("blocking workspaces %v", list)
	}
	var users int64
	if err := s.db.Model(&User{}).Where("id = ?", owner.userID).Count(&users).Error; err != nil || users != 1 {
		t.Fatalf("account gone after a refused delete: %d, %v", users, err)
	}

	// Handing over ownership clears the block.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/workspaces/"+id+"/owner",
		map[string]any{"userId": member.userID}, owner.token), http.StatusOK)
	accountTestExpectStatus(t, s.deleteAccountSigned(t, owner.token, deviceID, owner.device), http.StatusOK)
}

func TestDeleteAccountNeedsDeviceSignatureAndFreshChallenge(t *testing.T) {
	s := deleteTestServer(t)
	t.Setenv("SHARE_STORAGE_DIR", t.TempDir())
	const email = "signed-delete@example.test"
	key, device, session := s.keysTestAccount(t, email)
	token := sessionString(t, session, "accessToken")
	deviceID := sessionDeviceID(t, session)
	other := newSessionTestDevice(t, "Other key")
	user, err := s.accountFindUserByEmail(email)
	if err != nil {
		t.Fatalf("find user: %v", err)
	}
	_ = key

	// A signature from another key is refused, and it uses the challenge up.
	challenge := s.challengeForTest(t, deviceID)
	badSig := base64.StdEncoding.EncodeToString(ed25519.Sign(other.signing, []byte(accountDeleteDomain+"\n"+deviceID+"\n"+challenge)))
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/delete",
		map[string]any{"challenge": challenge, "signature": badSig}, token), http.StatusUnauthorized)
	goodSig := base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(accountDeleteDomain+"\n"+deviceID+"\n"+challenge)))
	reused := accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/delete",
		map[string]any{"challenge": challenge, "signature": goodSig}, token)
	accountTestExpectStatus(t, reused, http.StatusUnauthorized)
	if code := accountTestMap(t, reused)["code"]; code != "challenge_invalid" {
		t.Errorf("reused challenge answered %v, want challenge_invalid", code)
	}

	// The access token alone is not enough.
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/delete",
		map[string]any{"challenge": s.challengeForTest(t, deviceID)}, token), http.StatusBadRequest)

	// A challenge issued to another device does not work for this one.
	otherChallenge := s.challengeForTest(t, "11111111-1111-1111-1111-111111111111")
	foreign := base64.StdEncoding.EncodeToString(ed25519.Sign(device.signing, []byte(accountDeleteDomain+"\n"+deviceID+"\n"+otherChallenge)))
	accountTestExpectStatus(t, accountTestDo(t, s.mux, http.MethodPost, "/api/v1/accounts/delete",
		map[string]any{"challenge": otherChallenge, "signature": foreign}, token), http.StatusUnauthorized)

	var n int64
	if err := s.db.Model(&User{}).Where("id = ?", user.ID).Count(&n).Error; err != nil || n != 1 {
		t.Fatalf("account deleted by a refused request: %d, %v", n, err)
	}

	accountTestExpectStatus(t, s.deleteAccountSigned(t, token, deviceID, device), http.StatusOK)
}

// TestDeleteUnconfirmedAccountKeepsRowsOfTheAddress: anybody can sign up with
// somebody else's address. Deleting such an account leaves the invites and shares
// that other people sent to that address.
func TestDeleteUnconfirmedAccountKeepsRowsOfTheAddress(t *testing.T) {
	s := deleteTestServer(t)
	shareDir := t.TempDir()
	t.Setenv("SHARE_STORAGE_DIR", shareDir)
	const email = "not-mine@example.test"
	device := newSessionTestDevice(t, "Phone")
	session := s.signUpForTest(t, email, device, sessionTestSignInKey(t))

	invite := WorkspaceInvite{ID: "wi-other", WorkspaceID: "ws-other", Kind: "email", Email: email, Role: workspaceRoleMember, TokenHash: "th-other", Status: "pending", ExpiresAt: time.Now().Add(time.Hour), InvitedBy: "someone-else"}
	share := Share{ID: "share-other", OwnerID: "someone-else", RecipientEmail: email, Kind: "account", ObjectName: "share-other.bin", CreatedAt: time.Now()}
	for _, row := range []any{&invite, &share} {
		if err := s.db.Create(row).Error; err != nil {
			t.Fatalf("seed %T: %v", row, err)
		}
	}

	accountTestExpectStatus(t, s.deleteAccountSigned(t, sessionString(t, session, "accessToken"), sessionDeviceID(t, session), device), http.StatusOK)
	if err := s.db.First(&WorkspaceInvite{}, "id = ?", invite.ID).Error; err != nil {
		t.Errorf("another person's invite is gone: %v", err)
	}
	if err := s.db.First(&Share{}, "id = ?", share.ID).Error; err != nil {
		t.Errorf("another person's share is gone: %v", err)
	}
}
