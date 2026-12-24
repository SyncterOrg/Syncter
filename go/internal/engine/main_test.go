package engine

import (
	"os"
	"testing"
)

// TestMain gives the package an app data folder of its own, so no test reads
// the database or the account of the computer it runs on. The server is one
// that does not answer: no test may reach the hosted one.
func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "syncter-engine-test")
	if err != nil {
		panic(err)
	}
	os.Setenv("SYNCTER_DATA_DIR", dir)
	os.Setenv("SYNCTER_SERVER_URL", "http://127.0.0.1:1")
	code := m.Run()
	os.RemoveAll(dir)
	os.Exit(code)
}
