//go:build !js

package main

import "testing"

func TestValidatePruneRequest(t *testing.T) {
	if err := validatePruneRequest(pruneRequest{UnusedPercent: "5"}); err != nil {
		t.Fatalf("valid prune rejected: %v", err)
	}
	if err := validatePruneRequest(pruneRequest{UnusedPercent: "101"}); err == nil {
		t.Fatal("invalid percent accepted")
	}
	if err := validatePruneRequest(pruneRequest{
		UnusedPercent:       "5",
		RepackCacheableOnly: true,
		RepackUncompressed:  true,
	}); err == nil {
		t.Fatal("mutually exclusive repack options accepted")
	}
}
