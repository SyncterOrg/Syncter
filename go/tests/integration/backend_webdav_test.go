package integration

import (
	"testing"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

func TestWebDAVBackend(t *testing.T) {
	helpers.EnsureService(t, "webdav")
	basePath := helpers.RandomName("syncter-webdav")

	suite := &BackendTestSuite{
		Name:       "webdav",
		RemoteName: "test-webdav",
		BasePath:   basePath,
		ConfigureFn: func(t *testing.T) {
			helpers.ConfigureAndCleanup(t, "test-webdav",
				helpers.WebDAVConfig(basePath))
		},
	}

	suite.Run(t)
}

func TestWebDAVNextcloudVendor(t *testing.T) {
	// The Nextcloud vendor mode requires a specific URL format
	// (/dav/files/USERNAME) that rclone serve webdav doesn't support.
	// This test is only meaningful against a real Nextcloud instance.
	t.Skip("requires real Nextcloud server with /dav/files/USERNAME endpoint")
}

func TestWebDAVNoAuth(t *testing.T) {
	helpers.EnsureService(t, "webdav")
	helpers.InitTestRcloneConfig()

	helpers.ConfigureAndCleanup(t, "test-webdav-noauth", map[string]string{
		"type":   "webdav",
		"url":    "http://localhost:18082/",
		"vendor": "other",
		"user":   "WRONG",
		"pass":   "WRONG",
	})

	_, err := newRcloneBackend("test-webdav-noauth", helpers.RandomName("syncter-"))
	if err == nil {
		t.Fatal("expected authentication error with wrong credentials")
	}
	t.Logf("expected auth error: %v", err)
}
