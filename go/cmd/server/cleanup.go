package main

import (
	"context"
	"log"
	"os"
	"path/filepath"
	"time"
)

const (
	cleanupEvery = time.Hour
	// accessLogMaxAge is how long access_logs keeps an entry.
	accessLogMaxAge = 90 * 24 * time.Hour
	// shareUploadMaxAge is how long a share may wait for its content. A share whose
	// upload never finished goes after that.
	shareUploadMaxAge = 24 * time.Hour
	// shareEndedMaxAge is how long the list still shows a share that was turned off or
	// has expired.
	shareEndedMaxAge = 24 * time.Hour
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
	s.sweepShares(now)
}

// sweepAccessLogs removes old entries. Earlier versions stored the internet address
// of each entry; those are cleared.
func (s *SyncServer) sweepAccessLogs(now time.Time) {
	if s.db.Migrator().HasColumn(&AccessLog{}, "ip") {
		if err := s.db.Exec("UPDATE access_logs SET ip = '' WHERE ip <> ''").Error; err != nil {
			log.Printf("[cleanup] clear addresses failed: %v", err)
		}
	}
	if err := s.db.Where("created_at < ?", now.Add(-accessLogMaxAge)).Delete(&AccessLog{}).Error; err != nil {
		log.Printf("[cleanup] remove old access log entries failed: %v", err)
	}
}

// sweepShares removes the files and rows of shares that ended or were never finished.
func (s *SyncServer) sweepShares(now time.Time) {
	var shares []Share
	err := s.db.Where("revoked_at < ? OR expires_at < ? OR (uploaded_at IS NULL AND size = 0 AND created_at < ?)",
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
	// Uploads that a stopped server left behind have no row.
	left, _ := filepath.Glob(filepath.Join(shareStorageDir(), "share-*.upload"))
	for _, path := range left {
		if info, err := os.Stat(path); err == nil && info.ModTime().Before(now.Add(-shareUploadMaxAge)) {
			_ = os.Remove(path)
		}
	}
}
