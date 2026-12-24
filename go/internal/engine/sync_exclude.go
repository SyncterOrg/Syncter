//go:build !js

package engine

import (
	"context"
	"errors"
	"fmt"
	"io"
	"os"
	"path"
	"path/filepath"
	"runtime"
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
	// trash is the root-relative trash folder. An encrypted destination keeps
	// its trash inside its own root; those files belong to no side, so a walk
	// neither lists them nor takes them as a sign that the side has files.
	trash string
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

func (m *syncMatchers) isTrash(rel string) bool {
	return m != nil && m.trash != "" && rel == m.trash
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
// so the run hides them on both sides: they are never copied, moved or deleted
// while they cannot be read.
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

// syncPlanFs is one side of a plan as rclone sees it: the excluded paths are
// left out of every listing. One rclone filter rule per path would do the same,
// but each listed file runs through every rule, which takes minutes in a big
// folder.
type syncPlanFs struct {
	fs.Fs
	hidden   *excludedSet
	root     string // stands in for a root too long for bisync's file names; "" keeps the real one
	features fs.Features
}

func newSyncPlanFs(f fs.Fs, hidden *excludedSet) *syncPlanFs {
	p := &syncPlanFs{Fs: f, hidden: hidden, features: *f.Features()}
	if list := p.features.ListR; list != nil {
		p.features.ListR = func(ctx context.Context, dir string, callback fs.ListRCallback) error {
			return list(ctx, dir, p.visibleOnly(callback))
		}
	}
	if list := p.features.ListP; list != nil {
		p.features.ListP = func(ctx context.Context, dir string, callback fs.ListRCallback) error {
			return list(ctx, dir, p.visibleOnly(callback))
		}
	}
	// Moving a whole folder at once would take the hidden files along.
	p.features.DirMove = nil
	return p
}

func (p *syncPlanFs) Features() *fs.Features { return &p.features }

func (p *syncPlanFs) Root() string {
	if p.root != "" {
		return p.root
	}
	return p.Fs.Root()
}

func (p *syncPlanFs) List(ctx context.Context, dir string) (fs.DirEntries, error) {
	entries, err := p.Fs.List(ctx, dir)
	return p.visible(entries), err
}

func (p *syncPlanFs) visibleOnly(callback fs.ListRCallback) fs.ListRCallback {
	return func(entries fs.DirEntries) error { return callback(p.visible(entries)) }
}

func (p *syncPlanFs) visible(entries fs.DirEntries) fs.DirEntries {
	if len(p.hidden.files) == 0 && len(p.hidden.dirs) == 0 {
		return entries
	}
	kept := make(fs.DirEntries, 0, len(entries))
	for _, entry := range entries {
		if !p.hidden.matches(entry.Remote()) {
			kept = append(kept, entry)
		}
	}
	return kept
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
// on every entry and collecting only files the rules and the rclone filter let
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
	// The folder the person chose may itself be a link, which rclone follows. Links inside
	// it are left out.
	rootInfo, err := os.Stat(root)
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
			// A folder that went away during the walk is gone, not unreadable.
			if rel != "" && os.IsNotExist(err) {
				return nil
			}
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
					if os.IsNotExist(statErr) {
						continue
					}
					return statErr
				}
				if info.Mode()&os.ModeSymlink != 0 {
					continue
				}
				if info.IsDir() {
					if matcher.isTrash(childRel) {
						continue
					}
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
				if real, ok := cloudPlaceholder(name); ok && !matcher.Excluded(path.Join(rel, real), false) {
					return fmt.Errorf("%q is only in iCloud: download the folder first, then sync again", real)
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
			// Linux answers "not exist" for the rest of a folder that went away
			// while it was read.
			if readErr == io.EOF || (rel != "" && os.IsNotExist(readErr)) {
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

// cloudPlaceholder returns the name of the file that name stands for. Up to iOS 16
// and macOS 13, a file that is only in iCloud is ".name.icloud" on the device: to a
// sync the file itself looks deleted.
func cloudPlaceholder(name string) (real string, ok bool) {
	if runtime.GOOS != "darwin" && runtime.GOOS != "ios" {
		return "", false
	}
	real, ok = strings.CutSuffix(name, ".icloud")
	if !ok || len(real) < 2 || real[0] != '.' {
		return "", false
	}
	return real[1:], true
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
			// Below the root, a folder that is not there went away during the walk.
			if (allowMissing || dir != "") && (errors.Is(err, fs.ErrorDirNotFound) || errors.Is(err, fs.ErrorObjectNotFound)) {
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
				if matcher.isTrash(rel) {
					continue
				}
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

// unfinishedItems names the hidden files and folders in which a restore or a
// copy that is still running builds its result.
const unfinishedItems = ".syncter-*.partial"

// buildSyncFilter leaves out unfinished items, then what the pair's
// rclone filter rules name, then the trash.
func buildSyncFilter(req *syncStartRequest) (*filter.Filter, error) {
	parsedFilter, err := filter.NewFilter(nil)
	if err != nil {
		return nil, newSyncError(syncCodeInvalidFilter, "invalid filter configuration: %v", err)
	}
	for _, rule := range []string{"- " + unfinishedItems, "- " + unfinishedItems + "/**"} {
		if err := parsedFilter.AddRule(rule); err != nil {
			return nil, err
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
