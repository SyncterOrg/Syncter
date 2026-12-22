package resticops

import (
	"testing"

	"github.com/restic/restic/pkg/client_adapter"
)

func TestParsePrunePercent(t *testing.T) {
	valid := map[string]float64{"": 5, "5": 5, "5%": 5, " 12.5% ": 12.5, "0": 0, "0%": 0, "100": 100, "100%": 100}
	for raw, want := range valid {
		got, err := ParsePrunePercent(raw)
		if err != nil || got != want {
			t.Errorf("ParsePrunePercent(%q) = %v, %v; want %v", raw, got, err, want)
		}
	}
	for _, raw := range []string{"-1", "-0.1%", "101", "101%", "abc", "%", "5%%", "NaN", "Inf", "-Inf"} {
		if _, err := ParsePrunePercent(raw); err == nil || Code(err, "") != "INVALID_PERCENT" {
			t.Errorf("ParsePrunePercent(%q) err = %v, want INVALID_PERCENT", raw, err)
		}
	}
}

func TestPruneRequestValidate(t *testing.T) {
	if err := (PruneRequest{UnusedPercent: "5"}).Validate(); err != nil {
		t.Fatalf("valid prune rejected: %v", err)
	}
	if err := (PruneRequest{UnusedPercent: "101"}).Validate(); Code(err, "") != "INVALID_PERCENT" {
		t.Fatalf("invalid percent: err = %v", err)
	}
	err := (PruneRequest{UnusedPercent: "5", RepackCacheableOnly: true, RepackUncompressed: true}).Validate()
	if Code(err, "") != "INVALID_OPTIONS" {
		t.Fatalf("mutually exclusive repack options: err = %v", err)
	}
}

func TestValidateExpirePolicy(t *testing.T) {
	for _, tc := range []struct {
		policy  client_adapter.ExpirePolicy
		wantErr bool
	}{
		{client_adapter.ExpirePolicy{}, true},
		{client_adapter.ExpirePolicy{Last: 1}, false},
		{client_adapter.ExpirePolicy{Daily: 7}, false},
		{client_adapter.ExpirePolicy{Last: 5, Hourly: 24, Daily: 7, Weekly: 4, Monthly: 6, Yearly: 2}, false},
		{client_adapter.ExpirePolicy{Last: -1}, false}, // keep all
	} {
		err := ValidateExpirePolicy(tc.policy)
		if (err != nil) != tc.wantErr {
			t.Errorf("ValidateExpirePolicy(%+v) = %v, wantErr %v", tc.policy, err, tc.wantErr)
		}
		if err != nil && Code(err, "") != "EMPTY_POLICY" {
			t.Errorf("code = %q, want EMPTY_POLICY", Code(err, ""))
		}
	}
	// A negative count keeps nothing of its kind, so this would remove all.
	for _, policy := range []client_adapter.ExpirePolicy{{Last: -5}, {Daily: 7, Weekly: -2}} {
		if err := ValidateExpirePolicy(policy); Code(err, "") != "INVALID_POLICY" {
			t.Errorf("ValidateExpirePolicy(%+v) = %v, want INVALID_POLICY", policy, err)
		}
	}
}
