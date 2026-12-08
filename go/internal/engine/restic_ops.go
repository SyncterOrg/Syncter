//go:build !js

package engine

import "sync"

var resticOpsMu sync.Mutex
var resticOpsActive int

func beginResticOperation() {
	resticOpsMu.Lock()
	resticOpsActive++
	resticOpsMu.Unlock()
}

func endResticOperation() {
	resticOpsMu.Lock()
	if resticOpsActive > 0 {
		resticOpsActive--
	}
	resticOpsMu.Unlock()
}

func resticOperationActive() bool {
	resticOpsMu.Lock()
	defer resticOpsMu.Unlock()
	return resticOpsActive > 0
}
