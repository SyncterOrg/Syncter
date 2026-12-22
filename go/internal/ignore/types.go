package ignore

import (
	"path"
	"path/filepath"
	"runtime"
	"strings"

	"golang.org/x/text/unicode/norm"
)

// normalizeMatchText folds macOS NFD file names to NFC for rule matching.
// APFS treats the two forms as the same file, while typed patterns and
// picker paths may use NFC and directory listings may return NFD.
func normalizeMatchText(value string) string {
	if runtime.GOOS != "darwin" {
		return value
	}
	return norm.NFC.String(value)
}

// Tree is one chosen root the matcher reads ignore files from. Paths passed
// to ReadFile and PathOf are slash-separated paths relative to this root.
type Tree struct {
	// RootAbs is the cleaned absolute root path when the root is a local
	// absolute folder; kind:path entries are mapped relative to it.
	RootAbs string
	// ReadFile reads an ignore file by relative slash path. A missing file
	// returns exists=false with a nil error; an unreadable file returns err.
	ReadFile func(relSlash string) (data []byte, exists bool, err error)
	// PathOf returns the path string used in warnings and snapshot
	// descriptors. Defaults to RootAbs joined with relSlash.
	PathOf func(relSlash string) string
	// Warnf records a non-fatal warning. Nil discards warnings.
	Warnf func(format string, args ...any)
	// Problemf records a structured ignore-file problem. When nil the problem
	// falls back to Warnf with its human-readable line.
	Problemf func(Problem)
}

func (t Tree) problemf(p Problem) {
	if t.Problemf != nil {
		t.Problemf(p)
		return
	}
	if t.Warnf != nil {
		t.Warnf("%s", p.Warning())
	}
}

func (t Tree) pathOf(rel string) string {
	if t.PathOf != nil {
		return t.PathOf(rel)
	}
	if t.RootAbs != "" {
		return filepath.Join(t.RootAbs, filepath.FromSlash(rel))
	}
	return rel
}

func (t Tree) warnf(format string, args ...any) {
	if t.Warnf != nil {
		t.Warnf(format, args...)
	}
}

func joinSlash(dir, name string) string {
	if dir == "" || dir == "." {
		return name
	}
	return dir + "/" + name
}

// normalizeRel converts a relative path to a clean slash path without a
// leading slash. The root itself becomes "".
func normalizeRel(rel string) string {
	rel = strings.TrimLeft(rel, "/")
	if rel == "" {
		return ""
	}
	cleaned := path.Clean(rel)
	if cleaned == "." || cleaned == "" {
		return ""
	}
	return cleaned
}

func splitPath(rel string) []string {
	if rel == "" {
		return nil
	}
	return strings.Split(rel, "/")
}

// PickedRelativePaths returns the relative slash paths of kind:path entries
// that lie at or below rootAbs (absolute entries), plus relative kind:path
// entries as written. A rootAbs equal to the picked path is skipped because a
// chosen root itself is never excluded.
func PickedRelativePaths(rules Rules, rootAbs string) []string {
	rootCleaned := ""
	if rootAbs != "" {
		rootCleaned = filepath.Clean(normalizeMatchText(rootAbs))
	}
	var out []string
	seen := map[string]bool{}
	add := func(rel string) {
		rel = normalizeRel(rel)
		if rel == "" || rel == ".." || strings.HasPrefix(rel, "../") {
			return
		}
		if !seen[rel] {
			seen[rel] = true
			out = append(out, rel)
		}
	}
	for _, value := range rules.PathEntries() {
		if strings.TrimSpace(value) == "" {
			continue
		}
		if filepath.IsAbs(value) || looksLikeWindowsAbs(value) {
			if rootCleaned == "" || !filepath.IsAbs(rootAbs) {
				continue
			}
			cleaned := filepath.Clean(filepath.FromSlash(normalizeMatchText(value)))
			relFS, err := filepath.Rel(rootCleaned, cleaned)
			if err != nil {
				continue
			}
			if relFS == "." {
				continue
			}
			if relFS == ".." || strings.HasPrefix(relFS, ".."+string(filepath.Separator)) {
				continue
			}
			add(filepath.ToSlash(relFS))
			continue
		}
		add(filepath.ToSlash(normalizeMatchText(value)))
	}
	return out
}

func looksLikeWindowsAbs(value string) bool {
	if len(value) < 3 {
		return false
	}
	letter := value[0]
	if !((letter >= 'a' && letter <= 'z') || (letter >= 'A' && letter <= 'Z')) {
		return false
	}
	return value[1] == ':' && (value[2] == '\\' || value[2] == '/')
}
