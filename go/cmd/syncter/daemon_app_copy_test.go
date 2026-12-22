package main

import "testing"

func TestDaemonAlreadyRunningCopy(t *testing.T) {
	if alreadyRunningMenuBar != "Syncter is already running. Open it from the menu bar." {
		t.Fatalf("menu bar copy = %q", alreadyRunningMenuBar)
	}
	if alreadyRunningNotificationArea != "Syncter is already running. Open it from the notification area." {
		t.Fatalf("notification area copy = %q", alreadyRunningNotificationArea)
	}
}
