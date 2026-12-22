//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/ignore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/rclone/rclone/fs/accounting"
)

type syncWarnReporter struct {
	syncTestReporter
	warnings     []string
	problems     []ignore.Problem
	problemTotal int
	skipped      []resticops.SourceIssue
	skippedCount int
}

func (r *syncWarnReporter) reportWarnings(warnings []string) {
	r.warnings = append([]string(nil), warnings...)
}

func (r *syncWarnReporter) reportIgnoreProblems(problems []ignore.Problem, total int) {
	r.problems = append([]ignore.Problem(nil), problems...)
	r.problemTotal = total
}

func (r *syncWarnReporter) reportSkipped(skipped []resticops.SourceIssue, count int) {
	r.skipped = append([]resticops.SourceIssue(nil), skipped...)
	r.skippedCount = count
}

func syncTestContext(t *testing.T) context.Context {
	t.Helper()
	return accounting.WithStatsGroup(context.Background(), "test-"+strings.ReplaceAll(t.Name(), "/", "-"))
}

func rulesJSONFor(t *testing.T, rules ignore.Rules) json.RawMessage {
	t.Helper()
	raw, err := json.Marshal(rules)
	if err != nil {
		t.Fatal(err)
	}
	return raw
}

func TestFolderSyncCopyAppliesIgnoreRules(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "drop.tmp"), "drop")
	writeSyncFile(t, filepath.Join(src, "sub", "nested.tmp"), "nested")
	writeSyncFile(t, filepath.Join(src, "sub", "ok.txt"), "ok")
	writeSyncFile(t, filepath.Join(src, ".syncterignore"), "*.tmp\n")
	writeSyncFile(t, filepath.Join(src, ".stignore"), "*.txt\n")

	req := syncRequestFor(syncModeCopy, src, dst, "copy-ignore", nil)
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("copy: %v", err)
	}
	got := strings.Join(dirEntries(t, dst), ",")
	want := ".syncterignore,keep.txt,sub/ok.txt"
	if got != want {
		t.Fatalf("destination = %q, want %q", got, want)
	}
}

func TestFolderSyncMirrorKeepsIgnoredDestinationFiles(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, ".syncterignore"), "*.tmp\n")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "source.tmp"), "ignored")
	writeSyncFile(t, filepath.Join(dst, "keep.txt"), "old")
	writeSyncFile(t, filepath.Join(dst, "dest.tmp"), "must stay")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "must delete")

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-ignore", nil)
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	got := strings.Join(dirEntries(t, dst), ",")
	want := ".syncterignore,dest.tmp,keep.txt"
	if got != want {
		t.Fatalf("destination = %q, want %q", got, want)
	}
	if _, err := os.Stat(filepath.Join(src, "source.tmp")); err != nil {
		t.Fatalf("ignored source file disappeared: %v", err)
	}
}

func TestFolderSyncMirrorUsesDestinationSideRules(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(dst, ".stignore"), "dstsecret.txt\n")
	writeSyncFile(t, filepath.Join(dst, "dstsecret.txt"), "secret")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "delete")

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-dest-rules", func(r *syncStartRequest) {
		r.ExcludeRules = rulesJSONFor(t, ignore.Rules{
			Entries:        []ignore.Entry{},
			FollowStignore: ignore.BoolPtr(true),
		})
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	got := strings.Join(dirEntries(t, dst), ",")
	want := ".stignore,dstsecret.txt,keep.txt"
	if got != want {
		t.Fatalf("destination = %q, want %q", got, want)
	}
}

func TestFolderSyncMoveLeavesIgnoredFilesAndKeepsDestinationIgnored(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, ".syncterignore"), "*.tmp\n")
	writeSyncFile(t, filepath.Join(src, "move.txt"), "move")
	writeSyncFile(t, filepath.Join(src, "stay.tmp"), "ignored")
	writeSyncFile(t, filepath.Join(dst, "dest.tmp"), "destination ignored")
	writeSyncFile(t, filepath.Join(dst, "old.txt"), "old")

	req := syncRequestFor(syncModeMove, src, dst, "move-ignore", nil)
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("move: %v", err)
	}
	if got := strings.Join(dirEntries(t, src), ","); got != "stay.tmp" {
		t.Fatalf("source = %q, want .syncterignore moved and ignored file left behind", got)
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != ".syncterignore,dest.tmp,move.txt,old.txt" {
		t.Fatalf("destination = %q, want dest.tmp and old.txt kept and move.txt moved", got)
	}
}

func TestFolderSyncMirrorReviewAndMaxDeleteCountExcludesIgnored(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, ".syncterignore"), "*.tmp\n")
	writeSyncFile(t, filepath.Join(src, "same.txt"), "same")
	writeSyncFile(t, filepath.Join(dst, "same.txt"), "same")
	writeSyncFile(t, filepath.Join(dst, "ignored.tmp"), "ignored")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "extra")

	// Destination-only visible files: only extra.txt. ignored.tmp must not
	// count in the delete review / maxDelete guard.
	req := syncRequestFor(syncModeMirror, src, dst, "mirror-review", func(r *syncStartRequest) {
		r.MaxDelete = 1
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("mirror with maxDelete 1: %v", err)
	}
	got := strings.Join(dirEntries(t, dst), ",")
	want := ".syncterignore,ignored.tmp,same.txt"
	if got != want {
		t.Fatalf("destination = %q, want %q", got, want)
	}
}

func TestFolderSyncRulesHideBothSidesIsNoOp(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	rule := ignore.Rules{Entries: []ignore.Entry{}, FollowStignore: ignore.BoolPtr(true)}
	writeSyncFile(t, filepath.Join(src, ".stignore"), "*.tmp\n")
	writeSyncFile(t, filepath.Join(src, "a.tmp"), "a")
	writeSyncFile(t, filepath.Join(dst, ".stignore"), "*.tmp\n")
	writeSyncFile(t, filepath.Join(dst, "b.tmp"), "b")
	req := syncRequestFor(syncModeMirror, src, dst, "mirror-all-hidden", func(r *syncStartRequest) {
		r.ExcludeRules = rulesJSONFor(t, rule)
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("mirror all hidden: %v", err)
	}
	if got := strings.Join(dirEntries(t, src), ","); got != ".stignore,a.tmp" {
		t.Fatalf("source changed: %q", got)
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != ".stignore,b.tmp" {
		t.Fatalf("destination changed: %q", got)
	}
}

func TestFolderSyncPostRuleEmptySourceStillProtectsDestination(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, ".stignore"), "*.tmp\n")
	writeSyncFile(t, filepath.Join(src, "a.tmp"), "a")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "extra")
	req := syncRequestFor(syncModeMirror, src, dst, "mirror-src-hidden", func(r *syncStartRequest) {
		r.ExcludeRules = rulesJSONFor(t, ignore.Rules{
			Entries:        []ignore.Entry{},
			FollowStignore: ignore.BoolPtr(true),
		})
	})
	err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{})
	if err == nil || syncErrorCode(err) != syncCodeSourceEmpty {
		t.Fatalf("error = %v (code %q), want SOURCE_EMPTY", err, syncErrorCode(err))
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != "extra.txt" {
		t.Fatalf("destination = %q, want extra.txt unchanged", got)
	}
}

func TestFolderSyncTwoWayAppliesRulesOnSecondRunWithoutResync(t *testing.T) {
	ctx := syncTestContext(t)
	root := syncTempDir(t, "syncter-ignore-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync")
	writeSyncFile(t, filepath.Join(left, ".syncterignore"), "*.tmp\n")
	writeSyncFile(t, filepath.Join(left, "left.txt"), "left")
	writeSyncFile(t, filepath.Join(left, "left.tmp"), "ignored")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")
	writeSyncFile(t, filepath.Join(right, "right.tmp"), "ignored")

	req := syncRequestFor(syncModeTwoWay, left, right, "twoway-ignore-1", func(r *syncStartRequest) {
		r.Workdir = workdir
		r.Resync = true
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("first two-way: %v", err)
	}
	if _, err := os.Stat(filepath.Join(right, "left.tmp")); !os.IsNotExist(err) {
		t.Fatalf("ignored left.tmp propagated to right")
	}
	if _, err := os.Stat(filepath.Join(left, "right.tmp")); !os.IsNotExist(err) {
		t.Fatalf("ignored right.tmp propagated to left")
	}
	if _, err := os.Stat(filepath.Join(right, "left.txt")); err != nil {
		t.Fatalf("left.txt not propagated: %v", err)
	}
	if _, err := os.Stat(filepath.Join(left, "right.txt")); err != nil {
		t.Fatalf("right.txt not propagated: %v", err)
	}
	// right.tmp still exists only on the right side: destination-side ignored
	// files are never deleted by two-way.
	if _, err := os.Stat(filepath.Join(right, "right.tmp")); err != nil {
		t.Fatalf("right.tmp deleted: %v", err)
	}

	// Edit the ignore rule between runs and add files; the next run without
	// resync must apply the new rule (no md5-pinned filters file error).
	writeSyncFile(t, filepath.Join(left, ".syncterignore"), "*.tmp\n*.log\n")
	writeSyncFile(t, filepath.Join(left, "new.log"), "ignored log")
	writeSyncFile(t, filepath.Join(left, "later.txt"), "later")
	req.RunID = "twoway-ignore-2"
	req.Resync = false
	req.ResyncMode = "none"
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("second two-way without resync: %v", err)
	}
	if _, err := os.Stat(filepath.Join(right, "new.log")); !os.IsNotExist(err) {
		t.Fatalf("newly ignored file propagated on second run")
	}
	if _, err := os.Stat(filepath.Join(right, "later.txt")); err != nil {
		t.Fatalf("later.txt not propagated on second run: %v", err)
	}
}

func TestFolderSyncMirrorKeepsIgnoredDirectoryAndItsFiles(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, ".syncterignore"), "ignored/\n")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "ignored", "source.txt"), "source ignored")
	writeSyncFile(t, filepath.Join(dst, "keep.txt"), "old")
	writeSyncFile(t, filepath.Join(dst, "ignored", "dest.txt"), "dest ignored")
	writeSyncFile(t, filepath.Join(dst, "extra.txt"), "delete")

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-ignored-dir", nil)
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != ".syncterignore,ignored/dest.txt,keep.txt" {
		t.Fatalf("destination = %q, want ignored directory kept except its files", got)
	}
	if _, err := os.Stat(filepath.Join(src, "ignored", "source.txt")); err != nil {
		t.Fatalf("ignored source file disappeared: %v", err)
	}
}

func TestFolderSyncMirrorDoesNotCreateIgnoredDirectory(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, ".syncterignore"), "ignored/\n")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "ignored", "source.txt"), "source ignored")

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-ignored-dir-create", nil)
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != ".syncterignore,keep.txt" {
		t.Fatalf("destination = %q, ignored directory must not be created", got)
	}
	if _, err := os.Stat(filepath.Join(dst, "ignored")); !os.IsNotExist(err) {
		t.Fatalf("ignored directory created on destination: %v", err)
	}
}

func TestFolderSyncMirrorRuleChangeKeepsPreviouslySyncedIgnoredFile(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "a.tmp"), "was synced")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-rule-change-1", nil)
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("first mirror: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dst, "a.tmp")); err != nil {
		t.Fatalf("first mirror did not copy a.tmp: %v", err)
	}
	// The file is now ignored on both sides; it must stay on both sides.
	writeSyncFile(t, filepath.Join(src, ".syncterignore"), "*.tmp\n")
	req.RunID = "mirror-rule-change-2"
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("second mirror: %v", err)
	}
	for _, side := range []string{src, dst} {
		if _, err := os.Stat(filepath.Join(side, "a.tmp")); err != nil {
			t.Fatalf("ignored file removed from %s: %v", side, err)
		}
	}
}

func TestFolderSyncTwoWayRuleChangeKeepsPreviouslySyncedIgnoredFile(t *testing.T) {
	ctx := syncTestContext(t)
	root := syncTempDir(t, "syncter-ignore-")
	left := filepath.Join(root, "left")
	right := filepath.Join(root, "right")
	workdir := filepath.Join(root, "bisync")
	writeSyncFile(t, filepath.Join(left, "a.tmp"), "was synced")
	writeSyncFile(t, filepath.Join(left, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(right, "right.txt"), "right")

	req := syncRequestFor(syncModeTwoWay, left, right, "twoway-rule-change-1", func(r *syncStartRequest) {
		r.Workdir = workdir
		r.Resync = true
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("first two-way: %v", err)
	}
	if _, err := os.Stat(filepath.Join(right, "a.tmp")); err != nil {
		t.Fatalf("first two-way did not propagate a.tmp: %v", err)
	}
	writeSyncFile(t, filepath.Join(left, ".syncterignore"), "*.tmp\n")
	req.RunID = "twoway-rule-change-2"
	req.Resync = false
	req.ResyncMode = "none"
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("second two-way: %v", err)
	}
	for _, side := range []string{left, right} {
		if _, err := os.Stat(filepath.Join(side, "a.tmp")); err != nil {
			t.Fatalf("ignored file removed from %s: %v", side, err)
		}
	}
}

func TestFolderSyncSpecialCharactersInIgnoredPaths(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, ".syncterignore"), "*.tmp\nignored{dir}/\n")
	writeSyncFile(t, filepath.Join(src, "keep[1]{2} }}.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "drop[1]{2} }}.tmp"), "drop")
	writeSyncFile(t, filepath.Join(src, "ignored{dir}", "x.txt"), "ignored")

	req := syncRequestFor(syncModeMirror, src, dst, "mirror-special-chars", nil)
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != ".syncterignore,keep[1]{2} }}.txt" {
		t.Fatalf("destination = %q, want only keep file", got)
	}
}

func TestFolderSyncPickedPathAppliesToDestinationRelativePath(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	writeSyncFile(t, filepath.Join(src, "sub", "secret.txt"), "source secret")
	writeSyncFile(t, filepath.Join(dst, "sub", "secret.txt"), "dest secret")
	picked := filepath.Join(src, "sub", "secret.txt")
	req := syncRequestFor(syncModeMirror, src, dst, "mirror-picked-relative", func(r *syncStartRequest) {
		r.ExcludeRules = rulesJSONFor(t, ignore.Rules{
			Entries: []ignore.Entry{{Kind: ignore.KindPath, Value: picked}},
		})
	})
	if err := (&rcloneSyncRunner{}).Run(ctx, req, syncTestReporter{}); err != nil {
		t.Fatalf("mirror: %v", err)
	}
	if got := strings.Join(dirEntries(t, dst), ","); got != "keep.txt,sub/secret.txt" {
		t.Fatalf("destination = %q, want picked destination file kept", got)
	}
}

func TestFolderSyncWarningsReported(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeSyncFile(t, filepath.Join(src, ".stignore"), "[bad\n")
	writeSyncFile(t, filepath.Join(src, "keep.txt"), "keep")
	req := syncRequestFor(syncModeCopy, src, dst, "copy-warn", func(r *syncStartRequest) {
		r.ExcludeRules = rulesJSONFor(t, ignore.Rules{
			Entries:        []ignore.Entry{},
			FollowStignore: ignore.BoolPtr(true),
		})
	})
	reporter := &syncWarnReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err != nil {
		t.Fatalf("copy: %v", err)
	}
	if len(reporter.warnings) != 0 {
		t.Fatalf("warnings = %v, want ignore problems kept out of warnings", reporter.warnings)
	}
	if len(reporter.problems) != 1 {
		t.Fatalf("ignore problems = %+v, want one malformed .stignore problem", reporter.problems)
	}
	problem := reporter.problems[0]
	if problem.Kind != ignore.ProblemInvalidLine || problem.Line != 1 || problem.File != filepath.Join(src, ".stignore") {
		t.Fatalf("problem = %+v, want invalid_line at .stignore line 1", problem)
	}
}
