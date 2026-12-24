package ignore

import (
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"sync"
	"testing"
)

type treeFiles map[string]string

func (f treeFiles) tree(rootAbs string, warnings *[]string) Tree {
	var mu sync.Mutex
	return Tree{
		RootAbs: rootAbs,
		ReadFile: func(rel string) ([]byte, bool, error) {
			value, ok := f[rel]
			if !ok {
				return nil, false, nil
			}
			return []byte(value), true, nil
		},
		PathOf: func(rel string) string {
			if rootAbs == "" {
				return rel
			}
			return filepath.Join(rootAbs, filepath.FromSlash(rel))
		},
		Warnf: func(format string, args ...any) {
			if warnings == nil {
				return
			}
			mu.Lock()
			*warnings = append(*warnings, strings.TrimSpace(fmt.Sprintf(format, args...)))
			mu.Unlock()
		},
	}
}

func TestGitignoreEdgeCases(t *testing.T) {
	tests := []struct {
		name     string
		files    treeFiles
		path     string
		isDir    bool
		excluded bool
	}{
		{name: "blank and comment ignored", files: treeFiles{".gitignore": "\n# *.tmp\n"}, path: "a.tmp", excluded: false},
		{name: "hash escape literal", files: treeFiles{".gitignore": "\\#keep\n"}, path: "#keep", excluded: true},
		{name: "bang escape literal", files: treeFiles{".gitignore": "\\!keep\n"}, path: "!keep", excluded: true},
		{name: "trailing spaces trimmed", files: treeFiles{".gitignore": "foo   \n"}, path: "foo", excluded: true},
		{name: "escaped trailing space kept", files: treeFiles{".gitignore": "foo\\ \n"}, path: "foo ", excluded: true},
		{name: "escaped trailing space not foo", files: treeFiles{".gitignore": "foo\\ \n"}, path: "foo", excluded: false},
		{name: "negation last wins", files: treeFiles{".gitignore": "*.tmp\n!keep.tmp\n"}, path: "keep.tmp", excluded: false},
		{name: "negation then exclude", files: treeFiles{".gitignore": "!keep.tmp\n*.tmp\n"}, path: "keep.tmp", excluded: true},
		{name: "leading slash anchored", files: treeFiles{".gitignore": "/foo.txt\n"}, path: "sub/foo.txt", excluded: false},
		{name: "leading slash root match", files: treeFiles{".gitignore": "/foo.txt\n"}, path: "foo.txt", excluded: true},
		{name: "no slash any depth", files: treeFiles{".gitignore": "*.tmp\n"}, path: "a/b/c.tmp", excluded: true},
		{name: "trailing slash dir only file", files: treeFiles{".gitignore": "build/\n"}, path: "build", excluded: false},
		{name: "trailing slash dir", files: treeFiles{".gitignore": "build/\n"}, path: "build", isDir: true, excluded: true},
		{name: "trailing slash descendants", files: treeFiles{".gitignore": "build/\n"}, path: "build/x.txt", excluded: true},
		{name: "double star prefix", files: treeFiles{".gitignore": "**/foo\n"}, path: "a/b/foo", excluded: true},
		{name: "double star prefix root", files: treeFiles{".gitignore": "**/foo\n"}, path: "foo", excluded: true},
		{name: "foo globstar dir itself included", files: treeFiles{".gitignore": "build/**\n"}, path: "build", isDir: true, excluded: false},
		{name: "foo globstar content excluded", files: treeFiles{".gitignore": "build/**\n"}, path: "build/a/b.txt", excluded: true},
		{name: "foo globstar can reinclude file", files: treeFiles{".gitignore": "build/**\n!build/README.md\n"}, path: "build/README.md", excluded: false},
		{name: "leading globstar trailing globstar zero dirs", files: treeFiles{".gitignore": "**/foo/**\n"}, path: "foo/x", excluded: true},
		{name: "leading globstar trailing globstar deep", files: treeFiles{".gitignore": "**/foo/**\n"}, path: "a/foo/x", excluded: true},
		{name: "middle globstar trailing globstar zero dirs", files: treeFiles{".gitignore": "a/**/b/**\n"}, path: "a/b/x", excluded: true},
		{name: "trailing globstar dir only file", files: treeFiles{".gitignore": "foo/**/\n"}, path: "foo/x", excluded: false},
		{name: "trailing globstar dir only dir", files: treeFiles{".gitignore": "foo/**/\n"}, path: "foo/x", isDir: true, excluded: true},
		{name: "plain globstar matches everything", files: treeFiles{".gitignore": "**\n"}, path: "a/b", excluded: true},
		{name: "middle globstar zero dirs", files: treeFiles{".gitignore": "a/**/b\n"}, path: "a/b", excluded: true},
		{name: "middle globstar deep", files: treeFiles{".gitignore": "a/**/b\n"}, path: "a/x/y/b", excluded: true},
		{name: "spaces in path and pattern", files: treeFiles{".gitignore": "*.tar\n"}, path: "my folder/name with space.tar", excluded: true, isDir: false},
		{name: "unicode path", files: treeFiles{".gitignore": "*.log\n"}, path: "café/naïve.log", excluded: true},
		{name: "unicode pattern", files: treeFiles{".gitignore": "café/\n"}, path: "café/file.txt", excluded: true},
		{name: "deeper file overrides parent", files: treeFiles{
			".gitignore":     "*.log\n",
			"sub/.gitignore": "!important.log\n",
		}, path: "sub/important.log", excluded: false},
		{name: "deeper exclude overrides parent include", files: treeFiles{
			".gitignore":     "*.log\n",
			"sub/.gitignore": "!*.log\n",
		}, path: "sub/other.log", excluded: false},
		{name: "nested file scoped to folder", files: treeFiles{
			"sub/.gitignore": "*.log\n",
		}, path: "other/x.log", excluded: false},
		{name: "nested file excludes below", files: treeFiles{
			"sub/.gitignore": "*.log\n",
		}, path: "sub/a/x.log", excluded: true},
		{name: "excluded parent prunes negated child", files: treeFiles{
			".gitignore": "build/\n!build/keep.txt\n",
		}, path: "build/keep.txt", excluded: true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			rules := Rules{Entries: []Entry{}, FollowGitignore: BoolPtr(true)}
			matcher := NewMatcher(rules, tt.files.tree("", nil), nil)
			if got := matcher.Excluded(tt.path, tt.isDir); got != tt.excluded {
				t.Fatalf("Excluded(%q, isDir=%v) = %v, want %v", tt.path, tt.isDir, got, tt.excluded)
			}
		})
	}
}

func TestStignoreDialect(t *testing.T) {
	tests := []struct {
		name     string
		files    treeFiles
		path     string
		isDir    bool
		excluded bool
	}{
		{name: "slash comment", files: treeFiles{".stignore": "// *.tmp\n"}, path: "a.tmp", excluded: false},
		{name: "first match wins exclude", files: treeFiles{".stignore": "*.tmp\n!keep.tmp\n"}, path: "keep.tmp", excluded: true},
		{name: "first match wins include", files: treeFiles{".stignore": "!keep.tmp\n*.tmp\n"}, path: "keep.tmp", excluded: false},
		{name: "first match include then exclude not reexcluded", files: treeFiles{".stignore": "!keep.tmp\n*.tmp\n"}, path: "other.tmp", excluded: true},
		{name: "first match include works", files: treeFiles{".stignore": "!*.tmp\n*.tmp\n"}, path: "x.tmp", excluded: false},
		{name: "rooted only root", files: treeFiles{".stignore": "/foo\n"}, path: "sub/foo", excluded: false},
		{name: "rooted root matches", files: treeFiles{".stignore": "/foo\n"}, path: "foo", excluded: true},
		{name: "non-rooted any depth", files: treeFiles{".stignore": "node_modules\n"}, path: "a/b/node_modules", excluded: true},
		{name: "case insensitive", files: treeFiles{".stignore": "(?i)*.TMP\n"}, path: "a.tmp", excluded: true},
		{name: "deletable prefix parsed", files: treeFiles{".stignore": "(?d)*.tmp\n"}, path: "a.tmp", excluded: true},
		{name: "both prefixes", files: treeFiles{".stignore": "(?d)(?i)*.TMP\n"}, path: "a.tmp", excluded: true},
		{name: "globstar", files: treeFiles{".stignore": "build/**\n"}, path: "build/a/b", excluded: true},
		{name: "question mark", files: treeFiles{".stignore": "file?.txt\n"}, path: "file1.txt", excluded: true},
		{name: "question no slash", files: treeFiles{".stignore": "file?.txt\n"}, path: "a/file1.txt", excluded: true},
		{name: "char class", files: treeFiles{".stignore": "file[0-9].txt\n"}, path: "file4.txt", excluded: true},
		{name: "braces", files: treeFiles{".stignore": "*.{tmp,bak}\n"}, path: "x.bak", excluded: true},
		{name: "brace no match", files: treeFiles{".stignore": "*.{tmp,bak}\n"}, path: "x.log", excluded: false},
		{name: "backslash escape", files: treeFiles{".stignore": "\\*.txt\n"}, path: "*.txt", excluded: true},
		{name: "backslash escape no wildcard", files: treeFiles{".stignore": "\\*.txt\n"}, path: "a.txt", excluded: false},
		{name: "trailing slash dir only", files: treeFiles{".stignore": "cache/\n"}, path: "cache", excluded: false},
		{name: "trailing slash dir", files: treeFiles{".stignore": "cache/\n"}, path: "cache", isDir: true, excluded: true},
		{name: "trailing slash child", files: treeFiles{".stignore": "cache/\n"}, path: "cache/a", excluded: true},
		{name: "include file", files: treeFiles{
			".stignore": "#include extra.txt\n",
			"extra.txt": "*.tmp\n",
		}, path: "a.tmp", excluded: true},
		{name: "include path relative to including file", files: treeFiles{
			".stignore":    "#include sub/more.txt\n",
			"sub/more.txt": "#include leaf.txt\n",
			"sub/leaf.txt": "*.bak\n",
		}, path: "a.bak", excluded: true},
		{name: "custom escape", files: treeFiles{
			".stignore": "#escape=!\nfoo!*.txt\n",
		}, path: "foo*.txt", excluded: true},
		{name: "custom escape wildcard active", files: treeFiles{
			".stignore": "#escape=!\nfoo!*.txt\n",
		}, path: "foobar.txt", excluded: false},
		{name: "escape disabled backslash literal", files: treeFiles{
			".stignore": "#escape=\n\\*.txt\n",
		}, path: "\\*.txt", excluded: true},
		{name: "include missing skip rest stays", files: treeFiles{
			".stignore": "#include missing.txt\n*.log\n",
		}, path: "a.log", excluded: true},
		{name: "cycle does not hang", files: treeFiles{
			".stignore": "#include a.txt\n",
			"a.txt":     "#include .stignore\n*.tmp\n",
		}, path: "x.tmp", excluded: true},
		// A rule for a folder covers what is in it.
		{name: "only this folder", files: treeFiles{".stignore": "!/Documents\n*\n"}, path: "Documents/a.txt", excluded: false},
		{name: "only this folder deep", files: treeFiles{".stignore": "!/Documents\n*\n"}, path: "Documents/2026/tax/a.pdf", excluded: false},
		{name: "only this folder leaves out the rest", files: treeFiles{".stignore": "!/Documents\n*\n"}, path: "Music/a.mp3", excluded: true},
		{name: "only this folder closes the others", files: treeFiles{".stignore": "!/Documents\n*\n"}, path: "Music", isDir: true, excluded: true},
		{name: "only this folder anywhere", files: treeFiles{".stignore": "!Photos\n*\n"}, path: "2026/Photos/a.jpg", excluded: false},
		{name: "only this folder with a slash", files: treeFiles{".stignore": "!/Documents/\n*\n"}, path: "Documents/a.txt", excluded: false},
		{name: "only this folder any case", files: treeFiles{".stignore": "(?i)!/documents\n*\n"}, path: "Documents/a.txt", excluded: false},
		{name: "an exception inside the folder", files: treeFiles{".stignore": "/Documents/old\n!/Documents\n*\n"}, path: "Documents/old/a.txt", excluded: true},
		// Something inside an excluded folder can be brought back.
		{name: "deeper folder", files: treeFiles{".stignore": "!/a/keep\n*\n"}, path: "a/keep/x.txt", excluded: false},
		{name: "way to a deeper folder", files: treeFiles{".stignore": "!/a/keep\n*\n"}, path: "a", isDir: true, excluded: false},
		{name: "beside a deeper folder", files: treeFiles{".stignore": "!/a/keep\n*\n"}, path: "a/other/x.txt", excluded: true},
		{name: "folder beside a deeper folder", files: treeFiles{".stignore": "!/a/keep\n*\n"}, path: "a/other", isDir: true, excluded: true},
		{name: "file on the way to a deeper folder", files: treeFiles{".stignore": "!/a/keep\n*\n"}, path: "a/x.txt", excluded: true},
		{name: "kind of file anywhere", files: treeFiles{".stignore": "!*.jpg\n*\n"}, path: "Photos/2026/x.jpg", excluded: false},
		{name: "other kind of file", files: treeFiles{".stignore": "!*.jpg\n*\n"}, path: "Photos/2026/x.mov", excluded: true},
		{name: "wildcard on the way", files: treeFiles{".stignore": "!/*/keep\n*\n"}, path: "b/keep/x.txt", excluded: false},
		{name: "a later exception is too late", files: treeFiles{".stignore": "/a\n!/a/keep\n"}, path: "a/keep/x.txt", excluded: true},
		{name: "a rule file inside an opened folder", files: treeFiles{
			".stignore":        "!/a/keep\n*\n",
			"a/.syncterignore": "!x.txt\n",
		}, path: "a/x.txt", excluded: true},
		{name: "a rule file inside the kept folder", files: treeFiles{
			".stignore":             "!/a/keep\n*\n",
			"a/keep/.syncterignore": "*.tmp\n",
		}, path: "a/keep/x.tmp", excluded: true},
	}
	for _, tt := range tests {
		t.Run(tt.name, func(t *testing.T) {
			rules := Rules{Entries: []Entry{}, FollowStignore: BoolPtr(true)}
			var warnings []string
			matcher := NewMatcher(rules, tt.files.tree("", &warnings), nil)
			if got := matcher.Excluded(tt.path, tt.isDir); got != tt.excluded {
				t.Fatalf("Excluded(%q, isDir=%v) = %v, want %v (warnings %v)", tt.path, tt.isDir, got, tt.excluded, warnings)
			}
		})
	}
}

func TestStignoreWarningsForIncludeAndMalformedLine(t *testing.T) {
	files := treeFiles{
		".stignore": "#include missing.txt\n#include extra.txt\n#include extra.txt\n[bad\n*.tmp\n",
		"extra.txt": "*.log\n",
	}
	rules := Rules{Entries: []Entry{}, FollowStignore: BoolPtr(true)}
	var warnings []string
	matcher := NewMatcher(rules, files.tree("", &warnings), nil)
	if !matcher.Excluded("x.log", false) {
		t.Fatal("included pattern was not applied")
	}
	if !matcher.Excluded("y.tmp", false) {
		t.Fatal("pattern after bad line was not applied")
	}
	joined := strings.Join(warnings, "\n")
	for _, want := range []string{"missing.txt", "duplicate", "line 4"} {
		if !strings.Contains(joined, want) {
			t.Errorf("warnings = %q, want %q", joined, want)
		}
	}
}

func TestPrecedenceBetweenSourcesAndTypedEntries(t *testing.T) {
	files := treeFiles{
		".gitignore":     "*.tmp\n",
		".stignore":      "!keep.tmp\n",
		".syncterignore": "!syncter.tmp\n",
	}
	rules := Rules{
		Entries: []Entry{
			{Kind: KindPattern, Value: "!typed.tmp"},
			{Kind: KindPattern, Value: "override.tmp"},
		},
		FollowGitignore: BoolPtr(true),
		FollowStignore:  BoolPtr(true),
	}
	matcher := NewMatcher(rules, files.tree("", nil), nil)
	cases := map[string]bool{
		"a.tmp":        true,  // .gitignore excludes
		"keep.tmp":     false, // .stignore includes, later sources do not override
		"syncter.tmp":  false, // .syncterignore wins over .gitignore
		"typed.tmp":    false, // typed entry wins over .gitignore
		"override.tmp": true,  // typed entry excludes
	}
	for path, want := range cases {
		if got := matcher.Excluded(path, false); got != want {
			t.Errorf("Excluded(%q) = %v, want %v", path, got, want)
		}
	}
}

func TestPrecedenceDeeperOverridesAndSyncterignoreWinsAtSameFolder(t *testing.T) {
	files := treeFiles{
		".gitignore":     "*.log\n",
		".syncterignore": "!important.log\n",
		"sub/.gitignore": "!important.log\n",
	}
	rules := Rules{Entries: []Entry{}, FollowGitignore: BoolPtr(true)}
	matcher := NewMatcher(rules, files.tree("", nil), nil)
	if matcher.Excluded("important.log", false) {
		t.Fatal("root .syncterignore should re-include important.log")
	}
	if !matcher.Excluded("other.log", false) {
		t.Fatal("root .gitignore should exclude other.log")
	}
}

func TestUnicodeNFDPathMatchesNFCPatternOnMacOS(t *testing.T) {
	if runtime.GOOS != "darwin" {
		t.Skip("NFC/NFD equivalence is macOS only")
	}
	files := treeFiles{".gitignore": "café/\n", ".stignore": "*.log\n"}
	rules := Rules{Entries: []Entry{}, FollowGitignore: BoolPtr(true), FollowStignore: BoolPtr(true)}
	matcher := NewMatcher(rules, files.tree("", nil), nil)
	nfdDir := "cafe\u0301/file.txt"
	if !matcher.Excluded(nfdDir, false) {
		t.Fatal("NFD directory did not match NFC pattern")
	}
	if !matcher.Excluded("cafe\u0301/x.log", false) {
		t.Fatal("NFD path did not get stignore")
	}
}

func TestPickedAncestorOfRootExcludesContent(t *testing.T) {
	base := t.TempDir()
	picked := filepath.Join(base, "Videos")
	root := filepath.Join(picked, "raw")
	rules := Rules{Entries: []Entry{{Kind: KindPath, Value: picked}}}
	matcher := NewMatcher(rules, Tree{RootAbs: root}, nil)
	if matcher.Excluded("", true) {
		t.Fatal("chosen root itself must stay included")
	}
	if !matcher.Excluded("a.mp4", false) {
		t.Fatal("content of root inside a picked folder must be excluded")
	}
	// A sibling with a common name prefix is not inside the picked folder.
	sibling := filepath.Join(base, "Videos2")
	siblingMatcher := NewMatcher(rules, Tree{RootAbs: sibling}, nil)
	if siblingMatcher.Excluded("a.mp4", false) {
		t.Fatal("picked folder must not leak into a sibling root")
	}
}

func TestPickedPathWithSpacesAndUnicode(t *testing.T) {
	root := filepath.Join(t.TempDir(), "my café folder")
	picked := filepath.Join(root, "naïve file.txt")
	rules := Rules{Entries: []Entry{{Kind: KindPath, Value: picked}}}
	matcher := NewMatcher(rules, Tree{RootAbs: root}, nil)
	if !matcher.Excluded("naïve file.txt", false) {
		t.Fatal("picked unicode path with spaces was not excluded")
	}
	if matcher.Excluded("other.txt", false) {
		t.Fatal("unrelated file excluded")
	}
}

func TestPickedPathWinsOverPattern(t *testing.T) {
	root := t.TempDir()
	picked := filepath.Join(root, "secret.txt")
	rules := Rules{Entries: []Entry{
		{Kind: KindPath, Value: picked},
		{Kind: KindPattern, Value: "!secret.txt"},
	}}
	matcher := NewMatcher(rules, Tree{RootAbs: root}, nil)
	if !matcher.Excluded("secret.txt", false) {
		t.Fatal("picked path must not be negated")
	}
	if matcher.Excluded("dir/secret.txt", false) {
		t.Fatal("picked file must not exclude other files with the same name")
	}
}

func TestPickedFolderDescendantAndPatternOverrides(t *testing.T) {
	root := t.TempDir()
	pickedDir := filepath.Join(root, "Videos", "raw")
	rules := Rules{Entries: []Entry{
		{Kind: KindPath, Value: pickedDir},
		{Kind: KindPattern, Value: "!*.mp4"},
	}}
	matcher := NewMatcher(rules, Tree{RootAbs: root}, nil)
	if !matcher.Excluded("Videos/raw/a.mp4", false) {
		t.Fatal("descendant of picked folder must be excluded")
	}
	if matcher.Excluded("Videos/other.mp4", false) {
		t.Fatal("typed ! pattern should re-include other.mp4")
	}
}

func TestMultipleRootsAndSourceMatcher(t *testing.T) {
	rootA := t.TempDir()
	rootB := t.TempDir()
	filesByRoot := map[string]treeFiles{
		rootA: {".syncterignore": "*.tmp\n"},
		rootB: {".gitignore": "*.log\n"},
	}
	rules := Rules{Entries: []Entry{{Kind: KindPattern, Value: "*.bak"}}, FollowGitignore: BoolPtr(true)}
	matcher := NewSourceMatcher(SourceMatcherOptions{
		Targets: []string{rootA, rootB},
		Rules:   rules,
		TreeFor: func(target string) Tree {
			return filesByRoot[target].tree(target, nil)
		},
	})
	if !matcher.Excluded(filepath.Join(rootA, "a.tmp"), false) {
		t.Fatal("root A syncterignore")
	}
	if !matcher.Excluded(filepath.Join(rootB, "a.log"), false) {
		t.Fatal("root B gitignore")
	}
	if !matcher.Excluded(filepath.Join(rootA, "a.bak"), false) {
		t.Fatal("typed pattern applies in every root")
	}
	if matcher.Excluded(filepath.Join(rootA, "a.log"), false) {
		t.Fatal("root B gitignore must not leak into root A")
	}
	if matcher.Excluded(rootA, true) {
		t.Fatal("chosen root itself is never excluded")
	}
}

func TestUnansweredFollowIsOff(t *testing.T) {
	files := treeFiles{".gitignore": "*.tmp\n", ".stignore": "*.log\n", ".syncterignore": "*.bak\n"}
	rules := Rules{Entries: []Entry{}}
	matcher := NewMatcher(rules, files.tree("", nil), nil)
	if matcher.Excluded("a.tmp", false) {
		t.Fatal(".gitignore must not apply when unanswered")
	}
	if matcher.Excluded("a.log", false) {
		t.Fatal(".stignore must not apply when unanswered")
	}
	if !matcher.Excluded("a.bak", false) {
		t.Fatal(".syncterignore is always followed")
	}
}

func TestDescriptorsNoContentAndDedup(t *testing.T) {
	files := treeFiles{
		".gitignore":         "*.tmp\n",
		".stignore":          "*.log\n",
		".syncterignore":     "*.bak\n",
		"sub/.syncterignore": "*.old\n",
	}
	rules := Rules{Entries: []Entry{
		{Kind: KindPattern, Value: "*.new"},
		{Kind: KindPath, Value: filepath.Join(t.TempDir(), "secret")},
	}, FollowGitignore: BoolPtr(true), FollowStignore: BoolPtr(true)}
	rootAbs := t.TempDir()
	matcher := NewMatcher(rules, files.tree(rootAbs, nil), nil)
	matcher.Excluded("a.tmp", false)
	matcher.Excluded("sub/b.old", false)
	matcher.Excluded("a.tmp", false)
	desc := matcher.IgnoreDescriptors()
	for _, want := range []string{
		filepath.Join(rootAbs, ".gitignore"),
		filepath.Join(rootAbs, ".stignore"),
		filepath.Join(rootAbs, ".syncterignore"),
		filepath.Join(rootAbs, "sub", ".syncterignore"),
	} {
		count := 0
		for _, got := range desc {
			if got == want {
				count++
			}
			if strings.Contains(got, "*.tmp") {
				t.Fatalf("descriptor leaks content: %q", got)
			}
		}
		if count != 1 {
			t.Errorf("descriptor %q count = %d, want 1 (all = %v)", want, count, desc)
		}
	}
}

func TestConcurrentMatcher(t *testing.T) {
	files := treeFiles{
		".gitignore":         "*.tmp\n",
		"sub/.syncterignore": "*.bak\n",
	}
	rules := Rules{Entries: []Entry{{Kind: KindPattern, Value: "*.log"}}, FollowGitignore: BoolPtr(true)}
	matcher := NewMatcher(rules, files.tree(t.TempDir(), nil), nil)
	var wg sync.WaitGroup
	for i := 0; i < 64; i++ {
		wg.Add(1)
		go func(n int) {
			defer wg.Done()
			for j := 0; j < 20; j++ {
				matcher.Excluded("sub/a.bak", false)
				matcher.Excluded("a.tmp", false)
				matcher.Excluded("a.txt", false)
			}
		}(i)
	}
	wg.Wait()
	if len(matcher.IgnoreDescriptors()) != 2 {
		t.Fatalf("descriptors = %v", matcher.IgnoreDescriptors())
	}
}

func TestDetectLocalAndFiles(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, "sub", "deep"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(root, "sub", "deep", ".gitignore"), []byte("x"), 0o600); err != nil {
		t.Fatal(err)
	}
	top := DetectLocal([]string{root, filepath.Join(root, "missing")}, false)
	if len(top.Folders) != 2 || top.Folders[0].HasGitignore || top.Folders[1].HasGitignore {
		t.Fatalf("top detection = %+v", top)
	}
	deep := DetectLocal([]string{root}, true)
	if deep.Folders[0].Path != root || !deep.Folders[0].HasGitignore || !deep.HasGitignore {
		t.Fatalf("recursive detection = %+v", deep)
	}
	files := DetectFiles([]string{"Documents/.gitignore", "Documents/a.txt", ".stignore", "Other/sub/.syncterignore"})
	if len(files.Folders) != 3 {
		t.Fatalf("files folders = %+v", files.Folders)
	}
	if files.Folders[0].Path != "Documents" || !files.Folders[0].HasGitignore {
		t.Errorf("Documents = %+v", files.Folders[0])
	}
	if files.Folders[1].Path != "" || !files.Folders[1].HasStignore {
		t.Errorf("root files = %+v", files.Folders[1])
	}
	if files.Folders[2].Path != "Other" || !files.Folders[2].HasSyncterignore {
		t.Errorf("Other = %+v", files.Folders[2])
	}
}

func TestDetectStignoreOnlyAtChosenRoot(t *testing.T) {
	root := t.TempDir()
	nested := filepath.Join(root, "sub", "deep")
	if err := os.MkdirAll(nested, 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(nested, ".stignore"), []byte("*.tmp\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, recursive := range []bool{false, true} {
		got := DetectLocal([]string{root}, recursive)
		if got.HasStignore || got.Folders[0].HasStignore {
			t.Fatalf("DetectLocal(recursive=%v) = %+v, want nested .stignore ignored", recursive, got)
		}
	}
	if err := os.WriteFile(filepath.Join(root, ".stignore"), []byte("*.tmp\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	for _, recursive := range []bool{false, true} {
		got := DetectLocal([]string{root}, recursive)
		if !got.HasStignore || !got.Folders[0].HasStignore {
			t.Fatalf("DetectLocal(recursive=%v) = %+v, want root .stignore reported", recursive, got)
		}
	}

	nestedFiles := DetectFiles([]string{"Documents/sub/.stignore", "Documents/a.txt"})
	if nestedFiles.HasStignore || nestedFiles.Folders[0].HasStignore {
		t.Fatalf("DetectFiles nested = %+v, want .stignore ignored below the root", nestedFiles)
	}
	rootFiles := DetectFiles([]string{"Documents/.stignore", "Documents/a.txt", ".stignore"})
	if !rootFiles.HasStignore || !rootFiles.Folders[0].HasStignore || !rootFiles.Folders[1].HasStignore {
		t.Fatalf("DetectFiles roots = %+v, want root .stignore reported", rootFiles)
	}
}

func TestParseRules(t *testing.T) {
	empty := ParseRules([]byte("not json"))
	if len(empty.Entries) != 0 || empty.FollowGitignore != nil || empty.FollowStignore != nil {
		t.Fatalf("invalid rules = %+v", empty)
	}
	parsed := ParseRules([]byte(`{"entries":[{"kind":"pattern","value":"*.tmp"}],"follow_gitignore":true,"follow_stignore":null}`))
	if len(parsed.Entries) != 1 || !parsed.FollowsGitignore() || parsed.FollowStignore != nil || parsed.FollowsStignore() {
		t.Fatalf("parsed rules = %+v", parsed)
	}
	raw := string(parsed.JSON())
	if !strings.Contains(raw, `"follow_gitignore":true`) || !strings.Contains(raw, `"follow_stignore":null`) {
		t.Fatalf("canonical JSON = %s", raw)
	}
	for _, bad := range []string{
		`[]`,
		`{"entries":"not-an-array"}`,
		`{"entries":[{"kind":"pattern","value":"*.tmp"}],"follow_gitignore":"true"}`,
		`{"entries":[{"kind":"pattern","value":1}]}`,
	} {
		got := ParseRules([]byte(bad))
		if len(got.Entries) != 0 || got.FollowGitignore != nil || got.FollowStignore != nil {
			t.Errorf("ParseRules(%s) = %+v, want empty rules", bad, got)
		}
	}
}
