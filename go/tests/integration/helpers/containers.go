// Package helpers provides test infrastructure for integration tests.
package helpers

import (
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

const composeFile = "../../tests/integration/docker-compose.yml"

type BackendService struct {
	Name    string
	EnvVar  string
	Host    string
	Port    int
	Timeout time.Duration
}

// RequiredServices lists all Docker services that must be healthy before tests run.
func RequiredServices() []BackendService {
	return []BackendService{
		{Name: "minio", Host: "localhost", Port: 9000, Timeout: 30 * time.Second},
		{Name: "sftp", Host: "localhost", Port: 2222, Timeout: 30 * time.Second},
		{Name: "webdav", Host: "localhost", Port: 8080, Timeout: 30 * time.Second},
		{Name: "smb", Host: "localhost", Port: 445, Timeout: 60 * time.Second},
		{Name: "restserver", Host: "localhost", Port: 8000, Timeout: 30 * time.Second},
	}
}

// WaitForPort polls a TCP port until it becomes reachable.
func WaitForPort(host string, port int, timeout time.Duration) error {
	deadline := time.Now().Add(timeout)
	for time.Now().Before(deadline) {
		conn, err := net.DialTimeout("tcp", fmt.Sprintf("%s:%d", host, port), 1*time.Second)
		if err == nil {
			conn.Close()
			return nil
		}
		time.Sleep(500 * time.Millisecond)
	}
	return fmt.Errorf("port %s:%d not reachable within %v", host, port, timeout)
}

// EnsureServices verifies all required Docker services are healthy. Skips the
// test if any service is unreachable. Call this from TestMain or at the start
// of each test.
func EnsureServices(t testing.TB) {
	t.Helper()
	for _, svc := range RequiredServices() {
		if err := WaitForPort(svc.Host, svc.Port, svc.Timeout); err != nil {
			t.Skipf("service %q not available: %v", svc.Name, err)
		}
	}
}

// ComposeCmd builds a docker-compose command with the compose file path.
func ComposeCmd(args ...string) *exec.Cmd {
	composeFile, _ := filepath.Abs(composeFile)
	composeArgs := []string{"compose", "-f", composeFile}
	composeArgs = append(composeArgs, args...)
	return exec.Command("docker", composeArgs...)
}

// StartServices runs docker compose up -d for the specified services.
func StartServices(services ...string) error {
	args := []string{"up", "-d", "--wait", "--remove-orphans"}
	args = append(args, services...)
	cmd := ComposeCmd(args...)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd.Run()
}

// StopServices runs docker compose down -v.
func StopServices() error {
	cmd := ComposeCmd("down", "-v", "--remove-orphans")
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd.Run()
}

// ResetBackend removes test data from a container by exec'ing a cleanup command.
func ResetBackend(service string, command []string) error {
	args := []string{"exec", "-T", service}
	args = append(args, command...)
	cmd := ComposeCmd(args...)
	cmd.Stdout = os.Stdout
	cmd.Stderr = os.Stderr
	return cmd.Run()
}

// RandomName generates a random hex name suitable for test prefixes.
func RandomName(prefix string) string {
	buf := make([]byte, 8)
	rand.Read(buf)
	return fmt.Sprintf("%s-%s", prefix, hex.EncodeToString(buf))
}

// TempDir creates a temporary directory for testing and returns its path.
// The directory is cleaned up automatically when the test finishes.
func TempDir(t testing.TB) string {
	t.Helper()
	dir, err := os.MkdirTemp("", "syncter-test-*")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { os.RemoveAll(dir) })
	return dir
}

// TempFile creates a temporary file with the given content and returns its path.
func TempFile(t testing.TB, content []byte) string {
	t.Helper()
	tmpFile, err := os.CreateTemp("", "syncter-test-file-*")
	if err != nil {
		t.Fatal(err)
	}
	path := tmpFile.Name()
	if _, err := tmpFile.Write(content); err != nil {
		tmpFile.Close()
		t.Fatal(err)
	}
	tmpFile.Close()
	t.Cleanup(func() { os.Remove(path) })
	return path
}

// TempRcloneConfig creates a temp rclone config and sets the RCLONE_CONFIG env var.
func TempRcloneConfig(t testing.TB) string {
	t.Helper()
	configDir := TempDir(t)
	configPath := filepath.Join(configDir, "rclone.conf")
	os.Setenv("RCLONE_CONFIG", configPath)
	return configPath
}

// SkipUnlessEnvSet skips the test if any of the specified environment variables
// are not set.
func SkipUnlessEnvSet(t testing.TB, envVars ...string) {
	t.Helper()
	var missing []string
	for _, v := range envVars {
		if os.Getenv(v) == "" {
			missing = append(missing, v)
		}
	}
	if len(missing) > 0 {
		t.Skipf("skipping: required env vars not set: %s", strings.Join(missing, ", "))
	}
}

// GetEnvOrSkip returns the environment variable value, or skips the test.
func GetEnvOrSkip(t testing.TB, key string) string {
	t.Helper()
	val := os.Getenv(key)
	if val == "" {
		t.Skipf("skipping: %s not set", key)
	}
	return val
}
