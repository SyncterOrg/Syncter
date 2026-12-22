package main

import (
	"time"

	"gorm.io/gorm"
)

// proveAddressTx marks an account's address as proven by somebody who may not be
// the person who signed up: a password reset or a company sign-in on an account
// whose address nobody had confirmed. Anybody can sign up with somebody else's
// address, so whatever was set up before the proof no longer opens the account.
//
// Earlier devices are signed out without a wipe, so an honest person keeps the
// backups set up on them. Nothing of the account's key bundle or its copies is
// touched. The published sharing keys are only the public halves of keys that stay on
// the devices; the app publishes them again.
//
// keepTwoStep says that the person also passed the authenticator or a recovery
// code, so the two-step set-up is theirs. twoStepRemoved reports that a second step
// was turned off.
func proveAddressTx(tx *gorm.DB, userID string, keepTwoStep bool, now time.Time) (twoStepRemoved bool, err error) {
	if err := tx.Model(&User{}).Where("id = ?", userID).Updates(map[string]any{
		"email_verified":    true,
		"email_verified_at": now,
	}).Error; err != nil {
		return false, err
	}
	if err := tx.Model(&Device{}).Where("user_id = ? AND revoked = ?", userID, false).Updates(map[string]any{
		"revoked":               true,
		"refresh_token_hash":    "",
		"refresh_token_history": "",
		"refresh_expires_at":    now,
	}).Error; err != nil {
		return false, err
	}
	if err := tx.Delete(&MFAChallenge{}, "user_id = ?", userID).Error; err != nil {
		return false, err
	}
	if err := tx.Delete(&DeviceShareKey{}, "user_id = ?", userID).Error; err != nil {
		return false, err
	}

	// A provider that did not verify the address does not prove who owns it.
	if _, err := appleKeepRevocations(tx, userID, true, now); err != nil {
		return false, err
	}
	if err := tx.Delete(&SocialIdentity{}, "user_id = ? AND email_verified = ?", userID, false).Error; err != nil {
		return false, err
	}

	if keepTwoStep {
		return false, nil
	}
	var on int64
	if err := tx.Model(&MFAFactor{}).
		Where("user_id = ? AND (totp_enabled = ? OR device_enabled = ?)", userID, true, true).
		Count(&on).Error; err != nil {
		return false, err
	}
	passkeys := tx.Delete(&PasskeyCredential{}, "user_id = ?", userID)
	if passkeys.Error != nil {
		return false, passkeys.Error
	}
	if err := tx.Delete(&PasskeyCeremony{}, "user_id = ?", userID).Error; err != nil {
		return false, err
	}
	// The emailed code stays on: only the person who reads this mailbox can answer it.
	if err := tx.Model(&MFAFactor{}).Where("user_id = ?", userID).Updates(map[string]any{
		"totp_enabled":          false,
		"totp_secret_encrypted": "",
		"device_enabled":        false,
	}).Error; err != nil {
		return false, err
	}
	return on > 0 || passkeys.RowsAffected > 0, tx.Delete(&MFARecoveryCode{}, "user_id = ?", userID).Error
}

// accountAddressProven tells the account that its address is now proven and that
// earlier devices were signed out.
func (s *SyncServer) accountAddressProven(userID, city string, twoStepRemoved bool) {
	s.accountRecordAlert(userID, alertEarlierDevicesSignedOut, accountAlertSource{City: city})
	if twoStepRemoved {
		s.accountRecordAlert(userID, alertTwoFactorChanged, accountAlertSource{State: "off"})
	}
}
