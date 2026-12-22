//go:build !js

package engine

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strings"
	stdmutex "sync"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/filter"
)

type syncExclusion struct {
	rel   string
	isDir bool
}

// syncMatchers evaluates several side matchers; an entry is hidden when any
// side's rules exclude it (symmetric hiding for mirror/move/two-way).
type syncMatchers struct {
	list []*ignore.Matcher
}

func (m *syncMatchers) Excluded(rel string, isDir bool) bool {
	if m == nil {
		return false
	}
	for _, matcher := range m.list {
		if matcher != nil && matcher.Excluded(rel, isDir) {
			return true
		}
	}
	return false
}

// excludedSet is the union of relative paths hidden by rules on either side.
type excludedSet struct {
	files map[string]bool
	dirs  map[string]bool
}

func newExcludedSet() *excludedSet {
	return &excludedSet{files: map[string]bool{}, dirs: map[string]bool{}}
}

func (e *excludedSet) addAll(items []syncExclusion) {
	for _, item := range items {
		if item.rel == "" {
			continue
		}
		if item.isDir {
			e.dirs[item.rel] = true
		} else {
			e.files[item.rel] = true
		}
	}
}

func (e *excludedSet) matches(rel string) bool {
	if e.files[rel] || e.dirs[rel] {
		return true
	}
	for dir := rel; ; {
		index := strings.LastIndexByte(dir, '/')
		if index < 0 {
			return false
		}
		dir = dir[:index]
		if e.dirs[dir] {
			return true
		}
	}
}

// addFile hides one file for this plan. Skipped source files are added here
// so the rclone filter of the run hides them on both sides: they are never
// copied, moved or deleted while they cannot be read.
func (e *excludedSet) addFile(rel string) {
	if e == nil || rel == "" {
		return
	}
	e.files[rel] = true
}

// filterFiles removes every file hidden by the union rules (for example a
// file excluded only by the other side's ignore file).
func (e *excludedSet) filterFiles(files map[string]int64) map[string]int64 {
	if files == nil {
		return nil
	}
	for rel := range files {
		if e.matches(rel) {
			delete(files, rel)
		}
	}
	return files
}

// rcloneRules returns the minimal rclone filter rules hiding every excluded
// path. Exact regexps (via rclone's {{regexp}} glob escape) keep bracket and
// star characters in file names literal.
func (e *excludedSet) rcloneRules() []string {
	paths := make([]string, 0, len(e.files)+len(e.dirs))
	for rel := range e.files {
		paths = append(paths, rel)
	}
	for rel := range e.dirs {
		paths = append(paths, rel)
	}
	sort.Strings(paths)
	var rules []string
	covered := map[string]bool{}
	for _, rel := range paths {
		if covered[rel] {
			continue
		}
		// Skip a path already hidden by an excluded ancestor directory.
		hidden := false
		for dir := rel; ; {
			index := strings.LastIndexByte(dir, '/')
			if index < 0 {
				break
			}
			dir = dir[:index]
			if e.dirs[dir] {
				hidden = true
				break
			}
		}
		if hidden {
			continue
		}
		quoted := regexp.QuoteMeta(rel)
		if e.dirs[rel] {
			// A trailing slash makes rclone install this as a directory rule
			// too, so the directory is pruned instead of walked and created
			// or removed as an empty folder.
			rules = append(rules, "- /{{"+quoted+"}}/")
			covered[rel] = true
			// Any later path under this directory is covered by this rule.
			for _, other := range paths {
				if strings.HasPrefix(other, rel+"/") {
					covered[other] = true
				}
			}
		} else {
			rules = append(rules, "- /{{"+quoted+"}}")
		}
	}
	return rules
}

// syncIgnoreProblemsCap matches the backup cap (resticops maxProblems): the
// list keeps the first 200 problems and problemCount keeps the exact total.
const syncIgnoreProblemsCap = 200

type warningCollector struct {
	mu           stdmutex.Mutex
	seen         map[string]bool
	warning      []string
	problemSeen  map[ignore.Problem]bool
	problems     []ignore.Problem
	problemTotal int
}

func newWarningCollector() *warningCollector {
	return &warningCollector{seen: map[string]bool{}, problemSeen: map[ignore.Problem]bool{}}
}

func (c *warningCollector) addProblem(problem ignore.Problem) {
	if problem.File == "" {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.problemSeen[problem] {
		return
	}
	c.problemSeen[problem] = true
	c.problemTotal++
	if len(c.problems) < syncIgnoreProblemsCap {
		c.problems = append(c.problems, problem)
	}
}

func (c *warningCollector) problemList() []ignore.Problem {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]ignore.Problem(nil), c.problems...)
}

// problemCount returns the exact number of distinct problems, including the
// ones past the reported-list cap.
func (c *warningCollector) problemCount() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.problemTotal
}

func (c *warningCollector) add(format string, args ...any) {
	msg := strings.TrimSpace(fmt.Sprintf(format, args...))
	if msg == "" {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.seen[msg] {
		return
	}
	c.seen[msg] = true
	c.warning = append(c.warning, msg)
}

func (c *warningCollector) list() []string {
	c.mu.Lock()
	defer c.mu.Unlock()
	return append([]string(nil), c.warning...)
}

func newLocalSyncTree(rootAbs string, warnings *warningCollector) ignore.Tree {
	cleaned := filepath.Clean(rootAbs)
	return ignore.Tree{
		RootAbs: cleaned,
		ReadFile: func(rel string) ([]byte, bool, error) {
			full := filepath.Join(cleaned, filepath.FromSlash(rel))
			info, err := os.Lstat(full)
			if err != nil {
				if os.IsNotExist(err) {
					return nil, false, nil
				}
				return nil, false, err
			}
			if info.IsDir() {
				return nil, false, nil
			}
			content, err := os.ReadFile(full)
			if err != nil {
				return nil, false, err
			}
			return content, true, nil
		},
		PathOf: func(rel string) string {
			return filepath.Join(cleaned, filepath.FromSlash(rel))
		},
		Warnf:    warnings.add,
		Problemf: warnings.addProblem,
	}
}

func newRemoteSyncTree(ctx context.Context, f fs.Fs, label string, warnings *warningCollector) ignore.Tree {
	return ignore.Tree{
		ReadFile: func(rel string) ([]byte, bool, error) {
			object, err := f.NewObject(ctx, rel)
			if err != nil {
				if errors.Is(err, fs.ErrorObjectNotFound) || errors.Is(err, fs.ErrorDirNotFound) || errors.Is(err, fs.ErrorIsDir) {
					return nil, false, nil
				}
				return nil, false, err
			}
			reader, err := object.Open(ctx)
			if err != nil {
				if errors.Is(err, fs.ErrorObjectNotFound) {
					return nil, false, nil
				}
				return nil, false, err
			}
			content, readErr := io.ReadAll(reader)
			_ = reader.Close()
			if readErr != nil {
				return nil, false, readErr
			}
			return content, true, nil
		},
		PathOf: func(rel string) string {
			if strings.TrimSpace(label) == "" {
				return rel
			}
			return strings.TrimRight(label, "/") + "/" + rel
		},
		Warnf:    warnings.add,
		Problemf: warnings.addProblem,
	}
}

type syncPrewalkResult struct {
	files map[string]int64
	// mtimes holds each collected file's modified time in Unix nanoseconds,
	// so the empty-side review can record it.
	mtimes      map[string]int64
	exclusions  []syncExclusion
	rawHasFiles bool
	// skipped lists the source files the probe could not read. They are also
	// in exclusions, so they stay hidden on both sides for this run.
	skipped []syncSkippedFile
}

// prewalkLocalSyncTree walks a local sync root, evaluating the ignore matcher
// on every entry and collecting only files the rules and legacy filter let
// through. Excluded directories are not descended into.
//
// probe, when not nil, is called for every regular file that passes the
// rules, with its absolute and root-relative path. A non-empty return marks
// the file skipped for this run: it is added to the exclusions (so it is
// hidden on both sides and never copied, moved or deleted) and to
// result.skipped for the report. Only the source walk gets a probe; a
// destination that cannot be written keeps failing the run.
func prewalkLocalSyncTree(
	ctx context.Context,
	root string,
	matcher *syncMatchers,
	baseFilter *filter.Filter,
	collectFiles bool,
	allowMissing bool,
	probe func(abs, rel string) string,
) (syncPrewalkResult, error) {
	result := syncPrewalkResult{}
	if collectFiles {
		result.files = map[string]int64{}
		result.mtimes = map[string]int64{}
	}
	rootInfo, err := os.Lstat(root)
	if err != nil {
		if allowMissing && os.IsNotExist(err) {
			return result, nil
		}
		return result, err
	}
	if !rootInfo.IsDir() {
		return result, nil
	}

	var walk func(abs, rel string) error
	walk = func(abs, rel string) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		dir, err := os.Open(abs)
		if err != nil {
			return err
		}
		defer dir.Close()
		for {
			names, readErr := dir.Readdirnames(1024)
			for _, name := range names {
				if err := ctx.Err(); err != nil {
					return err
				}
				childAbs := filepath.Join(abs, name)
				childRel := name
				if rel != "" {
					childRel = rel + "/" + name
				}
				info, statErr := os.Lstat(childAbs)
				if statErr != nil {
					return statErr
				}
				if info.Mode()&os.ModeSymlink != 0 {
					continue
				}
				if info.IsDir() {
					if matcher.Excluded(childRel, true) {
						result.exclusions = append(result.exclusions, syncExclusion{rel: childRel, isDir: true})
						// Assume an excluded folder contains raw files so an
						// empty-side guard cannot mistake it for an empty tree.
						result.rawHasFiles = true
						continue
					}
					if err := walk(childAbs, childRel); err != nil {
						return err
					}
					continue
				}
				if !info.Mode().IsRegular() {
					continue
				}
				result.rawHasFiles = true
				if childRel == ".stignore" {
					result.exclusions = append(result.exclusions, syncExclusion{rel: childRel, isDir: false})
					continue
				}
				if matcher.Excluded(childRel, false) {
					result.exclusions = append(result.exclusions, syncExclusion{rel: childRel, isDir: false})
					continue
				}
				if baseFilter != nil && !baseFilter.IncludeRemote(childRel) {
					continue
				}
				if probe != nil {
					if reason := probe(childAbs, childRel); reason != "" {
						result.exclusions = append(result.exclusions, syncExclusion{rel: childRel, isDir: false})
						result.skipped = append(result.skipped, syncSkippedFile{
							Abs: childAbs, Rel: childRel, Reason: reason,
						})
						continue
					}
				}
				if collectFiles {
					result.files[childRel] = info.Size()
					result.mtimes[childRel] = info.ModTime().UnixNano()
				}
			}
			if readErr == io.EOF {
				break
			}
			if readErr != nil {
				return readErr
			}
		}
		return nil
	}
	if err := walk(root, ""); err != nil {
		return result, err
	}
	return result, nil
}

// prewalkRemoteSyncTree is the remote-endpoint counterpart, listing through
// rclone's filesystem interface.
func prewalkRemoteSyncTree(
	ctx context.Context,
	f fs.Fs,
	matcher *syncMatchers,
	baseFilter *filter.Filter,
	collectFiles bool,
	allowMissing bool,
) (syncPrewalkResult, error) {
	result := syncPrewalkResult{}
	if collectFiles {
		result.files = map[string]int64{}
		result.mtimes = map[string]int64{}
	}
	var walk func(dir string) error
	walk = func(dir string) error {
		if err := ctx.Err(); err != nil {
			return err
		}
		entries, err := f.List(ctx, dir)
		if err != nil {
			if allowMissing && dir == "" && (errors.Is(err, fs.ErrorDirNotFound) || errors.Is(err, fs.ErrorObjectNotFound)) {
				return nil
			}
			return err
		}
		for _, entry := range entries {
			if err := ctx.Err(); err != nil {
				return err
			}
			rel := strings.TrimLeft(filepath.ToSlash(entry.Remote()), "/")
			if rel == "" {
				continue
			}
			if _, isDir := entry.(fs.Directory); isDir {
				if matcher.Excluded(rel, true) {
					result.exclusions = append(result.exclusions, syncExclusion{rel: rel, isDir: true})
					result.rawHasFiles = true
					continue
				}
				if err := walk(rel); err != nil {
					return err
				}
				continue
			}
			object, ok := entry.(fs.Object)
			if !ok {
				continue
			}
			result.rawHasFiles = true
			if rel == ".stignore" {
				result.exclusions = append(result.exclusions, syncExclusion{rel: rel, isDir: false})
				continue
			}
			if matcher.Excluded(rel, false) {
				result.exclusions = append(result.exclusions, syncExclusion{rel: rel, isDir: false})
				continue
			}
			if baseFilter != nil && !baseFilter.IncludeRemote(rel) {
				continue
			}
			if collectFiles {
				size := object.Size()
				if size < 0 {
					size = 0
				}
				result.files[rel] = size
				result.mtimes[rel] = object.ModTime(ctx).UnixNano()
			}
		}
		return nil
	}
	if err := walk(""); err != nil {
		return result, err
	}
	return result, nil
}

// buildSyncFilter parses generated ignore rules first (so they win over
// legacy rclone filters), then legacy filter rules, then the trash exclusion.
func buildSyncFilter(req *syncStartRequest, generated []string) (*filter.Filter, error) {
	parsedFilter, err := filter.NewFilter(nil)
	if err != nil {
		return nil, newSyncError(syncCodeInvalidFilter, "invalid filter configuration: %v", err)
	}
	for i, rule := range generated {
		if err := parsedFilter.AddRule(rule); err != nil {
			return nil, newSyncError(syncCodeInvalidFilter, "generated filter[%d] %q is invalid: %v", i, rule, err)
		}
	}
	for i, rule := range req.Filters {
		rule = strings.TrimSpace(rule)
		if rule == "" {
			continue
		}
		if err := parsedFilter.AddRule(rule); err != nil {
			return nil, newSyncError(syncCodeInvalidFilter, "filter[%d] %q is invalid: %v", i, rule, err)
		}
	}
	if trash := strings.TrimSpace(req.TrashPath); trash != "" {
		if strings.ContainsAny(trash, "\n\r") {
			return nil, newSyncError(syncCodeInvalidInput, "trash path must be a single line")
		}
		if err := parsedFilter.AddRule("- /" + strings.Trim(trash, "/") + "/**"); err != nil {
			return nil, newSyncError(syncCodeInvalidFilter, "trash filter is invalid: %v", err)
		}
	}
	return parsedFilter, nil
}
