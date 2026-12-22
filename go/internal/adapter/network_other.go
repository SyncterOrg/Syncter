//go:build !windows

package adapter

func isNetworkPathError(error) bool { return false }
