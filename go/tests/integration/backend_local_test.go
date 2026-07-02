package integration

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

func TestLocalBackend(t *testing.T) {
	helpers.EnsureServices(t) // only for docker service check, not actually needed
	baseDir := helpers.TempDir(t)

	suite := &BackendTestSuite{
		Name:       "local",
		RemoteName: "",
		BasePath:   baseDir,
		ConfigureFn: func(t *testing.T) {
			// Local backend doesn't need explicit config — RcloneFS handles
			// empty remoteName as ":local:path" inline config.
		},
	}

	suite.Run(t)
}
