//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"os"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

type resticCheckRequest struct {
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
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] called: has_backend=%v read_data=%v\n", currentRcloneBackend != nil, req.ReadData)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] ERROR: no backend connected\n")
		return encodeResponse(false, nil, "no backend connected", "NOT_CONNECTED")
	}

	ctx := context.Background()
	repo, err := initRepo(ctx, req.Password)
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] initRepo ERROR: %v\n", err)
		return encodeResticError(err, fmt.Sprintf("failed to open repo: %v", err), "REPO_ERROR")
	}

	beginResticOperation()
	defer endResticOperation()
	unlock, _, err := client_adapter.NewExclusiveLock(ctx, repo, time.Second, nil)
	if err != nil {
		return encodeResticError(err, fmt.Sprintf("failed to lock repository: %v", err), "REPO_LOCK_ERROR")
	}
	defer unlock()

	chkr := client_adapter.NewChecker(repo, true)
	if err := client_adapter.CheckerLoadSnapshots(ctx, chkr, nil); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("failed to load snapshots: %v", err), "CHECK_ERROR")
	}

	errChan := make(chan error)
	go chkr.Packs(ctx, errChan)
	var errors []string
	for err := range errChan {
		errors = append(errors, err.Error())
	}

	errChan = make(chan error)
	go client_adapter.CheckerStructure(ctx, chkr, nil, errChan)
	for err := range errChan {
		errors = append(errors, err.Error())
	}

	if req.ReadData {
		readChan := make(chan error)
		go chkr.ReadPacks(
			ctx,
			func(packs map[client_adapter.ID]int64) map[client_adapter.ID]int64 {
				return packs
			},
			client_adapter.NewNoopPrinter(),
			readChan,
		)
		for err := range readChan {
			errors = append(errors, err.Error())
		}
	}

	success := len(errors) == 0
	return encodeResponse(true, map[string]interface{}{
		"healthy":   success,
		"errors":    errors,
		"read_data": req.ReadData,
	}, "", "")
}
