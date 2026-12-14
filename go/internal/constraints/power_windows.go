//go:build windows

package constraints

import (
	"syscall"
	"unsafe"
)

var getSystemPowerStatus = syscall.NewLazyDLL("kernel32.dll").NewProc("GetSystemPowerStatus")

type systemPowerStatus struct {
	ACLineStatus        byte
	BatteryFlag         byte
	BatteryLifePercent  byte
	SystemStatusFlag    byte
	BatteryLifeTime     uint32
	BatteryFullLifeTime uint32
}

// readPower reads the power state from GetSystemPowerStatus.
func readPower() (Power, error) {
	var status systemPowerStatus
	if r1, _, err := getSystemPowerStatus.Call(uintptr(unsafe.Pointer(&status))); r1 == 0 {
		return Power{}, err
	}
	power := Power{
		HasBattery: status.BatteryFlag != 128 && status.BatteryFlag != 255,
		OnAC:       status.ACLineStatus == 1,
		Percent:    int(status.BatteryLifePercent),
	}
	if status.BatteryLifePercent == 255 {
		power.Percent = 0
		power.HasBattery = false
	}
	return power, nil
}
