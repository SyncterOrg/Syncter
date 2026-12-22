//go:build !js

package main

import (
	"encoding/json"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
)

// A panic becomes an ordinary failure for the app. The log names the place and
// never the value, which can hold a secret.
func TestAPanicBecomesAReplyWithoutItsValue(t *testing.T) {
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	stderr := os.Stderr
	os.Stderr = w
	reply := func() (reply string) {
		defer func() { reply = panicReply(recover()) }()
		return explode("top-secret-value")
	}()
	os.Stderr = stderr
	w.Close()
	log, _ := io.ReadAll(r)

	var env struct {
		Success bool   `json:"success"`
		Error   string `json:"error"`
		Code    string `json:"code"`
	}
	if err := json.Unmarshal([]byte(reply), &env); err != nil || env.Success || env.Error == "" || env.Code != "INTERNAL_ERROR" {
		t.Fatalf("reply = %s (%v)", reply, err)
	}
	if !strings.Contains(string(log), ".explode (guard_test.go:") || strings.Contains(string(log)+reply, "top-secret-value") {
		t.Fatalf("log = %s", log)
	}
}

//go:noinline
func explode(secret string) string { panic("cannot read " + secret) }

func TestEveryExportIsGuarded(t *testing.T) {
	files, err := filepath.Glob("*.go")
	if err != nil {
		t.Fatal(err)
	}
	export := regexp.MustCompile(`(?m)^//export (\w+)\nfunc .*\n.*$`)
	found := 0
	for _, file := range files {
		src, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		for _, m := range export.FindAllStringSubmatch(string(src), -1) {
			if m[1] == "FreeCString" {
				continue
			}
			found++
			if !strings.Contains(m[0], "(out *C.char) {\n\tdefer guard(&out)") {
				t.Errorf("%s: %s can close the app: return (out *C.char) and start with defer guard(&out)", file, m[1])
			}
		}
	}
	if found < 200 {
		t.Fatalf("only %d exports found", found)
	}
}
