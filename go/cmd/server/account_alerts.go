package main

import (
	"encoding/json"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// Security alert kinds. Each event is stored for the account and mailed to it.
const (
	alertNewDeviceSignIn   = "new_device_sign_in"
	alertPasswordChanged   = "password_changed"
	alertRecoveryStarted   = "recovery_started"
	alertRecoveryCancelled = "recovery_cancelled"
	alertRecoveryFinished  = "recovery_finished"
	alertTwoFactorChanged  = "two_factor_changed"
	alertBackupKeyExported = "backup_key_exported"
	alertFailedSignIns     = "failed_sign_ins"
	alertNewShare          = "new_share"
	alertKeysHandedOver    = "keys_handed_over"
	alertKeysStartedOver   = "keys_started_over"
	// alertEarlierDevicesSignedOut follows the first proof of an account's address.
	alertEarlierDevicesSignedOut = "earlier_devices_signed_out"
	alertCompanySignInChanged    = "company_sign_in_changed"

	accountAlertListLimit     = 50
	accountAlertReadBatchMax  = 200
	accountFailedSignInLimit  = 5
	accountFailedSignInWindow = time.Hour
	accountAlertExportLimit   = 10
)

// accountAlertText is the email for one alert kind. Placeholders: {device}, {city},
// {time}, for two_factor_changed {state}, and for company_sign_in_changed
// {workspace} and {state}.
type accountAlertText struct {
	Subject string
	Body    string
}

// accountAlertTexts holds every alert email's wording in one place. The wording is
// a draft until the user approves it. Lines are separated by LF.
var accountAlertTexts = map[string]accountAlertText{
	alertNewDeviceSignIn: {
		Subject: "New device signed in to your Syncter account",
		Body: "A new device signed in to your Syncter account.\n\n" +
			"Device: {device}\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"If this wasn't you, sign out that device on the Devices page in Syncter, " +
			"and change your password.",
	},
	alertPasswordChanged: {
		Subject: "Your Syncter password was changed",
		Body: "Your Syncter password was changed.\n\n" +
			"Device: {device}\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"If this wasn't you, reset your password from the Syncter sign-in screen now.",
	},
	alertRecoveryStarted: {
		Subject: "A password reset was started on your Syncter account",
		Body: "Someone started a password reset on your Syncter account.\n\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"The reset needs the code we sent to this address. If this wasn't you, " +
			"do not share the code, and ignore this email.",
	},
	alertRecoveryCancelled: {
		Subject: "Password reset cancelled on your Syncter account",
		Body: "You said the password reset on your Syncter account wasn't you.\n\n" +
			"The device that received your keys was signed out.\n" +
			"Time: {time}\n\n" +
			"Set a new password and turn on two-factor sign-in on the device you used.",
	},
	alertRecoveryFinished: {
		Subject: "Your Syncter password was reset",
		Body: "Your Syncter password was reset.\n\n" +
			"Device: {device}\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"Your other signed-in devices send their keys to the new device automatically. " +
			"If this wasn't you, tap \"This wasn't me\" in Syncter on any other device.",
	},
	alertTwoFactorChanged: {
		Subject: "Two-factor sign-in changed on your Syncter account",
		Body: "Two-factor sign-in is now {state} for your Syncter account.\n\n" +
			"Device: {device}\n" +
			"Time: {time}\n\n" +
			"If this wasn't you, sign in and check your two-factor settings now.",
	},
	alertBackupKeyExported: {
		Subject: "A backup key was exported from your Syncter account",
		Body: "A backup key was exported from your Syncter account.\n\n" +
			"Device: {device}\n" +
			"Time: {time}\n\n" +
			"If this wasn't you, sign out that device on the Devices page in Syncter.",
	},
	alertFailedSignIns: {
		Subject: "Failed sign-in attempts on your Syncter account",
		Body: "There were 5 failed sign-in attempts on your Syncter account in the last hour.\n\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"If this wasn't you, change your password and turn on two-factor sign-in.",
	},
	alertNewShare: {
		Subject: "A new share was created on your Syncter account",
		Body: "A new share was created on your Syncter account.\n\n" +
			"Device: {device}\n" +
			"Time: {time}\n\n" +
			"If this wasn't you, sign out that device on the Devices page in Syncter, " +
			"and remove the share on the Shares page.",
	},
	alertKeysHandedOver: {
		Subject: "Your Syncter keys were sent to a new device",
		Body: "Your Syncter keys were sent to a new device after a password reset.\n\n" +
			"Device: {device}\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"If you did not sign in on this device, tap \"This wasn't me\" in Syncter on any other device within 7 days. " +
			"That signs the new device out.",
	},
	alertKeysStartedOver: {
		Subject: "New keys were made for your Syncter account",
		Body: "Someone started over with new keys on your Syncter account. " +
			"Backups made with the old keys need the old recovery key to open.\n\n" +
			"Device: {device}\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"If this wasn't you, change your password and turn on two-factor sign-in.",
	},
	alertEarlierDevicesSignedOut: {
		Subject: "Earlier devices were signed out of your Syncter account",
		Body: "Your email address was confirmed on your Syncter account for the first time. " +
			"Devices that signed in before that were signed out.\n\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"Backups set up on those devices stay on them. Sign in there again to use your account. " +
			"If this wasn't you, reset your password from the Syncter sign-in screen now.",
	},
	alertCompanySignInChanged: {
		Subject: "Company sign-in changed for your Syncter workspace",
		Body: "Company sign-in for the {workspace} workspace was {state}.\n\n" +
			"Device: {device}\n" +
			"Approximate city: {city}\n" +
			"Time: {time}\n\n" +
			"If this wasn't you, sign out that device on the Devices page in Syncter, " +
			"change your password, and check the company sign-in settings.",
	},
}

// accountAlertSource says what caused an alert. Every field is optional.
type accountAlertSource struct {
	// DeviceID is the device that acted. It does not list its own alert.
	DeviceID   string
	DeviceName string
	City       string
	// RefID links the alert to a key handover for the "This wasn't me" action.
	RefID string
	// State is "on" or "off" for two_factor_changed, and "set up", "changed" or
	// "turned off" for company_sign_in_changed.
	State string
	// Workspace is the workspace's name, for company_sign_in_changed.
	Workspace string
}

// accountSourceForDevice fills the device fields of an alert from a stored device.
func (s *SyncServer) accountSourceForDevice(deviceID string) accountAlertSource {
	if deviceID == "" {
		return accountAlertSource{}
	}
	var device Device
	if err := s.db.First(&device, "id = ?", deviceID).Error; err != nil {
		return accountAlertSource{DeviceID: deviceID}
	}
	return accountAlertSource{DeviceID: deviceID, DeviceName: device.DisplayName, City: device.City}
}

// accountRecordAlert stores an event for the account and mails it. A failed save
// or send is logged and never fails the action that caused the event.
func (s *SyncServer) accountRecordAlert(userID, kind string, source accountAlertSource) {
	var user User
	if err := s.db.First(&user, "id = ?", userID).Error; err != nil {
		log.Printf("[alerts] account for %s not found", kind)
		return
	}
	alert := AccountAlert{
		ID:            uuid.NewString(),
		UserID:        userID,
		Kind:          kind,
		ActorDeviceID: source.DeviceID,
		DeviceName:    source.DeviceName,
		City:          source.City,
		RefID:         source.RefID,
		CreatedAt:     time.Now(),
	}
	if err := s.db.Create(&alert).Error; err != nil {
		log.Printf("[alerts] save %s failed: %v", kind, err)
		return
	}

	text, ok := accountAlertTexts[kind]
	if !ok {
		return
	}
	now := alert.CreatedAt.UTC().Format("2006-01-02 15:04 UTC")
	device := source.DeviceName
	if device == "" {
		device = "unknown device"
	}
	city := source.City
	if city == "" {
		city = "unknown"
	}
	replacer := strings.NewReplacer("{device}", device, "{city}", city, "{time}", now, "{state}", source.State,
		"{workspace}", source.Workspace)
	body := strings.ReplaceAll(replacer.Replace(text.Body), "\n", "\r\n")
	s.inBackground(func() {
		if err := s.accountSendAlert(user.Email, kind, text.Subject, body); err != nil {
			log.Printf("[alerts] mail %s failed: %v", kind, err)
		}
	})
}

// accountNoteFailedSignIn records a wrong sign-in key for an existing account. The
// fifth failure in the window sends the alert.
func (s *SyncServer) accountNoteFailedSignIn(userID, city string) {
	now := time.Now()
	s.db.Where("user_id = ? AND created_at <= ?", userID, now.Add(-accountFailedSignInWindow)).
		Delete(&AccountSignInFailure{})
	var count int64
	// One after the other for each account, so failures at the same moment do not both
	// count past the fifth.
	err := s.db.Transaction(func(tx *gorm.DB) error {
		if err := tx.Clauses(clause.Locking{Strength: "UPDATE"}).Select("id").First(&User{}, "id = ?", userID).Error; err != nil {
			return err
		}
		if err := tx.Create(&AccountSignInFailure{ID: uuid.NewString(), UserID: userID, CreatedAt: now}).Error; err != nil {
			return err
		}
		return tx.Model(&AccountSignInFailure{}).Where("user_id = ?", userID).Count(&count).Error
	})
	if err != nil {
		log.Printf("[alerts] save failed sign-in failed: %v", err)
		return
	}
	if count == accountFailedSignInLimit {
		s.accountRecordAlert(userID, alertFailedSignIns, accountAlertSource{City: city})
	}
}

// accountClearFailedSignIns runs after a correct sign-in key, so the count starts again.
func (s *SyncServer) accountClearFailedSignIns(userID string) {
	s.db.Where("user_id = ?", userID).Delete(&AccountSignInFailure{})
}

// accountSendSMTPAlert mails an alert with the SMTP_* settings.
func accountSendSMTPAlert(to, subject, body string) error {
	return accountSendSMTPMail(to, func(from string) []byte {
		return accountBuildAlertEmail(from, to, subject, body)
	})
}

func accountBuildAlertEmail(from, to, subject, body string) []byte {
	return []byte(
		"From: " + from + "\r\n" +
			"To: " + to + "\r\n" +
			"Subject: " + accountMailSubject(subject) + "\r\n" +
			"MIME-Version: 1.0\r\n" +
			"Content-Type: text/plain; charset=UTF-8\r\n" +
			"Content-Transfer-Encoding: 8bit\r\n" +
			"\r\n" +
			body + "\r\n",
	)
}

type accountAlertView struct {
	ID         string `json:"id"`
	Kind       string `json:"kind"`
	DeviceName string `json:"deviceName"`
	City       string `json:"city"`
	RefID      string `json:"refId,omitempty"`
	CreatedAt  string `json:"createdAt"`
	Read       bool   `json:"read"`
}

func (s *SyncServer) registerAccountAlertRoutes(mux *http.ServeMux) {
	mux.HandleFunc("GET /api/v1/accounts/alerts", s.corsMiddleware(s.requireAuth(s.handleListAlerts)))
	mux.HandleFunc("POST /api/v1/accounts/alerts/read", s.corsMiddleware(s.requireAuth(s.handleReadAlerts)))
	mux.HandleFunc("POST /api/v1/accounts/alerts/backup-key-export", s.corsMiddleware(s.requireAuth(s.handleBackupKeyExportAlert)))
}

// visibleAlerts returns the account's alerts that this device should list: every
// alert except those the device caused itself. Newest first.
func (s *SyncServer) visibleAlerts(tx *gorm.DB, userID, deviceID string) ([]AccountAlert, error) {
	var alerts []AccountAlert
	err := tx.Where("user_id = ? AND (actor_device_id = ? OR actor_device_id <> ?)", userID, "", deviceID).
		Order("created_at DESC").
		Limit(accountAlertListLimit).
		Find(&alerts).Error
	return alerts, err
}

func (s *SyncServer) handleListAlerts(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	deviceID, _ := r.Context().Value("deviceID").(string)

	alerts, err := s.visibleAlerts(s.db, userID, deviceID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "alerts_read_failed", "Failed to read alerts")
		return
	}
	ids := make([]string, 0, len(alerts))
	for _, alert := range alerts {
		ids = append(ids, alert.ID)
	}
	read := map[string]bool{}
	if len(ids) > 0 {
		var reads []AccountAlertRead
		if err := s.db.Where("device_id = ? AND alert_id IN ?", deviceID, ids).Find(&reads).Error; err != nil {
			accountWriteError(w, http.StatusInternalServerError, "alerts_read_failed", "Failed to read alerts")
			return
		}
		for _, row := range reads {
			read[row.AlertID] = true
		}
	}

	views := make([]accountAlertView, 0, len(alerts))
	unread := 0
	for _, alert := range alerts {
		views = append(views, accountAlertView{
			ID:         alert.ID,
			Kind:       alert.Kind,
			DeviceName: alert.DeviceName,
			City:       alert.City,
			RefID:      alert.RefID,
			CreatedAt:  alert.CreatedAt.UTC().Format(time.RFC3339),
			Read:       read[alert.ID],
		})
		if !read[alert.ID] {
			unread++
		}
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"alerts": views, "unreadCount": unread})
}

// handleReadAlerts marks alerts read for this device. An empty ids list marks every
// listed alert.
func (s *SyncServer) handleReadAlerts(w http.ResponseWriter, r *http.Request) {
	userID, _ := r.Context().Value("userID").(string)
	deviceID, _ := r.Context().Value("deviceID").(string)
	var req struct {
		IDs []string `json:"ids"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "Invalid request")
		return
	}
	if len(req.IDs) > accountAlertReadBatchMax {
		accountWriteError(w, http.StatusBadRequest, "invalid_request", "ids may hold 200 items at most")
		return
	}

	alerts, err := s.visibleAlerts(s.db, userID, deviceID)
	if err != nil {
		accountWriteError(w, http.StatusInternalServerError, "alerts_read_failed", "Failed to read alerts")
		return
	}
	wanted := map[string]bool{}
	for _, id := range req.IDs {
		wanted[id] = true
	}
	now := time.Now()
	rows := make([]AccountAlertRead, 0, len(alerts))
	for _, alert := range alerts {
		if len(wanted) > 0 && !wanted[alert.ID] {
			continue
		}
		rows = append(rows, AccountAlertRead{AlertID: alert.ID, DeviceID: deviceID, ReadAt: now})
	}
	marked := 0
	if len(rows) > 0 {
		result := s.db.Clauses(clause.OnConflict{DoNothing: true}).Create(&rows)
		if result.Error != nil {
			accountWriteError(w, http.StatusInternalServerError, "alerts_write_failed", "Failed to mark alerts read")
			return
		}
		marked = int(result.RowsAffected)
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true, "marked": marked})
}

// handleBackupKeyExportAlert records that a backup key was exported on this device.
// The server never sees the key; the app reports the export.
func (s *SyncServer) handleBackupKeyExportAlert(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	if !s.accountCheckRateLimit("alert-export:user:"+user.ID, accountAlertExportLimit, time.Minute) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	deviceID, _ := r.Context().Value("deviceID").(string)
	s.accountRecordAlert(user.ID, alertBackupKeyExported, s.accountSourceForDevice(deviceID))
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// accountRequestDeviceID returns the device id of the access token, or "" for an
// old-style token.
func accountRequestDeviceID(r *http.Request) string {
	deviceID, _ := r.Context().Value("deviceID").(string)
	return deviceID
}

// accountAlertSourceWithState adds the on or off state a two-factor alert names.
func accountAlertSourceWithState(source accountAlertSource, state string) accountAlertSource {
	source.State = state
	return source
}
