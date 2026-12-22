// Package ignore implements Syncter's exclude rules: the tri-state rules
// object, gitignore/.syncterignore matching (go-git) and the Syncthing
// .stignore dialect, plus the precedence between them.
package ignore

import (
	"encoding/json"
	"strings"
)

// Entry kinds stored in the exclude_rules object.
const (
	KindPath    = "path"
	KindPattern = "pattern"
)

// Entry is one row of the Never back up / Never sync list.
type Entry struct {
	Kind  string `json:"kind"`
	Value string `json:"value"`
}

// Rules is the exclude_rules JSON object stored per repository and sync pair
// and sent in backup / folder-sync requests. FollowGitignore and
// FollowStignore are tri-state: nil means not answered yet (behaves as false
// for runs).
type Rules struct {
	Entries         []Entry `json:"entries"`
	FollowGitignore *bool   `json:"follow_gitignore"`
	FollowStignore  *bool   `json:"follow_stignore"`
}

// EmptyRules returns a rules object with no entries and no saved answers.
func EmptyRules() Rules {
	return Rules{Entries: []Entry{}}
}

// ParseRules decodes an exclude_rules JSON value. Empty or invalid input
// parses as no rules and no answers.
func ParseRules(raw []byte) Rules {
	result := EmptyRules()
	trimmed := strings.TrimSpace(string(raw))
	if trimmed == "" || trimmed == "null" {
		return result
	}
	var parsed struct {
		Entries         []Entry `json:"entries"`
		FollowGitignore *bool   `json:"follow_gitignore"`
		FollowStignore  *bool   `json:"follow_stignore"`
	}
	if err := json.Unmarshal([]byte(trimmed), &parsed); err != nil {
		return result
	}
	result.Entries = append(result.Entries, parsed.Entries...)
	result.FollowGitignore = parsed.FollowGitignore
	result.FollowStignore = parsed.FollowStignore
	return result
}

// MarshalJSON writes the canonical rules object with entries [] and null for
// unanswered booleans.
func (r Rules) MarshalJSON() ([]byte, error) {
	type wire struct {
		Entries         []Entry `json:"entries"`
		FollowGitignore *bool   `json:"follow_gitignore"`
		FollowStignore  *bool   `json:"follow_stignore"`
	}
	entries := r.Entries
	if entries == nil {
		entries = []Entry{}
	}
	return json.Marshal(wire{
		Entries:         entries,
		FollowGitignore: r.FollowGitignore,
		FollowStignore:  r.FollowStignore,
	})
}

// JSON returns the canonical JSON encoding of r.
func (r Rules) JSON() []byte {
	raw, _ := r.MarshalJSON()
	return raw
}

// FollowsGitignore reports whether .gitignore files are followed. Unanswered
// (nil) is false.
func (r Rules) FollowsGitignore() bool {
	return r.FollowGitignore != nil && *r.FollowGitignore
}

// FollowsStignore reports whether the root .stignore file is followed.
func (r Rules) FollowsStignore() bool {
	return r.FollowStignore != nil && *r.FollowStignore
}

// HasEntries reports whether any path or pattern entries exist.
func (r Rules) HasEntries() bool {
	for _, entry := range r.Entries {
		if strings.TrimSpace(entry.Value) == "" {
			continue
		}
		if entry.Kind == KindPath || entry.Kind == KindPattern {
			return true
		}
	}
	return false
}

// PathEntries returns the non-empty kind:path values in list order.
func (r Rules) PathEntries() []string {
	var out []string
	for _, entry := range r.Entries {
		if entry.Kind == KindPath && strings.TrimSpace(entry.Value) != "" {
			out = append(out, entry.Value)
		}
	}
	return out
}

// PickedPathEntries returns the non-empty kind:path values for the
// resticops early-reject seam.
func PickedPathEntries(r Rules) []string { return r.PathEntries() }

// PatternEntries returns the non-empty kind:pattern values in list order.
func (r Rules) PatternEntries() []string {
	var out []string
	for _, entry := range r.Entries {
		if entry.Kind == KindPattern && strings.TrimSpace(entry.Value) != "" {
			out = append(out, entry.Value)
		}
	}
	return out
}

// BoolPtr is a convenience for callers building Rules.
func BoolPtr(value bool) *bool { return &value }
