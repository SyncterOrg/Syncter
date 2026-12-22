//go:build windows

package ignore

import (
	"path"
	"strings"

	"github.com/go-git/go-git/v5/plumbing/format/gitignore"
)

// compileGitPattern compiles one gitignore-syntax line on Windows.
//
// go-git matches pattern segments with filepath.Match, whose escape rules
// are platform dependent: on Windows a backslash is a path separator, not
// an escape, so gitignore escapes such as \#keep, \!keep and a trailing
// "foo\ " never match there (while they do on macOS and Linux). This is a
// faithful mirror of go-git's ParsePattern/simpleNameMatch/globMatch that
// matches with path.Match instead — slash-based and escape-aware on every
// platform — so Windows behaves like the others for escaped patterns.
type winGitPattern struct {
	domain    []string
	pattern   []string
	inclusion bool
	dirOnly   bool
	isGlob    bool
}

func compileGitPattern(p string, domain []string) gitignore.Pattern {
	domain = append([]string(nil), domain...)
	res := winGitPattern{domain: domain}

	if strings.HasPrefix(p, "!") {
		res.inclusion = true
		p = p[1:]
	}

	if !strings.HasSuffix(p, "\\ ") {
		p = strings.TrimRight(p, " ")
	}

	if strings.HasSuffix(p, "/") {
		res.dirOnly = true
		p = p[:len(p)-1]
	}

	if strings.Contains(p, "/") {
		res.isGlob = true
	}

	res.pattern = strings.Split(p, "/")
	return &res
}

func (p *winGitPattern) Match(name []string, isDir bool) gitignore.MatchResult {
	if len(name) <= len(p.domain) {
		return gitignore.NoMatch
	}
	for i, e := range p.domain {
		if name[i] != e {
			return gitignore.NoMatch
		}
	}

	name = name[len(p.domain):]
	if p.isGlob {
		if !p.globMatch(name, isDir) {
			return gitignore.NoMatch
		}
	} else if !p.simpleNameMatch(name, isDir) {
		return gitignore.NoMatch
	}

	if p.inclusion {
		return gitignore.Include
	}
	return gitignore.Exclude
}

func (p *winGitPattern) simpleNameMatch(name []string, isDir bool) bool {
	for i, n := range name {
		matched, err := path.Match(p.pattern[0], n)
		if err != nil {
			return false
		}
		if !matched {
			continue
		}
		if p.dirOnly && !isDir && i == len(name)-1 {
			return false
		}
		return true
	}
	return false
}

func (p *winGitPattern) globMatch(name []string, isDir bool) bool {
	matched := false
	canTraverse := false
	for i, pattern := range p.pattern {
		if pattern == "" {
			canTraverse = false
			continue
		}
		if pattern == "**" {
			if i == len(p.pattern)-1 {
				break
			}
			canTraverse = true
			continue
		}
		if strings.Contains(pattern, "**") {
			return false
		}
		if len(name) == 0 {
			return false
		}
		if canTraverse {
			canTraverse = false
			for len(name) > 0 {
				e := name[0]
				name = name[1:]
				if match, err := path.Match(pattern, e); err != nil {
					return false
				} else if match {
					matched = true
					break
				} else if len(name) == 0 {
					// nothing left to match against
					matched = false
				}
			}
		} else {
			if match, err := path.Match(pattern, name[0]); err != nil || !match {
				return false
			}
			matched = true
			name = name[1:]
		}
	}
	if matched && p.dirOnly && !isDir && len(name) == 0 {
		matched = false
	}
	return matched
}
