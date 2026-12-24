package main

import (
	"os"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
)

// TestMain keeps device keys in memory, so no test in this package writes to
// the credential store of the computer it runs on. The server is one that does
// not answer: no test may reach the hosted one.
func TestMain(m *testing.M) {
	os.Setenv("SYNCTER_SERVER_URL", "http://127.0.0.1:1")
	devicekey.Use(devicekey.NewMemoryCredentials(), false)
	os.Exit(m.Run())
}
