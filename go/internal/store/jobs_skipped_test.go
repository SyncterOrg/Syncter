package store

import "testing"

func TestSyncJobSkippedReportRoundTrip(t *testing.T) {
	s := newJobDB(t)
	id, err := s.InsertSyncJob("repo-1", "backup", "scheduled")
	if err != nil {
		t.Fatal(err)
	}
	if ok, err := s.ClaimSyncJob(id); err != nil || !ok {
		t.Fatalf("ClaimSyncJob = %v, %v", ok, err)
	}
	report := `{"skipped_count":1,"skipped":[{"path":"/data/locked","reason":"permission"}],"empty_sources":["/data/empty"]}`
	if err := s.MarkSyncJobDoneWithSkipped(id, 1, 10, "snap-1", report); err != nil {
		t.Fatal(err)
	}
	job, ok, err := s.LastSyncJob("repo-1")
	if err != nil || !ok {
		t.Fatalf("LastSyncJob = %v, %v", ok, err)
	}
	if job.SkippedJSON != report {
		t.Fatalf("SkippedJSON = %q, want %q", job.SkippedJSON, report)
	}
	if job.Status != "done" || job.SnapshotID != "snap-1" {
		t.Fatalf("job = %+v", job)
	}

	// A failure clears the old report.
	if err := s.MarkSyncJobFailed(id, "boom", false); err != nil {
		t.Fatal(err)
	}
	job, _, _ = s.LastSyncJob("repo-1")
	if job.SkippedJSON != "" {
		t.Fatalf("SkippedJSON after failure = %q, want empty", job.SkippedJSON)
	}

}
