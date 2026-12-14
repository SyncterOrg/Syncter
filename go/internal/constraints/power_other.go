//go:build !darwin && !linux && !windows

package constraints

// readPower has no power API on this platform: a machine with no battery.
func readPower() (Power, error) {
	return Power{}, nil
}
