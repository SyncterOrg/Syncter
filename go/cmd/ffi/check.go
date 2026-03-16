package main

import (
	"C"
	"context"
	"fmt"
	"os"
)

import "github.com/restic/restic/pkg/client_adapter"

//export ResticCheck
func ResticCheck(password *C.char) *C.char {
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] called: has_backend=%v\n", currentRcloneBackend != nil)
	if currentRcloneBackend == nil {
		fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] ERROR: no backend connected\n")
		return encodeResponse(false, nil, "no backend connected", "NOT_CONNECTED")
	}

	pwd := C.GoString(password)
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] pwd_len=%d backend_remote=%q\n", len(pwd), currentRcloneBackend.Remote())
	ctx := context.Background()

	// 1. Open Repository
	repo, err := client_adapter.NewRepository(currentRcloneBackend, client_adapter.Options{})
	if err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] NewRepository ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to create repo: %v", err), "REPO_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] NewRepository: OK\n")

	// Pre-check key count — distinguish "not initialized" from "wrong password"
	keyCount := 0
	_ = currentRcloneBackend.List(ctx, client_adapter.KeyFile, func(_ client_adapter.FileInfo) error {
		keyCount++
		return nil
	})
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] key file count=%d\n", keyCount)
	if keyCount == 0 {
		return encodeResponse(false, nil, "repository not initialized: no key files found — run Setup → Create first", "NOT_INITIALIZED")
	}

	if err := repo.SearchKey(ctx, pwd, 10, ""); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] SearchKey ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("invalid password: %v", err), "AUTH_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] SearchKey: OK\n")

	if err := repo.LoadIndex(ctx, nil); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] LoadIndex ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to load index: %v", err), "INDEX_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] LoadIndex: OK\n")

	// 2. Run Check
	chkr := client_adapter.NewChecker(repo, true)

	// Load snapshots
	if err := client_adapter.CheckerLoadSnapshots(ctx, chkr, nil); err != nil {
		fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] CheckerLoadSnapshots ERROR: %v\n", err)
		return encodeResponse(false, nil, fmt.Sprintf("failed to load snapshots: %v", err), "CHECK_ERROR")
	}
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] CheckerLoadSnapshots: OK\n")

	// Check packs
	errChan := make(chan error)
	go chkr.Packs(ctx, errChan)

	var errors []string
	for err := range errChan {
		errors = append(errors, err.Error())
	}
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] Packs check done: %d errors\n", len(errors))

	// Check structure (tree)
	errChan = make(chan error)
	go client_adapter.CheckerStructure(ctx, chkr, nil, errChan)

	for err := range errChan {
		errors = append(errors, err.Error())
	}
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] Structure check done: total %d errors\n", len(errors))

	success := len(errors) == 0
	fmt.Fprintf(os.Stderr, "[DEBUG ResticCheck] result: healthy=%v errors=%v\n", success, errors)

	return encodeResponse(true, map[string]interface{}{
		"healthy": success,
		"errors":  errors,
	}, "", "")
}
