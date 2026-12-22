//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
)

// operationOwned starts a cancellable check/forget/prune operation owned by a
// job id, so CancelOwner ends only that operation and never a UI operation of
// the same kind. done reports a failure Cancel caused as CANCELLED.
func operationOwned(kind, owner string) (context.Context, func(response string) string) {
	ctx, done := opcancel.OperationOwned(context.Background(), kind, owner, func() string {
		return encodeResponseWithExitCode(false, nil, kind+" cancelled", "CANCELLED", client_adapter.ResticExitInterrupted)
	})
	if testOperationStarted != nil {
		testOperationStarted(kind, owner)
	}
	stop := keepLoginsFresh()
	return ctx, func(response string) string {
		stop()
		persistLoginTokens()
		return done(response)
	}
}

// testOperationStarted, when set by a test, runs after an operation is
// registered under opcancel and before its work starts.
var testOperationStarted func(kind, owner string)

type resticCheckRequest struct {
	repoTarget
	Password string `json:"password"`
	ReadData bool   `json:"read_data"`
	JobID    string `json:"job_id"`
}

func ResticCheck(password string) string {
	return runCheck(resticCheckRequest{Password: password})
}

func ResticCheckAdvanced(inputJSON string) string {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req resticCheckRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid check request: %v", err), "INVALID_INPUT")
	}
	return runCheck(req)
}

func runCheck(req resticCheckRequest) (out string) {
	repoStateMu.RLock()
	connected := currentRcloneBackend != nil
	repoStateMu.RUnlock()
	if !connected && req.Path == "" {
		return encodeResponse(false, nil, "no backend connected", "NOT_CONNECTED")
	}
	ctx, done := operationOwned(opcancel.Check, req.JobID)
	defer func() { out = done(out) }()
	ctx = req.repoTarget.context(ctx)
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}
	beginResticOperation()
	defer endResticOperation()

	result, err := resticops.Check(ctx, repo, req.ReadData)
	if err != nil {
		return encodeResticError(err, err.Error(), resticops.Code(err, "CHECK_ERROR"))
	}
	return encodeResponse(true, result, "", "")
}
