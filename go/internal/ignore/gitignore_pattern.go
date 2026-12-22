//go:build !windows

package ignore

import (
	"github.com/go-git/go-git/v5/plumbing/format/gitignore"
)

// compileGitPattern compiles one gitignore-syntax line with go-git's
// pattern grammar. Windows has its own implementation in
// gitignore_pattern_windows.go.
func compileGitPattern(p string, domain []string) gitignore.Pattern {
	return gitignore.ParsePattern(p, domain)
}
