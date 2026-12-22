package resticops

import (
	"context"
	"errors"
	"fmt"
	"math"
	"sort"
	"strconv"
	"strings"

	"github.com/restic/restic/pkg/client_adapter"
)

// lock takes the lock the restic CLI takes for the same operation; see
// client_adapter.LockRepository.
func lock(ctx context.Context, repo *client_adapter.Repository, exclusive bool) (func(), context.Context, error) {
	unlock, lockedCtx, err := client_adapter.LockRepository(ctx, repo, exclusive)
	if err != nil && client_adapter.IsAlreadyLocked(err) {
		// A crashed or killed run leaves its lock behind. Restic removes only
		// locks it can prove stale (dead process on this host, or not
		// refreshed for 30 minutes), so a live lock is never broken. This
		// runs only after a conflict, so the normal path costs nothing.
		if n, rmErr := client_adapter.RemoveStaleRepositoryLocks(ctx, repo); rmErr == nil && n > 0 {
			unlock, lockedCtx, err = client_adapter.LockRepository(ctx, repo, exclusive)
		}
	}
	if err != nil {
		return nil, nil, &Error{Code: "REPO_LOCK_ERROR", Err: fmt.Errorf("failed to lock repository: %w", err)}
	}
	return unlock, lockedCtx, nil
}

// LockForBackup refreshes the index under a shared lock before the archiver
// uses it to deduplicate data. An earlier prune may have removed indexed blobs.
func LockForBackup(ctx context.Context, repo *client_adapter.Repository) (func(), context.Context, error) {
	unlock, lockedCtx, err := lock(ctx, repo, false)
	if err != nil {
		return nil, nil, err
	}
	if err := repo.LoadIndex(lockedCtx, nil); err != nil {
		unlock()
		return nil, nil, &Error{Code: "REPO_ERROR", Err: fmt.Errorf("refresh backup index: %w", err)}
	}
	return unlock, lockedCtx, nil
}

// LockForDelete takes the exclusive lock before the repository's files are
// deleted, so a backup or restore that runs on any device stops the deletion.
func LockForDelete(ctx context.Context, repo *client_adapter.Repository) (func(), context.Context, error) {
	return lock(ctx, repo, true)
}

// ============================================================================
// FORGET
// ============================================================================

// ForgetSnapshots removes the given snapshots. Every ID is validated before
// anything is deleted. On error, the IDs removed so far are returned too.
func ForgetSnapshots(ctx context.Context, repo *client_adapter.Repository, snapshotIDs []string) ([]string, error) {
	if len(snapshotIDs) == 0 {
		return nil, codef("INVALID_INPUT", "snapshot_ids is required")
	}
	ids := make([]client_adapter.ID, 0, len(snapshotIDs))
	for _, raw := range snapshotIDs {
		id, err := client_adapter.ParseID(strings.TrimSpace(raw))
		if err != nil {
			return nil, codef("INVALID_ID", "invalid snapshot id %q: %v", raw, err)
		}
		ids = append(ids, id)
	}

	unlock, ctx, err := lock(ctx, repo, true)
	if err != nil {
		return nil, err
	}
	defer unlock()

	forgotten := make([]string, 0, len(ids))
	for _, id := range ids {
		if err := client_adapter.RemoveSnapshot(ctx, repo, id); err != nil {
			return forgotten, codef("FORGET_ERROR", "forget snapshot %s: %v", id.String(), err)
		}
		forgotten = append(forgotten, id.String())
	}
	return forgotten, nil
}

// ValidateExpirePolicy rejects policies that would make ApplyPolicy select
// every snapshot for removal. Unknown or absent policy JSON decodes to zero
// values, so run this before opening the repository.
func ValidateExpirePolicy(p client_adapter.ExpirePolicy) error {
	if p.Last == 0 && p.Hourly == 0 && p.Daily == 0 && p.Weekly == 0 && p.Monthly == 0 && p.Yearly == 0 {
		return codef("EMPTY_POLICY", "empty retention policy: all keep counts are zero; refusing to forget snapshots")
	}
	return nil
}

// ForgetGroup is the policy decision for one snapshot group.
type ForgetGroup struct {
	GroupKey string   `json:"group_key"`
	Keep     []string `json:"keep"`
	Remove   []string `json:"remove"`
}

// ForgetPolicyResult describes what ForgetByPolicy kept and removed.
type ForgetPolicyResult struct {
	Groups  []ForgetGroup `json:"groups"`
	Removed []string      `json:"removed"`
	DryRun  bool          `json:"dry_run"`
}

// ForgetByPolicy applies a retention policy per snapshot group. With dryRun
// it only reports the decision and takes no lock. Unreadable snapshots are
// skipped (kept).
func ForgetByPolicy(ctx context.Context, repo *client_adapter.Repository, policy client_adapter.ExpirePolicy, groupBy client_adapter.SnapshotGroupByOptions, dryRun bool) (ForgetPolicyResult, error) {
	result := ForgetPolicyResult{Groups: []ForgetGroup{}, Removed: []string{}, DryRun: dryRun}
	if err := ValidateExpirePolicy(policy); err != nil {
		return result, err
	}
	if !dryRun {
		// Lock before listing so the policy is applied to the snapshot set
		// that actually exists while snapshots are removed.
		unlock, lockedCtx, err := lock(ctx, repo, true)
		if err != nil {
			return result, err
		}
		defer unlock()
		ctx = lockedCtx
	}

	var snapshots client_adapter.Snapshots
	err := client_adapter.ForAllSnapshots(ctx, repo, nil, func(_ client_adapter.ID, sn *client_adapter.Snapshot, loadErr error) error {
		if loadErr == nil {
			snapshots = append(snapshots, sn)
		}
		return nil
	})
	if err != nil {
		return result, codef("LIST_ERROR", "list snapshots: %v", err)
	}
	groups, _, err := client_adapter.GroupSnapshots(snapshots, groupBy)
	if err != nil {
		return result, codef("GROUP_ERROR", "group snapshots: %v", err)
	}

	keys := make([]string, 0, len(groups))
	for key := range groups {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	for _, key := range keys {
		keep, remove, _ := client_adapter.ApplyPolicy(groups[key], policy)
		group := ForgetGroup{GroupKey: key, Keep: make([]string, len(keep)), Remove: make([]string, len(remove))}
		for i, sn := range keep {
			group.Keep[i] = sn.ID().String()
		}
		for i, sn := range remove {
			group.Remove[i] = sn.ID().String()
			if !dryRun {
				if err := client_adapter.RemoveSnapshot(ctx, repo, *sn.ID()); err != nil {
					return result, codef("FORGET_ERROR", "forget %s: %v", sn.ID().String(), err)
				}
			}
		}
		result.Removed = append(result.Removed, group.Remove...)
		result.Groups = append(result.Groups, group)
	}
	return result, nil
}

// ============================================================================
// PRUNE
// ============================================================================

// DefaultPruneUnusedPercent is restic's default for --max-unused.
const DefaultPruneUnusedPercent = 5.0

// ParsePrunePercent accepts a bare number or a percentage ("5" or "5%"). An
// empty value means DefaultPruneUnusedPercent.
func ParsePrunePercent(raw string) (float64, error) {
	value := strings.TrimSpace(raw)
	if value == "" {
		return DefaultPruneUnusedPercent, nil
	}
	value = strings.TrimSpace(strings.TrimSuffix(value, "%"))
	percent, err := strconv.ParseFloat(value, 64)
	if err != nil || math.IsNaN(percent) || math.IsInf(percent, 0) || percent < 0 || percent > 100 {
		return 0, codef("INVALID_PERCENT", "invalid unused percent %q: expected a number between 0 and 100", raw)
	}
	return percent, nil
}

// PruneRequest configures Prune.
type PruneRequest struct {
	UnusedPercent       string
	DryRun              bool
	RepackCacheableOnly bool
	RepackUncompressed  bool
	MaxRepackBytes      uint64 // 0 means unlimited
	SmallPackBytes      uint64
}

// Validate checks the request without touching the repository.
func (r PruneRequest) Validate() error {
	if _, err := ParsePrunePercent(r.UnusedPercent); err != nil {
		return err
	}
	if r.RepackCacheableOnly && r.RepackUncompressed {
		return codef("INVALID_OPTIONS", "repack_cacheable_only and repack_uncompressed are mutually exclusive")
	}
	return nil
}

// PruneResult echoes the effective prune settings.
type PruneResult struct {
	DryRun              bool    `json:"dry_run"`
	UnusedPercent       float64 `json:"unused_percent"`
	RepackCacheableOnly bool    `json:"repack_cacheable_only"`
	RepackUncompressed  bool    `json:"repack_uncompressed"`
	SmallPackBytes      uint64  `json:"small_pack_bytes"`
}

// Prune removes unreferenced data. It takes an exclusive lock unless DryRun.
func Prune(ctx context.Context, repo *client_adapter.Repository, req PruneRequest) (PruneResult, error) {
	if err := req.Validate(); err != nil {
		return PruneResult{}, err
	}
	percent, _ := ParsePrunePercent(req.UnusedPercent)
	result := PruneResult{
		DryRun:              req.DryRun,
		UnusedPercent:       percent,
		RepackCacheableOnly: req.RepackCacheableOnly,
		RepackUncompressed:  req.RepackUncompressed,
		SmallPackBytes:      req.SmallPackBytes,
	}

	if !req.DryRun {
		unlock, lockedCtx, err := lock(ctx, repo, true)
		if err != nil {
			return result, err
		}
		defer unlock()
		ctx = lockedCtx
	}

	maxRepack := req.MaxRepackBytes
	if maxRepack == 0 {
		maxRepack = math.MaxUint64
	}
	opts := client_adapter.PruneOptions{
		DryRun:              req.DryRun,
		MaxRepackBytes:      maxRepack,
		SmallPackBytes:      req.SmallPackBytes,
		RepackCacheableOnly: req.RepackCacheableOnly,
		RepackUncompressed:  req.RepackUncompressed,
		MaxUnusedBytes: func(used uint64) uint64 {
			return uint64(float64(used) * percent / 100.0)
		},
	}
	printer := client_adapter.NewNoopPrinter()
	plan, err := client_adapter.PlanPrune(ctx, opts, repo, client_adapter.CollectUsedBlobs, printer)
	if err != nil {
		return result, &Error{Code: "PRUNE_PLAN_ERROR", Err: fmt.Errorf("prune plan failed: %w", err)}
	}
	if err := plan.Execute(ctx, printer); err != nil {
		return result, &Error{Code: "PRUNE_EXEC_ERROR", Err: fmt.Errorf("prune execute failed: %w", err)}
	}
	return result, nil
}

// ============================================================================
// CHECK
// ============================================================================

// CheckResult lists problems found by Check. Hints are non-fatal findings
// (for example duplicate index entries) that `repair index` resolves.
type CheckResult struct {
	Healthy  bool     `json:"healthy"`
	Errors   []string `json:"errors"`
	Hints    []string `json:"hints"`
	ReadData bool     `json:"read_data"`
}

// Check verifies the repository like `restic check` (optionally reading all
// pack data). It takes an exclusive lock and reloads the index under it: the
// in-memory index may be stale if another device pruned, which would report
// false "pack does not exist" errors.
func Check(ctx context.Context, repo *client_adapter.Repository, readData bool) (CheckResult, error) {
	result := CheckResult{Errors: []string{}, Hints: []string{}, ReadData: readData}
	unlock, ctx, err := lock(ctx, repo, true)
	if err != nil {
		return result, err
	}
	defer unlock()

	// trackUnused=false: nothing reports unused blobs, so do not pay for
	// tracking every blob reference.
	checker := client_adapter.NewChecker(repo, false)
	if err := client_adapter.CheckerLoadSnapshots(ctx, checker, nil); err != nil {
		return result, codef("CHECK_ERROR", "failed to load snapshots: %v", err)
	}

	hints, indexErrs := checker.LoadIndex(ctx, nil)
	for _, hint := range hints {
		result.Hints = append(result.Hints, hint.Error())
	}
	for _, err := range indexErrs {
		result.Errors = append(result.Errors, err.Error())
	}

	orphaned := 0
	collect := func(run func(chan<- error)) {
		errChan := make(chan error)
		go run(errChan) // closes errChan
		for err := range errChan {
			// Like `restic check`: packs no index references are left by an
			// interrupted backup. They waste space but damage nothing.
			var packErr *client_adapter.ErrPackMetadata
			if errors.As(err, &packErr) && packErr.Orphaned {
				orphaned++
				continue
			}
			result.Errors = append(result.Errors, err.Error())
		}
	}
	collect(func(ch chan<- error) { checker.Packs(ctx, ch) })
	collect(func(ch chan<- error) { client_adapter.CheckerStructure(ctx, checker, nil, ch) })
	if readData {
		collect(func(ch chan<- error) {
			checker.ReadPacks(ctx, func(packs map[client_adapter.ID]int64) map[client_adapter.ID]int64 { return packs },
				client_adapter.NewNoopPrinter(), ch)
		})
	}
	if ctx.Err() != nil {
		return result, ctx.Err()
	}
	if orphaned > 0 {
		result.Hints = append(result.Hints, fmt.Sprintf(
			"%d unused pack files were found, likely left by an interrupted backup. "+
				"This is non-critical: prune removes them.", orphaned))
	}
	result.Healthy = len(result.Errors) == 0
	return result, nil
}

// ============================================================================
// REWRITE
// ============================================================================

// SnapshotLoader loads a snapshot (callers may serve it from a cache).
type SnapshotLoader func(ctx context.Context, id client_adapter.ID) (*client_adapter.Snapshot, error)

// RewriteResult describes the snapshot created by Rewrite.
type RewriteResult struct {
	NewSnapshotID string
	ExcludedPaths []string
	FileCount     uint
	FileSize      uint64
}

// Rewrite creates a copy of a snapshot without excludePaths. The original
// is kept. It takes a non-exclusive lock (it only adds data).
func Rewrite(ctx context.Context, repo *client_adapter.Repository, snapshotID string, excludePaths []string, load SnapshotLoader) (RewriteResult, error) {
	if strings.TrimSpace(snapshotID) == "" {
		return RewriteResult{}, codef("INVALID_INPUT", "snapshot_id is required")
	}
	if len(excludePaths) == 0 {
		return RewriteResult{}, codef("INVALID_INPUT", "exclude_paths is required")
	}
	id, err := client_adapter.ParseID(strings.TrimSpace(snapshotID))
	if err != nil {
		return RewriteResult{}, codef("INVALID_ID", "invalid snapshot_id: %v", err)
	}
	if load == nil {
		load = func(ctx context.Context, id client_adapter.ID) (*client_adapter.Snapshot, error) {
			return client_adapter.LoadSnapshot(ctx, repo, id)
		}
	}

	unlock, ctx, err := lock(ctx, repo, false)
	if err != nil {
		return RewriteResult{}, err
	}
	defer unlock()

	sn, err := load(ctx, id)
	if err != nil {
		return RewriteResult{}, codef("LOAD_ERROR", "load snapshot: %v", err)
	}
	newID, size, err := client_adapter.RewriteSnapshot(ctx, repo, sn, excludePaths)
	if err != nil {
		return RewriteResult{}, codef("REWRITE_ERROR", "rewrite failed: %v", err)
	}
	return RewriteResult{
		NewSnapshotID: newID.String(),
		ExcludedPaths: excludePaths,
		FileCount:     size.FileCount,
		FileSize:      size.FileSize,
	}, nil
}
