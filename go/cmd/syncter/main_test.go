package main

import (
	"os"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
)

// TestMain keeps device keys in memory, so no test in this package writes to
// the credential store of the computer it runs on.
func TestMain(m *testing.M) {
	devicekey.Use(devicekey.NewMemoryCredentials(), false)
	os.Exit(m.Run())
}
