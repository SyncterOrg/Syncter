//go:build darwin

package constraints

import (
	"context"
	"os/exec"
	"time"
)

// readPower reads the power state from pmset.
func readPower() (Power, error) {
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	out, err := exec.CommandContext(ctx, "pmset", "-g", "batt").Output()
	if err != nil {
		return Power{}, err
	}
	return parsePmset(string(out)), nil
}
