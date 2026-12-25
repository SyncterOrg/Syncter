package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/spf13/cobra"
)

var policyCmd = &cobra.Command{
	Use:   "policy",
	Short: "Show or change a repository's backup policy",
}

var policyShowCmd = &cobra.Command{
	Use:   "show [repo]",
	Short: "Show a repository's backup policy",
	Args:  cobra.MaximumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		repo, err := resolvePolicyRepo(st, policyRepoArg(args))
		if err != nil {
			return err
		}
		policy, err := loadPolicy(st, repo)
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(policy)
		}
		ret := policyRetentionOf(policy)
		folders := "(none)"
		if sources := policyStrings(policy["syncSources"]); len(sources) > 0 {
			folders = strings.Join(sources, ", ")
		}
		trigger := policyString(policy, "trigger", "manual")
		rows := [][2]string{{"Trigger", trigger}}
		// The schedule only matters for the scheduled trigger; the app
		// ignores cronExpression otherwise.
		if trigger == "scheduled" {
			rows = append(rows, [2]string{
				"Schedule", scheduleLabel(policyString(policy, "cronExpression", "")),
			})
		}
		printKV(append(rows,
			[2]string{"Folders", folders},
			[2]string{"Keep hourly", fmt.Sprint(policyInt(ret["hourly"], 24))},
			[2]string{"Keep daily", fmt.Sprint(policyInt(ret["daily"], 7))},
			[2]string{"Keep weekly", fmt.Sprint(policyInt(ret["weekly"], 4))},
			[2]string{"Keep monthly", fmt.Sprint(policyInt(ret["monthly"], 6))},
			[2]string{"Keep yearly", fmt.Sprint(policyInt(ret["yearly"], 2))},
			[2]string{"Auto check", yesNo(policyBool(ret, "autoCheck", true))},
			[2]string{"Auto cleanup", yesNo(policyBool(ret, "autoCleanup", false))},
			[2]string{"Network", policyString(policy, "network", "any")},
			[2]string{"Skip on low battery", yesNo(policyBool(policy, "batteryAware", true))},
			[2]string{"Only when charging", yesNo(policyBool(policy, "chargingOnly", false))},
		))
		return nil
	},
}

// policy set flag values. They persist on the package-level command, so
// tests must reset them between runs (see resetPolicyFlags).
var (
	policyTrigger      string
	policySchedule     string
	policySources      []string
	policyDebounce     int
	policyKeepHourly   int
	policyKeepDaily    int
	policyKeepWeekly   int
	policyKeepMonthly  int
	policyKeepYearly   int
	policyAutoCheck    bool
	policyAutoCleanup  bool
	policyNetwork      string
	policyBatteryAware bool
	policyChargingOnly bool
	policyYes          bool
)

var policySetCmd = &cobra.Command{
	Use:   "set [repo]",
	Short: "Change a repository's backup policy",
	Args:  cobra.MaximumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		repo, err := resolvePolicyRepo(st, policyRepoArg(args))
		if err != nil {
			return err
		}
		policy, err := loadPolicy(st, repo)
		if err != nil {
			return err
		}
		wasCleanupOn := policyBool(policyRetentionOf(policy), "autoCleanup", false)

		f := cmd.Flags()
		if f.Changed("trigger") {
			switch policyTrigger {
			case "manual", "scheduled", "onFileChange", "onAppOpen":
				policy["trigger"] = policyTrigger
			default:
				return fmt.Errorf(
					"--trigger must be manual, scheduled, onFileChange or onAppOpen, got %q", policyTrigger)
			}
		}
		if f.Changed("schedule") {
			// The scheduler knows only these three. It would run anything else at
			// another time than the person asked for.
			switch cron := strings.TrimSpace(policySchedule); cron {
			case "@hourly", "@daily", "@weekly":
				policy["cronExpression"] = cron
			default:
				return fmt.Errorf("--schedule must be @hourly, @daily or @weekly, got %q", policySchedule)
			}
		}
		if f.Changed("source") {
			sources := make([]any, 0, len(policySources))
			for _, src := range policySources {
				abs, err := filepath.Abs(src)
				if err != nil {
					return fmt.Errorf("source %s: %w", src, err)
				}
				if _, err := os.Stat(abs); err != nil {
					return fmt.Errorf("source %s: %w", src, err)
				}
				if issue, _ := resticops.CheckSourceReadable(nil, abs); issue != nil && issue.Reason == resticops.SourceReasonLink {
					return fmt.Errorf("cannot back up %s", resticops.DescribeUnreadable([]resticops.SourceIssue{*issue}))
				}
				sources = append(sources, abs)
			}
			policy["syncSources"] = sources
		}
		if f.Changed("debounce") {
			if policyDebounce < 1 || policyDebounce > 86400 {
				return fmt.Errorf("--debounce must be between 1 and 86400 seconds, got %d", policyDebounce)
			}
			policy["debounceSeconds"] = policyDebounce
		}
		if f.Changed("network") {
			switch policyNetwork {
			case "any", "wifiOnly", "unmeteredOnly":
				policy["network"] = policyNetwork
			default:
				return fmt.Errorf("--network must be any, wifiOnly or unmeteredOnly, got %q", policyNetwork)
			}
		}
		if f.Changed("battery-aware") {
			policy["batteryAware"] = policyBatteryAware
		}
		if f.Changed("charging-only") {
			policy["chargingOnly"] = policyChargingOnly
		}

		keepFlags := []struct {
			name  string
			value int
		}{
			{"keep-hourly", policyKeepHourly},
			{"keep-daily", policyKeepDaily},
			{"keep-weekly", policyKeepWeekly},
			{"keep-monthly", policyKeepMonthly},
			{"keep-yearly", policyKeepYearly},
		}
		touchedRetention := f.Changed("auto-check") || f.Changed("auto-cleanup")
		for _, k := range keepFlags {
			touchedRetention = touchedRetention || f.Changed(k.name)
		}
		if touchedRetention {
			ret, err := policyRetention(policy)
			if err != nil {
				return err
			}
			for _, k := range keepFlags {
				if !f.Changed(k.name) {
					continue
				}
				if k.value < 0 {
					return fmt.Errorf("--%s must be 0 or more, got %d", k.name, k.value)
				}
				ret[strings.TrimPrefix(k.name, "keep-")] = k.value
			}
			if f.Changed("auto-check") {
				ret["autoCheck"] = policyAutoCheck
			}
			if f.Changed("auto-cleanup") {
				ret["autoCleanup"] = policyAutoCleanup
			}
		}
		// Turning cleanup on for the first time needs confirmation: it
		// deletes versions outside the keep counts.
		if f.Changed("auto-cleanup") && policyAutoCleanup && !wasCleanupOn {
			if err := confirmFlag(policyYes,
				"auto cleanup deletes versions outside the keep counts at the next weekly cleanup"); err != nil {
				return err
			}
		}

		data, err := json.Marshal(policy)
		if err != nil {
			return err
		}
		if err := st.SetPreference("sync_policy::"+repo.ID, string(data)); err != nil {
			return err
		}
		shareBackupSettings(st, repo.ID)
		if jsonFlag {
			return printJSON(policy)
		}
		lipgloss.Println(okStyle.Render("Policy saved."))
		return nil
	},
}

// policyRepoArg picks the positional repository argument, else --repo.
func policyRepoArg(args []string) string {
	if len(args) == 1 {
		return args[0]
	}
	return repoFlag
}

// resolvePolicyRepo looks the repository up by name or id; without an
// argument the single repository is used.
func resolvePolicyRepo(st *store.Store, arg string) (store.Repository, error) {
	if arg != "" {
		return st.Repository(arg)
	}
	list, err := st.Repositories()
	if err != nil {
		return store.Repository{}, err
	}
	switch len(list) {
	case 1:
		return list[0], nil
	case 0:
		return store.Repository{}, errors.New(
			"no repositories yet; add one with `syncter repo add` or in the Syncter app")
	default:
		return store.Repository{}, errors.New(
			"several repositories; pass the repo name (see: syncter repo list)")
	}
}

// loadPolicy reads a repository's sync policy from app_preferences, an
// empty map when it was never stored.
func loadPolicy(st *store.Store, repo store.Repository) (map[string]any, error) {
	raw, err := st.Preference("sync_policy::" + repo.ID)
	if errors.Is(err, store.ErrNotFound) {
		return map[string]any{}, nil
	}
	if err != nil {
		return nil, err
	}
	var policy map[string]any
	if err := json.Unmarshal([]byte(raw), &policy); err != nil {
		return nil, fmt.Errorf("stored policy of %s is not valid JSON: %w", repo.Name, err)
	}
	if policy == nil {
		policy = map[string]any{}
	}
	return policy, nil
}

// policyRetention returns the retention object of a policy, creating it when
// absent. A stored non-object is refused so it is never replaced.
func policyRetention(policy map[string]any) (map[string]any, error) {
	raw, ok := policy["retention"]
	if !ok || raw == nil {
		ret := map[string]any{}
		policy["retention"] = ret
		return ret, nil
	}
	ret, ok := raw.(map[string]any)
	if !ok {
		return nil, errors.New("stored retention in the policy is not a JSON object")
	}
	return ret, nil
}

// policyRetentionOf reads retention without mutating the policy; a missing
// or broken value yields an empty map so defaults apply.
func policyRetentionOf(policy map[string]any) map[string]any {
	if ret, ok := policy["retention"].(map[string]any); ok {
		return ret
	}
	return map[string]any{}
}

// scheduleLabel shows the cron expression next to what the scheduler makes
// of it (scheduler.ScheduleInterval).
func scheduleLabel(cron string) string {
	cron = strings.TrimSpace(cron)
	var meaning string
	switch scheduler.ScheduleInterval(cron) {
	case time.Hour:
		meaning = "hourly"
	case 24 * time.Hour:
		meaning = "daily"
	case 7 * 24 * time.Hour:
		meaning = "weekly"
	default:
		meaning = "every 15 minutes"
	}
	if cron == "" {
		return meaning
	}
	return cron + " (" + meaning + ")"
}

func policyString(m map[string]any, key, def string) string {
	if v, ok := m[key].(string); ok {
		return v
	}
	return def
}

func policyBool(m map[string]any, key string, def bool) bool {
	if v, ok := m[key].(bool); ok {
		return v
	}
	return def
}

// policyInt reads a JSON number (float64 after unmarshal) as an int.
func policyInt(v any, def int) int {
	switch n := v.(type) {
	case float64:
		return int(n)
	case int:
		return n
	}
	return def
}

// policyStrings reads a JSON array of strings; anything else yields nil.
func policyStrings(v any) []string {
	list, ok := v.([]any)
	if !ok {
		return nil
	}
	out := make([]string, 0, len(list))
	for _, item := range list {
		if s, ok := item.(string); ok {
			out = append(out, s)
		}
	}
	return out
}

func init() {
	policyCmd.AddCommand(policyShowCmd, policySetCmd)
	f := policySetCmd.Flags()
	f.StringVar(&policyTrigger, "trigger", "", "when backups run: manual|scheduled|onFileChange|onAppOpen")
	f.StringVar(&policySchedule, "schedule", "", "how often a scheduled backup runs: @hourly, @daily or @weekly")
	f.StringArrayVar(&policySources, "source", nil, "folder to back up; repeat to add more")
	f.IntVar(&policyDebounce, "debounce", 0, "seconds to wait after changes (1-86400)")
	f.IntVar(&policyKeepHourly, "keep-hourly", 0, "hourly snapshots to keep")
	f.IntVar(&policyKeepDaily, "keep-daily", 0, "daily snapshots to keep")
	f.IntVar(&policyKeepWeekly, "keep-weekly", 0, "weekly snapshots to keep")
	f.IntVar(&policyKeepMonthly, "keep-monthly", 0, "monthly snapshots to keep")
	f.IntVar(&policyKeepYearly, "keep-yearly", 0, "yearly snapshots to keep")
	f.BoolVar(&policyAutoCheck, "auto-check", false, "check repository health every week")
	f.BoolVar(&policyAutoCleanup, "auto-cleanup", false, "delete versions outside the keep counts")
	f.StringVar(&policyNetwork, "network", "", "network constraint: any|wifiOnly|unmeteredOnly")
	f.BoolVar(&policyBatteryAware, "battery-aware", false, "skip backups on a low battery")
	f.BoolVar(&policyChargingOnly, "charging-only", false, "wait for a charger when the battery is low")
	f.BoolVar(&policyYes, "yes", false, "skip the confirmation")
}
