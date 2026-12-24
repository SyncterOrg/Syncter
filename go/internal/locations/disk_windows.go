package locations

import "golang.org/x/sys/windows"

// FreeBytes returns the bytes available to this user on the disk that holds
// dir. ok is false when the system does not say.
func FreeBytes(dir string) (int64, bool) {
	name, err := windows.UTF16PtrFromString(dir)
	if err != nil {
		return 0, false
	}
	var free uint64
	if err := windows.GetDiskFreeSpaceEx(name, &free, nil, nil); err != nil {
		return 0, false
	}
	return int64(free), true
}
