//go:build !js

package engine

import (
	"os"
	"path/filepath"
	"regexp"
	"testing"
)

func TestIsOwnHostname(t *testing.T) {
	for _, test := range []struct {
		goos, name string
		want       bool
	}{
		{"android", "localhost", false},
		{"android", "pixel", false}, // may change with every start
		{"ios", "localhost", false},
		{"linux", "localhost", false},
		{"linux", "localhost.localdomain", false},
		{"linux", "(none)", false},
		{"linux", "", false},
		{"linux", "nas", true},
		{"darwin", "Mac.fritz.box", true},
	} {
		if got := isOwnHostname(test.goos, test.name); got != test.want {
			t.Errorf("isOwnHostname(%q, %q) = %v", test.goos, test.name, got)
		}
	}
}

func TestInstallationNameIsMadeOnce(t *testing.T) {
	file := filepath.Join(t.TempDir(), "data", "device-name")
	names := &installationName{byFile: map[string]string{}, label: func() string { return " Pixel 8\n" }}
	if name := names.get(file, false); name != "" {
		t.Fatalf("a lock made the name %q", name)
	}
	name := names.get(file, true)
	if !regexp.MustCompile(`^Pixel 8-[0-9a-f]{4}$`).MatchString(name) {
		t.Fatalf("name = %q", name)
	}
	// The next start, on a device that was renamed meanwhile.
	restarted := &installationName{byFile: map[string]string{}, label: func() string { return "New name" }}
	if again := restarted.get(file, true); again != name {
		t.Fatalf("name after a restart = %q, want %q", again, name)
	}
	other := &installationName{byFile: map[string]string{}, label: func() string { return "Pixel 8" }}
	if same := other.get(filepath.Join(t.TempDir(), "device-name"), true); same == name {
		t.Fatalf("two phones have the name %q", same)
	}
}

func TestInstallationNameThatCannotBeKeptIsNotUsed(t *testing.T) {
	blocker := filepath.Join(t.TempDir(), "file")
	if err := os.WriteFile(blocker, nil, 0o600); err != nil {
		t.Fatal(err)
	}
	names := &installationName{byFile: map[string]string{}, label: func() string { return "Pixel 8" }}
	if name := names.get(filepath.Join(blocker, "device-name"), true); name != "" {
		t.Fatalf("name = %q, want none: it would change with every start", name)
	}
}
