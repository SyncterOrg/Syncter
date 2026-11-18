//go:build !js

package main

/*
#include <stdlib.h>
*/
import "C"

import "unsafe"

// FreeCString releases a string returned by an exported function. Every
// exported function returns a C.CString allocated with C malloc; the caller
// owns it and must release it exactly once with FreeCString (not with the
// caller's own allocator, which may differ, e.g. on Windows).
//
//export FreeCString
func FreeCString(p *C.char) {
	if p != nil {
		C.free(unsafe.Pointer(p))
	}
}
