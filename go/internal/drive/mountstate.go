package drive

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
)

// mountStateFile records what the last mount made, so the next mount or stop
// can take it away: the name it used, the Windows drive letter and the macOS
// mount point.
const mountStateFile = "drive-mount.json"

type mountState struct {
	Name        string `json:"name"`
	DriveLetter string `json:"driveLetter,omitempty"`
	MountPoint  string `json:"mountPoint,omitempty"`
}

func saveMountState(dir string, st mountState) error {
	data, err := json.Marshal(st)
	if err != nil {
		return err
	}
	return writeFileAtomic(filepath.Join(dir, mountStateFile), data)
}

// loadMountState reads the record; ok is false when no record exists.
func loadMountState(dir string) (mountState, bool, error) {
	data, err := os.ReadFile(filepath.Join(dir, mountStateFile))
	if errors.Is(err, os.ErrNotExist) {
		return mountState{}, false, nil
	}
	if err != nil {
		return mountState{}, false, err
	}
	var st mountState
	if err := json.Unmarshal(data, &st); err != nil {
		return mountState{}, false, nil
	}
	return st, true, nil
}

func removeMountState(dir string) error {
	err := os.Remove(filepath.Join(dir, mountStateFile))
	if errors.Is(err, os.ErrNotExist) {
		return nil
	}
	return err
}
