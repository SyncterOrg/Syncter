//go:build !js

package engine

import (
	"encoding/json"
	"errors"
	"io/fs"
	"maps"
	"os"
	"path/filepath"

	"github.com/restic/restic/pkg/client_adapter"
)

// restorePlan lets a paused restore resume under the "if-newer" and "never"
// overwrite policies. A stopped restore leaves half-written files behind, and
// to those policies they look like files the user already had. The plan is kept
// on disk and names the files this restore decided to write, so a resumed run
// completes exactly those and judges everything else by the policy again.
type restorePlan struct {
	// Stopped means Files describes how the restore left each file. It is
	// false after a crash, when only the names are known.
	Stopped bool                 `json:"stopped"`
	Files   map[string]fileStamp `json:"files"`
}

// fileStamp is enough to notice that a file was edited after the restore
// stopped. The zero value stands for a file that does not exist.
type fileStamp struct {
	ModTime int64 `json:"mtime"`
	Size    int64 `json:"size"`
}

func stampOf(path string) fileStamp {
	fi, err := os.Lstat(path)
	if err != nil {
		return fileStamp{}
	}
	return fileStamp{ModTime: fi.ModTime().UnixNano(), Size: fi.Size()}
}

// trackRestorePlan records the plan of this run in file and applies the one an
// interrupted run left there. Call the returned function with the result of
// the restore. Files that failed stay in the plan, so that running the restore
// again completes them.
func trackRestorePlan(opts *client_adapter.RestoreOptions, file, dst string) (finish func(restoreOutcome, error) error, err error) {
	// RestoreTo resolves a relative destination against the current directory;
	// stamp the same absolute paths so a later launch sees them unchanged.
	if abs, absErr := filepath.Abs(dst); absErr == nil {
		dst = abs
	}
	var previous restorePlan
	data, err := os.ReadFile(file)
	if err == nil {
		err = json.Unmarshal(data, &previous)
	}
	if err != nil && !errors.Is(err, fs.ErrNotExist) {
		return nil, err
	}
	var current *restorePlan

	opts.Resumed = func(location string) bool {
		left, planned := previous.Files[location]
		// An edit made while the restore was paused belongs to the user.
		return planned && (!previous.Stopped || left == stampOf(filepath.Join(dst, location)))
	}
	opts.Planned = func(locations []string) error {
		next := &restorePlan{Files: make(map[string]fileStamp, len(locations))}
		for _, location := range locations {
			next.Files[location] = fileStamp{}
		}
		// Keep current nil when saving fails: nothing was written, so the
		// previous plan must stay untouched by the finish callback.
		if err := next.save(file); err != nil {
			return err
		}
		current = next
		return nil
	}
	return func(outcome restoreOutcome, restoreErr error) error {
		if restoreErr == nil && current != nil && outcome.FailedCount > 0 {
			maps.DeleteFunc(current.Files, func(location string, _ fileStamp) bool {
				_, failed := outcome.FailedPaths[location]
				return !failed
			})
		} else if restoreErr == nil {
			if err := removeIfExists(file); err != nil {
				return err
			}
			return removeIfExists(file + ".tmp")
		}
		if current == nil {
			// Stopped before writing anything: the previous plan still holds.
			return nil
		}
		for location := range current.Files {
			current.Files[location] = stampOf(filepath.Join(dst, location))
		}
		current.Stopped = true
		return current.save(file)
	}, nil
}

func (p restorePlan) save(file string) error {
	data, err := json.Marshal(p)
	if err != nil {
		return err
	}
	if err := os.MkdirAll(filepath.Dir(file), 0o700); err != nil {
		return err
	}
	// Replace in one step: a crash mid-write must not lose the old plan.
	tmp := file + ".tmp"
	f, err := os.OpenFile(tmp, os.O_WRONLY|os.O_CREATE|os.O_TRUNC, 0o600)
	if err != nil {
		return err
	}
	if err := f.Chmod(0o600); err != nil {
		_ = f.Close()
		return err
	}
	if _, err := f.Write(data); err != nil {
		_ = f.Close()
		return err
	}
	if err := f.Close(); err != nil {
		return err
	}
	return os.Rename(tmp, file)
}

func removeIfExists(file string) error {
	if err := os.Remove(file); err != nil && !errors.Is(err, fs.ErrNotExist) {
		return err
	}
	return nil
}
