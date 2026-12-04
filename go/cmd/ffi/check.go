//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
)

type resticCheckRequest struct {
	repoTarget
	Password string `json:"password"`
	ReadData bool   `json:"read_data"`
}

//export ResticCheck
func ResticCheck(password *C.char) *C.char {
	return runCheck(resticCheckRequest{Password: C.GoString(password)})
}

//export ResticCheckAdvanced
func ResticCheckAdvanced(inputJSON *C.char) *C.char {
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req resticCheckRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid check request: %v", err), "INVALID_INPUT")
	}
	return runCheck(req)
}

func runCheck(req resticCheckRequest) *C.char {
	repoStateMu.RLock()
	connected := currentRcloneBackend != nil
	repoStateMu.RUnlock()
	if !connected && req.Path == "" {
		return encodeResponse(false, nil, "no backend connected", "NOT_CONNECTED")
	}
	ctx := context.Background()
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
