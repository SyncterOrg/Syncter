package ignore

import "fmt"

// Problem kinds reported in the structured ignore_problems list. The Dart
// model and its approved copy strings map these one-to-one.
const (
	ProblemInvalidLine       = "invalid_line"
	ProblemUnreadable        = "unreadable"
	ProblemIncludeMissing    = "include_missing"
	ProblemIncludeUnreadable = "include_unreadable"
	ProblemIncludeDuplicate  = "include_duplicate"
	ProblemIncludeCycle      = "include_cycle"
	ProblemTooManyRules      = "too_many_rules"
)

// Problem is one non-fatal ignore-file problem found while reading rules for
// a backup or folder-sync run. It is reported in data.ignore_problems, never
// in the generic warnings list, so the run can still succeed.
type Problem struct {
	File    string `json:"file"`
	Line    int    `json:"line,omitempty"`
	Kind    string `json:"kind"`
	Include string `json:"include,omitempty"`
}

// Warning returns the human-readable line used in logs and by the CLI.
func (p Problem) Warning() string {
	switch p.Kind {
	case ProblemInvalidLine:
		if p.Line > 0 && p.Include != "" {
			return fmt.Sprintf("ignore file %s: line %d: include %q: outside folder", p.File, p.Line, p.Include)
		}
		if p.Line > 0 {
			return fmt.Sprintf("ignore file %s: line %d: invalid pattern", p.File, p.Line)
		}
		return fmt.Sprintf("ignore file %s: invalid pattern", p.File)
	case ProblemUnreadable:
		return fmt.Sprintf("ignore file %s: cannot read", p.File)
	case ProblemIncludeMissing:
		return fmt.Sprintf("ignore file %s: include %q: missing", p.File, p.Include)
	case ProblemIncludeUnreadable:
		return fmt.Sprintf("ignore file %s: include %q: cannot read", p.File, p.Include)
	case ProblemIncludeDuplicate:
		return fmt.Sprintf("ignore file %s: include %q: duplicate", p.File, p.Include)
	case ProblemIncludeCycle:
		return fmt.Sprintf("ignore file %s: include %q: cycle", p.File, p.Include)
	case ProblemTooManyRules:
		return fmt.Sprintf("ignore file %s: too many rules (limit %d)", p.File, maxIgnoreRules)
	default:
		return fmt.Sprintf("ignore file %s: cannot read", p.File)
	}
}
