package main

import (
	"crypto/ed25519"
	"encoding/json"
	"errors"
	"log"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"time"

	"gorm.io/gorm"
)

// accountDeleteDomain prefixes the bytes a device signs to delete its account, so
// a signature made for another request cannot be replayed here.
const accountDeleteDomain = "syncter-account-delete-v1"

// accountDeleteAlertKind names the one mail sent after a deletion. It is not an
// alert row: every alert of the account is deleted with it.
const accountDeleteAlertKind = "account_deleted"

type accountDeleteRequest struct {
	Challenge string `json:"challenge"`
	Signature string `json:"signature"`
}

// accountBlockingWorkspace is an Owner's workspace that another active member
// still uses. The Owner must hand it over or delete it first.
type accountBlockingWorkspace struct {
	ID   string `json:"id"`
	Name string `json:"name"`
}

func (s *SyncServer) registerAccountDeleteRoutes(mux *http.ServeMux) {
	mux.HandleFunc("POST /api/v1/accounts/delete", s.corsMiddleware(s.requireAuth(s.handleDeleteAccount)))
}

// handleDeleteAccount deletes the caller's account and every row that belongs to
// it. The bearer token alone is not enough: the device must sign a fresh session
// challenge, so a leaked access token cannot delete the account.
func (s *SyncServer) handleDeleteAccount(w http.ResponseWriter, r *http.Request) {
	if !s.accountCheckRateLimit("account-delete:ip:"+accountRateKey(r), 5, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	deviceID := accountRequestDeviceID(r)
	if deviceID == "" {
		accountWriteError(w, http.StatusBadRequest, "device_session_required", "Sign in on this device first")
		return
	}
	var req accountDeleteRequest
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || req.Challenge == "" || req.Signature == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "challenge and signature are required")
		return
	}
	fresh, err := s.consumeSessionChallenge(req.Challenge, deviceID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage)
		return
	}
	if !fresh {
		accountWriteError(w, http.StatusUnauthorized, "challenge_invalid", "Session challenge is invalid or expired")
		return
	}
	userID, _ := r.Context().Value("userID").(string)
	var device Device
	err = s.db.First(&device, "id = ?", deviceID).Error
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage)
		return
	}
	if err != nil || device.UserID != userID || device.WipePending {
		s.refuseDevice(w, deviceID, device.WipePending)
		return
	}
	publicKey, okKey := accountDecodeFixedBase64(device.SigningPublicKey, ed25519.PublicKeySize)
	signature, okSig := accountDecodeFixedBase64(req.Signature, ed25519.SignatureSize)
	message := []byte(accountDeleteDomain + "\n" + deviceID + "\n" + req.Challenge)
	if !okKey || !okSig || !ed25519.Verify(publicKey, message, signature) {
		accountWriteError(w, http.StatusUnauthorized, "signature_invalid", "Device signature is invalid")
		return
	}

	user, err := s.accountLoadUserByID(userID)
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "session_check_failed", sessionCheckFailedMessage)
		return
	}
	if err != nil {
		s.refuseDevice(w, deviceID, false)
		return
	}
	shares, blocking, revocations, err := s.deleteAccountRows(user)
	if errors.Is(err, errAccountOwnsWorkspaces) {
		accountWriteJSON(w, http.StatusConflict, map[string]any{
			"error":      "Hand over ownership of these workspaces first",
			"code":       "owns_workspaces",
			"workspaces": blocking,
		})
		return
	}
	if err != nil {
		log.Printf("[account-delete] delete failed: %v", err)
		accountWriteError(w, http.StatusInternalServerError, "delete_failed", "Failed to delete account")
		return
	}
	// The files go after the rows: a failure here leaves no row that points at them,
	// and the deletion itself stands.
	for _, share := range shares {
		if share.ObjectName == "" {
			continue
		}
		if err := os.Remove(filepath.Join(shareStorageDir(), share.ObjectName)); err != nil && !errors.Is(err, os.ErrNotExist) {
			log.Printf("[account-delete] remove share file failed: %v", err)
		}
	}
	// Apple's token is revoked now; a failure leaves it pending for the periodic pass.
	for _, id := range revocations {
		s.appleRevokeNow(id)
	}
	s.sendAccountDeletedMail(user.Email, device.DisplayName, device.City)
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// errAccountOwnsWorkspaces stops a deletion while the account owns a workspace that
// another active member uses.
var errAccountOwnsWorkspaces = errors.New("account owns workspaces with other members")

// accountBlockingWorkspaces lists the workspaces the account owns that have
// another active member. It runs in the deletion's transaction, so a member who
// joins meanwhile is not lost with the workspace.
func accountBlockingWorkspaces(tx *gorm.DB, userID string) ([]accountBlockingWorkspace, error) {
	var owned []WorkspaceMember
	if err := tx.Where("user_id = ? AND role = ?", userID, workspaceRoleOwner).Find(&owned).Error; err != nil {
		return nil, err
	}
	var out []accountBlockingWorkspace
	for _, member := range owned {
		var others int64
		if err := tx.Model(&WorkspaceMember{}).
			Where("workspace_id = ? AND status = ? AND user_id <> ?", member.WorkspaceID, workspaceStatusActive, userID).
			Count(&others).Error; err != nil {
			return nil, err
		}
		if others == 0 {
			continue
		}
		var workspace Workspace
		if err := tx.First(&workspace, "id = ?", member.WorkspaceID).Error; err != nil {
			return nil, err
		}
		out = append(out, accountBlockingWorkspace{ID: workspace.ID, Name: workspace.Name})
	}
	return out, nil
}

// deleteAccountRows removes the account in one transaction and returns the shares
// it deleted, so their files can go afterwards, and the ids of the Apple token
// revocations it kept. With errAccountOwnsWorkspaces it returns the workspaces that
// stop the deletion. Every model with a user, device or email column is handled
// here; docs/sync-server.md lists what each one does.
func (s *SyncServer) deleteAccountRows(user *User) ([]Share, []accountBlockingWorkspace, []string, error) {
	userID := user.ID
	email := strings.ToLower(user.Email)
	var shares []Share
	var blocking []accountBlockingWorkspace
	var revocations []string
	err := s.db.Transaction(func(tx *gorm.DB) error {
		var err error
		if blocking, err = accountBlockingWorkspaces(tx, userID); err != nil {
			return err
		}
		if len(blocking) > 0 {
			return errAccountOwnsWorkspaces
		}
		var deviceIDs []string
		if err := tx.Model(&Device{}).Where("user_id = ?", userID).Pluck("id", &deviceIDs).Error; err != nil {
			return err
		}
		// Memberships in other workspaces end as if the person had left: the same key
		// change flags and copy removal. An Owner's workspace has no other active member
		// here (checked above), so it goes with its rows.
		var memberships []WorkspaceMember
		if err := tx.Where("user_id = ?", userID).Find(&memberships).Error; err != nil {
			return err
		}
		for _, member := range memberships {
			if member.Role == workspaceRoleOwner {
				if err := deleteWorkspaceRowsTx(tx, member.WorkspaceID); err != nil {
					return err
				}
				continue
			}
			if err := s.endWorkspaceMembership(tx, member.WorkspaceID, member); err != nil {
				return err
			}
		}

		// Rows found by address go only when the account confirmed that address:
		// anybody can sign up with somebody else's. Email invites to it are for the
		// person who is gone; link invites belong to the workspace and stay.
		if user.EmailVerified {
			for _, row := range []struct {
				model any
				where string
			}{
				{&WorkspaceInvite{}, "kind = 'email' AND lower(email) = ?"},
				{&WorkspaceSSOFlow{}, "lower(email) = ?"},
				{&SocialSignInFlow{}, "lower(email) = ?"},
				{&MFAChallenge{}, "lower(email) = ?"},
			} {
				if err := tx.Delete(row.model, row.where, email).Error; err != nil {
					return err
				}
			}
		}
		if err := tx.Delete(&WorkspaceKeyCopy{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&WorkspaceAuditKeyCopy{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&WorkspaceRestoreRequest{}, "requester_id = ?", userID).Error; err != nil {
			return err
		}

		// Shares this account made, and shares made to this address, go with their files.
		found := tx.Where("owner_id = ? OR recipient_id = ?", userID, userID)
		if user.EmailVerified {
			found = found.Or("lower(recipient_email) = ?", email)
		}
		if err := found.Find(&shares).Error; err != nil {
			return err
		}
		for _, share := range shares {
			if err := tx.Delete(&Share{}, "id = ?", share.ID).Error; err != nil {
				return err
			}
		}

		if len(deviceIDs) > 0 {
			if err := tx.Delete(&SessionChallenge{}, "device_id IN ?", deviceIDs).Error; err != nil {
				return err
			}
			if err := tx.Delete(&AccountAlertRead{}, "device_id IN ?", deviceIDs).Error; err != nil {
				return err
			}
		}
		if err := tx.Delete(&AccountAlert{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&AccountSignInFailure{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&KeyHandover{}, "user_id = ? OR device_id IN ?", userID, nonEmptyIDs(deviceIDs)).Error; err != nil {
			return err
		}
		if err := tx.Delete(&DeviceApproval{}, "user_id = ? OR device_id IN ?", userID, nonEmptyIDs(deviceIDs)).Error; err != nil {
			return err
		}
		if err := tx.Delete(&PasswordChangeGrant{}, "user_id = ? OR device_id IN ?", userID, nonEmptyIDs(deviceIDs)).Error; err != nil {
			return err
		}
		if err := tx.Delete(&KeyCopy{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&PasskeyCredential{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&PasskeyCeremony{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&KeyBundleArchive{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&KeyBundle{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&MFAChallenge{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&SignInTap{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&MFARecoveryCode{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&MFAFactor{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&AccountOTP{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if revocations, err = appleKeepRevocations(tx, userID, false, time.Now()); err != nil {
			return err
		}
		if err := tx.Delete(&SocialIdentity{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&DeviceShareKey{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&ShareBlock{}, "user_id = ? OR blocked_id = ?", userID, userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&ShareReport{}, "reporter_id = ? OR owner_id = ?", userID, userID).Error; err != nil {
			return err
		}
		if err := tx.Delete(&AccessLog{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		if err := rememberDeletedDevices(tx, userID, time.Now()); err != nil {
			return err
		}
		if err := tx.Delete(&Device{}, "user_id = ?", userID).Error; err != nil {
			return err
		}
		return tx.Delete(&User{}, "id = ?", userID).Error
	})
	return shares, blocking, revocations, err
}

// rememberDeletedDevices keeps what tells the account's devices to wipe once the account
// is gone. A device that signed itself out has no keys left, so it is not kept.
func rememberDeletedDevices(tx *gorm.DB, userID string, now time.Time) error {
	var ids []string
	if err := tx.Model(&Device{}).Where("user_id = ? AND (revoked = ? OR wipe_pending = ?)", userID, false, true).
		Pluck("id", &ids).Error; err != nil {
		return err
	}
	day := now.UTC().Truncate(24 * time.Hour)
	for _, id := range ids {
		if err := tx.Create(&DeletedDevice{ID: sessionHashToken(id), DeletedAt: day}).Error; err != nil {
			return err
		}
	}
	return nil
}

// nonEmptyIDs keeps an IN list valid when the account has no device: a condition
// with an empty list matches nothing, so a placeholder stands in.
func nonEmptyIDs(ids []string) []string {
	if len(ids) == 0 {
		return []string{""}
	}
	return ids
}

// sendAccountDeletedMail tells the account's address that it was deleted. The
// mail carries the device that deleted it and its city, as the security alerts do.
func (s *SyncServer) sendAccountDeletedMail(to, deviceName, deviceCity string) {
	if deviceName == "" {
		deviceName = "unknown device"
	}
	city := deviceCity
	if city == "" {
		city = "unknown"
	}
	body := "Your Syncter account and its keys were deleted.\n\n" +
		"Device: " + deviceName + "\n" +
		"Approximate city: " + city + "\n" +
		"Time: " + time.Now().UTC().Format("2006-01-02 15:04 UTC") + "\n\n" +
		"If this wasn't you, somebody used that device. Secure the device and your email account."
	body = strings.ReplaceAll(body, "\n", "\r\n")
	s.inBackground(func() {
		if err := s.accountSendAlert(to, accountDeleteAlertKind, "Your Syncter account was deleted", body); err != nil {
			log.Printf("[account-delete] mail failed: %v", err)
		}
	})
}
