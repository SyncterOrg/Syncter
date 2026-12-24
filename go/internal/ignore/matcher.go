package ignore

import (
	"path/filepath"
	"strings"
	"sync"
)

const (
	ignoreFileGitignore = ".gitignore"
	ignoreFileStignore  = ".stignore"
	ignoreFileSyncter   = ".syncterignore"
)

type dirIgnore struct {
	gitRules     []gitRule
	stRules      []stRule
	syncterRules []gitRule
}

// Matcher evaluates the rules for one chosen root. It is safe for concurrent
// use; parsed ignore files are cached for the lifetime of the matcher (one
// backup or folder-sync run).
type Matcher struct {
	rules     Rules
	typed     []gitRule
	picked    []string
	pickedAll bool
	tree      Tree
	mu        sync.Mutex
	dirs      map[string]*dirIgnore
	ruleSum   int
	tooMany   bool
	desc      []string
	descSeen  map[string]struct{}
}

// NewMatcher builds a matcher for one root. extraPickedRel adds relative
// picked paths, used to apply source-side kind:path entries to a destination
// root (folder sync).
func NewMatcher(rules Rules, tree Tree, extraPickedRel []string) *Matcher {
	m := &Matcher{
		rules:    rules,
		tree:     tree,
		dirs:     map[string]*dirIgnore{},
		descSeen: map[string]struct{}{},
	}
	m.picked = PickedRelativePaths(rules, tree.RootAbs)
	if tree.RootAbs != "" && filepath.IsAbs(tree.RootAbs) {
		rootCleaned := filepath.Clean(normalizeMatchText(tree.RootAbs))
		for _, entry := range rules.PathEntries() {
			if !filepath.IsAbs(entry) && !looksLikeWindowsAbs(entry) {
				continue
			}
			cleaned := filepath.Clean(filepath.FromSlash(normalizeMatchText(entry)))
			if cleaned == rootCleaned {
				m.pickedAll = true
				continue
			}
			// A picked folder that contains the chosen root excludes every
			// item inside it, as the backup path rejector does.
			if rel, err := filepath.Rel(cleaned, rootCleaned); err == nil &&
				rel != ".." && !strings.HasPrefix(rel, ".."+string(filepath.Separator)) {
				m.pickedAll = true
			}
		}
	}
	for _, extra := range extraPickedRel {
		normalized := normalizeRel(normalizeMatchText(extra))
		if normalized == "" {
			continue
		}
		m.picked = appendUnique(m.picked, normalized)
	}
	for _, pattern := range rules.PatternEntries() {
		rule, ok, err := parseGitPatternLine(pattern, nil)
		if err != nil {
			tree.warnf("ignore pattern %q: %v", pattern, err)
			continue
		}
		if !ok {
			continue
		}
		m.typed = append(m.typed, rule)
	}
	return m
}

func appendUnique(values []string, value string) []string {
	for _, existing := range values {
		if existing == value {
			return values
		}
	}
	return append(values, value)
}

// RootAbs returns the absolute root path used to map picked paths.
func (m *Matcher) RootAbs() string { return m.tree.RootAbs }

// IgnoreDescriptors returns ignore:<path> descriptors for every ignore file
// read and applied, in discovery order, without duplicates.
func (m *Matcher) IgnoreDescriptors() []string {
	m.mu.Lock()
	defer m.mu.Unlock()
	return append([]string(nil), m.desc...)
}

func (m *Matcher) addDescriptorLocked(rel string) {
	full := m.tree.pathOf(rel)
	if full == "" {
		return
	}
	if _, ok := m.descSeen[full]; ok {
		return
	}
	m.descSeen[full] = struct{}{}
	m.desc = append(m.desc, full)
}

// readIgnoreFileLocked reads one ignore file and records its descriptor when
// it exists and could be read. Caller holds m.mu.
func (m *Matcher) readIgnoreFileLocked(rel string) ([]byte, bool, error) {
	if m.tree.ReadFile == nil {
		return nil, false, nil
	}
	data, exists, err := m.tree.ReadFile(rel)
	if err != nil {
		return nil, false, err
	}
	if !exists {
		return nil, false, nil
	}
	m.addDescriptorLocked(rel)
	return data, true, nil
}

// Excluded reports whether rel (slash path relative to the root) is excluded.
// isDir is true for directories. The chosen root itself (rel "") is never
// excluded.
func (m *Matcher) Excluded(rel string, isDir bool) bool {
	rel = normalizeRel(rel)
	if rel == "" {
		return false
	}
	if m.pickedAll {
		return true
	}
	matchRel := normalizeMatchText(rel)
	for _, picked := range m.picked {
		if matchRel == picked || strings.HasPrefix(matchRel, picked+"/") {
			return true
		}
	}
	parts := strings.Split(rel, "/")
	// Parent directories hold the ignore files that can apply to this item.
	dirs := make([]*dirIgnore, len(parts))
	m.mu.Lock()
	for depth := 0; depth < len(parts); depth++ {
		dirRel := strings.Join(parts[:depth], "/")
		dirs[depth] = m.loadDirLocked(dirRel)
	}
	m.mu.Unlock()

	stRules := dirs[0].stRules
	stRule := len(stRules) // the .stignore rule that covers the path so far
	opened := false        // inside a folder that .stignore excludes but may bring parts of back
	for i := 1; i <= len(parts); i++ {
		prefix := normalizeMatchText(strings.Join(parts[:i], "/"))
		prefixIsDir := i < len(parts) || isDir
		stRule = firstStRule(stRules, stRule, prefix, prefixIsDir)
		excluded, byStignore := true, true
		if !opened || stRules[stRule].include {
			opened = false
			excluded, byStignore = m.evaluate(dirs[:i], prefix, prefixIsDir, stRule)
		}
		if !excluded {
			continue
		}
		// Git never descends into an excluded directory, so nothing below it can be
		// re-included. Syncthing does when a "!" rule reaches into it.
		if !byStignore || !prefixIsDir || !includedBelow(stRules[:stRule], prefix) {
			return true
		}
		opened = true
	}
	return false
}

// evaluate reports whether the rules exclude prefix, the last matching source winning,
// and whether that source is .stignore. stRule is the .stignore rule that covers prefix.
func (m *Matcher) evaluate(dirs []*dirIgnore, prefix string, isDir bool, stRule int) (excluded, byStignore bool) {
	parts := strings.Split(prefix, "/")
	apply := func(ok, include bool) {
		if ok {
			excluded, byStignore = !include, false
		}
	}
	for depth, dir := range dirs {
		if dir == nil {
			continue
		}
		apply(matchGitRules(dir.gitRules, parts, isDir))
		if depth == 0 && stRule < len(dir.stRules) {
			excluded, byStignore = !dir.stRules[stRule].include, true
		}
		apply(matchGitRules(dir.syncterRules, parts, isDir))
	}
	apply(matchGitRules(m.typed, parts, isDir))
	return excluded, byStignore
}

// loadDirLocked loads and caches the ignore files of one directory. Caller
// holds m.mu.
func (m *Matcher) loadDirLocked(dirRel string) *dirIgnore {
	if cached, ok := m.dirs[dirRel]; ok {
		return cached
	}
	state := &dirIgnore{}
	domain := normalizedDomain(splitPath(dirRel))
	if m.rules.FollowsGitignore() {
		state.gitRules = m.loadGitIgnoreLocked(joinSlash(dirRel, ignoreFileGitignore), domain)
	}
	if dirRel == "" && m.rules.FollowsStignore() {
		content, ok, err := m.readIgnoreFileLocked(ignoreFileStignore)
		if err != nil {
			m.tree.problemf(Problem{File: m.tree.pathOf(ignoreFileStignore), Kind: ProblemUnreadable})
		} else if ok {
			state.stRules = m.parseStignore(content)
		}
	}
	state.syncterRules = m.loadGitIgnoreLocked(joinSlash(dirRel, ignoreFileSyncter), domain)
	m.dirs[dirRel] = state
	return state
}

func (m *Matcher) loadGitIgnoreLocked(relFile string, domain []string) []gitRule {
	content, ok, err := m.readIgnoreFileLocked(relFile)
	if err != nil {
		m.tree.problemf(Problem{File: m.tree.pathOf(relFile), Kind: ProblemUnreadable})
		return nil
	}
	if !ok {
		return nil
	}
	display := m.tree.pathOf(relFile)
	var rules []gitRule
	lines := strings.Split(string(content), "\n")
	for index, raw := range lines {
		lineNo := index + 1
		rule, ok, err := parseGitPatternLine(raw, domain)
		if err != nil {
			m.tree.problemf(Problem{File: display, Line: lineNo, Kind: ProblemInvalidLine})
			continue
		}
		if !ok {
			continue
		}
		if m.ruleSum >= maxIgnoreRules {
			if !m.tooMany {
				m.tooMany = true
				m.tree.problemf(Problem{File: display, Kind: ProblemTooManyRules})
			}
			continue
		}
		m.ruleSum++
		rules = append(rules, rule)
	}
	return rules
}

// SourceMatcher evaluates rules for one or more chosen backup roots.
type SourceMatcher struct {
	targets  []string
	matchers []*Matcher
	clean    func(string) string
	sep      string
}

// SourceMatcherOptions configures NewSourceMatcher.
type SourceMatcherOptions struct {
	Targets   []string
	Rules     Rules
	Clean     func(string) string
	Separator string
	TreeFor   func(target string) Tree
	Warnf     func(format string, args ...any)
}

// NewSourceMatcher creates a matcher over several backup targets. Clean and
// Separator default to filepath.Clean and the OS path separator; TreeFor is
// required.
func NewSourceMatcher(opts SourceMatcherOptions) *SourceMatcher {
	clean := opts.Clean
	if clean == nil {
		clean = filepath.Clean
	}
	sep := opts.Separator
	if sep == "" {
		sep = string(filepath.Separator)
	}
	matcher := &SourceMatcher{clean: clean, sep: sep}
	for _, target := range opts.Targets {
		matcher.targets = append(matcher.targets, clean(target))
		var tree Tree
		if opts.TreeFor != nil {
			tree = opts.TreeFor(target)
		}
		if tree.Warnf == nil {
			tree.Warnf = opts.Warnf
		}
		if tree.RootAbs == "" && filepath.IsAbs(target) {
			tree.RootAbs = filepath.Clean(target)
		}
		matcher.matchers = append(matcher.matchers, NewMatcher(opts.Rules, tree, nil))
	}
	return matcher
}

// Excluded reports whether an archiver item path is excluded.
func (s *SourceMatcher) Excluded(item string, isDir bool) bool {
	itemClean := s.clean(item)
	for _, target := range s.targets {
		if itemClean == target {
			// Chosen roots themselves are always included.
			return false
		}
	}
	for i, target := range s.targets {
		prefix := target
		if !strings.HasSuffix(prefix, s.sep) {
			prefix += s.sep
		}
		if !strings.HasPrefix(itemClean, prefix) {
			continue
		}
		rel := strings.TrimPrefix(itemClean, prefix)
		rel = strings.ReplaceAll(rel, s.sep, "/")
		if s.matchers[i].Excluded(rel, isDir) {
			return true
		}
	}
	return false
}

// IgnoreDescriptors returns all descriptors from every target matcher,
// deduplicated in target discovery order.
func (s *SourceMatcher) IgnoreDescriptors() []string {
	var out []string
	seen := map[string]bool{}
	for _, matcher := range s.matchers {
		for _, path := range matcher.IgnoreDescriptors() {
			if seen[path] {
				continue
			}
			seen[path] = true
			out = append(out, path)
		}
	}
	return out
}
