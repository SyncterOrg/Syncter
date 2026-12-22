package engine

import (
	"context"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/restic/restic/pkg/client_adapter"
)

// operation starts a cancellable export of kind (an opcancel constant). done
// releases it and reports a failure CancelOperation caused as CANCELLED.
func operation(kind string) (context.Context, func(response string) string) {
	ctx, done := opcancel.Operation(context.Background(), kind, func() string {
		return encodeResponseWithExitCode(false, nil, kind+" cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
	})
	stop := keepLoginsFresh()
	return ctx, func(response string) string {
		stop()
		persistLoginTokens()
		return done(response)
	}
}

// CancelOperation stops the running operations of one kind (see opcancel),
// or every one for an empty kind. Each stops at its next checkpoint, releases
// its repository lock and returns code CANCELLED. A backup first saves what
// it uploaded. Folder-sync runs have their own SyncCancel.
func CancelOperation(kind string) string {
	if n := opcancel.Cancel(kind); n > 0 {
		return encodeResponse(true, map[string]int{"cancelled": n}, "", "")
	}
	return encodeResponse(false, nil, "nothing to cancel", "NOT_RUNNING")
}
