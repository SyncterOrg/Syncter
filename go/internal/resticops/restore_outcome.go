package resticops

import (
	"fmt"
	"path/filepath"
)

// maxFailedFiles is how many files an incomplete restore names; the count
// covers all of them.
const maxFailedFiles = 200

// FailedFile is one item a restore could not write, or not completely.
type FailedFile struct {
	Path   string `json:"path"`
	Reason string `json:"reason"`
}

// RestoreOutcome is what a restore wrote and what it could not.
type RestoreOutcome struct {
	Restored    uint64
	FailedCount int
	Failed      []FailedFile
	// FailedPaths holds the restic location of every failed item.
	FailedPaths map[string]struct{}
}

// Fail records an item. Further errors of the same item do not count.
func (o *RestoreOutcome) Fail(location string, err error) {
	if _, known := o.FailedPaths[location]; known {
		return
	}
	if o.FailedPaths == nil {
		o.FailedPaths = map[string]struct{}{}
	}
	o.FailedPaths[location] = struct{}{}
	o.FailedCount++
	if len(o.Failed) < maxFailedFiles {
		o.Failed = append(o.Failed, FailedFile{Path: filepath.ToSlash(location), Reason: err.Error()})
	}
}

// AddTo puts the result into an answer and returns its code and message; both
// are empty when every file was written.
func (o *RestoreOutcome) AddTo(data map[string]any) (code, message string) {
	if o.FailedCount == 0 {
		return "", ""
	}
	data["status"] = "incomplete"
	data["failed_count"] = o.FailedCount
	data["failed_files"] = o.Failed
	noun := "files"
	if o.FailedCount == 1 {
		noun = "file"
	}
	return "INCOMPLETE_RESTORE", fmt.Sprintf("%d %s could not be restored", o.FailedCount, noun)
}
