package resticops

import (
	"context"
	"fmt"

	"github.com/restic/restic/pkg/client_adapter"
)

// RepositoryStats summarises repository storage.
type RepositoryStats struct {
	// TotalSize is the deduplicated, compressed size of all pack files.
	TotalSize uint64
	// TotalFileCount is the file count of the most recent snapshot.
	TotalFileCount uint64
	// TotalBlobCount is the number of pack files.
	TotalBlobCount uint64
	// SnapshotsCount is the number of snapshots.
	SnapshotsCount int
	// TotalUncompressedSize sums DataAdded across snapshots (approximate
	// size before compression).
	TotalUncompressedSize uint64
	// CompressionSpaceSaving is the percentage saved by compression.
	CompressionSpaceSaving float64
	// CompressionRatio is uncompressed / compressed size.
	CompressionRatio float64
}

// Stats computes RepositoryStats. Pack sizes come from the loaded index, so
// no pack listing is needed (on providers without recursive listing that is
// one request per data/ subdirectory); snapshots are loaded in parallel and
// served from restic's local cache when it is enabled.
func Stats(ctx context.Context, repo *client_adapter.Repository) (*RepositoryStats, error) {
	stats := &RepositoryStats{}

	// The sizes come from the index, which a kept-open repository read when it opened.
	if err := reloadIndex(ctx, repo); err != nil {
		return nil, fmt.Errorf("load index: %w", err)
	}
	packs, err := client_adapter.PackSizes(ctx, repo)
	if err != nil {
		return nil, fmt.Errorf("compute pack sizes: %w", err)
	}
	for _, size := range packs {
		stats.TotalSize += uint64(size)
	}
	stats.TotalBlobCount = uint64(len(packs))

	var latest *client_adapter.Snapshot
	err = client_adapter.ForAllSnapshots(ctx, repo, nil, func(_ client_adapter.ID, sn *client_adapter.Snapshot, loadErr error) error {
		stats.SnapshotsCount++
		if client_adapter.IsInvalidData(loadErr) {
			return nil // a damaged version still counts as one
		}
		if loadErr != nil {
			return loadErr
		}
		if sn.Summary != nil {
			stats.TotalUncompressedSize += sn.Summary.DataAdded
		}
		if latest == nil || sn.Time.After(latest.Time) {
			latest = sn
		}
		return nil
	})
	if err != nil {
		return nil, fmt.Errorf("list snapshots: %w", err)
	}

	if latest != nil && latest.Summary != nil {
		stats.TotalFileCount = uint64(latest.Summary.TotalFilesProcessed)
	}
	if stats.TotalUncompressedSize > 0 && stats.TotalSize > 0 {
		stats.CompressionRatio = float64(stats.TotalUncompressedSize) / float64(stats.TotalSize)
		if stats.TotalUncompressedSize > stats.TotalSize {
			stats.CompressionSpaceSaving = (1 - float64(stats.TotalSize)/float64(stats.TotalUncompressedSize)) * 100
		}
	}
	return stats, nil
}
