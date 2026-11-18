package resticops

import (
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"github.com/restic/restic/pkg/client_adapter"
)

// maxWarnings caps how many distinct warnings a backup reports. An invalid
// pattern is reported for every path it is evaluated against.
const maxWarnings = 200

// Warnings collects distinct backup warnings. It is safe for concurrent use:
// restic reports pattern and archiver warnings from worker goroutines while
// the backup runs, not only while filters are built.
type Warnings struct {
	mu      sync.Mutex
	list    []string
	seen    map[string]struct{}
	dropped int
}

// Add records a warning once.
func (w *Warnings) Add(msg string) {
	w.mu.Lock()
	defer w.mu.Unlock()
	if _, dup := w.seen[msg]; dup {
		return
	}
	if w.seen == nil {
		w.seen = make(map[string]struct{})
	}
	w.seen[msg] = struct{}{}
	if len(w.list) >= maxWarnings {
		w.dropped++
		return
	}
	w.list = append(w.list, msg)
}

// Addf records a formatted warning once.
func (w *Warnings) Addf(format string, args ...any) { w.Add(fmt.Sprintf(format, args...)) }

// List returns the warnings recorded so far.
func (w *Warnings) List() []string {
	w.mu.Lock()
	defer w.mu.Unlock()
	out := append([]string(nil), w.list...)
	if w.dropped > 0 {
		out = append(out, fmt.Sprintf("%d more warnings were not shown", w.dropped))
	}
	return out
}

// TrimUniqueStrings trims values and drops empty and duplicate entries,
// keeping the first occurrence order.
func TrimUniqueStrings(values []string) []string {
	seen := make(map[string]struct{}, len(values))
	out := make([]string, 0, len(values))
	for _, value := range values {
		value = strings.TrimSpace(value)
		if value == "" {
			continue
		}
		if _, ok := seen[value]; ok {
			continue
		}
		seen[value] = struct{}{}
		out = append(out, value)
	}
	return out
}

// BackupFilterRequest is the user's backup selection.
type BackupFilterRequest struct {
	IncludePatterns      []string
	ExcludePatterns      []string
	ExcludePaths         []string
	ExcludeIfPresent     []string
	CaseInsensitiveMatch bool
	OneFileSystem        bool
	ExcludeLargerThan    string
}

// BackupFilterEnv supplies the filesystem-specific pieces. The zero value
// means the local filesystem.
type BackupFilterEnv struct {
	FS client_adapter.FileSystem
	// NormalizePaths converts exclude paths into the archiver's path form.
	NormalizePaths func([]string) ([]string, error)
	// RejectPaths rejects items at or below one of the normalized paths.
	RejectPaths func([]string) client_adapter.RejectByNameFunc
	// Warnings receives pattern warnings, including those raised later
	// while the backup runs.
	Warnings *Warnings
}

// BackupFilters are the archiver selectors plus the description recorded in
// the snapshot.
type BackupFilters struct {
	SelectByName     client_adapter.SelectByNameFunc
	Select           client_adapter.SelectFunc
	SnapshotExcludes []string
}

// NormalizeLocalPaths makes paths absolute and clean.
func NormalizeLocalPaths(values []string) ([]string, error) {
	paths := TrimUniqueStrings(values)
	out := make([]string, 0, len(paths))
	for _, value := range paths {
		absPath, err := filepath.Abs(value)
		if err != nil {
			return nil, err
		}
		out = append(out, filepath.Clean(absPath))
	}
	return out, nil
}

// RejectLocalPaths rejects items equal to or below one of paths.
func RejectLocalPaths(paths []string) client_adapter.RejectByNameFunc {
	normalized := make([]string, 0, len(paths))
	for _, p := range paths {
		normalized = append(normalized, filepath.Clean(p))
	}
	return func(item string) bool {
		candidate := filepath.Clean(item)
		for _, excluded := range normalized {
			if candidate == excluded || strings.HasPrefix(candidate, excluded+string(os.PathSeparator)) {
				return true
			}
		}
		return false
	}
}

// CombineSelectByNames selects an item only if every selector does.
func CombineSelectByNames(selectors []client_adapter.SelectByNameFunc) client_adapter.SelectByNameFunc {
	return func(item string) bool {
		for _, selector := range selectors {
			if selector != nil && !selector(item) {
				return false
			}
		}
		return true
	}
}

// BuildBackupFilters turns the user's selection into archiver selectors, the
// same way `restic backup` interprets --include/--exclude and friends.
func BuildBackupFilters(req BackupFilterRequest, targets []string, env BackupFilterEnv) (BackupFilters, error) {
	if env.FS == nil {
		env.FS = client_adapter.NewLocalFS()
	}
	if env.NormalizePaths == nil {
		env.NormalizePaths = NormalizeLocalPaths
	}
	if env.RejectPaths == nil {
		env.RejectPaths = RejectLocalPaths
	}
	if env.Warnings == nil {
		env.Warnings = &Warnings{}
	}
	warnf := env.Warnings.Addf

	var (
		selectByName []client_adapter.SelectByNameFunc
		rejectByName []client_adapter.RejectByNameFunc
		rejects      []client_adapter.RejectFunc
	)

	if include := TrimUniqueStrings(req.IncludePatterns); len(include) > 0 {
		match := client_adapter.IncludeByPattern(include, warnf)
		if req.CaseInsensitiveMatch {
			match = client_adapter.IncludeByInsensitivePattern(include, warnf)
		}
		selectByName = append(selectByName, client_adapter.CombineIncludeByNames([]client_adapter.IncludeByNameFunc{match}))
	}
	excludePatterns := TrimUniqueStrings(req.ExcludePatterns)
	if len(excludePatterns) > 0 {
		if req.CaseInsensitiveMatch {
			rejectByName = append(rejectByName, client_adapter.RejectByInsensitivePattern(excludePatterns, warnf))
		} else {
			rejectByName = append(rejectByName, client_adapter.RejectByPattern(excludePatterns, warnf))
		}
	}
	excludePaths, err := env.NormalizePaths(req.ExcludePaths)
	if err != nil {
		return BackupFilters{}, err
	}
	if len(excludePaths) > 0 {
		rejectByName = append(rejectByName, env.RejectPaths(excludePaths))
	}
	if len(rejectByName) > 0 {
		selectByName = append(selectByName, client_adapter.CombineRejectByNames(rejectByName))
	}

	if req.OneFileSystem {
		rejectByDevice, err := client_adapter.RejectByDevice(targets, env.FS)
		if err != nil {
			return BackupFilters{}, err
		}
		rejects = append(rejects, rejectByDevice)
	}
	if value := strings.TrimSpace(req.ExcludeLargerThan); value != "" {
		maxSize, err := client_adapter.ParseBytes(value)
		if err != nil {
			return BackupFilters{}, err
		}
		rejectBySize, err := client_adapter.RejectBySize(maxSize)
		if err != nil {
			return BackupFilters{}, err
		}
		rejects = append(rejects, rejectBySize)
	}
	excludeIfPresent := TrimUniqueStrings(req.ExcludeIfPresent)
	for _, spec := range excludeIfPresent {
		rejectIfPresent, err := client_adapter.RejectIfPresent(spec, warnf)
		if err != nil {
			return BackupFilters{}, err
		}
		rejects = append(rejects, rejectIfPresent)
	}

	// Record the effective selection in the snapshot, as restic does.
	excludes := append([]string(nil), excludePatterns...)
	for _, p := range excludePaths {
		excludes = append(excludes, "path:"+p)
	}
	for _, spec := range excludeIfPresent {
		excludes = append(excludes, "exclude-if-present:"+spec)
	}
	if req.OneFileSystem {
		excludes = append(excludes, "one-file-system")
	}
	if value := strings.TrimSpace(req.ExcludeLargerThan); value != "" {
		excludes = append(excludes, "exclude-larger-than:"+value)
	}
	if req.CaseInsensitiveMatch && len(req.ExcludePatterns) > 0 {
		excludes = append(excludes, "exclude-patterns-case-insensitive")
	}

	return BackupFilters{
		SelectByName:     CombineSelectByNames(selectByName),
		Select:           client_adapter.CombineRejects(rejects),
		SnapshotExcludes: TrimUniqueStrings(excludes),
	}, nil
}
