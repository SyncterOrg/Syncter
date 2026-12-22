package scheduler

import (
	"context"
	"errors"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

func TestScheduledBackupRecordsSkippedFiles(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	q := &Queue{Store: st, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
		return BackupResult{
			SnapshotID:   "snap-1",
			FilesNew:     1,
			SkippedCount: 2,
			SkippedFiles: []resticops.SourceIssue{
				{Path: "/data/locked", Reason: resticops.SourceReasonPermission},
				{Path: "/data/open.db", Reason: resticops.SourceReasonInUse},
			},
			EmptySources: []string{"/data/empty"},
		}, nil
	}}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	job := onlyJob(t, st)
	if job.Status != "done" || job.SkippedJSON == "" {
		t.Fatalf("job = %+v, want done with skipped_json", job)
	}
	for _, want := range []string{`"skipped_count":2`, "/data/locked", "permission", "in_use", "empty_sources", "/data/empty"} {
		if !contains(job.SkippedJSON, want) {
			t.Fatalf("skipped_json = %q, want %q", job.SkippedJSON, want)
		}
	}
}

func TestScheduledBackupRecordsIgnoreProblems(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	q := &Queue{Store: st, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
		return BackupResult{
			SnapshotID: "snap-1",
			FilesNew:   1,
			IgnoreProblems: []ignore.Problem{
				{File: "/data/src/.stignore", Line: 1, Kind: ignore.ProblemInvalidLine},
				{File: "/data/src/.gitignore", Kind: ignore.ProblemUnreadable},
			},
		}, nil
	}}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	job := onlyJob(t, st)
	if job.Status != "done" || job.SkippedJSON == "" {
		t.Fatalf("job = %+v, want done with problems stored", job)
	}
	for _, want := range []string{`"ignore_problems"`, "/data/src/.stignore", `"line":1`, `"kind":"invalid_line"`, `"kind":"unreadable"`} {
		if !contains(job.SkippedJSON, want) {
			t.Fatalf("skipped_json = %q, want %q", job.SkippedJSON, want)
		}
	}
	ledger, err := st.Preference("activity_ledger_v1")
	if err != nil {
		t.Fatalf("activity ledger: %v", err)
	}
	if !contains(ledger, `"ignoreProblems"`) || !contains(ledger, "/data/src/.stignore") {
		t.Fatalf("activity ledger = %q, want ignoreProblems", ledger)
	}
	if !contains(ledger, `"runComplete":true`) {
		t.Fatalf("activity ledger = %q, want a completed run", ledger)
	}
}

// TestScheduledBackupStoresIgnoreProblemsCount: the engine caps the
// ignore-problem list and sends the exact total; both sync_jobs.skipped_json
// and the activity ledger keep it beside ignore_problems (contract section 5).
func TestScheduledBackupStoresIgnoreProblemsCount(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	q := &Queue{Store: st, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
		return BackupResult{
			SnapshotID: "snap-1",
			FilesNew:   1,
			IgnoreProblems: []ignore.Problem{
				{File: "/data/src/.stignore", Line: 1, Kind: ignore.ProblemInvalidLine},
			},
			IgnoreProblemsCount: 205,
		}, nil
	}}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	job := onlyJob(t, st)
	if job.Status != "done" || !contains(job.SkippedJSON, `"ignore_problems_count":205`) {
		t.Fatalf("skipped_json = %q, want ignore_problems_count 205", job.SkippedJSON)
	}
	ledger, err := st.Preference("activity_ledger_v1")
	if err != nil {
		t.Fatalf("activity ledger: %v", err)
	}
	if !contains(ledger, `"ignoreProblemsCount":205`) || !contains(ledger, `"ignoreProblems"`) {
		t.Fatalf("activity ledger = %q, want ignoreProblemsCount beside ignoreProblems", ledger)
	}
}

// A pause or interruption notice is recorded in the activity ledger too, but
// it is not a run that found no problem, so the app must keep the last amber
// problem line.
func TestPausedBackupNoticeIsNotARunCompletion(t *testing.T) {
	st, _ := newQueueStore(t)
	addRepository(t, st, "repo-1")
	setPolicy(t, st, "repo-1", duePolicy)
	q := &Queue{Store: st, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
		jobs, err := st.SyncJobsByStatus("active")
		if err != nil || len(jobs) == 0 {
			t.Fatalf("active job: %v (%d jobs)", err, len(jobs))
		}
		if _, err := st.PauseSyncJob(jobs[0].ID); err != nil {
			t.Fatalf("pause job: %v", err)
		}
		return BackupResult{}, errors.New("backup cancelled")
	}}
	if err := q.Evaluate(context.Background()); err != nil {
		t.Fatalf("Evaluate: %v", err)
	}
	ledger, err := st.Preference("activity_ledger_v1")
	if err != nil {
		t.Fatalf("activity ledger: %v", err)
	}
	if !contains(ledger, "Backup paused") {
		t.Fatalf("activity ledger = %q, want a pause notice", ledger)
	}
	if contains(ledger, `"runComplete":true`) {
		t.Fatalf("activity ledger = %q, pause must not look like a finished run", ledger)
	}
}

func TestScheduledBackupPermanentSourceFailureIsNotRetriedInLoop(t *testing.T) {
	for _, code := range []string{"SOURCE_UNREADABLE", "SOURCE_EMPTY"} {
		st2, _ := newQueueStore(t)
		addRepository(t, st2, "repo-1")
		setPolicy(t, st2, "repo-1", duePolicy)
		q := &Queue{Store: st2, Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			return BackupResult{}, &session.EngineError{Code: code, Message: "backup stopped: " + code}
		}}
		if err := q.Evaluate(context.Background()); err != nil {
			t.Fatalf("Evaluate(%s): %v", code, err)
		}
		job := onlyJob(t, st2)
		if job.Status != "dead" || job.RetryCount != 1 {
			t.Fatalf("%s: job = %+v, want dead after one attempt", code, job)
		}
		runs := 0
		q.Backup = func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{SnapshotID: "snap"}, nil
		}
		// The same schedule evaluation must not queue a retry immediately.
		if err := q.Evaluate(context.Background()); err != nil {
			t.Fatalf("Evaluate again (%s): %v", code, err)
		}
		if runs != 0 {
			t.Fatalf("%s: immediate retry ran %d times", code, runs)
		}
	}
}

func contains(haystack, needle string) bool {
	for i := 0; i+len(needle) <= len(haystack); i++ {
		if haystack[i:i+len(needle)] == needle {
			return true
		}
	}
	return false
}
