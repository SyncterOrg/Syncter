//go:build darwin

package drive

import (
	"encoding/hex"
	"errors"
	"os/exec"
	"strings"
	"testing"
)

// fakeSecurity answers like security(1): it keeps one item and reports a
// missing item with exit status 44.
type fakeSecurity struct {
	args  [][]string
	value string
	found bool
}

func (f *fakeSecurity) run(stdin string, args ...string) (string, error) {
	f.args = append(f.args, append([]string{stdin}, args...))
	switch args[0] {
	case "find-generic-password":
		if !f.found {
			return "", notFound()
		}
		return f.value + "\n", nil
	case "-i":
		fields := strings.Fields(stdin)
		for i, field := range fields {
			if field == "-X" {
				raw, err := hex.DecodeString(fields[i+1])
				if err != nil {
					return "", err
				}
				f.value, f.found = string(raw), true
			}
		}
		return "", nil
	case "delete-generic-password":
		if !f.found {
			return "", notFound()
		}
		f.found = false
		return "", nil
	}
	return "", errors.New("unexpected call")
}

// notFound is an exit error with status 44, as security(1) returns for a
// missing item.
func notFound() error {
	return exec.Command("/bin/sh", "-c", "exit 44").Run()
}

func TestKeychainSecretRoundTrip(t *testing.T) {
	fake := &fakeSecurity{}
	s := keychainSecrets{run: fake.run}
	if _, ok, err := s.Load(); err != nil || ok {
		t.Fatalf("empty keychain: %v %v", ok, err)
	}
	if err := s.Save("abcdef0123"); err != nil {
		t.Fatal(err)
	}
	got, ok, err := s.Load()
	if err != nil || !ok || got != "abcdef0123" {
		t.Fatalf("load = %q %v %v", got, ok, err)
	}
	if err := s.Delete(); err != nil {
		t.Fatal(err)
	}
	if _, ok, _ := s.Load(); ok {
		t.Fatal("secret still there after delete")
	}
	if err := s.Delete(); err != nil {
		t.Fatalf("deleting a missing item should not fail: %v", err)
	}
}

func TestKeychainSecretNeverInArgv(t *testing.T) {
	fake := &fakeSecurity{}
	s := keychainSecrets{run: fake.run}
	if err := s.Save("abcdef0123"); err != nil {
		t.Fatal(err)
	}
	for _, call := range fake.args {
		for _, a := range call[1:] {
			if strings.Contains(a, "abcdef0123") || strings.Contains(a, hex.EncodeToString([]byte("abcdef0123"))) {
				t.Fatalf("secret in argv: %v", call)
			}
		}
	}
}
