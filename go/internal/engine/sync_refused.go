//go:build !js

package engine

// A file the storage refuses is reported in the run result, so a sync pair can
// show it. rclone keeps one transfer record per file a run copied, with the
// error that ended it; the file's path is on that record, so a refusal is read
// from the records while the run goes. Only the path, the side and a class
// word leave this file: the message and the storage address never do.

import (
	"context"
	"errors"
	"io"
	"net"
	"os"
	"sort"
	"strings"
	"syscall"

	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/accounting"
	"github.com/rclone/rclone/fs/fserrors"
)

// Refusal classes. The app shows these words only through the Files pair row.
const (
	syncRefusedTooLarge         = "too_large"
	syncRefusedQuotaExceeded    = "quota_exceeded"
	syncRefusedNameInvalid      = "name_invalid"
	syncRefusedPermissionDenied = "permission_denied"
	syncRefusedOther            = "other"
)

// syncRefusedCap bounds the refused list of one run; refused_count stays exact.
const syncRefusedCap = 200

// syncRefusedFile is one file the storage refused in a run. Path is relative to
// the side's root.
type syncRefusedFile struct {
	Path   string `json:"path"`
	Side   string `json:"side"`
	Reason string `json:"reason"`
}

// syncRefusedReporter receives the files the storage refused in a run, once,
// when the transfers are over. The list is complete; the reporter caps it.
type syncRefusedReporter interface {
	reportRefused(files []syncRefusedFile)
}

// syncFsWrapForTest lets a test put a wrapper around one side's Fs, so a
// storage can refuse chosen files. It is nil outside tests.
var syncFsWrapForTest func(side string, f fs.Fs) fs.Fs

// syncWrapFs applies the test wrapper to one side's Fs, when a test set one.
func syncWrapFs(side string, f fs.Fs) fs.Fs {
	if syncFsWrapForTest == nil {
		return f
	}
	return syncFsWrapForTest(side, f)
}

// syncRefusalClass maps a transfer error to its refusal class. It returns ""
// when the error is not a refusal: a network or retry error, or a
// cancellation, is retried or ends the run, and the file is not refused.
func syncRefusalClass(err error) string {
	if err == nil || syncRetryWorthy(err) {
		return ""
	}
	text := strings.ToLower(err.Error())
	switch {
	case errors.Is(err, syscall.ENOSPC), errors.Is(err, syscall.EDQUOT),
		containsAnyText(text, "no space left", "quota", "insufficient storage", "disk full"):
		return syncRefusedQuotaExceeded
	case errors.Is(err, syscall.EFBIG),
		containsAnyText(text, "too large", "entitytoolarge", "exceeds the maximum", "file size limit"):
		return syncRefusedTooLarge
	case errors.Is(err, syscall.ENAMETOOLONG), errors.Is(err, syscall.EILSEQ),
		containsAnyText(text, "name too long", "invalid file name", "illegal byte sequence", "filenameinvalid"):
		return syncRefusedNameInvalid
	case errors.Is(err, os.ErrPermission), errors.Is(err, syscall.EACCES), errors.Is(err, syscall.EPERM),
		containsAnyText(text, "permission denied", "access denied", "accessdenied", "operation not permitted",
			"insufficientfilepermissions", "forbidden"):
		return syncRefusedPermissionDenied
	default:
		return syncRefusedOther
	}
}

// syncRetryWorthy reports whether a transfer error is a network or service
// hiccup that a retry can clear, so the file is not refused.
func syncRetryWorthy(err error) bool {
	if errors.Is(err, context.Canceled) || errors.Is(err, context.DeadlineExceeded) {
		return true
	}
	if fserrors.ShouldRetry(err) || fserrors.IsRetryError(err) || fserrors.IsRetryAfterError(err) {
		return true
	}
	if errors.Is(err, io.EOF) || errors.Is(err, io.ErrUnexpectedEOF) {
		return true
	}
	// A syscall errno in the chain also satisfies net.Error, so only a
	// timeout or a temporary failure counts here.
	var netErr net.Error
	if errors.As(err, &netErr) && (netErr.Timeout() || netErr.Temporary()) {
		return true
	}
	for _, code := range []error{
		syscall.ECONNRESET, syscall.ECONNREFUSED, syscall.ECONNABORTED,
		syscall.ETIMEDOUT, syscall.EHOSTUNREACH, syscall.ENETUNREACH, syscall.EPIPE,
	} {
		if errors.Is(err, code) {
			return true
		}
	}
	return containsAnyText(strings.ToLower(err.Error()),
		"timeout", "timed out", "connection reset", "connection refused", "no such host",
		"connectex:", "wsarecv:", "wsasend:", "getaddrinfow:", // on Windows
		"too many requests", "rate limit", "service unavailable", "bad gateway", "gateway timeout")
}

// containsAnyText reports whether text holds any of the words.
func containsAnyText(text string, words ...string) bool {
	for _, word := range words {
		if strings.Contains(text, word) {
			return true
		}
	}
	return false
}

// syncRefusalSweep holds the refusals of one run while the run goes. The
// progress monitor calls collect on each tick and once more when the run is
// over. collect drops the finished records it has read, so a run holds the
// newest records rclone keeps, not one per file it copied.
type syncRefusalSweep struct {
	sideOf  map[string]string
	refused map[syncRefusalKey]string
}

type syncRefusalKey struct{ side, path string }

func newSyncRefusalSweep(plans []syncPairPlan) *syncRefusalSweep {
	sideOf := map[string]string{}
	for i := range plans {
		if plans[i].srcFs != nil {
			sideOf[fs.ConfigString(plans[i].srcFs)] = syncSideSource
		}
		if plans[i].dstFs != nil {
			sideOf[fs.ConfigString(plans[i].dstFs)] = syncSideDestination
		}
	}
	return &syncRefusalSweep{sideOf: sideOf, refused: map[syncRefusalKey]string{}}
}

// syncCompletedTransfersKept is the per-run cap on finished transfer records.
// A variable so a test can lower it and watch the trimming.
var syncCompletedTransfersKept = 10000

// collect reads the finished transfers of the run and keeps their refusals.
// A file counts by its last attempt: a later copy that succeeds, or fails for
// a reason that is not a refusal, clears an earlier refusal. Checks and
// listings are not transfers and are skipped.
//
// RemoveDoneTransfers trims only to rclone's completed-transfer cap, and only
// while the cap is set: a negative cap disables it. The run sets the cap to
// syncCompletedTransfersKept, so memory stays bounded.
func (s *syncRefusalSweep) collect(ctx context.Context) {
	stats := accounting.Stats(ctx)
	for _, tr := range stats.Transferred() {
		if tr.Checked {
			continue
		}
		side, ok := s.sideOf[tr.DstFs]
		if !ok {
			continue
		}
		key := syncRefusalKey{side: side, path: tr.Name}
		if class := syncRefusalClass(tr.Error); class != "" {
			s.refused[key] = class
		} else {
			delete(s.refused, key)
		}
	}
	stats.RemoveDoneTransfers()
}

// files returns the refusals the run holds, sorted by side, then path.
func (s *syncRefusalSweep) files() []syncRefusedFile {
	out := make([]syncRefusedFile, 0, len(s.refused))
	for key, class := range s.refused {
		out = append(out, syncRefusedFile{Path: key.path, Side: key.side, Reason: class})
	}
	sort.Slice(out, func(i, j int) bool {
		if out[i].Side != out[j].Side {
			return out[i].Side < out[j].Side
		}
		return out[i].Path < out[j].Path
	})
	return out
}
