package engine

import (
	"context"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
)

func TestMaintenanceRequestsRegisterOwnerForCheckForgetPrune(t *testing.T) {
	owner := "maintenance:repo-1"
	cases := []struct {
		name string
		kind string
		raw  string
		call func(string) string
	}{
		{
			name: "check",
			kind: opcancel.Check,
			raw:  `{"job_id":"maintenance:repo-1","password":"pw","path":"/nonexistent-syncter-test"}`,
			call: ResticCheckAdvanced,
		},
		{
			name: "forget snapshots",
			kind: opcancel.Forget,
			raw:  `{"job_id":"maintenance:repo-1","password":"pw","path":"/nonexistent-syncter-test","snapshot_ids":["0000000000000000000000000000000000000000000000000000000000000000"]}`,
			call: RcloneForgetSnapshots,
		},
		{
			name: "forget policy",
			kind: opcancel.Forget,
			raw:  `{"job_id":"maintenance:repo-1","password":"pw","path":"/nonexistent-syncter-test","policy":{"last":1}}`,
			call: RcloneForgetByPolicy,
		},
		{
			name: "prune",
			kind: opcancel.Prune,
			raw:  `{"job_id":"maintenance:repo-1","password":"pw","path":"/nonexistent-syncter-test","unused_percent":"5"}`,
			call: ResticPruneAdvanced,
		},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			started := make(chan struct{}, 1)
			release := make(chan struct{})
			var once sync.Once
			unblock := func() { once.Do(func() { close(release) }) }
			defer unblock()
			gotKind, gotOwner := "", ""
			testOperationStarted = func(kind, owner string) {
				gotKind, gotOwner = kind, owner
				started <- struct{}{}
				<-release
			}
			t.Cleanup(func() { testOperationStarted = nil })

			uiCtx, releaseUI := opcancel.Start(context.Background(), tc.kind)
			defer releaseUI()
			done := make(chan string, 1)
			go func() { done <- tc.call(tc.raw) }()
			select {
			case <-started:
			case <-time.After(2 * time.Second):
				t.Fatal("engine operation was not registered")
			}
			if gotKind != tc.kind || gotOwner != owner {
				t.Fatalf("operation registered as kind=%q owner=%q, want %q/%q", gotKind, gotOwner, tc.kind, owner)
			}
			if n := opcancel.CancelOwner(tc.kind, owner); n != 1 {
				t.Fatalf("CancelOwner = %d, want 1", n)
			}
			if uiCtx.Err() != nil {
				t.Fatal("owner cancel also cancelled an anonymous UI operation")
			}
			unblock()
			select {
			case raw := <-done:
				if ok, code := decodeCode(t, raw); ok || code != "CANCELLED" {
					t.Fatalf("cancelled operation response = %s, want CANCELLED", raw)
				}
			case <-time.After(5 * time.Second):
				t.Fatal("cancelled operation did not finish")
			}
		})
	}
}
