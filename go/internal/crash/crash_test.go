package crash

import (
	"errors"
	"io"
	"os"
	"strings"
	"testing"
)

// The log names the place of a panic and never its value, which can hold a
// secret.
func TestAPanicBecomesAFailureWithoutItsValue(t *testing.T) {
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	stderr := os.Stderr
	os.Stderr = w
	failure := func() (err error) {
		defer Catch("test work", &err)
		explode("top-secret-value")
		return nil
	}()
	func() {
		defer Guard("test loop")
		explode("top-secret-value")
	}()
	os.Stderr = stderr
	w.Close()
	out, _ := io.ReadAll(r)
	log := string(out)

	if !errors.Is(failure, Err) || !strings.Contains(failure.Error(), Code) {
		t.Fatalf("failure = %v", failure)
	}
	if strings.Count(log, ".explode (crash_test.go:") != 2 || !strings.Contains(log, "[test work]") || !strings.Contains(log, "[test loop]") {
		t.Fatalf("log = %s", log)
	}
	if strings.Contains(log+failure.Error(), "top-secret-value") {
		t.Fatalf("the value is in the log: %s", log)
	}
}

//go:noinline
func explode(secret string) { panic("cannot read " + secret) }
