package ignore

import (
	"fmt"
	"path/filepath"
	"strings"

	"github.com/go-git/go-git/v5/plumbing/format/gitignore"
)

// gitRule is one compiled gitignore-syntax pattern line. go-git supplies the
// pattern grammar (wildcards, **, trailing slash directory-only, negation and
// domain scoping); we handle line parsing, warning reporting and the
// foo/** directory edge (git's foo/** matches contents, not foo itself).
type gitRule struct {
	raw              string
	include          bool
	dirOnly          bool
	pattern          gitignore.Pattern
	trailingGlobstar bool
	minDepth         int // minimum full path component count for a match
}

// parseGitPatternLine parses one gitignore-syntax line. It returns ok=false
// for blank lines and comments (no warning). A malformed pattern returns an
// error describing why the line is skipped.
func parseGitPatternLine(line string, domain []string) (gitRule, bool, error) {
	line = normalizeMatchText(strings.TrimSuffix(line, "\r"))
	if strings.TrimSpace(line) == "" {
		return gitRule{}, false, nil
	}
	if strings.HasPrefix(line, "#") {
		return gitRule{}, false, nil
	}
	body := line
	include := false
	if strings.HasPrefix(body, "!") {
		include = true
		body = body[1:]
	}
	// go-git trims trailing spaces unless the line ends with an escaped
	// space; mirror that here for validation and the trailing ** check.
	trimmed := body
	if !strings.HasSuffix(trimmed, "\\ ") {
		trimmed = strings.TrimRight(trimmed, " ")
	}
	check := trimmed
	if strings.HasSuffix(check, "/") {
		check = strings.TrimSuffix(check, "/")
	}
	for _, segment := range strings.Split(check, "/") {
		if _, err := filepath.Match(segment, "x"); err != nil {
			return gitRule{}, false, fmt.Errorf("invalid pattern: %v", err)
		}
	}

	dirOnly := strings.HasSuffix(trimmed, "/")
	segments := strings.Split(strings.TrimSuffix(trimmed, "/"), "/")
	required := 0
	for _, segment := range segments {
		if segment != "" && segment != "**" {
			required++
		}
	}
	trailingGlobstar := len(segments) > 0 && segments[len(segments)-1] == "**"
	if trailingGlobstar {
		// A trailing ** matches the directory contents, not the directory
		// itself, so one path component below the last named segment is
		// required. Earlier ** segments may match zero directories.
		required++
	}
	rule := gitRule{
		raw:              line,
		include:          include,
		dirOnly:          dirOnly,
		pattern:          compileGitPattern(line, normalizedDomain(domain)),
		trailingGlobstar: trailingGlobstar,
		minDepth:         len(domain) + required,
	}
	return rule, true, nil
}

func normalizedDomain(domain []string) []string {
	if len(domain) == 0 {
		return nil
	}
	out := make([]string, len(domain))
	for i, part := range domain {
		out[i] = normalizeMatchText(part)
	}
	return out
}

// matchGitRules evaluates rules in order; the last matching rule wins within
// the slice.
func matchGitRules(rules []gitRule, relParts []string, isDir bool) (matched bool, include bool) {
	if len(rules) == 0 {
		return false, false
	}
	result := gitignore.NoMatch
	for i := range rules {
		rule := &rules[i]
		if rule.dirOnly && !isDir {
			continue
		}
		if rule.trailingGlobstar && len(relParts) < rule.minDepth {
			continue
		}
		if got := rule.pattern.Match(relParts, isDir); got != gitignore.NoMatch {
			result = got
		}
	}
	if result == gitignore.NoMatch {
		return false, false
	}
	return true, result == gitignore.Include
}
