//go:build js && wasm

package main

import (
	"context"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
)

// A backup in this tab relies on its lock, so nothing here may remove it.
func TestRemoveAllLocksIsRefusedDuringABackup(t *testing.T) {
	busy := func(request string) bool { return strings.Contains(unlockFromJSON(request), `"BUSY"`) }
	_, release := opcancel.Start(context.Background(), opcancel.Backup)
	if !busy(`{"remove_all":true,"confirm":true}`) {
		t.Error("the locks of a running backup were up for removal")
	}
	if busy(`{}`) {
		t.Error("locks that were left behind can always be removed")
	}
	release()
	if busy(`{"remove_all":true,"confirm":true}`) {
		t.Error("still refused after the backup ended")
	}
}
