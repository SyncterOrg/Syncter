package resticops

import (
	"context"
	"fmt"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/restic/restic/pkg/client_adapter"
)

// SnapshotSummary is how the app's lists show one version.
func SnapshotSummary(snapshotID string, sn *client_adapter.Snapshot) map[string]any {
	excludes := sn.Excludes
	if excludes == nil {
		excludes = []string{}
	}
	data := map[string]any{
		"id":       snapshotID,
		"time":     sn.Time.Format("2006-01-02T15:04:05Z07:00"),
		"paths":    sn.Paths,
		"hostname": sn.Hostname,
		"username": sn.Username,
		"tags":     sn.Tags,
		"excludes": excludes,
	}
	// A snapshot that another restic program made may have no summary; omit the
	// keys so the app hides the file count and size instead of showing zero.
	if sn.Summary != nil {
		data["files"] = sn.Summary.TotalFilesProcessed
		data["size"] = sn.Summary.TotalBytesProcessed
	}
	return data
}

// SnapshotSummaries loads the versions with these IDs, in this order.
// unreadable is how many are left out because their own file is damaged. A
// version deleted since the IDs were listed is left out without counting.
// When the storage cannot be read it fails: a shorter list would look as if
// versions were gone.
func SnapshotSummaries(ctx context.Context, repo *client_adapter.Repository, snapshotIDs []string) (summaries []map[string]any, unreadable int, err error) {
	loaded := make([]map[string]any, len(snapshotIDs))
	var (
		mu       sync.Mutex
		wg       sync.WaitGroup
		firstErr error
	)
	// As many as the backend allows (restic's own snapshot loaders do the
	// same): on first load each snapshot is one request to the remote.
	sem := make(chan struct{}, max(4, int(repo.Connections())))
	for i, id := range snapshotIDs {
		parsed, err := client_adapter.ParseID(id)
		if err != nil {
			debuglog.Printf("[DEBUG SnapshotSummaries] not a snapshot: %q", id)
			continue
		}
		wg.Go(func() {
			sem <- struct{}{}
			defer func() { <-sem }()
			sn, err := client_adapter.LoadSnapshot(ctx, repo, parsed)
			if err == nil {
				loaded[i] = SnapshotSummary(id, sn)
				return
			}
			debuglog.Printf("[DEBUG SnapshotSummaries] skip snapshot=%q error=%v", id, err)
			mu.Lock()
			defer mu.Unlock()
			switch {
			case adapter.IsNotFound(err):
			case client_adapter.IsInvalidData(err):
				unreadable++
			case firstErr == nil:
				firstErr = fmt.Errorf("snapshot %s: %w", parsed.Str(), err)
			}
		})
	}
	wg.Wait()
	if firstErr != nil {
		return nil, unreadable, firstErr
	}
	summaries = make([]map[string]any, 0, len(loaded))
	for _, summary := range loaded {
		if summary != nil {
			summaries = append(summaries, summary)
		}
	}
	return summaries, unreadable, nil
}
