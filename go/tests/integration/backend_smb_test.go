package integration

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

func TestSMBBackend(t *testing.T) {
	helpers.EnsureService(t, "smb")
	basePath := "backup/" + helpers.RandomName("syncter-smb")

	suite := &BackendTestSuite{
		Name:       "smb",
		RemoteName: "test-smb",
		BasePath:   basePath,
		ConfigureFn: func(t *testing.T) {
			helpers.ConfigureAndCleanup(t, "test-smb", helpers.SMBConfig())
		},
	}

	suite.Run(t)
}

func TestSMBWrongPassword(t *testing.T) {
	helpers.EnsureService(t, "smb")
	helpers.InitTestRcloneConfig()

	cfg := helpers.SMBConfig()
	cfg["pass"] = helpers.ObscureStr("WRONG_PASSWORD")

	helpers.ConfigureAndCleanup(t, "test-smb-wrong", cfg)
	_, err := newRcloneBackend("test-smb-wrong", "backup/anything")
	if err == nil {
		t.Fatal("expected auth error with wrong password")
	}
	t.Logf("expected auth error: %v", err)
}
