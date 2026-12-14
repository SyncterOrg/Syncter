package main

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// resetPolicyFlags clears the policy set flag values and their Changed
// marks: the command instances persist between runCLI calls in one test
// process.
func resetPolicyFlags() {
	policyTrigger = ""
	policySchedule = ""
	policySources = nil
	policyDebounce = 0
	policyKeepHourly = 0
	policyKeepDaily = 0
	policyKeepWeekly = 0
	policyKeepMonthly = 0
	policyKeepYearly = 0
	policyAutoCheck = false
	policyAutoCleanup = false
	policyNetwork = ""
	policyBatteryAware = false
	policyChargingOnly = false
	policyYes = false
	for _, name := range []string{
		"trigger", "schedule", "source", "debounce",
		"keep-hourly", "keep-daily", "keep-weekly", "keep-monthly", "keep-yearly",
		"auto-check", "auto-cleanup", "network", "battery-aware", "charging-only", "yes",
	} {
		if f := policySetCmd.Flags().Lookup(name); f != nil {
			f.Changed = false
		}
	}
}

// runPolicyCLI runs the CLI with a clean policy flag state.
func runPolicyCLI(t *testing.T, args ...string) (string, error) {
	t.Helper()
	resetPolicyFlags()
	return runCLI(t, args...)
}

// createPolicyRepo inserts one repository row into the sandbox database.
func createPolicyRepo(t *testing.T, path, id, name string) {
	t.Helper()
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	defer st.Close()
	if err := st.UpsertRepository(store.Repository{
		ID: id, Name: name, Path: t.TempDir(), Type: "local",
	}); err != nil {
		t.Fatalf("UpsertRepository(%q): %v", name, err)
	}
}

// storedPolicy reads back the sync policy JSON of a repository.
func storedPolicy(t *testing.T, path, repoID string) map[string]any {
	t.Helper()
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	defer st.Close()
	raw, err := st.Preference("sync_policy::" + repoID)
	if err != nil {
		t.Fatalf("Preference: %v", err)
	}
	var policy map[string]any
	if err := json.Unmarshal([]byte(raw), &policy); err != nil {
		t.Fatalf("unmarshal %q: %v", raw, err)
	}
	return policy
}

// assertNoPolicy fails when a sync policy was stored for the repository.
func assertNoPolicy(t *testing.T, path, repoID string) {
	t.Helper()
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	defer st.Close()
	if _, err := st.Preference("sync_policy::" + repoID); !errors.Is(err, store.ErrNotFound) {
		t.Fatalf("Preference error = %v, want ErrNotFound (nothing written)", err)
	}
}

// setPolicyPref pre-stores a raw sync policy JSON for a repository.
func setPolicyPref(t *testing.T, path, repoID, raw string) {
	t.Helper()
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	defer st.Close()
	if err := st.SetPreference("sync_policy::"+repoID, raw); err != nil {
		t.Fatalf("SetPreference: %v", err)
	}
}

func TestPolicySetWritesGivenKeys(t *testing.T) {
	_, path := newSandboxDB(t)
	createPolicyRepo(t, path, "repo-policy-1", "main")
	src := t.TempDir()

	out, err := runPolicyCLI(t, "policy", "set", "main",
		"--trigger", "scheduled", "--schedule", "  @daily  ", "--source", src,
		"--debounce", "30", "--keep-daily", "9", "--network", "wifiOnly")
	if err != nil {
		t.Fatalf("policy set: %v (out %q)", err, out)
	}
	if !strings.Contains(out, "Policy saved.") {
		t.Errorf("output = %q, want it to contain Policy saved.", out)
	}

	policy := storedPolicy(t, path, "repo-policy-1")
	if policy["mode"] != "backup" {
		t.Errorf("mode = %v, want backup", policy["mode"])
	}
	if policy["trigger"] != "scheduled" {
		t.Errorf("trigger = %v, want scheduled", policy["trigger"])
	}
	if policy["cronExpression"] != "@daily" {
		t.Errorf("cronExpression = %v, want trimmed @daily", policy["cronExpression"])
	}
	if policy["debounceSeconds"] != float64(30) {
		t.Errorf("debounceSeconds = %v, want 30", policy["debounceSeconds"])
	}
	if policy["network"] != "wifiOnly" {
		t.Errorf("network = %v, want wifiOnly", policy["network"])
	}
	sources, ok := policy["syncSources"].([]any)
	if !ok || len(sources) != 1 || sources[0] != src {
		t.Errorf("syncSources = %v, want [%s]", policy["syncSources"], src)
	}
	ret, ok := policy["retention"].(map[string]any)
	if !ok {
		t.Fatalf("retention = %v, want an object", policy["retention"])
	}
	if ret["daily"] != float64(9) {
		t.Errorf("retention.daily = %v, want 9", ret["daily"])
	}
}

func TestPolicySetKeepsUnknownKeys(t *testing.T) {
	_, path := newSandboxDB(t)
	createPolicyRepo(t, path, "repo-policy-2", "main")
	setPolicyPref(t, path, "repo-policy-2",
		`{"mode":"backup","direction":"localToRemote","retention":{"autoPrune":true,"hourly":3}}`)

	if out, err := runPolicyCLI(t, "policy", "set", "main", "--keep-daily", "9"); err != nil {
		t.Fatalf("policy set: %v (out %q)", err, out)
	}

	policy := storedPolicy(t, path, "repo-policy-2")
	if policy["direction"] != "localToRemote" {
		t.Errorf("direction = %v, want it kept", policy["direction"])
	}
	if policy["mode"] != "backup" {
		t.Errorf("mode = %v, want backup", policy["mode"])
	}
	ret, ok := policy["retention"].(map[string]any)
	if !ok {
		t.Fatalf("retention = %v, want an object", policy["retention"])
	}
	if ret["autoPrune"] != true {
		t.Errorf("retention.autoPrune = %v, want it kept", ret["autoPrune"])
	}
	if ret["hourly"] != float64(3) {
		t.Errorf("retention.hourly = %v, want it kept", ret["hourly"])
	}
	if ret["daily"] != float64(9) {
		t.Errorf("retention.daily = %v, want 9", ret["daily"])
	}
	if _, added := ret["autoCleanup"]; added {
		t.Errorf("retention.autoCleanup = %v, want no key added", ret["autoCleanup"])
	}
}

func TestPolicyAutoCleanupConfirm(t *testing.T) {
	_, path := newSandboxDB(t)
	createPolicyRepo(t, path, "repo-policy-3", "main")

	// Without --yes nothing is written.
	if _, err := runPolicyCLI(t, "policy", "set", "main", "--auto-cleanup=true"); err == nil {
		t.Fatal("auto cleanup without --yes succeeded, want an error")
	} else if !strings.Contains(err.Error(), "--yes") {
		t.Errorf("error = %q, want it to mention --yes", err)
	}
	assertNoPolicy(t, path, "repo-policy-3")

	// With --yes the flag is stored.
	if out, err := runPolicyCLI(t, "policy", "set", "main", "--auto-cleanup=true", "--yes"); err != nil {
		t.Fatalf("policy set: %v (out %q)", err, out)
	}
	ret, ok := storedPolicy(t, path, "repo-policy-3")["retention"].(map[string]any)
	if !ok {
		t.Fatal("retention missing, want an object")
	}
	if ret["autoCleanup"] != true {
		t.Errorf("retention.autoCleanup = %v, want true", ret["autoCleanup"])
	}

	// Cleanup already on: no confirmation needed again.
	if out, err := runPolicyCLI(t, "policy", "set", "main", "--auto-cleanup=true"); err != nil {
		t.Fatalf("re-run without --yes: %v (out %q)", err, out)
	}
}

func TestPolicySetBadTrigger(t *testing.T) {
	_, path := newSandboxDB(t)
	createPolicyRepo(t, path, "repo-policy-4", "main")

	if _, err := runPolicyCLI(t, "policy", "set", "main", "--trigger", "sometimes"); err == nil {
		t.Fatal("bad trigger succeeded, want an error")
	} else if !strings.Contains(err.Error(), "--trigger") {
		t.Errorf("error = %q, want it to mention --trigger", err)
	}
	assertNoPolicy(t, path, "repo-policy-4")
}

func TestPolicyShowJSON(t *testing.T) {
	_, path := newSandboxDB(t)
	createPolicyRepo(t, path, "repo-policy-5", "main")
	setPolicyPref(t, path, "repo-policy-5",
		`{"mode":"backup","trigger":"scheduled","retention":{"daily":5}}`)

	// No repo argument: the single repository is used.
	out, err := runPolicyCLI(t, "policy", "show", "--json")
	if err != nil {
		t.Fatalf("policy show: %v (out %q)", err, out)
	}
	var got map[string]any
	if err := json.Unmarshal([]byte(out), &got); err != nil {
		t.Fatalf("output is not JSON: %v (%q)", err, out)
	}
	want := map[string]any{
		"mode":      "backup",
		"trigger":   "scheduled",
		"retention": map[string]any{"daily": float64(5)},
	}
	gotJSON, _ := json.Marshal(got)
	wantJSON, _ := json.Marshal(want)
	if string(gotJSON) != string(wantJSON) {
		t.Errorf("show --json = %s, want %s", gotJSON, wantJSON)
	}
}
