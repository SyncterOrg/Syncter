//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/accounting"
)

// refusedTestReporter keeps the refused list a run reports.
type refusedTestReporter struct {
	syncTestReporter
	refused []syncRefusedFile
	calls   int
}

func (r *refusedTestReporter) reportRefused(files []syncRefusedFile) {
	r.refused = append([]syncRefusedFile(nil), files...)
	r.calls++
}

// refusingFs is the storage a test puts on the destination: Put refuses the
// files named in refuse and passes the rest to the local folder.
type refusingFs struct {
	fs.Fs
	refuse map[string]error
}

// Features turns off the server-side copy: a copy inside one local disk would
// skip Put, and the refusals are made in Put.
func (f *refusingFs) Features() *fs.Features {
	ft := *f.Fs.Features()
	ft.Copy = nil
	return &ft
}

func (f *refusingFs) Put(ctx context.Context, in io.Reader, src fs.ObjectInfo, options ...fs.OpenOption) (fs.Object, error) {
	if err := f.refuse[fileOfPartial(src.Remote())]; err != nil {
		return nil, err
	}
	return f.Fs.Put(ctx, in, src, options...)
}

// fileOfPartial is the file a partial upload writes: rclone uploads
// "<name>.<hash>.partial" and renames it into place.
func fileOfPartial(remote string) string {
	if !strings.HasSuffix(remote, ".partial") {
		return remote
	}
	base := strings.TrimSuffix(remote, ".partial")
	if i := strings.LastIndex(base, "."); i >= 0 {
		return base[:i]
	}
	return base
}

// useRefusingStorage makes the destination refuse the files in refuse for the
// rest of the test. A nil map means the storage accepts everything.
func useRefusingStorage(t *testing.T, refuse map[string]error) {
	t.Helper()
	if refuse == nil {
		syncFsWrapForTest = nil
		return
	}
	syncFsWrapForTest = func(side string, f fs.Fs) fs.Fs {
		if side != syncSideDestination {
			return f
		}
		return &refusingFs{Fs: f, refuse: refuse}
	}
	t.Cleanup(func() { syncFsWrapForTest = nil })
}

// refusalFixtures are the refusals one test run uses. Each error carries a
// path, an address and a message that must never reach the run result.
func refusalFixtures() map[string]error {
	return map[string]error{
		"too-large.bin": errors.New("EntityTooLarge: https://storage.example.invalid/b/too-large.bin exceeds the maximum allowed size"),
		"sub/full.bin":  &os.PathError{Op: "write", Path: "/secret/sub/full.bin", Err: syscall.ENOSPC},
		"long-name.bin": &os.PathError{Op: "open", Path: "/secret/long-name.bin", Err: syscall.ENAMETOOLONG},
		"locked.bin":    &os.PathError{Op: "open", Path: "/secret/locked.bin", Err: syscall.EACCES},
		"odd.bin":       errors.New("storage rejected the upload, token-xyz"),
		"flaky.bin":     &net.OpError{Op: "write", Net: "tcp", Err: syscall.ECONNRESET},
	}
}

// writeRefusalSource writes the source folder the refusal tests copy.
func writeRefusalSource(t *testing.T, src string) {
	t.Helper()
	for _, rel := range []string{"ok.txt", "too-large.bin", "sub/full.bin", "long-name.bin", "locked.bin", "odd.bin", "flaky.bin"} {
		writeSyncFile(t, filepath.Join(src, filepath.FromSlash(rel)), rel)
	}
}

// TestSyncRefusedClassesInRunResult: each refusal class lands in the run result
// with its path and side, a network error does not, and no message, address or
// absolute path reaches the result.
func TestSyncRefusedClassesInRunResult(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeRefusalSource(t, src)
	useRefusingStorage(t, refusalFixtures())

	reporter := &refusedTestReporter{}
	req := syncRequestFor(syncModeCopy, src, dst, "refused-classes", nil)
	if err := (&rcloneSyncRunner{}).Run(ctx, req, reporter); err == nil {
		t.Fatal("copy with refused files returned nil, want the run to report its failure")
	}

	want := []syncRefusedFile{
		{Path: "locked.bin", Side: syncSideDestination, Reason: syncRefusedPermissionDenied},
		{Path: "long-name.bin", Side: syncSideDestination, Reason: syncRefusedNameInvalid},
		{Path: "odd.bin", Side: syncSideDestination, Reason: syncRefusedOther},
		{Path: "sub/full.bin", Side: syncSideDestination, Reason: syncRefusedQuotaExceeded},
		{Path: "too-large.bin", Side: syncSideDestination, Reason: syncRefusedTooLarge},
	}
	if !reflect.DeepEqual(reporter.refused, want) {
		t.Fatalf("refused = %+v\nwant      %+v", reporter.refused, want)
	}

	raw, err := json.Marshal(reporter.refused)
	if err != nil {
		t.Fatal(err)
	}
	for _, secret := range []string{"storage.example.invalid", "/secret/", "token-xyz", "EntityTooLarge", "flaky.bin"} {
		if strings.Contains(string(raw), secret) {
			t.Fatalf("refused list keeps %q: %s", secret, raw)
		}
	}
}

// TestSyncRefusedSecondRunClears: once the storage accepts the files again, a
// later run copies them and the refused list is empty.
func TestSyncRefusedSecondRunClears(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeRefusalSource(t, src)

	useRefusingStorage(t, refusalFixtures())
	first := &refusedTestReporter{}
	_ = (&rcloneSyncRunner{}).Run(ctx, syncRequestFor(syncModeCopy, src, dst, "refused-first", nil), first)
	if len(first.refused) == 0 {
		t.Fatal("first run refused nothing, want the refusals")
	}

	useRefusingStorage(t, nil)
	second := &refusedTestReporter{}
	if err := (&rcloneSyncRunner{}).Run(ctx, syncRequestFor(syncModeCopy, src, dst, "refused-second", nil), second); err != nil {
		t.Fatalf("second copy: %v", err)
	}
	if len(second.refused) != 0 {
		t.Fatalf("second run refused = %+v, want none", second.refused)
	}
}

// TestSyncRefusedDryRunListsNothing: a dry run copies nothing, so it refuses
// nothing, even when the storage would refuse the files.
func TestSyncRefusedDryRunListsNothing(t *testing.T) {
	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeRefusalSource(t, src)
	useRefusingStorage(t, refusalFixtures())

	reporter := &refusedTestReporter{}
	req := syncRequestFor(syncModeCopy, src, dst, "refused-dry", func(r *syncStartRequest) { r.DryRun = true })
	_ = (&rcloneSyncRunner{}).Run(ctx, req, reporter)
	if reporter.calls != 0 || len(reporter.refused) != 0 {
		t.Fatalf("dry run reported refused = %+v (calls %d), want nothing", reporter.refused, reporter.calls)
	}
}

// TestSyncRefusedThroughPollPath: a refused file travels through the run
// manager's poll data and the Files pair listing: the pair row shows status
// error with the class, and a later run that copies the file clears it.
func TestSyncRefusedThroughPollPath(t *testing.T) {
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	writeRefusalSource(t, src)
	useRefusingStorage(t, map[string]error{"locked.bin": &os.PathError{Op: "open", Path: "/secret/locked.bin", Err: syscall.EACCES}})

	stats := runSyncThroughManager(t, syncRequestFor(syncModeCopy, src, dst, "refused-poll-1", nil))
	if stats.RefusedCount != 1 || len(stats.Refused) != 1 || stats.Refused[0].Path != "locked.bin" {
		t.Fatalf("poll refused = %+v (count %d), want locked.bin only", stats.Refused, stats.RefusedCount)
	}
	raw, err := json.Marshal(stats)
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "/secret/") {
		t.Fatalf("poll data keeps the storage path: %s", raw)
	}

	failed := store.SyncRun{Status: "failed", Stats: raw}
	refused := refusedFromRunsForTest(t, failed)
	items := locations.MergePair([]locations.Item{{Name: "locked.bin", Path: "locked.bin", Size: 6}}, nil, nil, refused, false)
	if len(items) != 1 || items[0].Status != string(locations.StatusError) || items[0].Error != syncRefusedPermissionDenied {
		t.Fatalf("pair row = %+v, want status error with permission_denied", items)
	}

	useRefusingStorage(t, nil)
	stats = runSyncThroughManager(t, syncRequestFor(syncModeCopy, src, dst, "refused-poll-2", nil))
	if stats.RefusedCount != 0 || len(stats.Refused) != 0 {
		t.Fatalf("second poll refused = %+v, want none", stats.Refused)
	}
	raw, err = json.Marshal(stats)
	if err != nil {
		t.Fatal(err)
	}
	items = locations.MergePair([]locations.Item{{Name: "locked.bin", Path: "locked.bin", Size: 6}}, nil, nil,
		refusedFromRunsForTest(t, store.SyncRun{Status: "success", Stats: raw}), false)
	if items[0].Status == string(locations.StatusError) {
		t.Fatalf("row after a copy = %+v, want the refusal cleared", items[0])
	}
}

// runSyncThroughManager runs a request through the run manager the FFI uses
// and returns the poll data of the finished run.
func runSyncThroughManager(t *testing.T, req *syncStartRequest) *syncPollData {
	t.Helper()
	raw, err := json.Marshal(req)
	if err != nil {
		t.Fatal(err)
	}
	runID, err := defaultSyncManager.Start(string(raw))
	if err != nil {
		t.Fatalf("start: %v", err)
	}
	deadline := time.Now().Add(60 * time.Second)
	for {
		data, err := defaultSyncManager.Poll(runID)
		if err != nil {
			t.Fatalf("poll: %v", err)
		}
		if data.Status != syncStatusRunning {
			return data
		}
		if time.Now().After(deadline) {
			t.Fatalf("run %s still running after 60s", runID)
		}
		time.Sleep(10 * time.Millisecond)
	}
}

// refusedFromRunsForTest reads the refused map of one finished run as the
// Files listing does.
func refusedFromRunsForTest(t *testing.T, run store.SyncRun) map[string]string {
	t.Helper()
	return refusedFromRuns([]store.SyncRun{run})
}

// TestSyncRefusedKeptPastCompletedCap: a refusal early in a run is still
// reported after more files finish behind it than rclone's completed-transfer
// cap keeps, and the run holds only a few finished records while it goes. The
// totals are the copied files' count and bytes.
func TestSyncRefusedKeptPastCompletedCap(t *testing.T) {
	old := syncStatsPollPeriod
	syncStatsPollPeriod = time.Millisecond
	t.Cleanup(func() { syncStatsPollPeriod = old })
	// A small cap, so 400 copies must be trimmed while the run goes.
	oldKept := syncCompletedTransfersKept
	syncCompletedTransfersKept = 100
	t.Cleanup(func() { syncCompletedTransfersKept = oldKept })

	ctx := syncTestContext(t)
	root := t.TempDir()
	src := filepath.Join(root, "src")
	dst := filepath.Join(root, "dst")
	const copied = 400
	writeSyncFile(t, filepath.Join(src, "aaa-locked.bin"), "locked")
	for i := 0; i < copied; i++ {
		writeSyncFile(t, filepath.Join(src, fmt.Sprintf("f%03d.txt", i)), "0123456789")
	}
	useRefusingStorage(t, map[string]error{"aaa-locked.bin": &os.PathError{Op: "open", Path: "/secret/aaa-locked.bin", Err: syscall.EACCES}})

	group := accounting.Stats(ctx)
	var maxHeld int
	stop := make(chan struct{})
	sampled := make(chan struct{})
	go func() {
		defer close(sampled)
		for {
			select {
			case <-stop:
				return
			default:
			}
			if n := len(group.Transferred()); n > maxHeld {
				maxHeld = n
			}
			time.Sleep(time.Millisecond)
		}
	}()

	reporter := &refusedTestReporter{}
	err := (&rcloneSyncRunner{}).Run(ctx, syncRequestFor(syncModeCopy, src, dst, "refused-past-cap", nil), reporter)
	close(stop)
	<-sampled
	if err == nil {
		t.Fatal("copy with a refused file returned nil, want the run to report its failure")
	}

	want := []syncRefusedFile{{Path: "aaa-locked.bin", Side: syncSideDestination, Reason: syncRefusedPermissionDenied}}
	if !reflect.DeepEqual(reporter.refused, want) {
		t.Fatalf("refused = %+v, want %+v", reporter.refused, want)
	}
	// The cap is 100 finished records here; the transfers in flight and one
	// monitor tick of completions add a few more.
	heldBound := syncCompletedTransfersKept + 20
	if maxHeld > heldBound {
		t.Fatalf("run held %d finished transfer records at once, want at most %d", maxHeld, heldBound)
	}
	if got := group.GetTransfers(); got != copied {
		t.Fatalf("copied files = %d, want %d", got, copied)
	}
	if got := group.GetBytes(); got != copied*10 {
		t.Fatalf("copied bytes = %d, want %d", got, copied*10)
	}
}

// TestSyncRefusalClassesAndNetworkErrors: the class of each error, and the
// network and retry errors that are not refusals.
func TestSyncRefusalClassesAndNetworkErrors(t *testing.T) {
	cases := []struct {
		name string
		err  error
		want string
	}{
		{"nil", nil, ""},
		{"quota", &os.PathError{Op: "write", Path: "/x", Err: syscall.ENOSPC}, syncRefusedQuotaExceeded},
		{"quota by message", errors.New("storageQuotaExceeded for this bucket"), syncRefusedQuotaExceeded},
		{"too large", syscall.EFBIG, syncRefusedTooLarge},
		{"too large by message", errors.New("file too large"), syncRefusedTooLarge},
		{"name", syscall.ENAMETOOLONG, syncRefusedNameInvalid},
		{"name by message", errors.New("illegal byte sequence in name"), syncRefusedNameInvalid},
		{"permission", os.ErrPermission, syncRefusedPermissionDenied},
		{"permission by message", errors.New("Access Denied"), syncRefusedPermissionDenied},
		{"other", errors.New("the storage said no"), syncRefusedOther},
		{"connection reset", &net.OpError{Op: "read", Net: "tcp", Err: syscall.ECONNRESET}, ""},
		{"timeout", errors.New("request failed: i/o timeout"), ""},
		{"rate limit", errors.New("429 too many requests"), ""},
		{"cancelled", context.Canceled, ""},
	}
	for _, tc := range cases {
		if got := syncRefusalClass(tc.err); got != tc.want {
			t.Errorf("%s: syncRefusalClass = %q, want %q", tc.name, got, tc.want)
		}
	}
}
