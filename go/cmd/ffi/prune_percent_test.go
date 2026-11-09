//go:build !js

package main

import "testing"

func TestParsePrunePercent(t *testing.T) {
	valid := []struct {
		raw  string
		want float64
	}{
		{raw: "", want: 5},
		{raw: "5", want: 5},
		{raw: "5%", want: 5},
		{raw: " 12.5% ", want: 12.5},
		{raw: "0", want: 0},
		{raw: "0%", want: 0},
		{raw: "100", want: 100},
		{raw: "100%", want: 100},
	}

	for _, tt := range valid {
		t.Run("valid_"+tt.raw, func(t *testing.T) {
			got, err := parsePrunePercent(tt.raw)
			if err != nil {
				t.Fatalf("parsePrunePercent(%q) returned error: %v", tt.raw, err)
			}
			if got != tt.want {
				t.Fatalf("parsePrunePercent(%q) = %v, want %v", tt.raw, got, tt.want)
			}
		})
	}

	invalid := []string{"-1", "-0.1%", "101", "101%", "abc", "%", "5%%", "NaN", "Inf", "-Inf"}

	for _, raw := range invalid {
		t.Run("invalid_"+raw, func(t *testing.T) {
			if _, err := parsePrunePercent(raw); err == nil {
				t.Fatalf("parsePrunePercent(%q) = nil error, want error", raw)
			}
		})
	}
}
