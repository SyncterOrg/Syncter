//go:build js

package resticops

import "errors"

func errnoPermission() error { return errors.New("permission denied") }
func errnoDiskFull() error   { return errors.New("no space left on device") }
