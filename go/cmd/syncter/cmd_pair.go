package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/foldersync"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/google/uuid"
	"github.com/spf13/cobra"
)

var pairLimit int

var pairCmd = &cobra.Command{
	Use:   "pair",
	Short: "Inspect and run folder sync pairs",
}

var pairListCmd = &cobra.Command{
	Use:   "list",
	Short: "List sync pairs",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		pairs, err := st.SyncPairs()
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(pairs)
		}
		rows := make([][]string, 0, len(pairs))
		for _, p := range pairs {
			rows = append(rows, []string{
				p.Name,
				shortID(p.ID),
				p.Mode,
				pairSchedule(p),
				yesNo(p.Enabled),
				p.Status,
			})
		}
		printTable([]string{"NAME", "ID", "MODE", "SCHEDULE", "ENABLED", "STATUS"}, rows)
		return nil
	},
}

var pairShowCmd = &cobra.Command{
	Use:   "show <pair>",
	Short: "Show one sync pair",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(p)
		}
		rules := ignore.ParseRules(p.ExcludeJSON)
		printKV([][2]string{
			{"ID", p.ID},
			{"Name", p.Name},
			{"Repository", p.RepositoryID},
			{"Mode", p.Mode},
			{"Enabled", yesNo(p.Enabled)},
			{"Schedule", pairSchedule(p)},
			{"Encryption", p.EncryptionMode},
			{"Network", p.NetworkConstraint},
			{"Skip on low battery", yesNo(p.BatteryAware)},
			{"Only when charging", yesNo(p.ChargingOnly)},
			{"Status", p.Status},
			{"Sources", compactJSON(p.Sources)},
			{"Destinations", compactJSON(p.Destinations)},
			{"Never sync", excludedEntriesText(rules)},
			{"Follow .gitignore", followAnswerText(rules.FollowGitignore)},
			{"Follow .stignore", followAnswerText(rules.FollowStignore)},
			{"Last run", p.LastRunID},
			{"Updated", time.UnixMilli(p.UpdatedAt).Format("2006-01-02 15:04")},
		})
		return nil
	},
}

var pairRunsCmd = &cobra.Command{
	Use:   "runs <pair>",
	Short: "List recent runs of a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		runs, err := st.SyncRuns(p.ID, pairLimit)
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(runs)
		}
		rows := make([][]string, 0, len(runs))
		for _, r := range runs {
			rows = append(rows, []string{
				time.UnixMilli(r.StartedAt).Format("2006-01-02 15:04"),
				r.Status,
				r.TriggerType,
				r.Mode,
				yesNo(r.DryRun),
				r.ErrorMessage,
			})
		}
		printTable([]string{"STARTED", "STATUS", "TRIGGER", "MODE", "DRY-RUN", "ERROR"}, rows)
		return nil
	},
}

var pairEnableCmd = &cobra.Command{
	Use:   "enable <pair>",
	Short: "Enable a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE:  setPairEnabled(true),
}

var pairDisableCmd = &cobra.Command{
	Use:   "disable <pair>",
	Short: "Disable a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE:  setPairEnabled(false),
}

// setPairEnabled builds the RunE for enable and disable.
func setPairEnabled(enabled bool) func(*cobra.Command, []string) error {
	verb := "disabled"
	if enabled {
		verb = "enabled"
	}
	return func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		if err := st.SetSyncPairEnabled(p.ID, enabled); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]any{"id": p.ID, "enabled": enabled})
		}
		lipgloss.Println(okStyle.Render(verb + " " + p.Name))
		return nil
	}
}

var (
	pairRunDryRun         bool
	pairRunResync         bool
	pairRunResyncMode     string
	pairRunAllowEmptySide bool
)

var pairRunCmd = &cobra.Command{
	Use:   "run <pair>",
	Short: "Run a sync pair now and wait for it to finish",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		ctx, stop := interruptContext(cmd.Context())
		defer stop()
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		if err := configureEngine(); err != nil {
			return err
		}
		runner := &foldersync.Runner{Store: st}
		// Only encrypted destinations need the vault (for the crypt key).
		if strings.ToLower(strings.TrimSpace(p.EncryptionMode)) != "none" {
			v, err := unlockVault()
			if err != nil {
				return err
			}
			runner.Vault = v
		}
		prog := newProgressLine()
		runner.OnProgress = pairProgress(prog)
		run, err := runner.Run(ctx, p.ID, foldersync.Options{
			DryRun:         pairRunDryRun,
			Resync:         pairRunResync,
			ResyncMode:     pairRunResyncMode,
			AllowEmptySide: pairRunAllowEmptySide,
		})
		prog.Done()
		if err != nil {
			return err
		}
		printPairRunIgnoreProblems(run.Stats)
		skippedCount := printPairRunSkipped(run.Stats)
		if jsonFlag {
			if err := printJSON(run); err != nil {
				return err
			}
		} else if run.Status == "success" {
			lipgloss.Println(okStyle.Render("synced " + p.Name))
		} else {
			printPairRunStopReport(p.Name, run.Status, run.ErrorMessage, run.Stats)
		}
		if run.Status != "success" {
			code := 1
			if ctx.Err() != nil {
				code = 130
			}
			return &engineError{Code: "SYNC_" + strings.ToUpper(run.Status), Message: "sync " + run.Status, ExitCode: code}
		}
		if skippedCount > 0 {
			// Like `syncter backup`: skipped files are printed as warnings on
			// stderr and the command exits 3.
			return &silentExitError{code: 3, message: fmt.Sprintf("%d file(s) skipped", skippedCount)}
		}
		return nil
	},
}

// pairProgress shows a running sync on prog.
func pairProgress(prog *progressLine) func(store.SyncRun, map[string]any) {
	lastWaitTry := 0
	return func(_ store.SyncRun, data map[string]any) {
		done, _ := data["bytesDone"].(float64)
		total, _ := data["totalBytes"].(float64)
		phase, _ := data["phase"].(string)
		fraction := 0.0
		if total > 0 {
			fraction = done / total
		}
		prog.Update(fraction, phase)
		// The empty-side re-check wait prints once per try: "waiting for <name>: try k of 3".
		if phase == "waiting_empty_side" {
			waiting, _ := data["waiting"].(map[string]any)
			try, _ := waiting["try"].(float64)
			if int(try) > 0 && int(try) != lastWaitTry {
				lastWaitTry = int(try)
				tries, _ := waiting["tries"].(float64)
				name, _ := waiting["name"].(string)
				// With --json, stdout holds the result and nothing else.
				out := os.Stdout
				if jsonFlag {
					out = os.Stderr
				}
				fmt.Fprintf(out, "waiting for %s: try %d of %d\n", name, int(try), int(tries))
			}
		}
	}
}

// printPairRunSkipped prints each skipped file of a finished folder-sync run
// as a warning line on stderr and returns the exact skipped count.
func printPairRunSkipped(stats json.RawMessage) int {
	var report struct {
		Skipped []resticops.SourceIssue `json:"skipped"`
		// The engine sends the count whenever the list is present, so it is
		// exact even when the list was capped.
		SkippedCount int `json:"skipped_count"`
	}
	if err := json.Unmarshal(stats, &report); err != nil {
		return 0
	}
	for _, item := range report.Skipped {
		fmt.Fprintln(os.Stderr, "warning: skipped "+item.Path+" ("+item.Reason+")")
	}
	if report.SkippedCount > len(report.Skipped) {
		return report.SkippedCount
	}
	return len(report.Skipped)
}

// printPairRunIgnoreProblems prints each ignore-file problem of a finished
// folder-sync run as a warning line on stderr.
func printPairRunIgnoreProblems(stats json.RawMessage) {
	var report struct {
		IgnoreProblems []ignore.Problem `json:"ignore_problems"`
	}
	if err := json.Unmarshal(stats, &report); err != nil {
		return
	}
	for _, problem := range report.IgnoreProblems {
		fmt.Fprintln(os.Stderr, "warning: "+problem.Warning())
	}
}

// printPairRunEmptyReview prints what a stop with an empty-side review would
// delete or copy: the first 20 paths, then "... and N more". It reports
// whether the run carried a review.
func printPairRunEmptyReview(stats json.RawMessage) bool {
	var report struct {
		Review *struct {
			Kind  string `json:"kind"`
			Files []struct {
				Path string `json:"path"`
			} `json:"files"`
			Count int `json:"count"`
		} `json:"review"`
	}
	if err := json.Unmarshal(stats, &report); err != nil || report.Review == nil {
		return false
	}
	review := report.Review
	verb := "delete"
	if review.Kind == "copy" {
		verb = "copy"
	}
	fmt.Printf("would %s %d file(s):\n", verb, review.Count)
	shown := 0
	for _, file := range review.Files {
		if shown == 20 {
			break
		}
		fmt.Printf("  %s\n", file.Path)
		shown++
	}
	if review.Count > shown {
		fmt.Printf("  ... and %d more\n", review.Count-shown)
	}
	return true
}

// printPairRunStopReport prints what a stopped `pair run` shows: the status
// line, the engine's error, the empty-side review list and - when the stop
// carried a review - the hint that names the flag.
func printPairRunStopReport(name, status, errorMessage string, stats json.RawMessage) {
	lipgloss.Println(errorStyle.Render(name + ": " + status))
	if errorMessage != "" {
		lipgloss.Println(errorMessage)
	}
	if printPairRunEmptyReview(stats) {
		lipgloss.Println(errorStyle.Render(
			"hint: run again with --allow-empty-side to do it anyway"))
	}
}

// pairSchedule is the schedule column: the type, plus " every Nm" for an
// interval schedule.
func pairSchedule(p store.SyncPair) string {
	if p.ScheduleType == "interval" {
		return fmt.Sprintf("%s every %dm", p.ScheduleType, p.IntervalMinutes)
	}
	return p.ScheduleType
}

// Defaults shared by pair add and edit, matching the app's SyncPair.
const (
	defaultPairMode      = "copy"
	defaultPairSchedule  = "onChange"
	defaultPairInterval  = 30
	defaultPairDebounce  = 5
	defaultPairMaxDelete = 100
	defaultPairEncrypt   = "required"
	defaultPairNetwork   = "any"
)

// pairFlagNames are the flags pair add and pair edit share. Their values are
// package-level, so takePairFlags resets them after every run.
var pairFlagNames = []string{
	"name", "from", "to", "mode", "schedule", "interval", "debounce",
	"filter", "no-source-folder", "max-delete", "no-trash",
	"exclude-path", "exclude-pattern", "follow-gitignore", "follow-stignore",
	"clear-excludes", "encryption", "network", "battery-aware",
	"charging-only", "yes",
}

var (
	pairFlagName            string
	pairFlagFrom            string
	pairFlagTo              string
	pairFlagMode            string
	pairFlagSchedule        string
	pairFlagInterval        int
	pairFlagDebounce        int
	pairFlagFilters         []string
	pairFlagNoSource        bool
	pairFlagMaxDelete       int
	pairFlagNoTrash         bool
	pairFlagExcludePaths    []string
	pairFlagExcludePatterns []string
	pairFlagFollowGitignore string
	pairFlagFollowStignore  string
	pairFlagClearExcludes   bool
	pairFlagEncryption      string
	pairFlagNetwork         string
	pairFlagBatteryAware    bool
	pairFlagChargingOnly    bool
	pairFlagYes             bool
	pairRemoveYes           bool
)

// pairFlags is one command run's snapshot of the shared pair flags. given
// records which flags the user actually passed.
type pairFlags struct {
	name, from, to, mode, schedule string
	interval, debounce, maxDelete  int
	filters                        []string
	noSourceFolder, noTrash        bool
	excludePaths                   []string
	excludePatterns                []string
	followGitignore                string
	followStignore                 string
	clearExcludes                  bool
	encryption, network            string
	batteryAware, chargingOnly     bool
	yes                            bool
	given                          map[string]bool
}

// takePairFlags copies the shared pair flags and resets them to their
// defaults: the values live in package-level variables and persist across
// runs of the command tree in one process.
func takePairFlags(cmd *cobra.Command) pairFlags {
	fs := cmd.Flags()
	f := pairFlags{
		name: pairFlagName, from: pairFlagFrom, to: pairFlagTo,
		mode: pairFlagMode, schedule: pairFlagSchedule,
		interval: pairFlagInterval, debounce: pairFlagDebounce,
		maxDelete: pairFlagMaxDelete, filters: pairFlagFilters,
		noSourceFolder: pairFlagNoSource, noTrash: pairFlagNoTrash,
		excludePaths: pairFlagExcludePaths, excludePatterns: pairFlagExcludePatterns,
		followGitignore: pairFlagFollowGitignore, followStignore: pairFlagFollowStignore,
		clearExcludes: pairFlagClearExcludes,
		encryption:    pairFlagEncryption, network: pairFlagNetwork,
		batteryAware: pairFlagBatteryAware, chargingOnly: pairFlagChargingOnly,
		yes:   pairFlagYes,
		given: map[string]bool{},
	}
	for _, name := range pairFlagNames {
		if fl := fs.Lookup(name); fl != nil {
			f.given[name] = fl.Changed
			fl.Changed = false
		}
	}
	pairFlagName, pairFlagFrom, pairFlagTo = "", "", ""
	pairFlagMode, pairFlagSchedule = defaultPairMode, defaultPairSchedule
	pairFlagInterval, pairFlagDebounce, pairFlagMaxDelete =
		defaultPairInterval, defaultPairDebounce, defaultPairMaxDelete
	pairFlagFilters = nil
	pairFlagNoSource, pairFlagNoTrash = false, false
	pairFlagExcludePaths = nil
	pairFlagExcludePatterns = nil
	pairFlagFollowGitignore, pairFlagFollowStignore = "", ""
	pairFlagClearExcludes = false
	pairFlagEncryption, pairFlagNetwork = defaultPairEncrypt, defaultPairNetwork
	pairFlagBatteryAware, pairFlagChargingOnly, pairFlagYes = true, false, false
	return f
}

// pairEndpoint is one side of a sync pair, shaped like the app's
// SyncEndpoint.toJson.
type pairEndpoint struct {
	Kind         string  `json:"kind"`
	ConnectionID *string `json:"connectionId"`
	RemoteName   *string `json:"remoteName"`
	Path         string  `json:"path"`
	LocalPath    *string `json:"localPath"`
}

// findConnection matches a connection by exact id, then by case-insensitive
// display name.
func findConnection(conns []store.Connection, name string) (store.Connection, bool) {
	for _, c := range conns {
		if c.ID == name {
			return c, true
		}
	}
	for _, c := range conns {
		if strings.EqualFold(c.DisplayName, name) {
			return c, true
		}
	}
	return store.Connection{}, false
}

// pairEndpointJSON wraps one endpoint in the array the sources_json and
// destinations_json columns hold.
func pairEndpointJSON(e pairEndpoint) (json.RawMessage, error) {
	raw, err := json.Marshal(e)
	if err != nil {
		return nil, err
	}
	return json.RawMessage("[" + string(raw) + "]"), nil
}

// pairRemoteEndpoint builds a remote endpoint for a connection. The app
// stores the connection id as the rclone remote name too.
func pairRemoteEndpoint(conn store.Connection, path string) (json.RawMessage, error) {
	if path == "" {
		return nil, fmt.Errorf("connection %q: path is empty", conn.DisplayName)
	}
	id := conn.ID
	return pairEndpointJSON(pairEndpoint{
		Kind: "remote", ConnectionID: &id, RemoteName: &id, Path: path,
	})
}

// pairSource builds the source endpoint: "<connection>:<path>" is remote when
// the part before the first colon names a connection, otherwise the value is
// a local folder path.
func pairSource(conns []store.Connection, value string) (json.RawMessage, error) {
	if i := strings.IndexByte(value, ':'); i >= 0 {
		if conn, ok := findConnection(conns, value[:i]); ok {
			return pairRemoteEndpoint(conn, value[i+1:])
		}
	}
	abs, err := filepath.Abs(value)
	if err != nil {
		return nil, fmt.Errorf("--from %q: %w", value, err)
	}
	fi, err := os.Stat(abs)
	if err != nil {
		return nil, fmt.Errorf("--from %q is not an existing folder: %w", value, err)
	}
	if !fi.IsDir() {
		return nil, fmt.Errorf("--from %q is not a folder", value)
	}
	return pairEndpointJSON(pairEndpoint{Kind: "local", Path: abs, LocalPath: &abs})
}

// pairDestination builds the destination endpoint. The app only allows
// remote destinations, so the value must be "<connection>:<path>".
func pairDestination(conns []store.Connection, value string) (json.RawMessage, error) {
	i := strings.IndexByte(value, ':')
	if i < 0 {
		return nil, fmt.Errorf("--to %q must be <connection>:<path>", value)
	}
	conn, ok := findConnection(conns, value[:i])
	if !ok {
		names := make([]string, 0, len(conns))
		for _, c := range conns {
			names = append(names, c.DisplayName)
		}
		available := "none"
		if len(names) > 0 {
			available = strings.Join(names, ", ")
		}
		return nil, fmt.Errorf(
			"unknown connection %q; available: %s (run `syncter connection list` for ids)",
			value[:i], available)
	}
	return pairRemoteEndpoint(conn, value[i+1:])
}

// validatePairFlags rejects unknown enum values and out-of-range numbers.
func validatePairFlags(f pairFlags) error {
	switch f.mode {
	case "copy", "mirror", "move", "twoWay":
	default:
		return fmt.Errorf("--mode must be copy, mirror, move or twoWay (got %q)", f.mode)
	}
	switch f.schedule {
	case "manual", "interval", "onChange":
	default:
		return fmt.Errorf("--schedule must be manual, interval or onChange (got %q)", f.schedule)
	}
	switch f.encryption {
	case "required", "none":
	default:
		return fmt.Errorf("--encryption must be required or none (got %q)", f.encryption)
	}
	switch f.network {
	case "any", "wifiOnly", "unmeteredOnly":
	default:
		return fmt.Errorf("--network must be any, wifiOnly or unmeteredOnly (got %q)", f.network)
	}
	if f.interval < 1 || f.interval > 10080 {
		return fmt.Errorf("--interval must be between 1 and 10080 minutes (got %d)", f.interval)
	}
	if f.debounce < 0 {
		return fmt.Errorf("--debounce must not be negative (got %d)", f.debounce)
	}
	if f.maxDelete < 0 {
		return fmt.Errorf("--max-delete must not be negative (got %d)", f.maxDelete)
	}
	if f.followGitignore != "" {
		if _, err := parseFollowFlag(f.followGitignore, "--follow-gitignore"); err != nil {
			return err
		}
	}
	if f.followStignore != "" {
		if _, err := parseFollowFlag(f.followStignore, "--follow-stignore"); err != nil {
			return err
		}
	}
	rules := ignore.EmptyRules()
	if err := applyExcludeFlags(&rules, f.excludePaths, f.excludePatterns); err != nil {
		return err
	}
	return nil
}

// confirmPlainPair asks before a pair leaves its files readable on the storage.
func confirmPlainPair(f pairFlags, name string) error {
	if f.encryption != "none" {
		return nil
	}
	return confirmLoss(f.yes, name+" will copy files without encryption: whoever can open the storage can read them", "")
}

// checkPairSides refuses a pair that would write into a backup's storage or
// delete there, as the app does. A sync there can destroy the backup.
func checkPairSides(st *store.Store, p store.SyncPair) error {
	repos, err := st.Repositories()
	if err != nil {
		return err
	}
	parts := func(path string) []string {
		clean := filepath.ToSlash(filepath.Clean("/" + path))
		return strings.FieldsFunc(clean, func(r rune) bool { return r == '/' })
	}
	check := func(raw json.RawMessage, flag string) error {
		var sides []pairEndpoint
		if err := json.Unmarshal(raw, &sides); err != nil {
			return err
		}
		for _, side := range sides {
			if side.ConnectionID == nil {
				continue
			}
			target := parts(side.Path)
			for _, repo := range repos {
				backup := parts(repo.Path)
				n := min(len(backup), len(target))
				if (repo.ID == p.RepositoryID || repo.ConnectionID == *side.ConnectionID || repo.RemoteName == *side.ConnectionID) &&
					len(backup) > 0 && slices.Equal(backup[:n], target[:n]) {
					return fmt.Errorf("%s is in the storage of the backup %q or holds it; choose another folder. A sync there can destroy the backup", flag, repo.Name)
				}
			}
		}
		return nil
	}
	if p.Mode == "move" || p.Mode == "twoWay" {
		if err := check(p.Sources, "--from"); err != nil {
			return err
		}
	}
	return check(p.Destinations, "--to")
}

// pairFiltersJSON encodes the repeatable --filter values as the filters
// column; no filters become an empty array.
func pairFiltersJSON(filters []string) json.RawMessage {
	if len(filters) == 0 {
		return json.RawMessage("[]")
	}
	raw, _ := json.Marshal(filters)
	return raw
}

// resolvePairRepo resolves the pair's repository: --repo first, otherwise
// the single repository of the install.
func resolvePairRepo(st *store.Store) (string, error) {
	if repoFlag != "" {
		repo, err := st.Repository(repoFlag)
		if err != nil {
			return "", err
		}
		return repo.ID, nil
	}
	list, err := st.Repositories()
	if err != nil {
		return "", err
	}
	if len(list) == 1 {
		return list[0].ID, nil
	}
	return "", fmt.Errorf("choose a repository with --repo (see: syncter repo list)")
}

// pairSyncPair builds a new pair from parsed flags and the app's SyncPair
// defaults.
func newSyncPair(id, repoID, name string, f pairFlags,
	sources, destinations json.RawMessage, now int64) store.SyncPair {
	rules := ignore.EmptyRules()
	if f.clearExcludes {
		rules = ignore.EmptyRules()
	}
	_ = applyExcludeFlags(&rules, f.excludePaths, f.excludePatterns)
	if f.followGitignore != "" {
		if answer, err := parseFollowFlag(f.followGitignore, "--follow-gitignore"); err == nil {
			rules.FollowGitignore = answer
		}
	}
	if f.followStignore != "" {
		if answer, err := parseFollowFlag(f.followStignore, "--follow-stignore"); err == nil {
			rules.FollowStignore = answer
		}
	}
	return store.SyncPair{
		ID:                  id,
		RepositoryID:        repoID,
		Name:                name,
		Mode:                f.mode,
		Enabled:             true,
		ScheduleType:        f.schedule,
		IntervalMinutes:     f.interval,
		Status:              "idle",
		Sources:             sources,
		Destinations:        destinations,
		UpdatedAt:           now,
		IncludeSourceFolder: !f.noSourceFolder,
		Filters:             pairFiltersJSON(f.filters),
		DebounceSeconds:     f.debounce,
		ConflictPolicy:      "ask",
		ConflictSuffix:      ".syncter-conflict",
		MaxDeleteCount:      f.maxDelete,
		MaxDeletePercent:    10,
		TrashEnabled:        !f.noTrash,
		TrashPath:           "_syncter-trash",
		TrashRetentionDays:  30,
		EncryptionMode:      f.encryption,
		NetworkConstraint:   f.network,
		BatteryAware:        f.batteryAware,
		ChargingOnly:        f.chargingOnly,
		NeedsResync:         false,
		CreatedAt:           now,
		ExcludeJSON:         rulesJSON(rules),
	}
}

var pairAddCmd = &cobra.Command{
	Use:   "add <name>",
	Short: "Create a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		f := takePairFlags(cmd)
		name := strings.TrimSpace(args[0])
		if name == "" {
			return errors.New("pair name must not be empty")
		}
		if f.from == "" {
			return errors.New("--from is required")
		}
		if f.to == "" {
			return errors.New("--to is required")
		}
		if err := validatePairFlags(f); err != nil {
			return err
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		conns, err := st.Connections()
		if err != nil {
			return err
		}
		sources, err := pairSource(conns, f.from)
		if err != nil {
			return err
		}
		destinations, err := pairDestination(conns, f.to)
		if err != nil {
			return err
		}
		repoID, err := resolvePairRepo(st)
		if err != nil {
			return err
		}
		now := time.Now().UnixMilli()
		p := newSyncPair(uuid.New().String(), repoID, name, f,
			sources, destinations, now)
		if err := checkPairSides(st, p); err != nil {
			return err
		}
		if err := confirmPlainPair(f, p.Name); err != nil {
			return err
		}
		if err := st.SaveSyncPair(p); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"id": p.ID, "name": p.Name})
		}
		lipgloss.Println(okStyle.Render(
			fmt.Sprintf("added %s (%s)", p.Name, shortID(p.ID))))
		return nil
	},
}

var pairEditCmd = &cobra.Command{
	Use:   "edit <pair>",
	Short: "Edit a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		f := takePairFlags(cmd)
		if err := validatePairFlags(f); err != nil {
			return err
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		var conns []store.Connection
		if f.given["from"] || f.given["to"] {
			if conns, err = st.Connections(); err != nil {
				return err
			}
		}
		if f.given["name"] {
			name := strings.TrimSpace(f.name)
			if name == "" {
				return errors.New("--name must not be empty")
			}
			p.Name = name
		}
		if f.given["from"] {
			if p.Sources, err = pairSource(conns, f.from); err != nil {
				return err
			}
		}
		if f.given["to"] {
			if p.Destinations, err = pairDestination(conns, f.to); err != nil {
				return err
			}
		}
		if f.given["mode"] {
			p.Mode = f.mode
		}
		if f.given["schedule"] {
			p.ScheduleType = f.schedule
		}
		if f.given["interval"] {
			p.IntervalMinutes = f.interval
		}
		if f.given["debounce"] {
			p.DebounceSeconds = f.debounce
		}
		if f.given["filter"] {
			p.Filters = pairFiltersJSON(f.filters)
		}
		if f.given["no-source-folder"] {
			p.IncludeSourceFolder = !f.noSourceFolder
		}
		if f.given["max-delete"] {
			p.MaxDeleteCount = f.maxDelete
		}
		if f.given["no-trash"] {
			p.TrashEnabled = !f.noTrash
		}
		if f.given["exclude-path"] || f.given["exclude-pattern"] ||
			f.given["follow-gitignore"] || f.given["follow-stignore"] ||
			f.given["clear-excludes"] {
			rules := ignore.ParseRules(p.ExcludeJSON)
			if f.clearExcludes {
				rules = ignore.EmptyRules()
			}
			if f.given["exclude-path"] || f.given["exclude-pattern"] {
				if err := applyExcludeFlags(&rules, f.excludePaths, f.excludePatterns); err != nil {
					return err
				}
			}
			if f.given["follow-gitignore"] {
				answer, err := parseFollowFlag(f.followGitignore, "--follow-gitignore")
				if err != nil {
					return err
				}
				rules.FollowGitignore = answer
			}
			if f.given["follow-stignore"] {
				answer, err := parseFollowFlag(f.followStignore, "--follow-stignore")
				if err != nil {
					return err
				}
				rules.FollowStignore = answer
			}
			p.ExcludeJSON = rulesJSON(rules)
		}
		if f.given["network"] {
			p.NetworkConstraint = f.network
		}
		if f.given["battery-aware"] {
			p.BatteryAware = f.batteryAware
		}
		if f.given["charging-only"] {
			p.ChargingOnly = f.chargingOnly
		}
		if f.given["from"] || f.given["to"] || f.given["mode"] {
			if err := checkPairSides(st, p); err != nil {
				return err
			}
		}
		if f.given["encryption"] && f.encryption != p.EncryptionMode {
			if err := confirmPlainPair(f, p.Name); err != nil {
				return err
			}
			p.EncryptionMode = f.encryption
		}
		p.UpdatedAt = time.Now().UnixMilli()
		if err := st.SaveSyncPair(p); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"id": p.ID, "name": p.Name})
		}
		lipgloss.Println(okStyle.Render("updated " + p.Name))
		return nil
	},
}

var pairRemoveCmd = &cobra.Command{
	Use:   "remove <pair>",
	Short: "Remove a sync pair from Syncter, keeping its files",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		yes := pairRemoveYes
		pairRemoveYes = false
		if fl := cmd.Flags().Lookup("yes"); fl != nil {
			fl.Changed = false
		}
		if err := confirmFlag(yes,
			"remove deletes the pair and its run history from Syncter"); err != nil {
			return err
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		if err := st.DeleteSyncPair(p.ID, time.Now()); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"id": p.ID, "name": p.Name})
		}
		lipgloss.Println(okStyle.Render(
			"removed " + p.Name + " (files on disk are not deleted)"))
		return nil
	},
}

var (
	pairConflictsAll   bool
	pairResolveKeep    string
	pairResolveDismiss bool
)

var pairConflictsCmd = &cobra.Command{
	Use:   "conflicts <pair>",
	Short: "List file conflicts of a sync pair",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		// The flag values are package-level and persist across runs of the
		// command tree in one process: reset them like pairRemoveYes does.
		all := pairConflictsAll
		pairConflictsAll = false
		if fl := cmd.Flags().Lookup("all"); fl != nil {
			fl.Changed = false
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		conflicts, err := st.SyncConflicts(p.ID)
		if err != nil {
			return err
		}
		shown := make([]store.SyncConflict, 0, len(conflicts))
		for _, c := range conflicts {
			// Unresolved means no resolution yet, as the app filters it.
			if all || c.Resolution == "" || c.Resolution == "unresolved" {
				shown = append(shown, c)
			}
		}
		if jsonFlag {
			return printJSON(shown)
		}
		if len(shown) == 0 {
			lipgloss.Println("No conflicts.")
			return nil
		}
		rows := make([][]string, 0, len(shown))
		for _, c := range shown {
			detected := "-"
			if c.DetectedAt > 0 {
				detected = time.UnixMilli(c.DetectedAt).Format("2006-01-02 15:04")
			}
			row := []string{conflictRef(c), c.Path, detected}
			if all {
				row = append(row, c.Resolution)
			}
			rows = append(rows, row)
		}
		headers := []string{"ID", "PATH", "DETECTED"}
		if all {
			headers = append(headers, "RESOLUTION")
		}
		printTable(headers, rows)
		return nil
	},
}

var pairResolveCmd = &cobra.Command{
	Use:   "resolve <pair> <conflict>",
	Short: "Keep one side of a file conflict or dismiss it",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		keep := pairResolveKeep
		dismiss := pairResolveDismiss
		pairResolveKeep, pairResolveDismiss = "", false
		for _, name := range []string{"keep", "dismiss"} {
			if fl := cmd.Flags().Lookup(name); fl != nil {
				fl.Changed = false
			}
		}
		if keep != "" && dismiss {
			return errors.New("--keep and --dismiss cannot be combined")
		}
		if keep == "" && !dismiss {
			return errors.New("choose one of --keep local|remote|both or --dismiss")
		}
		switch keep {
		case "", "local", "remote", "both":
		default:
			return fmt.Errorf("--keep must be local, remote or both (got %q)", keep)
		}
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		p, err := st.SyncPair(args[0])
		if err != nil {
			return err
		}
		conflicts, err := st.SyncConflicts(p.ID)
		if err != nil {
			return err
		}
		c, err := matchConflict(conflicts, args[1])
		if err != nil {
			return err
		}
		if dismiss {
			// Dismissal never touches files: it only records the decision.
			if err := st.ResolveSyncConflict(c.ID, "dismissed"); err != nil {
				return err
			}
			if jsonFlag {
				return printJSON(map[string]string{"id": c.ID, "resolution": "dismissed"})
			}
			lipgloss.Println(okStyle.Render("dismissed " + c.Path))
			return nil
		}
		if err := configureEngine(); err != nil {
			return err
		}
		runner := &foldersync.Runner{Store: st}
		// Only encrypted destinations need the vault (for the crypt key).
		if strings.ToLower(strings.TrimSpace(p.EncryptionMode)) != "none" {
			v, err := unlockVault()
			if err != nil {
				return err
			}
			runner.Vault = v
		}
		// Ctrl-C lets the file that is being moved finish.
		ctx, stop := interruptContext(cmd.Context())
		defer stop()
		if err := runner.ResolveConflict(ctx, p.ID, c.ID, keep); err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(map[string]string{"id": c.ID, "resolution": keep})
		}
		lipgloss.Println(okStyle.Render("kept " + keep + ": " + c.Path))
		return nil
	},
}

// conflictRef is the ID the list shows and resolve takes. The full ID starts with
// the pair's ID, which is the same for every conflict in the list.
func conflictRef(c store.SyncConflict) string {
	if ref, ok := strings.CutPrefix(c.ID, c.PairID+":"); ok {
		return ref
	}
	return shortID(c.ID)
}

// matchConflict finds the conflict the argument names: an exact id first,
// then the exact path, then an id prefix of at least 6 characters. An
// ambiguous or unknown argument is an error.
func matchConflict(conflicts []store.SyncConflict, arg string) (store.SyncConflict, error) {
	for _, c := range conflicts {
		if c.ID == arg || c.ID == c.PairID+":"+arg {
			return c, nil
		}
	}
	var byPath []store.SyncConflict
	for _, c := range conflicts {
		if c.Path == arg {
			byPath = append(byPath, c)
		}
	}
	if len(byPath) == 1 {
		return byPath[0], nil
	}
	if len(byPath) > 1 {
		return store.SyncConflict{}, fmt.Errorf(
			"path %q matches %d conflicts; use a conflict id", arg, len(byPath))
	}
	if len(arg) >= 6 {
		var prefixed []store.SyncConflict
		for _, c := range conflicts {
			if strings.HasPrefix(c.ID, arg) {
				prefixed = append(prefixed, c)
			}
		}
		if len(prefixed) == 1 {
			return prefixed[0], nil
		}
		if len(prefixed) > 1 {
			return store.SyncConflict{}, fmt.Errorf(
				"conflict prefix %q is ambiguous (%d matches)", arg, len(prefixed))
		}
	}
	return store.SyncConflict{}, fmt.Errorf(
		"no conflict %q in this pair (see: syncter pair conflicts)", arg)
}

func init() {
	pairCmd.AddCommand(pairListCmd, pairShowCmd, pairRunCmd, pairRunsCmd,
		pairEnableCmd, pairDisableCmd, pairAddCmd, pairEditCmd, pairRemoveCmd,
		pairConflictsCmd, pairResolveCmd)
	pairRunCmd.Flags().BoolVar(&pairRunDryRun, "dry-run", false, "show what would change without changing anything")
	pairRunCmd.Flags().BoolVar(&pairRunResync, "resync", false, "two-way only: rebuild the sync state (needed for the first run)")
	pairRunCmd.Flags().StringVar(&pairRunResyncMode, "resync-mode", "newer", "two-way resync: which side wins when both differ")
	pairRunCmd.Flags().BoolVar(&pairRunAllowEmptySide, "allow-empty-side", false, "run once even when a folder is empty, deleting whatever the sync would delete")
	pairRunsCmd.Flags().IntVar(&pairLimit, "limit", 10, "maximum number of runs to show")
	for _, c := range []*cobra.Command{pairAddCmd, pairEditCmd} {
		c.Flags().StringVar(&pairFlagFrom, "from", "", "source: a local folder or <connection>:<path>")
		c.Flags().StringVar(&pairFlagTo, "to", "", "destination <connection>:<path> (remote only)")
		c.Flags().StringVar(&pairFlagMode, "mode", defaultPairMode, "sync mode: copy, mirror, move or twoWay")
		c.Flags().StringVar(&pairFlagSchedule, "schedule", defaultPairSchedule, "schedule type: manual, interval or onChange")
		c.Flags().IntVar(&pairFlagInterval, "interval", defaultPairInterval, "interval schedule: minutes between runs (1-10080)")
		c.Flags().IntVar(&pairFlagDebounce, "debounce", defaultPairDebounce, "onChange schedule: seconds to wait for changes to settle")
		c.Flags().StringArrayVar(&pairFlagFilters, "filter", nil, "rclone filter rule, e.g. \"- .git/**\" (repeatable)")
		c.Flags().BoolVar(&pairFlagNoSource, "no-source-folder", false, "do not sync the source folder itself")
		c.Flags().IntVar(&pairFlagMaxDelete, "max-delete", defaultPairMaxDelete, "maximum number of files one run may delete")
		c.Flags().BoolVar(&pairFlagNoTrash, "no-trash", false, "delete files instead of moving them to trash")
		c.Flags().StringArrayVar(&pairFlagExcludePaths, "exclude-path", nil, "exclude a file or folder path (repeatable)")
		c.Flags().StringArrayVar(&pairFlagExcludePatterns, "exclude-pattern", nil, "exclude a gitignore-style pattern, e.g. \"*.tmp\" or \"build/**\" (repeatable)")
		c.Flags().StringVar(&pairFlagFollowGitignore, "follow-gitignore", "", "follow .gitignore rules in the chosen folders: follow or skip (.syncterignore is always followed)")
		c.Flags().StringVar(&pairFlagFollowStignore, "follow-stignore", "", "follow .stignore rules in the chosen folders: follow or skip (.syncterignore is always followed)")
		c.Flags().BoolVar(&pairFlagClearExcludes, "clear-excludes", false, "clear Never sync entries and both follow answers before applying other flags")
		c.Flags().StringVar(&pairFlagEncryption, "encryption", defaultPairEncrypt, "encrypt the files at the destination: required or none")
		c.Flags().StringVar(&pairFlagNetwork, "network", defaultPairNetwork, "network constraint: any|wifiOnly|unmeteredOnly")
		c.Flags().BoolVar(&pairFlagBatteryAware, "battery-aware", true, "skip runs on a low battery")
		c.Flags().BoolVar(&pairFlagChargingOnly, "charging-only", false, "wait for a charger when the battery is low")
		c.Flags().BoolVar(&pairFlagYes, "yes", false, "copy without encryption without asking")
	}
	pairEditCmd.Flags().StringVar(&pairFlagName, "name", "", "new name for the sync pair")
	pairRemoveCmd.Flags().BoolVar(&pairRemoveYes, "yes", false, "confirm the removal")
	pairConflictsCmd.Flags().BoolVar(&pairConflictsAll, "all", false, "include resolved conflicts")
	pairResolveCmd.Flags().StringVar(&pairResolveKeep, "keep", "", "keep one side: local, remote or both")
	pairResolveCmd.Flags().BoolVar(&pairResolveDismiss, "dismiss", false, "mark the conflict dismissed without touching files")
}
