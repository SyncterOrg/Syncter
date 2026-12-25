//go:build windows

// Package clipboard copies secrets on Windows. The other systems do this in
// the app itself.
package clipboard

import (
	"encoding/binary"
	"errors"
	"runtime"
	"time"
	"unsafe"

	"golang.org/x/sys/windows"
)

var (
	user32                = windows.NewLazySystemDLL("user32.dll")
	procOpenClipboard     = user32.NewProc("OpenClipboard")
	procCloseClipboard    = user32.NewProc("CloseClipboard")
	procEmptyClipboard    = user32.NewProc("EmptyClipboard")
	procSetClipboardData  = user32.NewProc("SetClipboardData")
	procRegisterFormat    = user32.NewProc("RegisterClipboardFormatW")
	procClipboardSequence = user32.NewProc("GetClipboardSequenceNumber")
	kernel32              = windows.NewLazySystemDLL("kernel32.dll")
	procGlobalAlloc       = kernel32.NewProc("GlobalAlloc")
	procGlobalFree        = kernel32.NewProc("GlobalFree")
	procGlobalLock        = kernel32.NewProc("GlobalLock")
	procGlobalUnlock      = kernel32.NewProc("GlobalUnlock")
	procMoveMemory        = kernel32.NewProc("RtlMoveMemory")
)

// keepOut are the formats that clipboard history, cloud clipboard and clipboard
// managers look for.
var keepOut = []string{"ExcludeClipboardContentFromMonitorProcessing", "CanIncludeInClipboardHistory", "CanUploadToCloudClipboard"}

var errBusy = errors.New("another program holds the clipboard")

const (
	formatUnicodeText = 13
	memoryMovable     = 0x0002
)

// CopySecret puts text on the clipboard, asks Windows to keep it out of the
// clipboard history and off other devices, and empties the clipboard after
// keep unless something else was copied in the meantime.
func CopySecret(text string, keep time.Duration) error {
	utf16, err := windows.UTF16FromString(text)
	if err != nil {
		return err
	}
	content := make([]byte, 0, 2*len(utf16))
	for _, unit := range utf16 {
		content = binary.LittleEndian.AppendUint16(content, unit)
	}
	err = withClipboard(func() error {
		if ok, _, err := procEmptyClipboard.Call(); ok == 0 {
			return err
		}
		// First the wishes, then the text. A value of 0 means "no".
		for _, name := range keepOut {
			ptr, err := windows.UTF16PtrFromString(name)
			if err != nil {
				return err
			}
			format, _, err := procRegisterFormat.Call(uintptr(unsafe.Pointer(ptr)))
			if format == 0 {
				return err
			}
			if err := set(format, make([]byte, 4)); err != nil {
				return err
			}
		}
		return set(formatUnicodeText, content)
	})
	if err != nil {
		return err
	}
	ours, _, _ := procClipboardSequence.Call()
	time.AfterFunc(keep, func() {
		_ = withClipboard(func() error {
			if now, _, _ := procClipboardSequence.Call(); now == ours {
				_, _, _ = procEmptyClipboard.Call()
			}
			return nil
		})
	})
	return nil
}

// withClipboard runs fn while this thread holds the clipboard. Another program
// can hold it for a moment.
func withClipboard(fn func() error) error {
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()
	for try := 0; ; try++ {
		if ok, _, _ := procOpenClipboard.Call(0); ok != 0 {
			break
		}
		if try == 20 {
			return errBusy
		}
		time.Sleep(25 * time.Millisecond)
	}
	defer procCloseClipboard.Call()
	return fn()
}

// set gives data to the clipboard, which owns the memory from then on.
func set(format uintptr, data []byte) error {
	handle, _, err := procGlobalAlloc.Call(memoryMovable, uintptr(len(data)))
	if handle == 0 {
		return err
	}
	place, _, err := procGlobalLock.Call(handle)
	if place == 0 {
		_, _, _ = procGlobalFree.Call(handle)
		return err
	}
	_, _, _ = procMoveMemory.Call(place, uintptr(unsafe.Pointer(&data[0])), uintptr(len(data)))
	_, _, _ = procGlobalUnlock.Call(handle)
	if ok, _, err := procSetClipboardData.Call(format, handle); ok == 0 {
		_, _, _ = procGlobalFree.Call(handle)
		return err
	}
	return nil
}
