//go:build !js

package engine

import "testing"

func TestSummarizeCheckOutput(t *testing.T) {
	differences, missing := summarizeCheckOutput(
		"= same.txt\n+ only-source.txt\n- only-destination.txt\n* changed.txt\n! failed.txt\n",
	)
	if differences != 4 {
		t.Fatalf("differences=%d, want 4", differences)
	}
	if missing != 2 {
		t.Fatalf("missing=%d, want 2", missing)
	}
}
