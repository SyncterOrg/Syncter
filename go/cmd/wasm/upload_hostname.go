//go:build js && wasm

package main

import (
	"fmt"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

// noAccountHostname is the host name of versions made without an account.
const noAccountHostname = "browser-upload"

var (
	uploadHostnameMu sync.Mutex
	// uploadHostnames keeps the names made since the page opened, by device id.
	uploadHostnames = map[string]string{}
	// accountDevices reads the account's device list, and accountDeviceID is this browser's
	// id in it, or "" without an account. Tests replace them.
	accountDevices  = browserAccount.ListDevices
	accountDeviceID = func() string {
		status, err := browserAccount.Status()
		if err != nil {
			return ""
		}
		return status.DeviceID
	}
)

// uploadHostname is the host name of the versions this browser makes: its name in the
// account's device list and a mark, as phones have.
//
// The mark comes from the time of the browser's first sign-in. The session lives in
// memory, so every reload is a new sign-in with a new device id, but the server keeps
// that time for a browser it knows. With a mark from the id, each sign-in would start a
// group of versions of its own, and a clean-up would never thin them.
func uploadHostname() string {
	deviceID := accountDeviceID()
	if deviceID == "" {
		return noAccountHostname
	}
	uploadHostnameMu.Lock()
	defer uploadHostnameMu.Unlock()
	if name := uploadHostnames[deviceID]; name != "" {
		return name
	}
	devices, err := accountDevices()
	if err != nil {
		return noAccountHostname
	}
	for _, d := range devices {
		if d.ID != deviceID {
			continue
		}
		first, err := time.Parse(time.RFC3339Nano, d.CreatedAt)
		if err != nil {
			break
		}
		name := resticops.DeviceHostname(d.Name, "Web browser", fmt.Sprintf("%04x", uint16(first.UnixMicro())))
		uploadHostnames[deviceID] = name
		return name
	}
	return noAccountHostname
}
