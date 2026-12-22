package main

import (
	"fmt"
	"strings"
	"time"

	"charm.land/lipgloss/v2"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/spf13/cobra"
)

var (
	jobsLimit    int
	jobsPauseAll bool
)

var jobsCmd = &cobra.Command{
	Use:   "jobs",
	Short: "List, pause, resume and cancel scheduled backup jobs",
	Long: `List, pause, resume and cancel the scheduled backup jobs the app and
'syncter daemon' share.

Paused jobs resume on the next app or daemon start, or at once with
'jobs resume'. Cancel drops the job for good; the next backup still reuses
the data already uploaded. Whichever process runs the job (the app or the
daemon) stops it within a few seconds.`,
}

var jobsListCmd = &cobra.Command{
	Use:   "list",
	Short: "List recent jobs, newest first",
	Args:  cobra.NoArgs,
	RunE: func(cmd *cobra.Command, args []string) error {
		st, err := openStore()
		if err != nil {
			return err
		}
		defer st.Close()
		jobs, err := st.SyncJobs(jobsLimit)
		if err != nil {
			return err
		}
		if jsonFlag {
			return printJSON(jobs)
		}
		names := map[string]string{}
		if repos, err := st.Repositories(); err == nil {
			for _, r := range repos {
				names[r.ID] = r.Name
			}
		}
		rows := make([][]string, 0, len(jobs))
		for _, j := range jobs {
			name := names[j.RepositoryID]
			if name == "" {
				name = j.RepositoryID
			}
			rows = append(rows, []string{
				shortID(j.ID),
				time.UnixMilli(j.CreatedAt).Format("2006-01-02 15:04"),
				name,
				j.Status,
				j.TriggerType,
				fmt.Sprint(j.RetryCount),
				j.ErrorMessage,
			})
		}
		printTable([]string{"ID", "CREATED", "REPOSITORY", "STATUS", "TRIGGER", "RETRIES", "ERROR"}, rows)
		return nil
	},
}

var jobsPauseCmd = &cobra.Command{
	Use:   "pause [<job>|--all]",
	Short: "Pause a queued or running job (resumes on next start)",
	Args:  cobra.MaximumNArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		if jobsPauseAll {
			if len(args) > 0 {
				return fmt.Errorf("give a job id or --all, not both")
			}
			st, err := openStore()
			if err != nil {
				return err
			}
			defer st.Close()
			n, err := st.PauseAllSyncJobs()
			if err != nil {
				return err
			}
			if jsonFlag {
				return printJSON(map[string]any{"paused": n})
			}
			lipgloss.Println(okStyle.Render(fmt.Sprintf("paused %d job(s)", n)))
			return nil
		}
		if len(args) != 1 {
			return fmt.Errorf("give a job id, or --all to pause every job")
		}
		return changeJob(args[0], "paused", (*store.Store).PauseSyncJob,
			"only queued or running jobs can be paused")
	},
}

var jobsCancelCmd = &cobra.Command{
	Use:   "cancel <job>",
	Short: "Drop a queued, running or paused job",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return changeJob(args[0], "cancelled", (*store.Store).CancelSyncJob,
			"only queued, running or paused jobs can be cancelled")
	},
}

var jobsResumeCmd = &cobra.Command{
	Use:   "resume <job>",
	Short: "Queue a paused, failed or dead job again",
	Args:  cobra.ExactArgs(1),
	RunE: func(cmd *cobra.Command, args []string) error {
		return changeJob(args[0], "resumed", (*store.Store).ResumeSyncJob,
			"only paused, failed or dead jobs can be resumed")
	},
}

// changeJob applies change to the job whose id starts with prefix.
func changeJob(prefix, verb string, change func(*store.Store, string) (bool, error), refused string) error {
	st, err := openStore()
	if err != nil {
		return err
	}
	defer st.Close()
	job, err := findJob(st, prefix)
	if err != nil {
		return err
	}
	ok, err := change(st, job.ID)
	if err != nil {
		return err
	}
	if !ok {
		return fmt.Errorf("job %s is %s: %s", shortID(job.ID), job.Status, refused)
	}
	if jsonFlag {
		return printJSON(map[string]any{"id": job.ID, verb: true})
	}
	lipgloss.Println(okStyle.Render(verb + " job " + shortID(job.ID)))
	return nil
}

// findJob resolves a full job id or a unique prefix of one (as `jobs list`
// shows it).
func findJob(st *store.Store, prefix string) (store.SyncJob, error) {
	jobs, err := st.SyncJobs(1000)
	if err != nil {
		return store.SyncJob{}, err
	}
	var found []store.SyncJob
	for _, j := range jobs {
		if j.ID == prefix {
			return j, nil
		}
		if strings.HasPrefix(j.ID, prefix) {
			found = append(found, j)
		}
	}
	switch len(found) {
	case 1:
		return found[0], nil
	case 0:
		return store.SyncJob{}, fmt.Errorf("no job %q (see `syncter jobs list`)", prefix)
	default:
		return store.SyncJob{}, fmt.Errorf("job id %q is ambiguous; give more characters", prefix)
	}
}

func init() {
	jobsCmd.AddCommand(jobsListCmd, jobsPauseCmd, jobsCancelCmd, jobsResumeCmd)
	jobsListCmd.Flags().IntVar(&jobsLimit, "limit", 20, "maximum number of jobs to show")
	jobsPauseCmd.Flags().BoolVar(&jobsPauseAll, "all", false, "pause every queued or running job")
}
