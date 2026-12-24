//go:build windows

package clipboard

import (
	"os/exec"
	"strings"
	"testing"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

func clipboardText(t *testing.T) string {
	t.Helper()
	out, err := exec.Command("powershell", "-NoProfile", "-Command", "Get-Clipboard -Raw").Output()
	if err != nil {
		t.Fatal(err)
	}
	return strings.TrimSpace(string(out))
}

func setClipboardText(t *testing.T, text string) {
	t.Helper()
	if err := exec.Command("powershell", "-NoProfile", "-Command", "Set-Clipboard -Value '"+text+"'").Run(); err != nil {
		t.Fatal(err)
	}
}

func TestCopySecretIsClearedLater(t *testing.T) {
	// The clipboard belongs to the person who runs the test.
	before := clipboardText(t)
	t.Cleanup(func() {
		if before != "" && !strings.Contains(before, "'") {
			setClipboardText(t, before)
		}
	})

	const keep = 10 * time.Second // starting PowerShell takes a while
	if err := CopySecret("K7QF-äöü-42", keep); err != nil {
		t.Fatal(err)
	}
	available := user32.NewProc("IsClipboardFormatAvailable")
	for _, name := range keepOut {
		ptr, err := windows.UTF16PtrFromString(name)
		if err != nil {
			t.Fatal(err)
		}
		format, _, _ := procRegisterFormat.Call(uintptr(unsafe.Pointer(ptr)))
		if ok, _, _ := available.Call(format); ok == 0 {
			t.Errorf("the clipboard does not say %s", name)
		}
	}
	if ok, _, _ := available.Call(formatUnicodeText); ok == 0 {
		t.Fatal("no text on the clipboard")
	}
	time.Sleep(keep + time.Second)
	if ok, _, _ := available.Call(formatUnicodeText); ok != 0 {
		t.Fatal("the secret is still on the clipboard")
	}

	// Text that was copied after the secret stays.
	if err := CopySecret("second", keep); err != nil {
		t.Fatal(err)
	}
	setClipboardText(t, "mine")
	time.Sleep(keep + time.Second)
	if got := clipboardText(t); got != "mine" {
		t.Fatalf("clipboard = %q, want what was copied last", got)
	}
}
