//go:build windows

package trash

import (
	"errors"
	"fmt"
	"runtime"
	"sync"
	"sync/atomic"
	"syscall"
	"unsafe"

	"golang.org/x/sys/windows"
)

// SHFileOperationW deletes an item for good, without a prompt, when the Recycle
// Bin cannot take it. IFileOperation with FOFX_RECYCLEONDELETE asks the shell
// first, and a progress sink stops the operation when the item would not be
// recycled, so nothing is deleted for good without a refusal.

var (
	ole32                  = windows.NewLazySystemDLL("ole32.dll")
	procCoInitializeEx     = ole32.NewProc("CoInitializeEx")
	procCoUninitialize     = ole32.NewProc("CoUninitialize")
	procCoCreateInstance   = ole32.NewProc("CoCreateInstance")
	shell32                = windows.NewLazySystemDLL("shell32.dll")
	procSHCreateItemFromPN = shell32.NewProc("SHCreateItemFromParsingName")
)

var (
	clsidFileOperation = windows.GUID{Data1: 0x3ad05575, Data2: 0x8857, Data3: 0x4850, Data4: [8]byte{0x92, 0x77, 0x11, 0xb8, 0x5b, 0xdb, 0x8e, 0x09}}
	iidFileOperation   = windows.GUID{Data1: 0x947aab5f, Data2: 0x0a5c, Data3: 0x4c13, Data4: [8]byte{0xb4, 0xd6, 0x4b, 0xf7, 0x83, 0x6f, 0xc9, 0xf8}}
	iidShellItem       = windows.GUID{Data1: 0x43826d1e, Data2: 0xe718, Data3: 0x42ee, Data4: [8]byte{0xbc, 0x55, 0xa1, 0xe2, 0x61, 0xc3, 0x7b, 0xfe}}
	iidUnknown         = windows.GUID{Data4: [8]byte{0xc0, 0, 0, 0, 0, 0, 0, 0x46}}
	iidProgressSink    = windows.GUID{Data1: 0x04b0f1a7, Data2: 0x9490, Data3: 0x44bc, Data4: [8]byte{0x96, 0xe1, 0x42, 0x96, 0xa3, 0x12, 0x52, 0xe2}}
)

// Places of the methods in IFileOperation's vtable, from shobjidl_core.h.
const (
	foSetOperationFlags       = 5
	foDeleteItem              = 18
	foPerformOperations       = 21
	foGetAnyOperationsAborted = 22
)

// Values from shlobj_core.h and shobjidl_core.h.
const (
	fofNoConfirmation   = 0x0010
	fofSilent           = 0x0004
	fofNoErrorUI        = 0x0400
	fofxRecycleOnDelete = 0x00080000
	// tsfDeleteRecycleIfPossible is set in PreDeleteItem when the shell will
	// send the item to the Recycle Bin; without it the delete is permanent.
	tsfDeleteRecycleIfPossible = 0x00000080

	coinitApartmentThreaded = 0x2
	clsctxAll               = 0x17
	rpcEChangedMode         = 0x80010106
	sFalse                  = 1
	eAbort                  = 0x80004004
	eNoInterface            = 0x80004002
)

// deleteSink is an IOperationsProgressSink. Its vtable is shared; the sink
// records a refusal in refused, which the delete reads afterwards. Deletes are
// serialized by deleteMu, so one flag is enough.
type deleteSink struct {
	vtbl *[19]uintptr
}

var (
	sinkVtbl     [19]uintptr
	sinkOnce     sync.Once
	deleteMu     sync.Mutex
	refusedFlag  atomic.Bool
	sinkInstance deleteSink
)

func initSink() {
	ok := func(this, a, b, c, d, e uintptr) uintptr { return 0 }
	// IUnknown: the sink lives as long as the process, so every reference is a
	// no-op.
	sinkVtbl[0] = syscall.NewCallback(func(this uintptr, riid *windows.GUID, ppv *uintptr) uintptr {
		if *riid == iidUnknown || *riid == iidProgressSink {
			*ppv = this
			return 0
		}
		*ppv = 0
		return eNoInterface
	})
	sinkVtbl[1] = syscall.NewCallback(func(this uintptr) uintptr { return 1 })
	sinkVtbl[2] = syscall.NewCallback(func(this uintptr) uintptr { return 1 })
	for i := 3; i < len(sinkVtbl); i++ {
		sinkVtbl[i] = syscall.NewCallback(ok)
	}
	// PreDeleteItem: after the three IUnknown entries and the progress sink
	// methods StartOperations to PostCopyItem (eight of them).
	sinkVtbl[3+8] = syscall.NewCallback(func(this, flags, item uintptr) uintptr {
		if flags&tsfDeleteRecycleIfPossible == 0 {
			refusedFlag.Store(true)
			return eAbort
		}
		return 0
	})
	sinkInstance.vtbl = &sinkVtbl
}

// moveToTrash sends the item to the Recycle Bin without a prompt. An item the
// Bin cannot take returns ErrUnsupported and is not deleted.
func moveToTrash(path string) error {
	sinkOnce.Do(initSink)
	deleteMu.Lock()
	defer deleteMu.Unlock()
	runtime.LockOSThread()
	defer runtime.UnlockOSThread()

	hr, _, _ := procCoInitializeEx.Call(0, coinitApartmentThreaded)
	switch uint32(hr) {
	case 0, sFalse:
		defer procCoUninitialize.Call()
	case rpcEChangedMode:
		// The thread already has another apartment model; use it as it is.
	default:
		return fmt.Errorf("CoInitializeEx failed: 0x%08x", uint32(hr))
	}

	var fo unsafe.Pointer
	hr, _, _ = procCoCreateInstance.Call(uintptr(unsafe.Pointer(&clsidFileOperation)), 0, clsctxAll,
		uintptr(unsafe.Pointer(&iidFileOperation)), uintptr(unsafe.Pointer(&fo)))
	if int32(hr) < 0 {
		return fmt.Errorf("creating IFileOperation failed: 0x%08x", uint32(hr))
	}
	defer comRelease(fo)

	var item unsafe.Pointer
	p, err := windows.UTF16PtrFromString(path)
	if err != nil {
		return err
	}
	hr, _, _ = procSHCreateItemFromPN.Call(uintptr(unsafe.Pointer(p)), 0,
		uintptr(unsafe.Pointer(&iidShellItem)), uintptr(unsafe.Pointer(&item)))
	if int32(hr) < 0 {
		return fmt.Errorf("creating the shell item failed: 0x%08x", uint32(hr))
	}
	defer comRelease(item)

	flags := uint32(fofNoConfirmation | fofSilent | fofNoErrorUI | fofxRecycleOnDelete)
	hr = comCall(fo, foSetOperationFlags, uintptr(flags))
	if int32(hr) < 0 {
		return fmt.Errorf("IFileOperation::SetOperationFlags failed: 0x%08x", uint32(hr))
	}
	refusedFlag.Store(false)
	sink := &sinkInstance
	hr = comCall(fo, foDeleteItem, uintptr(item), uintptr(unsafe.Pointer(sink)))
	if int32(hr) < 0 {
		return fmt.Errorf("IFileOperation::DeleteItem failed: 0x%08x", uint32(hr))
	}
	hr = comCall(fo, foPerformOperations)
	runtime.KeepAlive(sink)
	if refusedFlag.Load() {
		return ErrUnsupported
	}
	if int32(hr) < 0 {
		return fmt.Errorf("IFileOperation::PerformOperations failed: 0x%08x", uint32(hr))
	}
	var aborted int32
	hr = comCall(fo, foGetAnyOperationsAborted, uintptr(unsafe.Pointer(&aborted)))
	if int32(hr) < 0 || aborted != 0 {
		return errors.New("moving to the Recycle Bin was aborted")
	}
	return nil
}

// comCall calls method idx of the COM object obj and returns its HRESULT.
//
//go:uintptrescapes
func comCall(obj unsafe.Pointer, idx uintptr, args ...uintptr) uintptr {
	fn := vtableEntry(obj, idx)
	all := append([]uintptr{uintptr(obj)}, args...)
	r, _, _ := syscall.SyscallN(fn, all...)
	return r
}

// comRelease drops one reference to a COM object.
func comRelease(obj unsafe.Pointer) {
	if obj != nil {
		comCall(obj, 2)
	}
}

// vtableEntry reads entry idx of the vtable of the COM object obj.
func vtableEntry(obj unsafe.Pointer, idx uintptr) uintptr {
	vt := *(*unsafe.Pointer)(obj)
	return *(*uintptr)(unsafe.Add(vt, idx*unsafe.Sizeof(uintptr(0))))
}
