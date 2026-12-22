package drive

import (
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
)

// mountStateFile records what the last mount made, so the next mount or stop
// can take it away: the name it used, the Windows drive letter and the macOS
// mount point.
const mountStateFile = "drive-mount.json"

type mountState struct {
	Name string `json:"name"`
	// Key names the address the mount uses, without giving the secret away.
	Key         string `json:"key,omitempty"`
	DriveLetter string `json:"driveLetter,omitempty"`
	MountPoint  string `json:"mountPoint,omitempty"`
}

// mountKey is the Key of a mount at one address.
func mountKey(secret string, port int, name string) string {
	sum := sha256.Sum256([]byte(fmt.Sprintf("%s\x00%d\x00%s", secret, port, name)))
	return hex.EncodeToString(sum[:16])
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
