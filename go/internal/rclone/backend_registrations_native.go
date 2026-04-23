//go:build !js

package rclone

import (
	// Must import all backends to register them for native builds.
	_ "github.com/rclone/rclone/backend/all"
)
