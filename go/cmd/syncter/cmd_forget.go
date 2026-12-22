package main

import (
	"fmt"
	"strings"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/spf13/cobra"
)

var (
	forgetKeepLast    int
	forgetKeepHourly  int
	forgetKeepDaily   int
	forgetKeepWeekly  int
	forgetKeepMonthly int
	forgetKeepYearly  int
	forgetGroupBy     string
	forgetDryRun      bool
	forgetYes         bool
)

var forgetCmd = &cobra.Command{
	Use:   "forget [snapshot...]",
	Short: "Remove snapshots, by id or by keep-policy",
	RunE: func(cmd *cobra.Command, args []string) error {
		defer cancelOnInterrupt()()
		for _, keep := range []struct {
			flag  string
			count int
		}{
			{"keep-last", forgetKeepLast},
			{"keep-hourly", forgetKeepHourly},
			{"keep-daily", forgetKeepDaily},
			{"keep-weekly", forgetKeepWeekly},
			{"keep-monthly", forgetKeepMonthly},
			{"keep-yearly", forgetKeepYearly},
		} {
			// The policy would keep nothing for a count below 0.
			if keep.count < 0 {
				return fmt.Errorf("--%s must be 0 or more, got %d", keep.flag, keep.count)
			}
		}
		policyMode := forgetKeepLast > 0 || forgetKeepHourly > 0 || forgetKeepDaily > 0 ||
			forgetKeepWeekly > 0 || forgetKeepMonthly > 0 || forgetKeepYearly > 0

		var groupBy map[string]bool
		if policyMode {
			if len(args) > 0 {
				return fmt.Errorf("pass snapshot IDs or --keep-* flags, not both")
			}
			if !forgetDryRun {
				if err := confirmFlag(forgetYes, "forget removes snapshots"); err != nil {
					return err
				}
			}
			var err error
			if groupBy, err = parseGroupBy(forgetGroupBy); err != nil {
				return err
			}
		} else {
			if len(args) == 0 {
				return fmt.Errorf("pass snapshot IDs or --keep-* flags")
			}
			if !forgetDryRun {
				if err := confirmFlag(forgetYes, "forget removes snapshots"); err != nil {
					return err
				}
			}
		}

		s, err := openRepo(repoFlag)
		if err != nil {
			return err
		}
		req := s.target()
		if policyMode {
			req["dry_run"] = forgetDryRun
			req["policy"] = map[string]any{
				"last":    forgetKeepLast,
				"hourly":  forgetKeepHourly,
				"daily":   forgetKeepDaily,
				"weekly":  forgetKeepWeekly,
				"monthly": forgetKeepMonthly,
				"yearly":  forgetKeepYearly,
			}
			req["group_by"] = groupBy
			data, err := parseEnvelope(engine.RcloneForgetByPolicyByBackup(mustJSON(req)))
			if err != nil {
				return err
			}
			return printData(data)
		}
		ids := make([]string, 0, len(args))
		for _, ref := range args {
			id, err := s.resolveSnapshot(ref)
			if err != nil {
				return err
			}
			ids = append(ids, id)
		}
		if forgetDryRun {
			if jsonFlag {
				return printJSON(map[string]any{"dry_run": true, "forgotten": ids})
			}
			for _, id := range ids {
				lipgloss.Println("would remove snapshot " + shortID(id))
			}
			return nil
		}
		req["snapshot_ids"] = ids
		data, err := parseEnvelope(engine.RcloneForgetSnapshotsByBackup(mustJSON(req)))
		if err != nil {
			return err
		}
		return printData(data)
	},
}

// parseGroupBy validates a comma list of host, path and tag.
func parseGroupBy(raw string) (map[string]bool, error) {
	out := map[string]bool{}
	for _, part := range strings.Split(raw, ",") {
		switch entry := strings.TrimSpace(part); entry {
		case "host", "path", "tag":
			out[entry] = true
		default:
			return nil, fmt.Errorf(
				"invalid --group-by %q: use host, path and/or tag", entry)
		}
	}
	return out, nil
}

func init() {
	forgetCmd.Flags().IntVar(&forgetKeepLast, "keep-last", 0, "keep the newest N snapshots")
	forgetCmd.Flags().IntVar(&forgetKeepHourly, "keep-hourly", 0, "keep N hourly snapshots")
	forgetCmd.Flags().IntVar(&forgetKeepDaily, "keep-daily", 0, "keep N daily snapshots")
	forgetCmd.Flags().IntVar(&forgetKeepWeekly, "keep-weekly", 0, "keep N weekly snapshots")
	forgetCmd.Flags().IntVar(&forgetKeepMonthly, "keep-monthly", 0, "keep N monthly snapshots")
	forgetCmd.Flags().IntVar(&forgetKeepYearly, "keep-yearly", 0, "keep N yearly snapshots")
	forgetCmd.Flags().StringVar(&forgetGroupBy, "group-by", "host,path", "group policy snapshots by host,path,tag")
	forgetCmd.Flags().BoolVar(&forgetDryRun, "dry-run", false, "show what would be forgotten")
	forgetCmd.Flags().BoolVar(&forgetYes, "yes", false, "confirm removing snapshots")
}
