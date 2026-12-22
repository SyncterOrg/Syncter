package drive

import (
	"encoding/base64"
	"testing"
	"unicode/utf16"
)

func TestEncodePowerShellIsUTF16LEBase64(t *testing.T) {
	script := "Restart-Service -Name WebClient -Force"
	raw, err := base64.StdEncoding.DecodeString(encodePowerShell(script))
	if err != nil {
		t.Fatal(err)
	}
	units := make([]uint16, len(raw)/2)
	for i := range units {
		units[i] = uint16(raw[2*i]) | uint16(raw[2*i+1])<<8
	}
	if got := string(utf16.Decode(units)); got != script {
		t.Fatalf("decoded %q, want %q", got, script)
	}
}

func TestLimitResultFromExitStatus(t *testing.T) {
	cases := map[int]string{0: LimitDone, 1223: LimitCancelled, 1: LimitFailed, 5: LimitFailed}
	for exit, want := range cases {
		if got := limitResult(exit); got != want {
			t.Errorf("limitResult(%d) = %q, want %q", exit, got, want)
		}
	}
}

func TestLimitConstantsMatchTheContract(t *testing.T) {
	if DefaultLimitBytes != 52428800 || FixedLimitBytes != 4294967295 {
		t.Fatalf("limits changed: %d %d", DefaultLimitBytes, FixedLimitBytes)
	}
}
