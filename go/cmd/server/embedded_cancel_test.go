package main

import (
	"context"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
)

func TestEmbeddedCancelOperation(t *testing.T) {
	s := &SyncServer{}
	payload := map[string]interface{}{"kind": opcancel.Check}
	if result, _ := s.executeEmbeddedLocalRepositoryOperation(context.Background(), "cancelOperation", payload); result["code"] != "NOT_RUNNING" {
		t.Fatalf("cancel with nothing running = %v, want NOT_RUNNING", result)
	}
	ctx, release := opcancel.Start(context.Background(), opcancel.Check)
	defer release()
	if result, _ := s.executeEmbeddedLocalRepositoryOperation(context.Background(), "cancelOperation", payload); result["success"] != true {
		t.Fatalf("cancel a running check = %v, want success", result)
	}
	if !opcancel.ByUser(ctx) {
		t.Fatal("the running check was not cancelled")
	}
}
