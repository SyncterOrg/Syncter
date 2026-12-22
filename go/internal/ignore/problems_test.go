package ignore

import (
	"errors"
	"strings"
	"testing"
)

func problemTree(files map[string]string, readErr map[string]error, problems *[]Problem) Tree {
	return Tree{
		ReadFile: func(rel string) ([]byte, bool, error) {
			if err, ok := readErr[rel]; ok {
				return nil, false, err
			}
			value, ok := files[rel]
			if !ok {
				return nil, false, nil
			}
			return []byte(value), true, nil
		},
		PathOf: func(rel string) string { return rel },
		Problemf: func(p Problem) {
			*problems = append(*problems, p)
		},
	}
}

func TestProblemsAreStructured(t *testing.T) {
	files := map[string]string{
		".stignore": "#include missing.txt\n#include extra.txt\n#include extra.txt\n#include loop.txt\n[bad\n*.tmp\n",
		"extra.txt": "*.log\n",
		"loop.txt":  "#include .stignore\n",
	}
	readErr := map[string]error{"sub/.gitignore": errors.New("permission denied")}
	var problems []Problem
	tree := problemTree(files, readErr, &problems)
	rules := Rules{Entries: []Entry{}, FollowGitignore: BoolPtr(true), FollowStignore: BoolPtr(true)}
	matcher := NewMatcher(rules, tree, nil)
	// Force every ignore file to load and evaluate.
	_ = matcher.Excluded("a.tmp", false)
	_ = matcher.Excluded("sub/bad.x", false)

	want := []Problem{
		{File: ".stignore", Kind: ProblemIncludeMissing, Include: "missing.txt"},
		{File: ".stignore", Kind: ProblemIncludeDuplicate, Include: "extra.txt"},
		{File: "loop.txt", Kind: ProblemIncludeCycle, Include: ".stignore"},
		{File: ".stignore", Line: 5, Kind: ProblemInvalidLine},
		{File: "sub/.gitignore", Kind: ProblemUnreadable},
	}
	if len(problems) != len(want) {
		t.Fatalf("problems = %+v, want %+v", problems, want)
	}
	for i := range want {
		if problems[i] != want[i] {
			t.Errorf("problem[%d] = %+v, want %+v", i, problems[i], want[i])
		}
	}
	for i, p := range problems {
		if !strings.HasPrefix(p.Warning(), "ignore file ") {
			t.Errorf("problem[%d] warning = %q, want ignore file prefix", i, p.Warning())
		}
	}
}

func TestRuleCapCountsStignoreAndSyncterignoreTogether(t *testing.T) {
	half := maxIgnoreRules / 2
	var st, syn strings.Builder
	for i := 0; i <= half; i++ { // half+1 patterns: one over the cap
		st.WriteString("st-")
		st.WriteString(string(rune('a' + i%26)))
		st.WriteString("\n")
	}
	for i := 0; i < half; i++ {
		syn.WriteString("syn-")
		syn.WriteString(string(rune('a' + i%26)))
		syn.WriteString("\n")
	}
	files := map[string]string{
		".stignore":      st.String(),
		".syncterignore": syn.String(),
	}
	var problems []Problem
	rules := Rules{Entries: []Entry{}, FollowStignore: BoolPtr(true)}
	matcher := NewMatcher(rules, problemTree(files, nil, &problems), nil)
	_ = matcher.Excluded("x.tmp", false)

	var tooMany []Problem
	for _, p := range problems {
		if p.Kind == ProblemTooManyRules {
			tooMany = append(tooMany, p)
		}
	}
	if len(tooMany) != 1 || tooMany[0].File != ".syncterignore" {
		t.Fatalf("problems = %+v, want one too_many_rules at .syncterignore", problems)
	}
}

func TestProblemTooManyRulesAndIncludeUnreadable(t *testing.T) {
	var lines strings.Builder
	lines.WriteString("#include locked.txt\n")
	for i := 0; i < maxIgnoreRules+2; i++ {
		lines.WriteString("pattern-")
		lines.WriteString(string(rune('a' + i%26)))
		lines.WriteString("\n")
	}
	files := map[string]string{
		".stignore":  lines.String(),
		"locked.txt": "*.lock\n",
	}
	readErr := map[string]error{"locked.txt": errors.New("denied")}
	var problems []Problem
	rules := Rules{Entries: []Entry{}, FollowStignore: BoolPtr(true)}
	matcher := NewMatcher(rules, problemTree(files, readErr, &problems), nil)
	_ = matcher.Excluded("x.tmp", false)

	var includeUnreadable, tooMany int
	for _, p := range problems {
		switch p.Kind {
		case ProblemIncludeUnreadable:
			includeUnreadable++
			if p.Include != "locked.txt" || p.File != ".stignore" {
				t.Errorf("include problem = %+v", p)
			}
		case ProblemTooManyRules:
			tooMany++
			if p.File != ".stignore" {
				t.Errorf("too many rules problem = %+v", p)
			}
		}
	}
	if includeUnreadable != 1 || tooMany != 1 {
		t.Fatalf("problems = %+v, want one include_unreadable and one too_many_rules", problems)
	}
}

func TestCheckPattern(t *testing.T) {
	for _, pattern := range []string{"*.log", "!keep.log", "build/", "/dist", "a[bc].txt", "# note", ""} {
		if err := CheckPattern(pattern); err != nil {
			t.Errorf("CheckPattern(%q) = %v", pattern, err)
		}
	}
	if err := CheckPattern("[a-"); err == nil {
		t.Error("a pattern that cannot be read was accepted")
	}
	if problems, err := CheckPatternsRequest([]byte(`{"patterns":["*.log","[a-"]}`)); err != nil || len(problems) != 1 || problems[0].Pattern != "[a-" || problems[0].Reason == "" {
		t.Errorf("problems = %v, %v", problems, err)
	}
	if _, err := CheckPatternsRequest([]byte(`{"patterns":"*.log"}`)); err == nil {
		t.Error("a text instead of a list was accepted")
	}
}
