package engine

import (
	"os"
	"testing"
)

// TestMain gives the package an app data folder of its own, so no test reads
// the database or the account of the computer it runs on.
func TestMain(m *testing.M) {
	dir, err := os.MkdirTemp("", "syncter-engine-test")
	if err != nil {
		panic(err)
	}
	os.Setenv("SYNCTER_DATA_DIR", dir)
	code := m.Run()
	os.RemoveAll(dir)
	os.Exit(code)
}
