package opcancel

import (
	"context"
	"testing"
)

func TestCancelStopsOnlyItsKind(t *testing.T) {
	if n := Cancel(Check); n != 0 {
		t.Fatalf("cancel with nothing running ended %d operations", n)
	}
	check, releaseCheck := Start(context.Background(), Check)
	prune, releasePrune := Start(context.Background(), Prune)
	if n := Cancel(Check); n != 1 {
		t.Fatalf("cancel check ended %d operations, want 1", n)
	}
	if !ByUser(check) || prune.Err() != nil {
		t.Fatalf("after cancelling check: check by user %v, prune err %v", ByUser(check), prune.Err())
	}
	releaseCheck()
	releasePrune()
	if ByUser(prune) {
		t.Error("a released operation counts as cancelled by the user")
	}
	if n := Cancel(""); n != 0 {
		t.Errorf("released operations still registered: %d", n)
	}

	shutdown, stop := context.WithCancel(context.Background())
	ctx, release := Start(shutdown, Backup)
	defer release()
	stop()
	if ctx.Err() == nil || ByUser(ctx) {
		t.Error("a parent cancel must end the operation without counting as a user cancel")
	}
}
