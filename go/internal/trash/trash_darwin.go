//go:build darwin && cgo

package trash

/*
#cgo CFLAGS: -x objective-c
#cgo LDFLAGS: -framework Foundation
#import <Foundation/Foundation.h>
#include <stdlib.h>

// trashPath asks NSFileManager to move the item to the user's Trash. It returns
// 0 on success and -1 on failure.
static int trashPath(const char *path) {
	@autoreleasepool {
		NSURL *url = [NSURL fileURLWithPath:[NSString stringWithUTF8String:path]];
		NSError *err = nil;
		BOOL ok = [[NSFileManager defaultManager] trashItemAtURL:url resultingItemURL:nil error:&err];
		return ok ? 0 : -1;
	}
}
*/
import "C"

import (
	"errors"
	"unsafe"
)

// moveToTrash calls trashItemAtURL. It runs in-process, so no Finder automation
// permission is needed.
func moveToTrash(path string) error {
	c := C.CString(path)
	defer C.free(unsafe.Pointer(c))
	if C.trashPath(c) != 0 {
		return errors.New("trashItemAtURL failed")
	}
	return nil
}
