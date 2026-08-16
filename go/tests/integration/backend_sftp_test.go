package integration

import (
	"os"
	"os/exec"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/tests/integration/helpers"
)

func extractSFTPKey(t *testing.T, keyPath string) string {
	t.Helper()

	tmpDir := helpers.TempDir(t)
	localKey := filepath.Join(tmpDir, "test_sftp_key")

	cmd := exec.Command("docker", "compose",
		"-f", "../../tests/integration/docker-compose.yml",
		"exec", "-T", "sftp",
		"cat", keyPath,
	)

	output, err := cmd.Output()
	if err != nil {
		t.Fatalf("failed to extract SFTP key %q from container: %v (stderr: %s)",
			keyPath, err, string(output))
	}

	if err := os.WriteFile(localKey, output, 0600); err != nil {
		t.Fatalf("failed to write temporary SFTP key: %v", err)
	}

	return localKey
}

func TestSFTPSuite_PasswordAuth(t *testing.T) {
	helpers.EnsureService(t, "sftp")
	basePath := helpers.RandomName("syncter-sftp-pw")

	suite := &BackendTestSuite{
		Name:       "sftp-password",
		RemoteName: "test-sftp-password",
		BasePath:   basePath,
		ConfigureFn: func(t *testing.T) {
			helpers.ConfigureAndCleanup(t, "test-sftp-password",
				helpers.SFTPPasswordConfig(basePath))
		},
	}

	suite.Run(t)
}

func TestSFTPSuite_KeyAuth(t *testing.T) {
	helpers.EnsureService(t, "sftp")
	basePath := helpers.RandomName("syncter-sftp-key")

	keyFile := extractSFTPKey(t, "/home/backup-user/.ssh/id_rsa")

	suite := &BackendTestSuite{
		Name:       "sftp-key-auth",
		RemoteName: "test-sftp-key",
		BasePath:   basePath,
		ConfigureFn: func(t *testing.T) {
			helpers.ConfigureAndCleanup(t, "test-sftp-key",
				helpers.SFTPKeyConfig(basePath, keyFile))
		},
	}

	suite.Run(t)
}

func TestSFTPSuite_KeyAuthWithPassphrase(t *testing.T) {
	helpers.EnsureService(t, "sftp")
	basePath := helpers.RandomName("syncter-sftp-passphrase")

	keyFile := extractSFTPKey(t, "/home/backup-user/.ssh/id_rsa_passphrase")

	suite := &BackendTestSuite{
		Name:       "sftp-key-passphrase",
		RemoteName: "test-sftp-passphrase",
		BasePath:   basePath,
		ConfigureFn: func(t *testing.T) {
			helpers.ConfigureAndCleanup(t, "test-sftp-passphrase",
				helpers.SFTPKeyPassphraseConfig(basePath, keyFile))
		},
	}

	suite.Run(t)
}

func TestSFTPWrongCredentials(t *testing.T) {
	helpers.EnsureService(t, "sftp")
	helpers.InitTestRcloneConfig()

	t.Run("WrongPassword", func(t *testing.T) {
		helpers.ConfigureAndCleanup(t, "test-sftp-wrong-pw", map[string]string{
			"type":              "sftp",
			"host":              "localhost",
			"user":              "backup-user",
			"port":              "12222",
			"pass":              "WRONG_PASSWORD",
			"shell_type":        "none",
			"disable_hashcheck": "true",
		})

		_, err := newRcloneBackend("test-sftp-wrong-pw", "any")
		if err == nil {
			t.Fatal("expected auth error with wrong password")
		}
		t.Logf("expected auth error: %v", err)
	})

	t.Run("WrongHostname", func(t *testing.T) {
		helpers.ConfigureAndCleanup(t, "test-sftp-wrong-host", map[string]string{
			"type":       "sftp",
			"host":       "sftp.does.not.exist.invalid",
			"user":       "nobody",
			"port":       "12222",
			"pass":       "test",
			"shell_type": "none",
		})

		_, err := newRcloneBackend("test-sftp-wrong-host", "any")
		if err == nil {
			t.Fatal("expected connection error with wrong hostname")
		}
		t.Logf("expected connection error: %v", err)
	})

	t.Run("ClosedPort", func(t *testing.T) {
		helpers.ConfigureAndCleanup(t, "test-sftp-closed-port", map[string]string{
			"type":       "sftp",
			"host":       "localhost",
			"user":       "backup-user",
			"port":       "9999",
			"pass":       "backup123",
			"shell_type": "none",
		})

		_, err := newRcloneBackend("test-sftp-closed-port", "any")
		if err == nil {
			t.Fatal("expected connection refused error")
		}
		t.Logf("expected connection error: %v", err)
	})
}
