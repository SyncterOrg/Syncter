package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"log"
	"net/http"
	"os"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/clause"
)

// The rules for shares: an account agrees to them once, a person can block a sender and
// report a share, and the operator can turn off the sharing of an account.

// ShareBlock hides the shares that BlockedID makes for UserID.
type ShareBlock struct {
	UserID    string    `gorm:"primaryKey"`
	BlockedID string    `gorm:"primaryKey;index"`
	CreatedAt time.Time `json:"-"`
}

// ShareReport is what one person said about one share.
type ShareReport struct {
	ID         string    `gorm:"primaryKey"`
	ShareID    string    `gorm:"uniqueIndex:idx_share_reports_once"`
	ReporterID string    `gorm:"uniqueIndex:idx_share_reports_once"`
	OwnerID    string    `gorm:"index"`
	Reason     string    `gorm:"not null"`
	CreatedAt  time.Time `gorm:"index"`
}

const (
	// shareReportLimit is how many reports one account can send in an hour.
	shareReportLimit = 20
	// shareReportMailLimit is how many reports are mailed in an hour, from everybody
	// together: sign-in codes use the same mail account.
	shareReportMailLimit = 60
)

// shareReportReasons are the reasons a report can name, with their text in the mail.
var shareReportReasons = map[string]string{
	"spam":    "Spam or unwanted",
	"malware": "A virus or a scam",
	"illegal": "Illegal or abusive content",
	"other":   "Something else",
}

// shareAllowed says whether the account may make a share. It writes the error itself.
func shareAllowed(w http.ResponseWriter, owner *User) bool {
	if owner.SharingStoppedAt != nil {
		accountWriteError(w, http.StatusForbidden, "sharing_stopped", "Sharing is turned off for this account")
		return false
	}
	if owner.ShareTermsAt == nil {
		accountWriteError(w, http.StatusForbidden, "terms_required", "Agree to the terms of use before you share")
		return false
	}
	return true
}

// handleAcceptShareTerms records that the account agreed to the rules for shares.
func (s *SyncServer) handleAcceptShareTerms(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	if err := s.db.Model(&User{}).Where("id = ? AND share_terms_at IS NULL", user.ID).
		Update("share_terms_at", time.Now()).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not save your answer")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"accepted": true})
}

// sharersOf returns the addresses of everybody who shares with the account, by id, and
// which of them it blocked.
func (s *SyncServer) sharersOf(userID string) (emails map[string]string, blocked map[string]bool, err error) {
	var owners []User
	if err := s.db.Select("id", "email").
		Where("id IN (?)", s.db.Model(&Share{}).Select("owner_id").Where("recipient_id = ?", userID)).
		Find(&owners).Error; err != nil {
		return nil, nil, err
	}
	var blocks []ShareBlock
	if err := s.db.Where("user_id = ?", userID).Find(&blocks).Error; err != nil {
		return nil, nil, err
	}
	emails, blocked = map[string]string{}, map[string]bool{}
	for _, owner := range owners {
		emails[owner.ID] = owner.Email
	}
	for _, block := range blocks {
		blocked[block.BlockedID] = true
	}
	return emails, blocked, nil
}

// receivedShare loads the share in the path for somebody else than its owner: its
// recipient, or anybody for a public link. It writes the error itself.
func (s *SyncServer) receivedShare(w http.ResponseWriter, r *http.Request) (*User, *Share, bool) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return nil, nil, false
	}
	var share Share
	err := s.db.First(&share, "id = ?", r.PathValue("id")).Error
	if err != nil && !errors.Is(err, gorm.ErrRecordNotFound) {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not read share")
		return nil, nil, false
	}
	if err != nil || share.OwnerID == user.ID || (share.Kind == "account" && share.RecipientID != user.ID) {
		accountWriteError(w, http.StatusNotFound, "not_found", "Share not found")
		return nil, nil, false
	}
	return user, &share, true
}

// handleBlockSharer blocks the person who made the share in the path.
func (s *SyncServer) handleBlockSharer(w http.ResponseWriter, r *http.Request) {
	user, share, ok := s.receivedShare(w, r)
	if !ok {
		return
	}
	if share.Kind != "account" {
		// The list of blocked people would name who is behind a link.
		accountWriteError(w, http.StatusBadRequest, "invalid_kind", "Only the sender of a share made for you can be blocked")
		return
	}
	block := ShareBlock{UserID: user.ID, BlockedID: share.OwnerID, CreatedAt: time.Now()}
	if err := s.db.Clauses(clause.OnConflict{DoNothing: true}).Create(&block).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not block this person")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"id": share.OwnerID})
}

// handleListShareBlocks lists the people the account blocked.
func (s *SyncServer) handleListShareBlocks(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	var people []User
	if err := s.db.Select("id", "email").
		Where("id IN (?)", s.db.Model(&ShareBlock{}).Select("blocked_id").Where("user_id = ?", user.ID)).
		Order("email").Find(&people).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not list blocked people")
		return
	}
	result := make([]map[string]any, 0, len(people))
	for _, person := range people {
		result = append(result, map[string]any{"id": person.ID, "email": person.Email})
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"blocks": result})
}

// handleRemoveShareBlock unblocks the person in the path.
func (s *SyncServer) handleRemoveShareBlock(w http.ResponseWriter, r *http.Request) {
	user, ok := s.keysAccount(w, r)
	if !ok {
		return
	}
	if err := s.db.Delete(&ShareBlock{}, "user_id = ? AND blocked_id = ?", user.ID, r.PathValue("id")).Error; err != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not unblock this person")
		return
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"success": true})
}

// handleReportShare keeps a report about a share and mails it to the operator.
func (s *SyncServer) handleReportShare(w http.ResponseWriter, r *http.Request) {
	user, share, ok := s.receivedShare(w, r)
	if !ok {
		return
	}
	var req struct {
		Reason string `json:"reason"`
	}
	if err := json.NewDecoder(r.Body).Decode(&req); err != nil || shareReportReasons[req.Reason] == "" {
		accountWriteError(w, http.StatusBadRequest, "invalid_reason", "reason must be spam, malware, illegal or other")
		return
	}
	if !s.accountCheckRateLimit("share-report:"+user.ID, shareReportLimit, time.Hour) {
		accountWriteError(w, http.StatusTooManyRequests, "rate_limited", "Too many requests")
		return
	}
	report := ShareReport{ID: uuid.NewString(), ShareID: share.ID, ReporterID: user.ID, OwnerID: share.OwnerID, Reason: req.Reason, CreatedAt: time.Now()}
	saved := s.db.Clauses(clause.OnConflict{DoNothing: true}).Create(&report)
	if saved.Error != nil {
		accountWriteError(w, http.StatusInternalServerError, "db_error", "Could not send the report")
		return
	}
	// The same share again is one report.
	if saved.RowsAffected == 1 {
		s.mailShareReport(report, share, user.Email)
	}
	accountWriteJSON(w, http.StatusOK, map[string]any{"reported": true})
}

// mailShareReport tells the operator, at ABUSE_EMAIL, about a new report.
func (s *SyncServer) mailShareReport(report ShareReport, share *Share, reporter string) {
	to := strings.TrimSpace(os.Getenv("ABUSE_EMAIL"))
	if to == "" {
		log.Printf("[shares] report %s saved; set ABUSE_EMAIL to get reports by email", report.ID)
		return
	}
	if !s.accountCheckRateLimit("share-report-mail", shareReportMailLimit, time.Hour) {
		log.Printf("[shares] report %s saved, not mailed: too many reports in an hour", report.ID)
		return
	}
	var owner User
	if err := s.db.Select("email").First(&owner, "id = ?", share.OwnerID).Error; err != nil {
		log.Printf("[shares] read the owner for report %s failed: %v", report.ID, err)
		return
	}
	// The sender chose the file name, so it is quoted and stays on one line. The command
	// has the account's ID: an address can hold characters that a shell would run.
	body := strings.Join([]string{
		"Somebody reported a share.",
		"Reason: " + shareReportReasons[report.Reason],
		fmt.Sprintf("File: %q, %d bytes, kind %s", share.FilePath, share.Size, share.Kind),
		"Shared by: " + owner.Email,
		"Reported by: " + reporter,
		"Share: " + share.ID,
		"To turn off sharing for this account and end its shares, run on the server: syncter-server stop-sharing " + share.OwnerID,
	}, "\r\n\r\n")
	s.inBackground(func() {
		if err := s.accountSendAlert(to, "share_report", "Syncter: a share was reported", body); err != nil {
			log.Printf("[shares] mail report %s failed: %v", report.ID, err)
		}
	})
}

// runSharingCommand runs the operator's commands: stop-sharing and allow-sharing, each
// with the address or the ID of an account. It returns the exit code.
func runSharingCommand(db *gorm.DB, args []string) int {
	if len(args) != 2 || (args[0] != "stop-sharing" && args[0] != "allow-sharing") {
		fmt.Fprintln(os.Stderr, "usage: syncter-server stop-sharing <email or account ID> | allow-sharing <email or account ID>")
		return 2
	}
	user := &User{}
	var err error
	if strings.Contains(args[1], "@") {
		user, err = (&SyncServer{db: db}).accountFindUserByEmail(args[1])
	} else {
		err = db.First(user, "id = ?", args[1]).Error
	}
	if err != nil {
		fmt.Fprintf(os.Stderr, "find the account: %v\n", err)
		return 1
	}
	ended, err := setSharingStopped(db, user.ID, args[0] == "stop-sharing")
	if err != nil {
		fmt.Fprintf(os.Stderr, "change the account: %v\n", err)
		return 1
	}
	if args[0] == "stop-sharing" {
		fmt.Printf("Sharing is off for %s. %d active shares ended.\n", user.Email, ended)
	} else {
		fmt.Printf("Sharing is on for %s. Ended shares stay ended.\n", user.Email)
	}
	return 0
}

// setSharingStopped turns the sharing of an account off, which ends its shares, or on
// again. The clean-up removes the files a day later. It returns how many shares ended.
func setSharingStopped(db *gorm.DB, userID string, stopped bool) (int64, error) {
	if !stopped {
		return 0, db.Model(&User{}).Where("id = ?", userID).Update("sharing_stopped_at", nil).Error
	}
	var ended int64
	err := db.Transaction(func(tx *gorm.DB) error {
		now := time.Now()
		if err := tx.Model(&User{}).Where("id = ?", userID).Update("sharing_stopped_at", now).Error; err != nil {
			return err
		}
		result := tx.Model(&Share{}).Where("owner_id = ? AND revoked_at IS NULL", userID).Update("revoked_at", now)
		ended = result.RowsAffected
		return result.Error
	})
	return ended, err
}
