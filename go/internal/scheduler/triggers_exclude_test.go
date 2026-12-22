package scheduler

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/watch"
)

func writeTriggerFile(t *testing.T, path, content string) {
	t.Helper()
	if err := os.MkdirAll(filepath.Dir(path), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte(content), 0o644); err != nil {
		t.Fatal(err)
	}
}

func backupJobsForChange(t *testing.T, root string, rules ignore.Rules,
	ignoreFiles map[string]string, changePath string) int {
	t.Helper()
	st := newTriggerStore(t)
	rulesRaw, err := rules.MarshalJSON()
	if err != nil {
		t.Fatal(err)
	}
	if err := st.UpsertRepository(store.Repository{
		ID: "repo-1", Name: "repo-1", Path: "/tmp/repo-1", Type: "local",
		ExcludeJSON: rulesRaw,
	}); err != nil {
		t.Fatal(err)
	}
	for rel, content := range ignoreFiles {
		writeTriggerFile(t, filepath.Join(root, filepath.FromSlash(rel)), content)
	}
	policy, _ := json.Marshal(map[string]any{
		"mode":            "backup",
		"trigger":         "onFileChange",
		"syncSources":     []string{root},
		"debounceSeconds": 5,
	})
	setTriggerPolicy(t, st, "repo-1", string(policy))
	stubPower(t, constraints.Power{})

	queue := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			return BackupResult{SnapshotID: "snap"}, nil
		},
		Logf: t.Logf,
	}
	trig, _, _ := newTestTriggers(t, st, queue)
	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: changePath}})
	trig.Drain(context.Background())
	jobs, err := st.SyncJobs(10)
	if err != nil {
		t.Fatal(err)
	}
	return len(jobs)
}

func TestExcludedPathDoesNotTriggerBackup(t *testing.T) {
	t.Run("never back up path", func(t *testing.T) {
		root := t.TempDir()
		if err := os.MkdirAll(filepath.Join(root, "secret"), 0o755); err != nil {
			t.Fatal(err)
		}
		rules := ignore.Rules{Entries: []ignore.Entry{
			{Kind: ignore.KindPath, Value: filepath.Join(root, "secret")},
		}}
		if got := backupJobsForChange(t, root, rules, nil,
			filepath.Join(root, "secret", "a.txt")); got != 0 {
			t.Fatalf("excluded path queued %d jobs, want 0", got)
		}
		if got := backupJobsForChange(t, root, rules, nil,
			filepath.Join(root, "visible.txt")); got != 1 {
			t.Fatalf("visible path queued %d jobs, want 1", got)
		}
	})
	t.Run("never back up pattern", func(t *testing.T) {
		root := t.TempDir()
		rules := ignore.Rules{Entries: []ignore.Entry{
			{Kind: ignore.KindPattern, Value: "*.tmp"},
		}}
		if got := backupJobsForChange(t, root, rules, nil,
			filepath.Join(root, "draft.tmp")); got != 0 {
			t.Fatalf("excluded pattern queued %d jobs, want 0", got)
		}
		if got := backupJobsForChange(t, root, rules, nil,
			filepath.Join(root, "doc.txt")); got != 1 {
			t.Fatalf("visible path queued %d jobs, want 1", got)
		}
	})
	t.Run(".syncterignore is always followed", func(t *testing.T) {
		root := t.TempDir()
		ignoreFiles := map[string]string{".syncterignore": "ignored/\n"}
		rules := ignore.EmptyRules()
		if got := backupJobsForChange(t, root, rules, ignoreFiles,
			filepath.Join(root, "ignored", "a.txt")); got != 0 {
			t.Fatalf("excluded path queued %d jobs, want 0", got)
		}
		if got := backupJobsForChange(t, root, rules, ignoreFiles,
			filepath.Join(root, "kept", "a.txt")); got != 1 {
			t.Fatalf("visible path queued %d jobs, want 1", got)
		}
	})
	t.Run(".gitignore is followed when enabled", func(t *testing.T) {
		root := t.TempDir()
		ignoreFiles := map[string]string{".gitignore": "gitignored/\n"}
		follow := ignore.Rules{Entries: []ignore.Entry{}, FollowGitignore: ignore.BoolPtr(true)}
		if got := backupJobsForChange(t, root, follow, ignoreFiles,
			filepath.Join(root, "gitignored", "a.txt")); got != 0 {
			t.Fatalf("excluded path queued %d jobs, want 0", got)
		}
		skip := ignore.Rules{Entries: []ignore.Entry{}, FollowGitignore: ignore.BoolPtr(false)}
		if got := backupJobsForChange(t, root, skip, ignoreFiles,
			filepath.Join(root, "gitignored", "a.txt")); got != 1 {
			t.Fatalf("unfollowed .gitignore queued %d jobs, want 1", got)
		}
	})
	t.Run(".stignore is followed when enabled", func(t *testing.T) {
		root := t.TempDir()
		ignoreFiles := map[string]string{".stignore": "stignored/\n"}
		skip := ignore.Rules{Entries: []ignore.Entry{}, FollowStignore: ignore.BoolPtr(true)}
		if got := backupJobsForChange(t, root, skip, ignoreFiles,
			filepath.Join(root, "stignored", "a.txt")); got != 0 {
			t.Fatalf("excluded path queued %d jobs, want 0", got)
		}
	})
}

func pairRunsForChange(t *testing.T, root string, rules ignore.Rules,
	ignoreFiles map[string]string, changePath string) int {
	t.Helper()
	st := newTriggerStore(t)
	rulesRaw, err := rules.MarshalJSON()
	if err != nil {
		t.Fatal(err)
	}
	for rel, content := range ignoreFiles {
		writeTriggerFile(t, filepath.Join(root, filepath.FromSlash(rel)), content)
	}
	if err := st.SaveSyncPair(store.SyncPair{
		ID: "pair-1", RepositoryID: "repo-1", Name: "p1", Mode: "copy",
		Enabled: true, ScheduleType: "onChange", Status: "idle",
		Sources:         json.RawMessage(`[{"kind":"local","path":"` + filepath.ToSlash(root) + `","localPath":"` + filepath.ToSlash(root) + `"}]`),
		Destinations:    json.RawMessage(`[{"kind":"local","path":"` + filepath.ToSlash(root) + `-dst"}]`),
		ExcludeJSON:     rulesRaw,
		DebounceSeconds: 5,
		UpdatedAt:       time.Now().UnixMilli(),
	}); err != nil {
		t.Fatal(err)
	}
	stubPower(t, constraints.Power{})
	trig, _, _ := newTestTriggers(t, st, nil)
	ran := 0
	trig.runPair = func(context.Context, store.SyncPair) error {
		ran++
		return nil
	}
	trig.OnChange("pair:pair-1", []watch.Change{{Path: changePath}})
	trig.Drain(context.Background())
	return ran
}

func TestExcludedPathDoesNotTriggerPair(t *testing.T) {
	root := t.TempDir()
	rules := ignore.Rules{Entries: []ignore.Entry{
		{Kind: ignore.KindPattern, Value: "*.tmp"},
	}, FollowStignore: ignore.BoolPtr(true)}
	ignoreFiles := map[string]string{
		".syncterignore": "ignored/\n",
		".stignore":      "stignored/\n",
	}
	if got := pairRunsForChange(t, root, rules, ignoreFiles,
		filepath.Join(root, "draft.tmp")); got != 0 {
		t.Fatalf("excluded pattern ran %d pairs, want 0", got)
	}
	if got := pairRunsForChange(t, root, rules, ignoreFiles,
		filepath.Join(root, "ignored", "a.txt")); got != 0 {
		t.Fatalf(".syncterignore path ran %d pairs, want 0", got)
	}
	if got := pairRunsForChange(t, root, rules, ignoreFiles,
		filepath.Join(root, "stignored", "a.txt")); got != 0 {
		t.Fatalf(".stignore path ran %d pairs, want 0", got)
	}
	if got := pairRunsForChange(t, root, rules, ignoreFiles,
		filepath.Join(root, "visible.txt")); got != 1 {
		t.Fatalf("visible path ran %d pairs, want 1", got)
	}
}

// Changing an ignore file is a change to a folder file that is not excluded by
// itself, so it triggers; the next decision reads the rewritten rules.
func TestIgnoreFileChangeTriggersAndReloadsRules(t *testing.T) {
	root := t.TempDir()
	if err := os.MkdirAll(filepath.Join(root, "ignored"), 0o755); err != nil {
		t.Fatal(err)
	}
	writeTriggerFile(t, filepath.Join(root, ".syncterignore"), "ignored/\n")
	st := newTriggerStore(t)
	if err := st.UpsertRepository(store.Repository{
		ID: "repo-1", Name: "repo-1", Path: "/tmp/repo-1", Type: "local",
		ExcludeJSON: json.RawMessage(`{"entries":[],"follow_gitignore":null,"follow_stignore":null}`),
	}); err != nil {
		t.Fatal(err)
	}
	policy, _ := json.Marshal(map[string]any{
		"mode":            "backup",
		"trigger":         "onFileChange",
		"syncSources":     []string{root},
		"debounceSeconds": 5,
	})
	setTriggerPolicy(t, st, "repo-1", string(policy))
	stubPower(t, constraints.Power{})
	runs := 0
	queue := &Queue{
		Store: st,
		Backup: func(context.Context, store.Repository, []string) (BackupResult, error) {
			runs++
			return BackupResult{SnapshotID: "snap"}, nil
		},
		Logf: t.Logf,
	}
	trig, _, _ := newTestTriggers(t, st, queue)

	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: filepath.Join(root, ".syncterignore")}})
	trig.Drain(context.Background())
	if runs != 1 {
		t.Fatalf("change to .syncterignore ran %d backups, want 1", runs)
	}

	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: filepath.Join(root, "ignored", "a.txt")}})
	trig.Drain(context.Background())
	if runs != 1 {
		t.Fatalf("excluded file ran a backup (%d total), want still 1", runs)
	}

	writeTriggerFile(t, filepath.Join(root, ".syncterignore"), "")
	trig.OnChange("backup:repo-1:0", []watch.Change{{Path: filepath.Join(root, "ignored", "a.txt")}})
	trig.Drain(context.Background())
	if runs != 2 {
		t.Fatalf("after clearing .syncterignore runs = %d, want 2 (rules must reload)", runs)
	}
}
