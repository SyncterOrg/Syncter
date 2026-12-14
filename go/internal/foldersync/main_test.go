package foldersync

import (
	"os"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
)

// TestMain pins the power state to a machine without a battery, so the
// tests do not depend on the host's charge. Tests of the gate set their own.
func TestMain(m *testing.M) {
	constraints.ReadPower = func() (constraints.Power, error) { return constraints.Power{}, nil }
	os.Exit(m.Run())
}
