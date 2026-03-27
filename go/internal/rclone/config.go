package rclone

import (
	"sync"
)

var (
	configMu               sync.RWMutex
	browseCacheMemoryCapMB = 512
)

// SetBrowseCacheMemoryCap updates the global browse cache memory budget.
func SetBrowseCacheMemoryCap(capMB int) {
	configMu.Lock()
	defer configMu.Unlock()
	browseCacheMemoryCapMB = capMB
}

// BrowseCacheMemoryCap returns the browse cache memory budget in MB.
func BrowseCacheMemoryCap() int {
	configMu.RLock()
	defer configMu.RUnlock()
	return browseCacheMemoryCapMB
}
