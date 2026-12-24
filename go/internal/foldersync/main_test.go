package foldersync

import (
	"os"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
)

// TestMain pins the power state to a machine without a battery, so the
// tests do not depend on the host's charge. Tests of the gate set their own.
// The server is one that does not answer: no test may reach the hosted one.
func TestMain(m *testing.M) {
	os.Setenv("SYNCTER_SERVER_URL", "http://127.0.0.1:1")
	constraints.ReadPower = func() (constraints.Power, error) { return constraints.Power{}, nil }
	os.Exit(m.Run())
}
