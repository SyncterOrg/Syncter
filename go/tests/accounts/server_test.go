package accounts

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"fmt"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"sync"
	"testing"
	"time"
)

// syncBuffer collects the server's output. The server writes its one-time
// codes to it in the test log mail mode, and the test reads them back.
type syncBuffer struct {
	mu  sync.Mutex
	buf strings.Builder
}

func (b *syncBuffer) Write(p []byte) (int, error) {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.Write(p)
}

func (b *syncBuffer) String() string {
	b.mu.Lock()
	defer b.mu.Unlock()
	return b.buf.String()
}

// otpLine matches the server's log mail mode line. The code is a sign-up,
// reset or Start over code, never a key.
var otpLine = regexp.MustCompile(`\[account-otp\] to=(\S+) purpose=(\S+) code=(\d+)`)

// buildServer compiles cmd/server into a temporary folder. A build failure
// skips the test, since it is outside this package.
func buildServer(t *testing.T) string {
	t.Helper()
	goBin, err := exec.LookPath("go")
	if err != nil {
		t.Skipf("the go tool is not on PATH: %v", err)
	}
	bin := filepath.Join(t.TempDir(), "syncter-server")
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Minute)
	defer cancel()
	cmd := exec.CommandContext(ctx, goBin, "build", "-o", bin, "../../cmd/server")
	out, err := cmd.CombinedOutput()
	if err != nil {
		first := strings.SplitN(strings.TrimSpace(string(out)), "\n", 2)[0]
		t.Skipf("cmd/server does not build here, so the real-server test is skipped: %v: %s", err, first)
	}
	return bin
}

// freePort returns a localhost port that is free right now.
func freePort(t *testing.T) int {
	t.Helper()
	l, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen for a free port: %v", err)
	}
	defer l.Close()
	return l.Addr().(*net.TCPAddr).Port
}

// startServer runs the built server on a free port with a temporary SQLite
// database and the test mail mode. Its environment is set here, not inherited,
// so a developer's DATABASE_URL or SMTP settings cannot reach the test.
func startServer(t *testing.T, bin string) (root string, logs *syncBuffer) {
	t.Helper()
	return startServerWithEnv(t, bin)
}

// startServerWithEnv starts the server with extra environment entries (KEY=value).
func startServerWithEnv(t *testing.T, bin string, extra ...string) (root string, logs *syncBuffer) {
	t.Helper()
	port := freePort(t)
	secret := make([]byte, 32)
	if _, err := rand.Read(secret); err != nil {
		t.Fatalf("random secret: %v", err)
	}
	logs = &syncBuffer{}
	cmd := exec.Command(bin)
	cmd.Env = []string{
		"PATH=" + os.Getenv("PATH"),
		fmt.Sprintf("PORT=%d", port),
		"DB_PATH=" + filepath.Join(t.TempDir(), "sync.db"),
		"JWT_SECRET=" + hex.EncodeToString(secret),
		"APP_ENV=test",
		// Raises the per-IP key write limit so the tests do not pause.
		"SYNC_SERVER_KEY_WRITE_LIMIT=1000",
	}
	cmd.Env = append(cmd.Env, extra...)
	cmd.Stdout = logs
	cmd.Stderr = logs
	if err := cmd.Start(); err != nil {
		t.Fatalf("start server: %v", err)
	}
	t.Cleanup(func() {
		_ = cmd.Process.Kill()
		_ = cmd.Wait()
	})

	root = fmt.Sprintf("http://127.0.0.1:%d", port)
	deadline := time.Now().Add(30 * time.Second)
	client := &http.Client{Timeout: time.Second}
	for {
		resp, err := client.Get(root + "/api/v1/health")
		if err == nil {
			resp.Body.Close()
			if resp.StatusCode == http.StatusOK {
				return root, logs
			}
		}
		if time.Now().After(deadline) {
			t.Fatalf("server did not become healthy; output:\n%s", logs.String())
		}
		time.Sleep(100 * time.Millisecond)
	}
}

// waitCode returns the newest code the server mailed to email for purpose.
func waitCode(t *testing.T, logs *syncBuffer, email, purpose string) string {
	t.Helper()
	return waitCodeAfter(t, logs, email, purpose, "")
}

// waitCodeAfter is waitCode for a second code: it waits until the newest code is not
// previous, because the server logs a code a moment after it answers the request.
func waitCodeAfter(t *testing.T, logs *syncBuffer, email, purpose, previous string) string {
	t.Helper()
	deadline := time.Now().Add(10 * time.Second)
	for {
		var code string
		for _, m := range otpLine.FindAllStringSubmatch(logs.String(), -1) {
			if m[1] == email && m[2] == purpose {
				code = m[3]
			}
		}
		if code != "" && code != previous {
			return code
		}
		if time.Now().After(deadline) {
			t.Fatalf("no %s code was mailed to the test address", purpose)
		}
		time.Sleep(50 * time.Millisecond)
	}
}
