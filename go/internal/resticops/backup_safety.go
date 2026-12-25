package resticops

import (
	"context"
	"errors"
	"io"
	"os"
	"path/filepath"
	"strings"
	"sync"

	"github.com/restic/restic/pkg/client_adapter"
)

// Source issue reasons reported by backups and folder sync.
const (
	SourceReasonPermission = "permission"
	SourceReasonInUse      = "in_use"
	SourceReasonMissing    = "missing"
	SourceReasonOther      = "other"
	// SourceReasonLink marks a chosen source that is a symbolic link. A backup
	// of the link would hold no files, so the person chooses the folder itself.
	SourceReasonLink = "link"
)

// ErrSourceUnreadable aborts an archiver run when a chosen source failed.
var ErrSourceUnreadable = errors.New("source unreadable")

// MaxReportedSkippedFiles caps the skipped list sent to the UI; the count is
// always exact.
const MaxReportedSkippedFiles = 500

// SourceIssue is one path that could not be backed up, with a stable reason.
type SourceIssue struct {
	Path   string `json:"path"`
	Reason string `json:"reason"`
	// Target is what a chosen link points to; empty when that does not exist.
	Target string `json:"target,omitempty"`
}

// IsPermissionError reports whether err is an access or read-only permission
// failure on any supported platform.
func IsPermissionError(err error) bool {
	if err == nil {
		return false
	}
	if errors.Is(err, os.ErrPermission) {
		return true
	}
	return platformPermissionError(err)
}

// IsDiskFullError reports whether err is a no-space condition.
func IsDiskFullError(err error) bool {
	if err == nil {
		return false
	}
	return platformDiskFullError(err)
}

// WriteErrorCode maps a failed write to the response code: permission denied
// or disk full win over the fallback.
func WriteErrorCode(err error, fallback, permissionCode string) string {
	if IsPermissionError(err) {
		return permissionCode
	}
	if IsDiskFullError(err) {
		return "DISK_FULL"
	}
	return fallback
}

// ClassifySourceError maps an error to one of the four skipped-file reasons.
func ClassifySourceError(err error) string {
	switch {
	case err == nil:
		return SourceReasonOther
	}
	// Platform-specific busy/missing errors win over the broad permission
	// check: Windows sharing and lock violations are reported as in_use.
	if reason := platformSourceReason(err); reason != "" {
		return reason
	}
	switch {
	case IsPermissionError(err):
		return SourceReasonPermission
	case errors.Is(err, os.ErrNotExist):
		return SourceReasonMissing
	}
	return SourceReasonOther
}

// SkippedList collects skipped items per path, keeping the exact count while
// capping the reported entries. It is safe for concurrent use.
type SkippedList struct {
	mu      sync.Mutex
	seen    map[string]string
	order   []SourceIssue
	dropped int
}

func NewSkippedList() *SkippedList {
	return &SkippedList{seen: map[string]string{}}
}

func (s *SkippedList) Add(path, reason string) {
	if s == nil {
		return
	}
	if strings.TrimSpace(path) == "" {
		return
	}
	if reason == "" {
		reason = SourceReasonOther
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if _, ok := s.seen[path]; ok {
		return
	}
	s.seen[path] = reason
	if len(s.order) < MaxReportedSkippedFiles {
		s.order = append(s.order, SourceIssue{Path: path, Reason: reason})
	} else {
		s.dropped++
	}
}

func (s *SkippedList) AddError(path string, err error) {
	s.Add(path, ClassifySourceError(err))
}

func (s *SkippedList) Count() int {
	if s == nil {
		return 0
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return len(s.seen)
}

func (s *SkippedList) List() []SourceIssue {
	if s == nil {
		return []SourceIssue{}
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	return append([]SourceIssue{}, s.order...)
}

// SourcePreflight is the cheap check before a backup starts or saves a
// version. EmptySources lists chosen folders with no file at any depth;
// AllExcluded reports files that filters excluded completely.
type SourcePreflight struct {
	Unreadable   []SourceIssue
	EmptySources []string
	AllExcluded  bool
}

// AllEmpty reports that every chosen source is an empty folder.
func (p SourcePreflight) AllEmpty(targets []string) bool {
	return len(targets) > 0 && len(p.EmptySources) >= len(targets)
}

// EmptyStop reports whether the backup has nothing to save: every chosen
// folder is empty, or the filters exclude every file. Both stop with
// SOURCE_EMPTY and save no version (the stop screen shows
// "Nothing saved" for the filter case).
func (p SourcePreflight) EmptyStop(targets []string) (map[string]interface{}, string, bool) {
	emptySources := p.EmptySources
	if emptySources == nil {
		emptySources = []string{}
	}
	report := map[string]interface{}{
		"skipped_count": 0,
		"skipped":       []SourceIssue{},
		"empty_sources": emptySources,
	}
	if p.AllExcluded {
		report["all_excluded"] = true
		return report, "filters exclude every file in the selected folders", true
	}
	if p.AllEmpty(targets) {
		return report, "selected folders have no files: " + strings.Join(emptySources, ", "), true
	}
	return nil, "", false
}

func cleanItemPath(fsys client_adapter.FileSystem, path string) string {
	if fsys != nil {
		return fsys.Clean(path)
	}
	return filepath.Clean(path)
}

func sameItemPath(fsys client_adapter.FileSystem, a, b string) bool {
	return cleanItemPath(fsys, a) == cleanItemPath(fsys, b)
}

// IsBackupTarget reports whether item is exactly one of the chosen sources.
func IsBackupTarget(fsys client_adapter.FileSystem, item string, targets []string) bool {
	item = strings.TrimRight(cleanItemPath(fsys, item), "/")
	for _, target := range targets {
		if sameItemPath(fsys, item, strings.TrimRight(cleanItemPath(fsys, target), "/")) {
			return true
		}
	}
	return false
}

// CheckSourceReadable probes one chosen source cheaply: stat, then open (and
// for a folder read one entry) so a permission failure reported only on open
// or readdir is caught.
func CheckSourceReadable(fsys client_adapter.FileSystem, target string) (*SourceIssue, bool) {
	if fsys == nil {
		fsys = client_adapter.NewLocalFS()
	}
	info, err := fsys.Lstat(target)
	if err != nil {
		return &SourceIssue{Path: target, Reason: ClassifySourceError(err)}, false
	}
	if info.Mode&os.ModeSymlink != 0 {
		real, _ := filepath.EvalSymlinks(target) //nolint:errcheck // a broken link has no target to name
		return &SourceIssue{Path: target, Reason: SourceReasonLink, Target: real}, false
	}
	if info.Mode.IsDir() {
		f, err := fsys.OpenFile(target, client_adapter.O_DIRECTORY|client_adapter.O_NOFOLLOW, false)
		if err != nil {
			return &SourceIssue{Path: target, Reason: ClassifySourceError(err)}, true
		}
		_, err = f.Readdirnames(1)
		_ = f.Close()
		if err != nil && err != io.EOF {
			return &SourceIssue{Path: target, Reason: ClassifySourceError(err)}, true
		}
		return nil, true
	}
	f, err := fsys.OpenFile(target, client_adapter.O_NOFOLLOW, false)
	if err != nil {
		return &SourceIssue{Path: target, Reason: ClassifySourceError(err)}, false
	}
	_ = f.Close()
	return nil, false
}

// CheckSourcesReadable probes every chosen source and returns every issue,
// not only the first.
func CheckSourcesReadable(ctx context.Context, fsys client_adapter.FileSystem, targets []string) []SourceIssue {
	if fsys == nil {
		fsys = client_adapter.NewLocalFS()
	}
	issues := make([]SourceIssue, 0)
	for _, target := range targets {
		if ctx != nil && ctx.Err() != nil {
			return issues
		}
		if issue, _ := CheckSourceReadable(fsys, target); issue != nil {
			issues = append(issues, *issue)
		}
	}
	return issues
}

type sourceScan struct {
	rawFiles      bool
	selectedFiles bool
	unreadable    bool
	rootIssue     *SourceIssue
}

// inspectBackupSource walks one chosen source once. It stops at the first
// selected file while still descending filtered-out folders only far enough
// to learn whether any file exists there, so empty folders can be told apart
// from folders whose files were all excluded.
func inspectBackupSource(
	ctx context.Context,
	fsys client_adapter.FileSystem,
	target string,
	selectByName client_adapter.SelectByNameFunc,
	selectByInfo client_adapter.SelectFunc,
) (sourceScan, error) {
	var result sourceScan
	clean := func(p string) string { return cleanItemPath(fsys, p) }

	var walk func(item string, explicit, selected bool) (stop bool, err error)
	walk = func(item string, explicit, selected bool) (bool, error) {
		if ctx != nil && ctx.Err() != nil {
			return true, ctx.Err()
		}
		if !selected && result.rawFiles {
			// This subtree is filtered out and a raw file is already known.
			return false, nil
		}
		cleanPath := clean(item)
		if selected && !explicit && selectByName != nil && !selectByName(cleanPath) {
			selected = false
		}
		info, err := fsys.Lstat(item)
		if err != nil {
			if explicit {
				result.rootIssue = &SourceIssue{Path: item, Reason: ClassifySourceError(err)}
				return true, nil
			}
			result.unreadable = true
			return false, nil
		}
		if selected && !explicit && selectByInfo != nil && !selectByInfo(cleanPath, info, fsys) {
			selected = false
		}
		if !info.Mode.IsDir() {
			if info.Mode&os.ModeSocket != 0 {
				return false, nil
			}
			if explicit {
				f, err := fsys.OpenFile(item, client_adapter.O_NOFOLLOW, false)
				if err != nil {
					result.rootIssue = &SourceIssue{Path: item, Reason: ClassifySourceError(err)}
					return true, nil
				}
				_ = f.Close()
			}
			result.rawFiles = true
			if selected {
				result.selectedFiles = true
				return true, nil
			}
			return false, nil
		}
		dir, err := fsys.OpenFile(item, client_adapter.O_DIRECTORY|client_adapter.O_NOFOLLOW, false)
		if err != nil {
			if explicit {
				result.rootIssue = &SourceIssue{Path: item, Reason: ClassifySourceError(err)}
				return true, nil
			}
			result.unreadable = true
			return false, nil
		}
		defer dir.Close()
		for {
			names, err := dir.Readdirnames(1)
			for _, name := range names {
				child := fsys.Join(item, name)
				stop, childErr := walk(child, false, selected)
				if childErr != nil {
					return true, childErr
				}
				if stop {
					return true, nil
				}
			}
			if err == io.EOF {
				break
			}
			if err != nil {
				// An unreadable subfolder is skipped later by the archiver;
				// an unreadable chosen root stops the backup.
				if explicit {
					result.rootIssue = &SourceIssue{Path: item, Reason: ClassifySourceError(err)}
					return true, nil
				}
				result.unreadable = true
				break
			}
			if len(names) == 0 {
				break
			}
		}
		return false, nil
	}

	_, err := walk(target, true, true)
	if err != nil {
		return result, err
	}
	return result, nil
}

// InspectBackupSources checks all chosen sources: unreadable ones, genuinely
// empty folders (no file at any depth) and whether filters excluded every
// file. Each source is walked once and the walk stops at the first selected
// file.
func InspectBackupSources(
	ctx context.Context,
	fsys client_adapter.FileSystem,
	targets []string,
	selectByName client_adapter.SelectByNameFunc,
	selectByInfo client_adapter.SelectFunc,
) (SourcePreflight, error) {
	if fsys == nil {
		fsys = client_adapter.NewLocalFS()
	}
	result := SourcePreflight{Unreadable: []SourceIssue{}, EmptySources: []string{}}
	rawAny := false
	selectedAny := false
	for _, target := range targets {
		if ctx != nil && ctx.Err() != nil {
			return result, ctx.Err()
		}
		scan, err := inspectBackupSource(ctx, fsys, target, selectByName, selectByInfo)
		if err != nil {
			return result, err
		}
		if scan.rootIssue != nil {
			result.Unreadable = append(result.Unreadable, *scan.rootIssue)
			continue
		}
		if scan.rawFiles {
			rawAny = true
		}
		if scan.selectedFiles {
			selectedAny = true
		}
		if !scan.rawFiles && !scan.unreadable {
			result.EmptySources = append(result.EmptySources, target)
		}
	}
	result.AllExcluded = rawAny && !selectedAny && len(result.Unreadable) == 0
	return result, nil
}

// AppendSourceReport adds the skipped/empty fields shared by every backup
// response.
func AppendSourceReport(data map[string]interface{}, pre SourcePreflight, skipped *SkippedList) {
	if data == nil {
		return
	}
	data["skipped_count"] = skipped.Count()
	data["skipped"] = skipped.List()
	empty := pre.EmptySources
	if empty == nil {
		empty = []string{}
	}
	data["empty_sources"] = empty
	if pre.AllExcluded {
		data["all_excluded"] = true
	}
}

// HandleArchiverError classifies an archiver warning/error. A failure on a
// chosen source itself aborts the backup (returns the issue); a failure inside
// a readable source is skipped and recorded.
func HandleArchiverError(
	fsys client_adapter.FileSystem,
	file string,
	err error,
	targets []string,
	skipped *SkippedList,
) *SourceIssue {
	reason := ClassifySourceError(err)
	if IsBackupTarget(fsys, file, targets) {
		return &SourceIssue{Path: file, Reason: reason}
	}
	if skipped != nil {
		skipped.Add(file, reason)
	}
	return nil
}

// MergeSourceIssues combines issue lists, keeping the first reason per path.
func MergeSourceIssues(groups ...[]SourceIssue) []SourceIssue {
	seen := map[string]bool{}
	out := []SourceIssue{}
	for _, group := range groups {
		for _, issue := range group {
			if issue.Path == "" || seen[issue.Path] {
				continue
			}
			seen[issue.Path] = true
			out = append(out, issue)
		}
	}
	return out
}

// DescribeUnreadable formats every unreadable source for an error message.
func DescribeUnreadable(issues []SourceIssue) string {
	parts := make([]string, 0, len(issues))
	for _, issue := range issues {
		reason := issue.Reason
		if reason == SourceReasonLink {
			reason = "a link to something that does not exist"
			if issue.Target != "" {
				reason = "a link; choose " + issue.Target + " instead"
			}
		}
		parts = append(parts, issue.Path+" ("+reason+")")
	}
	return strings.Join(parts, ", ")
}

// ProbeLocalReadable checks a local path with the OS directly, avoiding
// backends that turn permission errors into empty listings.
func ProbeLocalReadable(path string) *SourceIssue {
	if strings.TrimSpace(path) == "" {
		return &SourceIssue{Path: path, Reason: SourceReasonMissing}
	}
	info, err := os.Lstat(path)
	if err != nil {
		return &SourceIssue{Path: path, Reason: ClassifySourceError(err)}
	}
	if info.IsDir() {
		f, err := os.Open(path)
		if err != nil {
			return &SourceIssue{Path: path, Reason: ClassifySourceError(err)}
		}
		_, err = f.Readdirnames(1)
		_ = f.Close()
		if err != nil && err != io.EOF {
			return &SourceIssue{Path: path, Reason: ClassifySourceError(err)}
		}
		return nil
	}
	f, err := os.Open(path)
	if err != nil {
		return &SourceIssue{Path: path, Reason: ClassifySourceError(err)}
	}
	_ = f.Close()
	return nil
}

// ProbeLocalWritable verifies a local directory can be created/written by
// creating and removing a temporary probe file. A missing destination probes
// its nearest existing parent.
func ProbeLocalWritable(path string) error {
	if strings.TrimSpace(path) == "" {
		return os.ErrInvalid
	}
	dir := filepath.Clean(path)
	info, err := os.Stat(dir)
	if err != nil {
		if !os.IsNotExist(err) {
			return err
		}
		// Find the nearest existing ancestor that must allow the directory
		// below it to be created.
		for {
			parent := filepath.Dir(dir)
			if parent == dir || parent == "." || parent == string(filepath.Separator) {
				break
			}
			dir = parent
			info, err = os.Stat(dir)
			if err == nil {
				break
			}
			if !os.IsNotExist(err) {
				return err
			}
		}
		if err != nil {
			return err
		}
	}
	if !info.IsDir() {
		return os.ErrInvalid
	}
	f, err := os.CreateTemp(dir, ".syncter-write-probe-*")
	if err != nil {
		return err
	}
	name := f.Name()
	_ = f.Close()
	_ = os.Remove(name)
	return nil
}
