package integration

import (
	"os"
	"testing"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

func TestB2Backend_RequiresCredentials(t *testing.T) {
	helpers.SkipUnlessEnvSet(t,
		"SYNCTER_TEST_B2_ACCOUNT",
		"SYNCTER_TEST_B2_KEY",
		"SYNCTER_TEST_B2_BUCKET",
	)

	helpers.InitTestRcloneConfig()
	remoteName := "test-b2-real"
	bucketName := helpers.GetEnvOrSkip(t, "SYNCTER_TEST_B2_BUCKET")
	prefix := helpers.RandomName("syncter-b2-test")

	helpers.ConfigureAndCleanup(t, remoteName, map[string]string{
		"type":    "b2",
		"account": helpers.GetEnvOrSkip(t, "SYNCTER_TEST_B2_ACCOUNT"),
		"key":     helpers.GetEnvOrSkip(t, "SYNCTER_TEST_B2_KEY"),
	})

	suite := &BackendTestSuite{
		Name:        "b2-real",
		RemoteName:  remoteName,
		BasePath:    bucketName + "/" + prefix,
		ConfigureFn: func(t *testing.T) {},
	}

	suite.Run(t)
}

func TestGoogleDriveBackend_RequiresCredentials(t *testing.T) {
	helpers.SkipUnlessEnvSet(t,
		"SYNCTER_TEST_DRIVE_TOKEN",
	)

	helpers.InitTestRcloneConfig()
	remoteName := "test-drive-real"
	rootDir := helpers.GetEnvOrSkip(t, "SYNCTER_TEST_DRIVE_ROOT_DIR")
	if rootDir == "" {
		rootDir = helpers.RandomName("syncter-drive-")
	}

	helpers.ConfigureAndCleanup(t, remoteName, map[string]string{
		"type":           "drive",
		"scope":          "drive",
		"token":          helpers.GetEnvOrSkip(t, "SYNCTER_TEST_DRIVE_TOKEN"),
		"root_folder_id": rootDir,
	})

	suite := &BackendTestSuite{
		Name:        "drive-real",
		RemoteName:  remoteName,
		BasePath:    "",
		ConfigureFn: func(t *testing.T) {},
	}

	suite.Run(t)
}

func TestOneDriveBackend_RequiresCredentials(t *testing.T) {
	helpers.SkipUnlessEnvSet(t,
		"SYNCTER_TEST_ONEDRIVE_TOKEN",
	)

	helpers.InitTestRcloneConfig()
	remoteName := "test-onedrive-real"
	driveID := helpers.GetEnvOrSkip(t, "SYNCTER_TEST_ONEDRIVE_DRIVE")

	config := map[string]string{
		"type":       "onedrive",
		"token":      helpers.GetEnvOrSkip(t, "SYNCTER_TEST_ONEDRIVE_TOKEN"),
		"drive_type": "personal",
	}
	if driveID != "" {
		config["drive_id"] = driveID
	}
	helpers.ConfigureAndCleanup(t, remoteName, config)

	suite := &BackendTestSuite{
		Name:        "onedrive-real",
		RemoteName:  remoteName,
		BasePath:    helpers.RandomName("syncter-onedrive-"),
		ConfigureFn: func(t *testing.T) {},
	}

	suite.Run(t)
}

func TestDropboxBackend_RequiresCredentials(t *testing.T) {
	helpers.SkipUnlessEnvSet(t,
		"SYNCTER_TEST_DROPBOX_TOKEN",
	)

	helpers.InitTestRcloneConfig()
	remoteName := "test-dropbox-real"
	config := map[string]string{
		"type":  "dropbox",
		"token": helpers.GetEnvOrSkip(t, "SYNCTER_TEST_DROPBOX_TOKEN"),
	}

	if appKey := os.Getenv("SYNCTER_TEST_DROPBOX_APP_KEY"); appKey != "" {
		config["client_id"] = appKey
	}
	if appSecret := os.Getenv("SYNCTER_TEST_DROPBOX_APP_SECRET"); appSecret != "" {
		config["client_secret"] = appSecret
	}

	helpers.ConfigureAndCleanup(t, remoteName, config)

	suite := &BackendTestSuite{
		Name:        "dropbox-real",
		RemoteName:  remoteName,
		BasePath:    helpers.RandomName("syncter-dropbox-"),
		ConfigureFn: func(t *testing.T) {},
	}

	suite.Run(t)
}
