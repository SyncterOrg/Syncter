package ignore

import (
	"fmt"
	"path"
	"strings"
	"unicode/utf8"

	"github.com/gobwas/glob"
)

// stRule is one compiled Syncthing .stignore pattern. This is a small parser
// for Syncthing's documented syntax; it copies no Syncthing (MPL) code.
type stRule struct {
	raw             string
	include         bool
	rooted          bool
	dirOnly         bool
	caseInsensitive bool
	pattern         *glob.Pattern
	// segments are the parts of a rooted "!" rule between its slashes. nil means that
	// the rule can match at any depth.
	segments []*glob.Pattern
}

const (
	defaultStEscape = '\\'
	maxIgnoreRules  = 10000
)

// stParseState carries the include bookkeeping while parsing one .stignore.
type stParseState struct {
	matcher  *Matcher
	rules    []stRule
	included map[string]bool
	stack    map[string]bool
}

// parseStignore parses the root .stignore content and its #include files.
// Patches are flattened in include order so first-match-wins covers included
// files at the point they are included.
func (m *Matcher) parseStignore(rootContent []byte) []stRule {
	state := &stParseState{
		matcher:  m,
		included: map[string]bool{".stignore": true},
		stack:    map[string]bool{".stignore": true},
	}
	state.parseContent(".stignore", rootContent, defaultStEscape)
	return state.rules
}

func (s *stParseState) parseContent(fileRel string, content []byte, escape rune) {
	lines := strings.Split(string(content), "\n")
	sawPattern := false
	for index, rawLine := range lines {
		lineNo := index + 1
		line := strings.TrimSpace(strings.TrimSuffix(rawLine, "\r"))
		if line == "" || strings.HasPrefix(line, "//") {
			continue
		}
		if strings.HasPrefix(line, "#escape=") {
			if sawPattern {
				s.problemf(Problem{File: s.pathOf(fileRel), Line: lineNo, Kind: ProblemInvalidLine})
				continue
			}
			value := strings.TrimPrefix(line, "#escape=")
			if value == "" {
				escape = 0
				continue
			}
			r, size := utf8.DecodeRuneInString(value)
			if size != len(value) || r == utf8.RuneError {
				s.problemf(Problem{File: s.pathOf(fileRel), Line: lineNo, Kind: ProblemInvalidLine})
				continue
			}
			escape = r
			continue
		}
		if isIncludeDirective(line) {
			rest := strings.TrimSpace(line[len("#include"):])
			if rest == "" {
				s.problemf(Problem{File: s.pathOf(fileRel), Line: lineNo, Kind: ProblemInvalidLine})
				continue
			}
			s.parseInclude(fileRel, rest, lineNo, escape)
			continue
		}
		sawPattern = true
		rule, ok, err := compileStRule(line, escape, lineNo, s.pathOf(fileRel), s.warnf)
		if err != nil {
			s.problemf(Problem{File: s.pathOf(fileRel), Line: lineNo, Kind: ProblemInvalidLine})
			continue
		}
		if !ok {
			continue
		}
		// The 10000-rule cap counts gitignore and .stignore rules together for
		// the root, so a mix cannot exceed it unnoticed.
		if s.matcher.ruleSum >= maxIgnoreRules {
			if !s.matcher.tooMany {
				s.matcher.tooMany = true
				s.problemf(Problem{File: s.pathOf(fileRel), Kind: ProblemTooManyRules})
			}
			continue
		}
		s.matcher.ruleSum++
		s.rules = append(s.rules, rule)
	}
}

// isIncludeDirective reports whether line is #include followed by whitespace
// or nothing at all; "#includeX" is an ordinary pattern.
func isIncludeDirective(line string) bool {
	if !strings.HasPrefix(line, "#include") {
		return false
	}
	rest := line[len("#include"):]
	return rest == "" || rest[0] == ' ' || rest[0] == '\t'
}

func (s *stParseState) parseInclude(fileRel, target string, lineNo int, escape rune) {
	dir := path.Dir(fileRel)
	if dir == "." {
		dir = ""
	}
	resolved := path.Clean(path.Join(dir, filepathToSlash(target)))
	if resolved == "." || resolved == ".." || strings.HasPrefix(resolved, "../") || strings.HasPrefix(resolved, "/") {
		s.problemf(Problem{File: s.pathOf(fileRel), Line: lineNo, Kind: ProblemInvalidLine, Include: target})
		return
	}
	if s.stack[resolved] {
		s.problemf(Problem{File: s.pathOf(fileRel), Kind: ProblemIncludeCycle, Include: target})
		return
	}
	if s.included[resolved] {
		s.problemf(Problem{File: s.pathOf(fileRel), Kind: ProblemIncludeDuplicate, Include: target})
		return
	}
	s.included[resolved] = true
	content, ok, err := s.matcher.readIgnoreFileLocked(resolved)
	if err != nil {
		s.problemf(Problem{File: s.pathOf(fileRel), Kind: ProblemIncludeUnreadable, Include: target})
		return
	}
	if !ok {
		s.problemf(Problem{File: s.pathOf(fileRel), Kind: ProblemIncludeMissing, Include: target})
		return
	}
	s.stack[resolved] = true
	s.parseContent(resolved, content, escape)
	delete(s.stack, resolved)
}

func (s *stParseState) pathOf(rel string) string {
	return s.matcher.tree.pathOf(rel)
}

func (s *stParseState) warnf(format string, args ...any) {
	s.matcher.tree.warnf(format, args...)
}

func (s *stParseState) problemf(p Problem) {
	s.matcher.tree.problemf(p)
}

func filepathToSlash(value string) string {
	return strings.ReplaceAll(value, "\\", "/")
}

func compileStRule(line string, escape rune, lineNo int, displayPath string, warnf func(string, ...any)) (stRule, bool, error) {
	rest := line
	caseInsensitive := false
	include := false
	for {
		switch {
		case strings.HasPrefix(rest, "(?i)"):
			caseInsensitive = true
			rest = rest[4:]
		case strings.HasPrefix(rest, "(?d)"):
			// (?d) is parsed and preserved as part of the rule; Syncter never
			// deletes ignored files, so it changes no behaviour.
			rest = rest[4:]
		case strings.HasPrefix(rest, "!"):
			include = !include
			rest = rest[1:]
		default:
			goto prefixesDone
		}
	}
prefixesDone:
	if rest == "" {
		return stRule{}, false, fmt.Errorf("empty pattern")
	}
	rooted := false
	if strings.HasPrefix(rest, "/") {
		rooted = true
		rest = strings.TrimLeft(rest, "/")
	}
	dirOnly := false
	if strings.HasSuffix(rest, "/") && len(rest) > 1 {
		dirOnly = true
		rest = strings.TrimRight(rest, "/")
	}
	if rest == "" {
		return stRule{}, false, fmt.Errorf("empty pattern")
	}
	translated := translateStPattern(normalizeMatchText(rest), escape)
	if caseInsensitive {
		translated = strings.ToLower(translated)
	}
	compiled, err := stGlob.Compile(translated)
	if err != nil {
		return stRule{}, false, err
	}
	return stRule{
		segments:        includeSegments(translated, include && rooted),
		raw:             line,
		include:         include,
		rooted:          rooted,
		dirOnly:         dirOnly,
		caseInsensitive: caseInsensitive,
		pattern:         compiled,
	}, true, nil
}

// translateStPattern converts Syncthing's escape character into gobwas glob
// escapes. The default escape character is the same backslash gobwas uses.
func translateStPattern(pattern string, escape rune) string {
	if escape == defaultStEscape {
		return pattern
	}
	var out strings.Builder
	runes := []rune(pattern)
	for i := 0; i < len(runes); i++ {
		r := runes[i]
		if escape != 0 && r == escape && i+1 < len(runes) {
			i++
			out.WriteString(glob.QuoteMeta(string(runes[i])))
			continue
		}
		if r == '\\' {
			out.WriteString(`\\`)
			continue
		}
		out.WriteRune(r)
	}
	return out.String()
}

var stGlob = glob.Compiler{Separators: []rune{'/'}, Globstar: true}

// includeSegments compiles the parts of a rooted "!" pattern. It gives nil when the
// pattern can reach any depth or its parts cannot be told apart.
func includeSegments(pattern string, rootedInclude bool) []*glob.Pattern {
	if !rootedInclude || strings.Contains(pattern, "**") || strings.Contains(pattern, "{") {
		return nil
	}
	var segments []*glob.Pattern
	for _, part := range strings.Split(pattern, "/") {
		segment, err := stGlob.Compile(part)
		if err != nil {
			return nil
		}
		segments = append(segments, segment)
	}
	return segments
}

// firstStRule returns the index of the first rule that covers rel: the first match
// wins, and a rule for a folder also covers everything in it. covered is the answer for
// the folder that holds rel, len(rules) when no rule covers it.
func firstStRule(rules []stRule, covered int, rel string, isDir bool) int {
	for i := range rules[:covered] {
		rule := &rules[i]
		if rule.dirOnly && !isDir {
			continue
		}
		candidate := rel
		if rule.caseInsensitive {
			candidate = strings.ToLower(candidate)
		}
		if rule.matchPath(candidate) {
			return i
		}
	}
	return covered
}

// includedBelow reports whether one of the rules can bring back something inside the
// folder dir. The rules after the one that excludes dir cannot: the first match wins.
func includedBelow(rules []stRule, dir string) bool {
	for i := range rules {
		if rules[i].include && rules[i].reachesBelow(dir) {
			return true
		}
	}
	return false
}

func (r *stRule) reachesBelow(dir string) bool {
	if r.segments == nil {
		return true
	}
	if r.caseInsensitive {
		dir = strings.ToLower(dir)
	}
	parts := strings.Split(dir, "/")
	if len(parts) >= len(r.segments) {
		return false
	}
	for i, part := range parts {
		if !r.segments[i].Match(part) {
			return false
		}
	}
	return true
}

func (r *stRule) matchPath(candidate string) bool {
	if r.rooted {
		return r.pattern.Match(candidate)
	}
	if r.pattern.Match(candidate) {
		return true
	}
	// Non-rooted patterns match at any depth: also try every suffix that
	// starts after a slash.
	rest := candidate
	for {
		index := strings.IndexByte(rest, '/')
		if index < 0 {
			return false
		}
		rest = rest[index+1:]
		if rest == "" {
			return false
		}
		if r.pattern.Match(rest) {
			return true
		}
	}
}
