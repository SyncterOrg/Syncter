package locations

import (
	"errors"
	"testing"
)

func codeOf(err error) string {
	var le *Error
	if errors.As(err, &le) {
		return le.Code
	}
	return ""
}

func TestParseRoundTrip(t *testing.T) {
	cases := []string{
		"local:home",
		"local:desktop/Projects/notes.md",
		"conn:0123456789abcdef/Photos/2026",
		"snap:fedcba9876543210/0a1b2c3d/home/alex/file.txt",
		"pair:p1/a/Shared/doc.pdf",
		"pair:p1/b",
	}
	for _, raw := range cases {
		id, err := Parse(raw)
		if err != nil {
			t.Fatalf("Parse(%q): %v", raw, err)
		}
		if got := id.Format(); got != raw {
			t.Errorf("Format(Parse(%q)) = %q", raw, got)
		}
	}
}

func TestParseDropsEmptyAndDotSegments(t *testing.T) {
	id, err := Parse("local:home//./a/")
	if err != nil {
		t.Fatal(err)
	}
	if id.Rel != "a" {
		t.Errorf("Rel = %q, want %q", id.Rel, "a")
	}
	if got := id.Format(); got != "local:home/a" {
		t.Errorf("canonical = %q", got)
	}
}

func TestParseEscapesSpecialNames(t *testing.T) {
	raw := "local:home/100%25%20done/a%20b%23c.txt"
	id, err := Parse(raw)
	if err != nil {
		t.Fatal(err)
	}
	if id.Rel != "100% done/a b#c.txt" {
		t.Errorf("Rel = %q", id.Rel)
	}
	if got := id.Format(); got != raw {
		t.Errorf("Format = %q, want %q", got, raw)
	}
}

func TestParseRejects(t *testing.T) {
	cases := []struct {
		raw  string
		code string
	}{
		{"local", "INVALID_LOCATION"},
		{"local:", "INVALID_LOCATION"},
		{"nope:x", "INVALID_LOCATION"},
		{"local:home/../etc", "PATH_ESCAPE"},
		{"local:home/%2E%2E/x", "PATH_ESCAPE"},
		{"local:home/a%5Cb", "INVALID_LOCATION"},
		{"local:home/a%2Fb", "INVALID_LOCATION"},
		{"snap:r1", "INVALID_LOCATION"},
		{"snap:r1/zz", "INVALID_LOCATION"},
		{"pair:p1", "INVALID_LOCATION"},
		{"pair:p1/c/x", "INVALID_LOCATION"},
		{"local:home/%zz", "INVALID_LOCATION"},
	}
	for _, c := range cases {
		_, err := Parse(c.raw)
		if got := codeOf(err); got != c.code {
			t.Errorf("Parse(%q) code = %q, want %q (err %v)", c.raw, got, c.code, err)
		}
	}
}

func TestTokensDoNotShowRemoteName(t *testing.T) {
	tok := ConnectionToken("gdrive_abc")
	if len(tok) != 16 {
		t.Fatalf("token length %d, want 16", len(tok))
	}
	if ConnectionToken("gdrive_abc") != tok {
		t.Error("token is not stable")
	}
	if ConnectionToken("other") == tok {
		t.Error("different remotes share a token")
	}
	if RepositoryToken("local", "/a") == ConnectionToken("local") {
		t.Error("repository and connection tokens collide")
	}
}
