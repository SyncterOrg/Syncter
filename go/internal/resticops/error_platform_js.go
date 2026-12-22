//go:build js

package resticops

func platformPermissionError(err error) bool { return false }
func platformDiskFullError(err error) bool   { return false }
func platformSourceReason(err error) string  { return "" }
