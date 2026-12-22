//go:build darwin

package drive

import (
	"context"
	"strings"
	"testing"
)

func TestMountScriptQuotesAddress(t *testing.T) {
	if got := mountScript(`http://syncter:abc@127.0.0.1:9/`); !strings.Contains(got, `mount volume "http://syncter:abc@127.0.0.1:9/"`+"\n") {
		t.Fatalf("script = %s", got)
	}
	if got := mountScript(`http://x"y`); !strings.Contains(got, `mount volume "http://x\"y"`) {
		t.Fatalf("quote not escaped: %s", got)
	}
}

// TestOsascriptKeepsSecretOutOfArgv checks that the script reaches osascript
// on stdin, so no process argument carries the secret.
func TestOsascriptKeepsSecretOutOfArgv(t *testing.T) {
	const secret = "abcdef0123456789"
	cmd := osascriptCommand(context.Background(), mountScript(davURL("http", secret, 49231, "Syncter")))
	if len(cmd.Args) != 2 || cmd.Args[1] != "-" {
		t.Fatalf("args = %v, want osascript -", cmd.Args)
	}
	for _, a := range cmd.Args {
		if strings.Contains(a, secret) {
			t.Fatalf("secret in argv: %v", cmd.Args)
		}
	}
	stdin, ok := cmd.Stdin.(interface{ Len() int })
	if !ok || stdin.Len() == 0 {
		t.Fatalf("script not on stdin")
	}
}
