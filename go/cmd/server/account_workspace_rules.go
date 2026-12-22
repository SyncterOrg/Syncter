package main

import (
	"net/http"
	"time"

	"gorm.io/gorm"
)

// accountWorkspaceRules is the strictest device rule across the account's active
// workspaces. Zero means no limit.
type accountWorkspaceRules struct {
	DeviceLimit int
	SignInDays  int
	BlockWebApp bool
}

// accountWorkspaceRulesFor reads the device rules of every workspace the account is
// an active member of. It takes db so that it can run inside a sign-in transaction.
func (s *SyncServer) accountWorkspaceRulesFor(db *gorm.DB, userID string) (accountWorkspaceRules, error) {
	var rules accountWorkspaceRules
	var members []WorkspaceMember
	if err := db.Where("user_id = ? AND status = ?", userID, workspaceStatusActive).Find(&members).Error; err != nil {
		return rules, err
	}
	for _, member := range members {
		policy, err := s.loadWorkspacePolicyFrom(db, member.WorkspaceID)
		if err != nil {
			return rules, err
		}
		rules.DeviceLimit = strictestLimit(rules.DeviceLimit, policy.Devices.Limit)
		rules.SignInDays = strictestLimit(rules.SignInDays, policy.Devices.SignInDays)
		rules.BlockWebApp = rules.BlockWebApp || policy.BlockWebApp
	}
	return rules, nil
}

// strictestLimit returns the smaller of two limits, where 0 means no limit.
func strictestLimit(current, next int) int {
	if next == 0 {
		return current
	}
	if current == 0 || next < current {
		return next
	}
	return current
}

// accountSignInLimit is how long a device may stay signed in before it must sign
// in again, from the workspace rules. Zero means no limit.
func (s *SyncServer) accountSignInLimit(db *gorm.DB, userID string) (time.Duration, error) {
	rules, err := s.accountWorkspaceRulesFor(db, userID)
	if err != nil {
		return 0, err
	}
	return time.Duration(rules.SignInDays) * 24 * time.Hour, nil
}

// sessionRefreshExpiry is when a refresh token ends: 30 days from now, or sooner
// when the device's sign-in length ends first.
func sessionRefreshExpiry(now, signedInAt time.Time, signInLimit time.Duration) time.Time {
	expires := now.Add(sessionRefreshTTL)
	if signInLimit > 0 && signedInAt.Add(signInLimit).Before(expires) {
		expires = signedInAt.Add(signInLimit)
	}
	return expires
}

// accountDeviceRefusal returns a non-zero status when a workspace rule forbids a
// new sign-in device: the web app is blocked, or the device limit is reached.
func (s *SyncServer) accountDeviceRefusal(user *User, reg deviceRegistration, returning *Device) (int, string, string) {
	rules, err := s.accountWorkspaceRulesFor(s.db, user.ID)
	if err != nil {
		return http.StatusInternalServerError, "device_check_failed", "Failed to check workspace rules"
	}
	if rules.BlockWebApp && reg.Platform == "web" {
		return http.StatusForbidden, "web_app_blocked", "A workspace you are in does not allow the web app"
	}
	if rules.DeviceLimit > 0 {
		count, err := s.countActiveDevices(user.ID, returning)
		if err != nil {
			return http.StatusInternalServerError, "device_check_failed", "Failed to check devices"
		}
		if count >= int64(rules.DeviceLimit) {
			return http.StatusForbidden, "device_limit_reached", "A workspace you are in limits the number of devices"
		}
	}
	return 0, "", ""
}
