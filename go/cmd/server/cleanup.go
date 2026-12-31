package main

import (
	"context"
	"log"
	"os"
	"path/filepath"
	"time"

	"gorm.io/gorm"
)

const (
	cleanupEvery = time.Hour
	// accessLogMaxAge is how long access_logs keeps an entry.
	accessLogMaxAge = 90 * 24 * time.Hour
	// codeMaxAge is how long an emailed code stays after it expired.
	codeMaxAge = 24 * time.Hour
	// alertMaxAge is how long an alert stays. The list shows only the newest ones.
	alertMaxAge = 365 * 24 * time.Hour
	// shareUploadMaxAge is how long a share may wait for its content. A share whose
	// upload never finished goes after that.
	shareUploadMaxAge = 24 * time.Hour
	// shareEndedMaxAge is how long the list still shows a share that was turned off or
	// has expired.
	shareEndedMaxAge = 24 * time.Hour
	// shareReportMaxAge is how long a report about a share stays.
	shareReportMaxAge = 365 * 24 * time.Hour
	// deletedDeviceMaxAge is how long the devices of a deleted account are still told to
	// wipe. A session lasts 30 days after its last use, but a computer that was off for
	// longer still asks when it is on again.
	deletedDeviceMaxAge = 180 * 24 * time.Hour
)

// startCleanup removes what is no longer needed, at once and then hourly, until ctx
// ends.
func (s *SyncServer) startCleanup(ctx context.Context) {
	go func() {
		ticker := time.NewTicker(cleanupEvery)
		defer ticker.Stop()
		for {
			s.cleanUp(time.Now())
			select {
			case <-ctx.Done():
				return
			case <-ticker.C:
			}
		}
	}()
}

func (s *SyncServer) cleanUp(now time.Time) {
	s.pruneLimits(now)
	s.pruneOAuthSessions(now)
	s.sweepAppleRevocations()
	s.sweepAccessLogs(now)
	s.sweepCodesAndAlerts(now)
	s.sweepDeletedDevices(now)
	s.sweepShares(now)
}

// sweepAccessLogs removes old entries.
func (s *SyncServer) sweepAccessLogs(now time.Time) {
	if err := s.db.Where("created_at < ?", now.Add(-accessLogMaxAge)).Delete(&AccessLog{}).Error; err != nil {
		log.Printf("[cleanup] remove old access log entries failed: %v", err)
	}
}

// sweepCodesAndAlerts removes emailed codes that no longer work and old alerts with
// their read marks.
func (s *SyncServer) sweepCodesAndAlerts(now time.Time) {
	if err := s.db.Where("expires_at < ?", now.Add(-codeMaxAge)).Delete(&AccountOTP{}).Error; err != nil {
		log.Printf("[cleanup] remove old codes failed: %v", err)
	}
	err := s.db.Transaction(func(tx *gorm.DB) error {
		old := tx.Model(&AccountAlert{}).Select("id").Where("created_at < ?", now.Add(-alertMaxAge))
		if err := tx.Where("alert_id IN (?)", old).Delete(&AccountAlertRead{}).Error; err != nil {
			return err
		}
		return tx.Where("created_at < ?", now.Add(-alertMaxAge)).Delete(&AccountAlert{}).Error
	})
	if err != nil {
		log.Printf("[cleanup] remove old alerts failed: %v", err)
	}
}

// sweepDeletedDevices removes the records of devices whose account was deleted long ago.
func (s *SyncServer) sweepDeletedDevices(now time.Time) {
	if err := s.db.Where("deleted_at < ?", now.Add(-deletedDeviceMaxAge)).Delete(&DeletedDevice{}).Error; err != nil {
		log.Printf("[cleanup] remove old deleted devices failed: %v", err)
	}
}

// sweepShares removes the files and rows of shares that ended or were never finished.
func (s *SyncServer) sweepShares(now time.Time) {
	var shares []Share
	err := s.db.Where("revoked_at < ? OR expires_at < ? OR (uploaded_at IS NULL AND created_at < ?)",
		now.Add(-shareEndedMaxAge), now.Add(-shareEndedMaxAge), now.Add(-shareUploadMaxAge)).Find(&shares).Error
	if err != nil {
		log.Printf("[cleanup] read ended shares failed: %v", err)
		return
	}
	for _, share := range shares {
		if err := os.Remove(filepath.Join(shareStorageDir(), share.ObjectName)); err != nil && !os.IsNotExist(err) {
			log.Printf("[cleanup] remove share file failed: %v", err)
			continue
		}
		if err := s.db.Delete(&share).Error; err != nil {
			log.Printf("[cleanup] remove share failed: %v", err)
		}
	}
	if err := s.db.Where("created_at < ?", now.Add(-shareReportMaxAge)).Delete(&ShareReport{}).Error; err != nil {
		log.Printf("[cleanup] remove old share reports failed: %v", err)
	}
	// Uploads that a stopped server left behind have no row.
	left, _ := filepath.Glob(filepath.Join(shareStorageDir(), "share-*.upload"))
	for _, path := range left {
		if info, err := os.Stat(path); err == nil && info.ModTime().Before(now.Add(-shareUploadMaxAge)) {
			_ = os.Remove(path)
		}
	}
}
