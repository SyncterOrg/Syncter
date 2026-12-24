//go:build !js

package engine

import (
	"testing"
	"time"
)

func TestLinkEndNoteIsHonestAboutTheEnd(t *testing.T) {
	const day = 24 * time.Hour
	for _, c := range []struct {
		backend string
		asked   time.Duration
		note    bool
	}{
		{"drive", day, true},
		{"dropbox", day, true},
		{"b2", day, true},
		{"s3", 7 * day, false},
		{"s3", 8 * day, true},
		{"onedrive", 30 * day, false},
	} {
		if got := linkEndNote(c.backend, c.asked); (got != "") != c.note {
			t.Errorf("%s for %v: note %q", c.backend, c.asked, got)
		}
	}
}
