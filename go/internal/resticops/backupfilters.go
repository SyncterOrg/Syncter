package resticops

import (
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/restic/restic/pkg/client_adapter"
)

// maxWarnings caps how many distinct warnings a backup reports. An invalid
// pattern is reported for every path it is evaluated against.
const (
	maxWarnings     = 200
	maxProblems     = 200
	maxSnapshotRule = 200
)

// Warnings collects distinct backup warnings. It is safe for concurrent use:
// restic reports pattern and archiver warnings from worker goroutines while
// the backup runs, not only while filters are built.
type Warnings struct {
	mu      sync.Mutex
	list    []string
	seen    map[string]struct{}
	dropped int

	problems     []ignore.Problem
	problemSeen  map[ignore.Problem]struct{}
	problemCount int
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

// AddProblem records a structured ignore-file problem once. Problems are
// reported separately from generic warnings so an ignore-file problem does
// not fail a backup that still saved its version.
func (w *Warnings) AddProblem(p ignore.Problem) {
	if p.File == "" {
		return
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	if w.problemSeen == nil {
		w.problemSeen = make(map[ignore.Problem]struct{})
	}
	if _, dup := w.problemSeen[p]; dup {
		return
	}
	w.problemSeen[p] = struct{}{}
	w.problemCount++
	if len(w.problems) >= maxProblems {
		return
	}
	w.problems = append(w.problems, p)
}

// Problems returns the structured ignore-file problems recorded so far. At
// most maxProblems entries are returned; ProblemCount keeps the exact total.
func (w *Warnings) Problems() []ignore.Problem {
	w.mu.Lock()
	defer w.mu.Unlock()
	return append([]ignore.Problem(nil), w.problems...)
}

// ProblemCount returns the exact number of distinct ignore-file problems
// recorded, including those past the reported-list cap.
func (w *Warnings) ProblemCount() int {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.problemCount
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
	ExcludeRules         ignore.Rules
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
	// Excludes returns the full snapshot descriptor list including the
	// ignore:<path> descriptors of ignore files actually read while the
	// backup walked (lazily discovered, capped at 200 + "ignore:+N more").
	Excludes func() []string
}

// NormalizeLocalPaths makes paths absolute and clean, and drops empty and
// duplicate ones. It keeps every name as it is: one may end in a space, and the
// folder of the same name without the space is another folder.
func NormalizeLocalPaths(values []string) ([]string, error) {
	out := make([]string, 0, len(values))
	for _, value := range values {
		if strings.TrimSpace(value) == "" {
			continue
		}
		absPath, err := filepath.Abs(value)
		if err != nil {
			return nil, err
		}
		if !slices.Contains(out, absPath) {
			out = append(out, absPath)
		}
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

func isMissingIgnoreFileError(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, os.ErrNotExist) {
		return true
	}
	return strings.Contains(strings.ToLower(err.Error()), "path not found")
}

// ignoreTree builds the ignore file reader for one chosen root through the
// same filesystem the archiver uses.
func ignoreTree(fsys client_adapter.FileSystem, root string, warnings *Warnings) ignore.Tree {
	tree := ignore.Tree{
		PathOf: func(rel string) string {
			return fsys.Join(root, filepath.FromSlash(rel))
		},
		Warnf:    warnings.Addf,
		Problemf: warnings.AddProblem,
	}
	if filepath.IsAbs(root) {
		tree.RootAbs = filepath.Clean(root)
	}
	tree.ReadFile = func(rel string) ([]byte, bool, error) {
		full := fsys.Join(root, filepath.FromSlash(rel))
		info, err := fsys.Lstat(full)
		if err != nil {
			if isMissingIgnoreFileError(err) {
				return nil, false, nil
			}
			return nil, false, err
		}
		if info.Mode.IsDir() {
			return nil, false, nil
		}
		file, err := fsys.OpenFile(full, 0, false)
		if err != nil {
			return nil, false, err
		}
		content, readErr := io.ReadAll(file)
		_ = file.Close()
		if readErr != nil {
			return nil, false, readErr
		}
		return content, true, nil
	}
	return tree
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

	// Picked Never back up paths are exact absolute exclusions; reject them
	// cheaply in SelectByName too. The ignore matcher still evaluates them
	// alongside patterns and ignore files in Select.
	if picked := ignore.PickedPathEntries(req.ExcludeRules); len(picked) > 0 {
		if normalized, normErr := env.NormalizePaths(picked); normErr == nil && len(normalized) > 0 {
			rejectByName = append(rejectByName, env.RejectPaths(normalized))
		}
	}
	if len(rejectByName) > 0 {
		selectByName = append(selectByName, client_adapter.CombineRejectByNames(rejectByName))
	}

	sourceMatcher := ignore.NewSourceMatcher(ignore.SourceMatcherOptions{
		Targets:   targets,
		Rules:     req.ExcludeRules,
		Clean:     env.FS.Clean,
		Separator: env.FS.Separator(),
		TreeFor: func(target string) ignore.Tree {
			return ignoreTree(env.FS, target, env.Warnings)
		},
		Warnf: warnf,
	})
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
	rejects = append(rejects, func(item string, fi *client_adapter.ExtendedFileInfo, _ client_adapter.FileSystem) bool {
		if fi == nil {
			return false
		}
		return sourceMatcher.Excluded(item, fi.Mode.IsDir())
	})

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
	for _, path := range req.ExcludeRules.PathEntries() {
		excludes = append(excludes, "never:path:"+path)
	}
	for _, pattern := range req.ExcludeRules.PatternEntries() {
		excludes = append(excludes, "never:pattern:"+pattern)
	}
	staticExcludes := TrimUniqueStrings(excludes)
	fullExcludes := func() []string {
		out := append([]string(nil), staticExcludes...)
		seen := make(map[string]struct{}, len(out))
		for _, value := range out {
			seen[value] = struct{}{}
		}
		var dynamic []string
		for _, path := range sourceMatcher.IgnoreDescriptors() {
			descriptor := "ignore:" + path
			if _, dup := seen[descriptor]; dup {
				continue
			}
			seen[descriptor] = struct{}{}
			dynamic = append(dynamic, descriptor)
		}
		remaining := maxSnapshotRule - len(out)
		if remaining < 0 {
			remaining = 0
		}
		if len(dynamic) <= remaining {
			return append(out, dynamic...)
		}
		out = append(out, dynamic[:remaining]...)
		out = append(out, fmt.Sprintf("ignore:+%d more", len(dynamic)-remaining))
		return out
	}

	return BackupFilters{
		SelectByName:     CombineSelectByNames(selectByName),
		Select:           client_adapter.CombineRejects(rejects),
		SnapshotExcludes: staticExcludes,
		Excludes:         fullExcludes,
	}, nil
}
