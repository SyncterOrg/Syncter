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

func TestCancelOwnerStopsOnlyMatchingOperation(t *testing.T) {
	first, releaseFirst := StartOwned(context.Background(), Backup, "job-1")
	second, releaseSecond := StartOwned(context.Background(), Backup, "job-2")
	defer releaseFirst()
	defer releaseSecond()

	if n := CancelOwner(Backup, "missing"); n != 0 {
		t.Fatalf("CancelOwner(missing) ended %d operations", n)
	}
	if n := CancelOwner(Backup, ""); n != 0 {
		t.Fatalf("CancelOwner(empty) ended %d operations", n)
	}
	if n := CancelOwner(Backup, "job-1"); n != 1 {
		t.Fatalf("CancelOwner(job-1) ended %d operations, want 1", n)
	}
	if !ByUser(first) || second.Err() != nil {
		t.Fatalf("after CancelOwner: first by user %v, second err %v", ByUser(first), second.Err())
	}
	if n := CancelOwner(Check, "job-2"); n != 0 {
		t.Fatalf("CancelOwner(Check, job-2) ended %d operations", n)
	}
}
