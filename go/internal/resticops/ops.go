package resticops

import (
	"context"
	"errors"
	"fmt"
	"math"
	"path"
	"slices"
	"sort"
	"strconv"
	"strings"
	"sync/atomic"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/adapter"
	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/crash"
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
	if client_adapter.IsInvalidData(err) {
		return nil, nil, &Error{Code: "LOCK_DAMAGED", Err: errors.New(
			"a lock file of this backup is damaged; when no other device uses the backup, remove all locks and try again")}
	}
	if err != nil {
		return nil, nil, &Error{Code: "REPO_LOCK_ERROR", Err: fmt.Errorf("failed to lock repository: %w", err)}
	}
	return unlock, lockedCtx, nil
}

// RequireRepository checks that the storage still holds this repository. A
// repository that is kept open does not notice when its disk or share goes
// away and the empty mount folder stays: missing folders are created again,
// and a backup would go there without a key or config file, so that nobody
// can open it. It runs before the lock, which is the first file written.
func RequireRepository(ctx context.Context, repo *client_adapter.Repository) error {
	config, err := client_adapter.LoadConfig(ctx, repo)
	switch {
	case adapter.IsNotFound(err):
		return &Error{Code: "REPOSITORY_DOES_NOT_EXIST", Err: fmt.Errorf(
			"%w: its config file is missing; connect the drive or share and try again", client_adapter.ErrNoRepository)}
	case err != nil:
		return &Error{Code: "REPO_ERROR", Err: fmt.Errorf("check repository: %w", err)}
	case config.ID != repo.Config().ID:
		return codef("REPOSITORY_CHANGED", "another repository is stored at this location now; connect it again")
	}
	return nil
}

// Lock takes a repository lock (exclusive for work that deletes data) after
// checking that the repository is still there. Use the returned context for
// the locked work: it ends when the lock is lost.
func Lock(ctx context.Context, repo *client_adapter.Repository, exclusive bool) (func(), context.Context, error) {
	if err := RequireRepository(ctx, repo); err != nil {
		return nil, nil, err
	}
	return lock(ctx, repo, exclusive)
}

// lockWithIndex is Lock followed by an index reload. The index read when the
// repository was opened may miss data of other devices, and may list data
// that another device has cleaned up since.
func lockWithIndex(ctx context.Context, repo *client_adapter.Repository, exclusive bool) (func(), context.Context, error) {
	unlock, lockedCtx, err := Lock(ctx, repo, exclusive)
	if err != nil {
		return nil, nil, err
	}
	if err := repo.LoadIndex(lockedCtx, nil); err != nil {
		unlock()
		return nil, nil, &Error{Code: "REPO_ERROR", Err: fmt.Errorf("refresh index: %w", err)}
	}
	return unlock, lockedCtx, nil
}

// LockForBackup refreshes the index under a shared lock before the archiver
// uses it to deduplicate data. An earlier prune may have removed indexed blobs.
func LockForBackup(ctx context.Context, repo *client_adapter.Repository) (func(), context.Context, error) {
	return lockWithIndex(ctx, repo, false)
}

// LockForRead keeps clean-ups on every device away while much data is read (a
// restore, a download, the source of a copy). Storage that refuses the lock
// file because it is read only is read without a lock, as with
// `restic --no-lock`: nothing can be cleaned up there either.
func LockForRead(ctx context.Context, repo *client_adapter.Repository) (func(), context.Context, error) {
	unlock, lockedCtx, err := lockWithIndex(ctx, repo, false)
	if err == nil || Code(err, "") != "REPO_LOCK_ERROR" || !backend.IsReadOnly(err) {
		return unlock, lockedCtx, err
	}
	if err := repo.LoadIndex(ctx, nil); err != nil {
		return nil, nil, &Error{Code: "REPO_ERROR", Err: fmt.Errorf("refresh index: %w", err)}
	}
	return func() {}, ctx, nil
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

	unlock, ctx, err := Lock(ctx, repo, true)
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
// values, so run this before opening the repository. As in restic, -1 keeps
// all of a kind and other negative counts are invalid: they keep none.
func ValidateExpirePolicy(p client_adapter.ExpirePolicy) error {
	for _, count := range []int{p.Last, p.Hourly, p.Daily, p.Weekly, p.Monthly, p.Yearly} {
		if count < -1 {
			return codef("INVALID_POLICY", "invalid retention policy: a keep count must be 0 or more, or -1 to keep all")
		}
	}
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
	// UnreadableCount is how many snapshots could not be loaded. They are kept.
	UnreadableCount int `json:"unreadable_count"`
}

// ForgetFilter limits a policy to the snapshots of exactly one host and one
// set of paths, or to the ones named by their IDs.
type ForgetFilter struct {
	Host  string   `json:"host"`
	Paths []string `json:"paths"`
	IDs   []string `json:"ids"`
}

func (f *ForgetFilter) matches(sn *client_adapter.Snapshot) bool {
	if f == nil {
		return true
	}
	if len(f.IDs) > 0 {
		return slices.Contains(f.IDs, sn.ID().String())
	}
	return sn.Hostname == f.Host && slices.Equal(sortedUnique(sn.Paths), sortedUnique(f.Paths))
}

func sortedUnique(paths []string) []string {
	sorted := slices.Sorted(slices.Values(paths))
	return slices.Compact(sorted)
}

// ForgetByPolicy applies a retention policy per snapshot group. With dryRun
// it only reports the decision and takes no lock. Unreadable snapshots are
// skipped (kept). On error, the result says what was removed so far.
func ForgetByPolicy(ctx context.Context, repo *client_adapter.Repository, policy client_adapter.ExpirePolicy, groupBy client_adapter.SnapshotGroupByOptions, dryRun bool) (ForgetPolicyResult, error) {
	return ForgetByPolicyFor(ctx, repo, policy, groupBy, nil, dryRun)
}

// ForgetByPolicyFor is ForgetByPolicy for the snapshots a filter selects; nil
// selects all.
func ForgetByPolicyFor(ctx context.Context, repo *client_adapter.Repository, policy client_adapter.ExpirePolicy, groupBy client_adapter.SnapshotGroupByOptions, filter *ForgetFilter, dryRun bool) (ForgetPolicyResult, error) {
	result := ForgetPolicyResult{Groups: []ForgetGroup{}, Removed: []string{}, DryRun: dryRun}
	if err := ValidateExpirePolicy(policy); err != nil {
		return result, err
	}
	if !dryRun {
		// Lock before listing so the policy is applied to the snapshot set
		// that actually exists while snapshots are removed.
		unlock, lockedCtx, err := Lock(ctx, repo, true)
		if err != nil {
			return result, err
		}
		defer unlock()
		ctx = lockedCtx
	}

	var snapshots client_adapter.Snapshots
	err := client_adapter.ForAllSnapshots(ctx, repo, nil, func(_ client_adapter.ID, sn *client_adapter.Snapshot, loadErr error) error {
		if ctx.Err() != nil {
			return ctx.Err()
		}
		if loadErr != nil {
			result.UnreadableCount++
		} else if filter.matches(sn) {
			snapshots = append(snapshots, sn)
		}
		return nil
	})
	if err != nil {
		return result, codef("LIST_ERROR", "list snapshots: %w", err)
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
		}
		result.Groups = append(result.Groups, group)
		for _, sn := range remove {
			if !dryRun {
				if err := client_adapter.RemoveSnapshot(ctx, repo, *sn.ID()); err != nil {
					return result, codef("FORGET_ERROR", "forget %s: %w", sn.ID().String(), err)
				}
			}
			result.Removed = append(result.Removed, sn.ID().String())
		}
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

// indexReloadTimeout bounds the index reload after a prune. When it fails,
// the next reader or backup loads the index itself.
const indexReloadTimeout = 30 * time.Second

// PruneResult echoes the effective prune settings.
type PruneResult struct {
	DryRun              bool    `json:"dry_run"`
	UnusedPercent       float64 `json:"unused_percent"`
	RepackCacheableOnly bool    `json:"repack_cacheable_only"`
	RepackUncompressed  bool    `json:"repack_uncompressed"`
	SmallPackBytes      uint64  `json:"small_pack_bytes"`
}

// collectUsedBlobs is client_adapter.CollectUsedBlobs, but it stops when no
// version references anything although the index lists data. Every data file
// would count as unused and be deleted. A backup whose versions were all
// deleted looks the same as one whose version folder could not be listed.
func collectUsedBlobs(ctx context.Context, repo client_adapter.RepositoryInterface, used client_adapter.FindBlobSet) error {
	noted := &notedBlobSet{FindBlobSet: used}
	if err := client_adapter.CollectUsedBlobs(ctx, repo, noted); err != nil || noted.any.Load() {
		return err
	}
	packs, err := client_adapter.PackSizes(ctx, repo.(*client_adapter.Repository))
	if err != nil {
		return err
	}
	if len(packs) > 0 {
		return codef("PRUNE_NO_VERSIONS", "no version was found, but the backup holds data; nothing was deleted")
	}
	return nil
}

// notedBlobSet remembers whether anything was inserted.
type notedBlobSet struct {
	client_adapter.FindBlobSet
	any atomic.Bool
}

func (s *notedBlobSet) Insert(h client_adapter.BlobHandle) {
	s.any.Store(true)
	s.FindBlobSet.Insert(h)
}

// Prune removes unreferenced data. It takes an exclusive lock unless DryRun.
//
// It always reads the index again first. Data of another device that this
// index does not list would be deleted as unknown while that device's index
// still lists it, and its next backup would build on the deleted data.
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

	if req.DryRun {
		if err := repo.LoadIndex(ctx, nil); err != nil {
			return result, &Error{Code: "REPO_ERROR", Err: fmt.Errorf("refresh index: %w", err)}
		}
	} else {
		unlock, lockedCtx, err := lockWithIndex(ctx, repo, true)
		if err != nil {
			return result, err
		}
		defer unlock()
		ctx = lockedCtx
		// Restic drops its in-memory index at the end of a prune. This
		// repository stays open, so read the new one, also after a failure.
		defer func() {
			reloadCtx, cancel := context.WithTimeout(context.WithoutCancel(ctx), indexReloadTimeout)
			defer cancel()
			_ = repo.LoadIndex(reloadCtx, nil)
		}()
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
	plan, err := client_adapter.PlanPrune(ctx, opts, repo, collectUsedBlobs, printer)
	if err != nil {
		return result, &Error{Code: Code(err, "PRUNE_PLAN_ERROR"), Err: fmt.Errorf("prune plan failed: %w", err)}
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
	unlock, ctx, err := Lock(ctx, repo, true)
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
	var crashed error // a check that a panic stopped found nothing out
	collect := func(run func(chan<- error)) {
		errChan := make(chan error)
		ended := make(chan struct{})
		go func() {
			defer close(ended)
			defer crash.Catch("health check", &crashed)
			run(errChan) // closes errChan
		}()
		defer func() { <-ended }()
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
	if crashed != nil {
		return result, codef(crash.Code, "%s", crash.Message)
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

// versionPath is p as a version stores it: a slash first and none last, and
// /C/Users for a Windows C:\Users.
func versionPath(p string) string {
	if len(p) >= 2 && p[1] == ':' && (len(p) == 2 || p[2] == '\\' || p[2] == '/') {
		p = strings.ToUpper(p[:1]) + "/" + strings.ReplaceAll(p[2:], `\`, "/")
	}
	return path.Clean("/" + p)
}

// inVersion reports whether the tree root holds p, a versionPath.
func inVersion(ctx context.Context, repo *client_adapter.Repository, root client_adapter.ID, p string) (bool, error) {
	for _, name := range strings.Split(p[1:], "/") {
		if root.IsNull() {
			return false, nil
		}
		tree, err := client_adapter.LoadTree(ctx, repo, root)
		if err != nil {
			return false, err
		}
		at := slices.IndexFunc(tree.Nodes, func(node *client_adapter.Node) bool { return node.Name == name })
		if at < 0 {
			return false, nil
		}
		root = client_adapter.ID{}
		if sub := tree.Nodes[at].Subtree; sub != nil {
			root = *sub
		}
	}
	return true, nil
}

// Rewrite creates a copy of a snapshot without excludePaths. The original
// is kept. It takes a non-exclusive lock (it only adds data). A path that the
// snapshot does not have fails it with PATH_NOT_FOUND and saves nothing.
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

	// The index must be current: data this index still lists may have been
	// cleaned up, and the new version would build on it.
	unlock, ctx, err := lockWithIndex(ctx, repo, false)
	if err != nil {
		return RewriteResult{}, err
	}
	defer unlock()

	sn, err := load(ctx, id)
	if err != nil {
		return RewriteResult{}, codef("LOAD_ERROR", "load snapshot: %w", err)
	}
	var paths, missing []string
	for _, p := range excludePaths {
		full := versionPath(p)
		found := false
		if sn.Tree != nil {
			if found, err = inVersion(ctx, repo, *sn.Tree, full); err != nil {
				return RewriteResult{}, codef("LOAD_ERROR", "load snapshot: %w", err)
			}
		}
		if !found {
			missing = append(missing, p)
		}
		paths = append(paths, full)
	}
	if len(missing) > 0 {
		return RewriteResult{}, codef("PATH_NOT_FOUND", "Not in this version: %s", strings.Join(missing, ", "))
	}
	newID, size, err := client_adapter.RewriteSnapshot(ctx, repo, sn, paths)
	if err != nil {
		return RewriteResult{}, codef("REWRITE_ERROR", "rewrite failed: %w", err)
	}
	return RewriteResult{
		NewSnapshotID: newID.String(),
		ExcludedPaths: paths,
		FileCount:     size.FileCount,
		FileSize:      size.FileSize,
	}, nil
}
