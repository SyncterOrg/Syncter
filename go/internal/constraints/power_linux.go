//go:build linux

package constraints

// readPower reads the power state from the kernel's power_supply class.
func readPower() (Power, error) {
	return readSysfs("/sys/class/power_supply")
}
