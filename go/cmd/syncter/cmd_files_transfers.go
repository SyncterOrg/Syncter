package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path"
	"path/filepath"
	"slices"
	"strings"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/instance"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/transfers"
	"github.com/spf13/cobra"
)

// transferJob is one job of the transfer list, as the engine answers it.
type transferJob struct {
	store.TransferJob
	LosesOld bool `json:"-"` // Replace at the clash loses the file there for good
	Waiting  bool `json:"waiting"`
	Skipped  int  `json:"skipped_items"`
	Links    int  `json:"skipped_links"`
	raw      json.RawMessage
}

func (j *transferJob) UnmarshalJSON(raw []byte) error {
	type plain transferJob
	var detail struct {
		Clash struct {
			LosesOld bool `json:"replace_loses_old"`
		} `json:"clash"`
	}
	if err := json.Unmarshal(raw, (*plain)(j)); err != nil {
		return err
	}
	if err := json.Unmarshal(raw, &detail); err != nil {
		return err
	}
	j.LosesOld = detail.Clash.LosesOld
	j.raw = slices.Clone(raw)
	return nil
}

func (j transferJob) MarshalJSON() ([]byte, error) { return j.raw, nil }

// name is the item's own name. The list keeps no path of a picked item.
func (j transferJob) name() string { return locationName(j.Source) }

// ended reports whether the job goes no further on its own.
func (j transferJob) ended() bool {
	return j.State != transfers.StateQueued && j.State != transfers.StateRunning
}

// locationName is the last name in a Location ID, for texts.
func locationName(raw string) string {
	id, err := locations.Parse(raw)
	if err != nil {
		return raw
	}
	if id.Rel == "" {
		return id.Head
	}
	return path.Base(id.Rel)
}

// transferQueue is the transfer list the commands follow. They use the engine's;
// tests use a fake.
type transferQueue interface {
	List() ([]transferJob, error)
	Answer(id, action, target string, rest bool) error
	Cancel(id string) error
	// Run makes this process run the jobs. It reports false while the app, the
	// daemon or another command runs the list; that one runs the jobs then.
	Run(ids []string) (bool, error)
	// Stop ends what Run started.
	Stop()
}

type engineTransfers struct{ release func() }

func (q *engineTransfers) List() ([]transferJob, error) {
	data, err := parseEnvelope(engine.TransfersList())
	if err != nil {
		return nil, err
	}
	return readJobs(data)
}

func readJobs(data json.RawMessage) ([]transferJob, error) {
	var out struct {
		Jobs []transferJob `json:"jobs"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return nil, &engineError{Code: "BAD_RESPONSE", Message: "invalid transfer list: " + err.Error()}
	}
	return out.Jobs, nil
}

func (q *engineTransfers) Answer(id, action, target string, rest bool) error {
	_, err := parseEnvelope(engine.TransfersAnswer(mustJSON(map[string]any{
		"id": id, "action": action, "target": target, "apply_to_rest": rest,
	})))
	return err
}

func (q *engineTransfers) Cancel(id string) error {
	_, err := parseEnvelope(engine.TransfersCancel(id))
	return err
}

func (q *engineTransfers) Run(ids []string) (bool, error) {
	release, err := instance.AcquireFile(appdirs.DataDir(), instance.SchedulerLockFile)
	if errors.Is(err, instance.ErrHeld) {
		return false, nil
	}
	if err != nil {
		return false, err
	}
	q.release = release
	return true, engine.TransfersRunOnly(ids)
}

func (q *engineTransfers) Stop() {
	engine.TransfersLeaseReleased()
	if q.release != nil {
		q.release()
		q.release = nil
	}
}

// transferPoll is how often a command looks at the transfers it follows.
var transferPoll = 200 * time.Millisecond

// Answers to a file that is there already, for --if-exists and the answer command.
var clashAnswers = []string{"replace", "skip", "keep"}

func checkClashAnswer(answer string) error {
	if !slices.Contains(clashAnswers, answer) {
		return fmt.Errorf("the answer must be replace, skip or keep, not %q", answer)
	}
	return nil
}

// followTransfers waits until the named jobs end and returns them. This process
// runs them when nothing else runs the transfer list. ifExists answers every file
// that is there already; without it the person is asked, and without a terminal
// the job waits in the list. When ctx ends, the jobs are cancelled.
func followTransfers(ctx context.Context, q transferQueue, ids []string, ifExists string) ([]transferJob, error) {
	defer q.Stop()
	line := newProgressLine()
	defer line.Done()
	tick := time.NewTicker(transferPoll)
	defer tick.Stop()
	stopped := ctx.Done()
	closed := map[string]bool{} // jobs whose place did not open
	ours := false
	for {
		if !ours {
			var err error
			if ours, err = q.Run(ids); err != nil {
				return nil, err
			}
		}
		all, err := q.List()
		if err != nil {
			return nil, err
		}
		jobs := make([]transferJob, 0, len(ids))
		for _, j := range all {
			if slices.Contains(ids, j.ID) {
				jobs = append(jobs, j)
			}
		}
		if len(jobs) < len(ids) {
			return nil, errors.New("a transfer was removed from the list")
		}
		open := false
		for i, j := range jobs {
			switch {
			case ctx.Err() != nil && (!j.ended() || j.State == transfers.StateNeedsAnswer):
				_ = q.Cancel(j.ID) // a job that ended meanwhile refuses
				open = true
			case ours && j.Waiting:
				// Only the app can wait for a sign-in or a folder to open.
				_ = q.Cancel(j.ID)
				closed[j.ID] = true
				open = true
			case closed[j.ID] && j.State == transfers.StateCancelled:
				jobs[i].State = transfers.StateFailed
				jobs[i].ErrorMessage = "its place cannot be opened now; check your connection and that you are signed in"
			case j.State == transfers.StateNeedsAnswer && j.Clash != nil && (ifExists != "" || canAsk()):
				open = true
				answer := ifExists
				if answer == "" {
					line.Done()
					if answer, err = askClash(ctx, j); err != nil {
						if ctx.Err() != nil {
							continue // the next look cancels it
						}
						return nil, err
					}
				}
				err := q.Answer(j.ID, answer, j.Clash.Target, ifExists != "")
				var moved *engineError
				if err != nil && !(errors.As(err, &moved) && moved.Code == "JOB_STATE") {
					return nil, err // JOB_STATE: it was answered in the app meanwhile
				}
			case !j.ended():
				open = true
			}
		}
		if !open {
			return jobs, nil
		}
		showTransfers(line, jobs)
		select {
		case <-tick.C:
		case <-stopped:
			stopped = nil
		}
	}
}

func showTransfers(line *progressLine, jobs []transferJob) {
	var done, total int64
	ended, current := 0, ""
	for _, j := range jobs {
		done, total = done+j.BytesDone, total+j.BytesTotal
		switch {
		case j.ended():
			ended++
		case current == "" && j.State == transfers.StateRunning:
			current = path.Base(j.Current)
			if j.Current == "" {
				current = j.name()
			}
		}
	}
	if current == "" {
		current = "waiting"
	}
	fraction := 0.0
	if total > 0 {
		fraction = float64(done) / float64(total)
	}
	label := fmt.Sprintf("%s of %s  %s", humanBytes(uint64(done)), humanBytes(uint64(total)), current)
	if len(jobs) > 1 {
		label = fmt.Sprintf("%d of %d  %s", ended, len(jobs), label)
	}
	line.Update(fraction, label)
}

// askClash asks what to do with a file that is there already.
func askClash(ctx context.Context, j transferJob) (string, error) {
	loses := ""
	if j.LosesOld {
		loses = " (the old one can't be recovered)"
	}
	question := fmt.Sprintf("%q is there already.\nType replace%s, skip or keep to keep both: ", j.Clash.Name, loses)
	type reply struct {
		text string
		err  error
	}
	for {
		answered := make(chan reply, 1)
		go func() {
			text, err := askLine(question)
			answered <- reply{text, err}
		}()
		select {
		case <-ctx.Done():
			return "", ctx.Err()
		case r := <-answered:
			if r.err != nil {
				return "", r.err
			}
			if answer := strings.ToLower(strings.TrimSpace(r.text)); checkClashAnswer(answer) == nil {
				return answer, nil
			}
		}
	}
}

var transferVerbs = map[string]string{
	"copy": "copied", "move": "moved", "upload": "uploaded", "download": "downloaded",
	"restore": "restored", "sync": "synced", "pin": "kept on this device",
}

// printTransfers prints how the jobs ended. A job that did not finish fails the
// command, and one that left items out exits 3, as a backup does.
func printTransfers(jobs []transferJob) error {
	var open []string
	var first error
	skipped, code := 0, 1
	for _, j := range jobs {
		left := j.Skipped + j.Links
		var problem string
		switch j.State {
		case transfers.StateDone:
			skipped += left
			if !jsonFlag {
				lipgloss.Println(okStyle.Render(transferVerbs[j.Kind] + " " + j.name()))
			}
			if left > 0 {
				lipgloss.Fprintln(os.Stderr, dimStyle.Render(fmt.Sprintf("Warning: %d item(s) of %s could not be copied", left, j.name())))
			}
			continue
		case transfers.StateCancelled:
			problem, code = "cancelled. Go on with: syncter files transfers retry "+shortID(j.ID), 130
		case transfers.StatePaused:
			problem = "paused. Go on with: syncter files transfers resume " + shortID(j.ID)
		case transfers.StateNeedsAnswer:
			clash := "a file"
			if j.Clash != nil {
				clash = fmt.Sprintf("%q", j.Clash.Name)
			}
			problem = clash + " is there already. Choose with: syncter files transfers answer " + shortID(j.ID) + " <replace|skip|keep>"
		default:
			problem = j.ErrorMessage
		}
		open = append(open, j.name()+": "+problem)
		if first == nil {
			first = &engineError{Code: j.ErrorCode, Message: open[0]}
		}
	}
	if jsonFlag {
		if err := printJSON(map[string]any{"jobs": jobs}); err != nil {
			return err
		}
	}
	switch {
	case len(open) == 1 && code == 1:
		return first
	case len(open) > 0:
		for _, line := range open {
			lipgloss.Fprintln(os.Stderr, errorStyle.Render(line))
		}
		return &silentExitError{code: code, message: fmt.Sprintf("%d transfer(s) did not finish", len(open))}
	case skipped > 0:
		return &silentExitError{code: 3, message: fmt.Sprintf("%d item(s) skipped", skipped)}
	}
	return nil
}

// runTransfers opens what the jobs need, has add change the list, and follows
// the jobs it names to their end.
func runTransfers(cmd *cobra.Command, ifExists string, add func(q transferQueue) ([]string, error)) error {
	if ifExists != "" {
		if err := checkClashAnswer(ifExists); err != nil {
			return err
		}
	}
	if err := openFiles(); err != nil {
		return err
	}
	ctx, stop := interruptContext(cmd.Context())
	defer stop()
	q := &engineTransfers{}
	defer q.Stop()
	ids, err := add(q)
	if err != nil || len(ids) == 0 {
		return err
	}
	jobs, err := followTransfers(ctx, q, ids, ifExists)
	if err != nil {
		return err
	}
	return printTransfers(jobs)
}

// openFiles readies the engine for work on files: its folders, the vault with
// the logins and backup keys, and the database.
func openFiles() error {
	if err := configureEngine(); err != nil {
		return err
	}
	st, err := openStore()
	if err != nil {
		return err
	}
	st.Close()
	_, err = unlockVault()
	return err
}

func jobIDs(jobs []transferJob) []string {
	ids := make([]string, 0, len(jobs))
	for _, j := range jobs {
		ids = append(ids, j.ID)
	}
	return ids
}

// filePlace is what the engine says of a Location.
type filePlace struct {
	ID           string `json:"id"`
	Kind         string `json:"kind"`
	Root         string `json:"root,omitempty"`
	Capabilities struct {
		DeleteForever bool `json:"delete_forever"`
		SystemTrash   bool `json:"system_trash"`
	} `json:"capabilities"`
}

func resolvePlace(id string) (filePlace, error) {
	var p filePlace
	data, err := parseEnvelope(engine.LocationsResolve(mustJSON(map[string]string{"id": id})))
	if err != nil {
		return p, err
	}
	if err := json.Unmarshal(data, &p); err != nil {
		return p, &engineError{Code: "BAD_RESPONSE", Message: "invalid location: " + err.Error()}
	}
	return p, nil
}

// confirmReplace asks before --if-exists replace writes to a storage that keeps
// no old files.
func confirmReplace(dest string) error {
	if transferIfExists != "replace" {
		return nil
	}
	p, err := resolvePlace(dest)
	if err != nil || !p.Capabilities.DeleteForever {
		return err
	}
	return confirmLoss(filesYes, "files that are there already will be replaced and can't be recovered", "")
}

var (
	transferIfExists string
	filesYes         bool
	restoreReplace   string
	transfersAll     bool
	answerRest       bool
)

var filesUploadCmd = &cobra.Command{
	Use:   "upload <path>... <folder-location>",
	Short: "Copy files or folders of this computer into a folder",
	Args:  cobra.MinimumNArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		paths, dest := args[:len(args)-1], args[len(args)-1]
		for i, p := range paths {
			abs, err := filepath.Abs(p)
			if err != nil {
				return err
			}
			paths[i] = abs
		}
		return runTransfers(cmd, transferIfExists, func(transferQueue) ([]string, error) {
			if err := confirmReplace(dest); err != nil {
				return nil, err
			}
			return addJobs(engine.TransfersAddUpload, map[string]any{"paths": paths, "dest": dest})
		})
	},
}

var filesDownloadCmd = &cobra.Command{
	Use:   "download <location>... <folder>",
	Short: "Copy files or folders of a connection into a folder of this computer",
	Args:  cobra.MinimumNArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		folder, err := filepath.Abs(args[len(args)-1])
		if err != nil {
			return err
		}
		return runTransfers(cmd, transferIfExists, func(transferQueue) ([]string, error) {
			return addJobs(engine.TransfersAddDownload, map[string]any{"sources": args[:len(args)-1], "folder": folder})
		})
	},
}

func addJobs(add func(string) string, body any) ([]string, error) {
	data, err := parseEnvelope(add(mustJSON(body)))
	if err != nil {
		return nil, err
	}
	jobs, err := readJobs(data)
	return jobIDs(jobs), err
}

var filesCopyCmd = &cobra.Command{
	Use:   "copy <location>... <folder-location>",
	Short: "Copy files or folders into a folder",
	Args:  cobra.MinimumNArgs(2),
	RunE:  func(cmd *cobra.Command, args []string) error { return copyOrMove(cmd, "copy", args) },
}

var filesMoveCmd = &cobra.Command{
	Use:   "move <location>... <folder-location>",
	Short: "Move files or folders into a folder",
	Args:  cobra.MinimumNArgs(2),
	RunE:  func(cmd *cobra.Command, args []string) error { return copyOrMove(cmd, "move", args) },
}

func copyOrMove(cmd *cobra.Command, kind string, args []string) error {
	sources, dest := args[:len(args)-1], args[len(args)-1]
	for _, source := range sources {
		// A copy out of a backup can need an approval, which "files restore" checks.
		if id, err := locations.Parse(source); err == nil && id.Kind == locations.KindSnap {
			return fmt.Errorf("%s is in a backup; use: syncter files restore", locationName(source))
		}
	}
	return runTransfers(cmd, transferIfExists, func(q transferQueue) ([]string, error) {
		if err := confirmReplace(dest); err != nil {
			return nil, err
		}
		var ids []string
		for _, source := range sources {
			data, err := parseEnvelope(engine.TransfersAdd(mustJSON(map[string]string{"kind": kind, "source": source, "dest": dest})))
			var j transferJob
			if err == nil {
				err = json.Unmarshal(data, &j)
			}
			if err != nil {
				for _, id := range ids {
					_ = q.Cancel(id) // one refused item queues none
				}
				return nil, fmt.Errorf("%s: %w", locationName(source), err)
			}
			ids = append(ids, j.ID)
		}
		return ids, nil
	})
}

var filesRestoreCmd = &cobra.Command{
	Use:   "restore <backup-item> <folder-location>",
	Short: "Restore one file or folder of a backup into a folder",
	Long: `Restore one file or folder of a backup into a folder of this computer or of a
connection. An item of the same name stays; the restored one gets the date in
its name. With --replace the restored item takes the place of the current one,
which goes to the Trash. For a whole backup use "syncter restore".`,
	Args: cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		item, err := locations.Parse(args[0])
		if err != nil {
			return err
		}
		if item.Kind != locations.KindSnap {
			return fmt.Errorf("%s is not in a backup; use: syncter files copy", locationName(args[0]))
		}
		return runTransfers(cmd, "", func(transferQueue) ([]string, error) {
			body := map[string]any{"id": args[0], "dest": args[1], "choice": "folder", "check": true}
			if restoreReplace != "" {
				body["choice"], body["current"] = "replace", restoreReplace
				current, err := resolvePlace(restoreReplace)
				if err != nil {
					return nil, err
				}
				if current.Capabilities.DeleteForever {
					lost := fmt.Sprintf("the current %q will be replaced and can't be recovered", locationName(restoreReplace))
					if err := confirmLoss(filesYes, lost, ""); err != nil {
						return nil, err
					}
				}
			}
			backupID, err := backupOfToken(item.Head)
			if err != nil {
				return nil, err
			}
			if _, err := parseEnvelope(engine.TransfersAddRestore(mustJSON(body))); err != nil {
				return nil, err
			}
			if err := checkRestoreApproval(approvals, backupID, scopeItems, approvalRequest); err != nil {
				return nil, err
			}
			delete(body, "check")
			data, err := parseEnvelope(engine.TransfersAddRestore(mustJSON(body)))
			if err != nil {
				return nil, err
			}
			var out struct {
				Job transferJob `json:"job"`
			}
			if err := json.Unmarshal(data, &out); err != nil {
				return nil, &engineError{Code: "BAD_RESPONSE", Message: "invalid transfer: " + err.Error()}
			}
			return []string{out.Job.ID}, nil
		})
	},
}

// backupToken is the name of a backup in Location IDs.
func backupToken(backupID string) (string, error) {
	data, err := parseEnvelope(engine.LocationsBackupToken(mustJSON(map[string]string{"backup": backupID})))
	if err != nil {
		return "", err
	}
	var out struct {
		Token string `json:"token"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return "", &engineError{Code: "BAD_RESPONSE", Message: "invalid backup location: " + err.Error()}
	}
	return out.Token, nil
}

// backupOfToken finds the backup that a snap: Location names.
func backupOfToken(token string) (string, error) {
	st, err := openStore()
	if err != nil {
		return "", err
	}
	repos, err := st.Repositories()
	st.Close()
	if err != nil {
		return "", err
	}
	for _, r := range repos {
		if t, err := backupToken(r.ID); err == nil && t == token {
			return r.ID, nil
		}
	}
	return "", errors.New("no backup on this computer has that location")
}

var filesTransfersCmd = &cobra.Command{
	Use:   "transfers",
	Short: "The transfer list: copies, moves, uploads, downloads and restores",
	Long: `The transfer list of the app: copies, moves, uploads, downloads and restores.
One program runs it at a time. While the Syncter app or "syncter daemon" runs, it
does the work and a command here follows it; else the command does the work.`,
}

var transfersListCmd = &cobra.Command{
	Use:     "list",
	Aliases: []string{"ls"},
	Short:   "List the transfers, oldest first",
	Args:    cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return withTransferList(func(q transferQueue) error {
			jobs, err := q.List()
			if err != nil {
				return err
			}
			if jsonFlag {
				return printJSON(map[string]any{"jobs": append([]transferJob{}, jobs...)})
			}
			rows := make([][]string, 0, len(jobs))
			for _, j := range jobs {
				note := j.ErrorMessage
				if j.State == transfers.StateNeedsAnswer && j.Clash != nil {
					note = fmt.Sprintf("%q is there already", j.Clash.Name)
				}
				size := humanBytes(uint64(j.BytesDone)) + " of " + humanBytes(uint64(j.BytesTotal))
				rows = append(rows, []string{shortID(j.ID), j.Kind, strings.ReplaceAll(j.State, "_", " "), size, j.name(), note})
			}
			printTable([]string{"ID", "KIND", "STATE", "SIZE", "NAME", "NOTE"}, rows)
			return nil
		})
	},
}

// withTransferList runs fn on the stored list. It runs no transfer.
func withTransferList(fn func(q transferQueue) error) error {
	st, err := openStore()
	if err != nil {
		return err
	}
	st.Close()
	q := &engineTransfers{}
	defer q.Stop()
	return fn(q)
}

// pickJobs turns the IDs a person typed into jobs of the list.
func pickJobs(q transferQueue, refs []string) ([]transferJob, error) {
	all, err := q.List()
	if err != nil {
		return nil, err
	}
	jobs := make([]transferJob, 0, len(refs))
	for _, ref := range refs {
		id, err := matchID("transfer", ref, jobIDs(all))
		if err != nil {
			return nil, err
		}
		jobs = append(jobs, all[slices.IndexFunc(all, func(j transferJob) bool { return j.ID == id })])
	}
	return jobs, nil
}

// changeJobs runs one change on each named job and says so.
func changeJobs(refs []string, change func(id string) string, done string) error {
	return withTransferList(func(q transferQueue) error {
		jobs, err := pickJobs(q, refs)
		if err != nil {
			return err
		}
		for _, j := range jobs {
			if _, err := parseEnvelope(change(j.ID)); err != nil {
				return fmt.Errorf("%s: %w", j.name(), err)
			}
			if !jsonFlag {
				fmt.Println(done + " " + j.name())
			}
		}
		if jsonFlag {
			return printJSON(map[string]any{"ids": jobIDs(jobs)})
		}
		return nil
	})
}

// namesOrAll checks that a command got transfer IDs or --all, not both.
func namesOrAll(cmd *cobra.Command, args []string) error {
	if transfersAll == (len(args) > 0) {
		return errors.New("name the transfers, or pass --all")
	}
	return nil
}

var transfersPauseCmd = &cobra.Command{
	Use:   "pause [transfer-id]...",
	Short: "Pause transfers after their current file",
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := namesOrAll(cmd, args); err != nil {
			return err
		}
		if !transfersAll {
			return changeJobs(args, engine.TransfersPause, "paused")
		}
		return withTransferList(func(transferQueue) error {
			data, err := parseEnvelope(engine.TransfersPauseAll())
			if err != nil {
				return err
			}
			if jsonFlag {
				return printJSON(data)
			}
			fmt.Println("paused all transfers that can be paused")
			return nil
		})
	},
}

var transfersCancelCmd = &cobra.Command{
	Use:   "cancel <transfer-id>...",
	Short: "Stop transfers",
	Args:  cobra.MinimumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return changeJobs(args, engine.TransfersCancel, "cancelled")
	},
}

var transfersResumeCmd = &cobra.Command{
	Use:   "resume [transfer-id]...",
	Short: "Go on with paused transfers and wait until they end",
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := namesOrAll(cmd, args); err != nil {
			return err
		}
		return runTransfers(cmd, transferIfExists, func(q transferQueue) ([]string, error) {
			if transfersAll {
				all, err := q.List()
				if err != nil {
					return nil, err
				}
				for _, j := range all {
					if j.State == transfers.StatePaused {
						args = append(args, j.ID)
					}
				}
			}
			return startAgain(q, args, engine.TransfersResume)
		})
	},
}

var transfersRetryCmd = &cobra.Command{
	Use:   "retry <transfer-id>...",
	Short: "Run failed or cancelled transfers again and wait until they end",
	Args:  cobra.MinimumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return runTransfers(cmd, transferIfExists, func(q transferQueue) ([]string, error) {
			return startAgain(q, args, engine.TransfersRetry)
		})
	},
}

func startAgain(q transferQueue, refs []string, start func(id string) string) ([]string, error) {
	jobs, err := pickJobs(q, refs)
	if err != nil {
		return nil, err
	}
	for _, j := range jobs {
		if _, err := parseEnvelope(start(j.ID)); err != nil {
			return nil, fmt.Errorf("%s: %w", j.name(), err)
		}
	}
	return jobIDs(jobs), nil
}

var transfersAnswerCmd = &cobra.Command{
	Use:   "answer <transfer-id> <replace|skip|keep>",
	Short: "Say what happens to a file that is there already, and go on",
	Args:  cobra.ExactArgs(2),
	RunE: func(cmd *cobra.Command, args []string) error {
		if err := checkClashAnswer(args[1]); err != nil {
			return err
		}
		return runTransfers(cmd, "", func(q transferQueue) ([]string, error) {
			jobs, err := pickJobs(q, args[:1])
			if err != nil {
				return nil, err
			}
			j := jobs[0]
			if j.Clash == nil {
				return nil, errors.New("this transfer is not waiting for an answer")
			}
			if args[1] == "replace" && j.LosesOld {
				if err := confirmLoss(filesYes, fmt.Sprintf("the old %q will be replaced and can't be recovered", j.Clash.Name), ""); err != nil {
					return nil, err
				}
			}
			return []string{j.ID}, q.Answer(j.ID, args[1], j.Clash.Target, answerRest)
		})
	},
}

var transfersClearCmd = &cobra.Command{
	Use:   "clear",
	Short: "Remove finished, failed and cancelled transfers from the list",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		return withTransferList(func(transferQueue) error {
			data, err := parseEnvelope(engine.TransfersClearFinished())
			if err != nil {
				return err
			}
			return printData(data)
		})
	},
}

func init() {
	for _, c := range []*cobra.Command{filesUploadCmd, filesDownloadCmd, filesCopyCmd, filesMoveCmd, transfersResumeCmd, transfersRetryCmd} {
		c.Flags().StringVar(&transferIfExists, "if-exists", "", "when a file is there already: replace, skip, or keep both (default: ask)")
	}
	for _, c := range []*cobra.Command{filesUploadCmd, filesCopyCmd, filesMoveCmd, filesRestoreCmd, transfersAnswerCmd} {
		c.Flags().BoolVar(&filesYes, "yes", false, "replace files that can't be recovered without asking")
	}
	filesRestoreCmd.Flags().StringVar(&restoreReplace, "replace", "", "location of the current item, which the restored one replaces")
	filesRestoreCmd.Flags().StringVar(&approvalRequest, "approval", "", "approved restore request ID, required for a workspace backup that needs approval")
	transfersAnswerCmd.Flags().BoolVar(&answerRest, "rest", false, "use the same answer for the rest of this transfer")
	transfersPauseCmd.Flags().BoolVar(&transfersAll, "all", false, "pause every transfer")
	transfersResumeCmd.Flags().BoolVar(&transfersAll, "all", false, "resume every paused transfer")
	filesTransfersCmd.AddCommand(transfersListCmd, transfersAnswerCmd, transfersPauseCmd, transfersResumeCmd,
		transfersRetryCmd, transfersCancelCmd, transfersClearCmd)
	filesCmd.AddCommand(filesUploadCmd, filesDownloadCmd, filesCopyCmd, filesMoveCmd, filesRestoreCmd, filesTransfersCmd)
}
