//go:build !js

package main

import (
	"C"
	"context"
	"encoding/json"
	"fmt"
	"strings"

	"github.com/restic/restic/pkg/client_adapter"
)

type keyRequest struct {
	repoTarget
	Password    string `json:"password"`
	NewPassword string `json:"new_password,omitempty"`
	Username    string `json:"username,omitempty"`
	Hostname    string `json:"hostname,omitempty"`
	ID          string `json:"id,omitempty"`
}

func runKeyRequest(inputJSON *C.char, action func(context.Context, *keyRequest) (interface{}, error)) *C.char {
	if inputJSON == nil {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req keyRequest
	if err := json.Unmarshal([]byte(C.GoString(inputJSON)), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid key request: %v", err), "INVALID_INPUT")
	}
	ctx := context.Background()
	ctx = req.repoTarget.context(ctx)
	result, err := action(ctx, &req)
	if err != nil {
		return encodeResponse(false, nil, err.Error(), "KEY_ERROR")
	}
	return encodeResponse(true, result, "", "")
}

//export ResticListKeys
func ResticListKeys(inputJSON *C.char) *C.char {
	return runKeyRequest(inputJSON, func(ctx context.Context, req *keyRequest) (interface{}, error) {
		repo, err := initRepo(ctx, req.Password)
		if err != nil {
			return nil, err
		}
		unlock, _, err := client_adapter.NewSharedLock(ctx, repo, client_adapter.RepositoryLockRetry, nil)
		if err != nil {
			return nil, fmt.Errorf("lock repository: %w", err)
		}
		defer unlock()
		keys, err := client_adapter.ListRepositoryKeys(ctx, repo)
		if err != nil {
			return nil, err
		}
		return map[string]interface{}{"keys": keys}, nil
	})
}

//export ResticAddKey
func ResticAddKey(inputJSON *C.char) *C.char {
	return runKeyRequest(inputJSON, func(ctx context.Context, req *keyRequest) (interface{}, error) {
		if strings.TrimSpace(req.NewPassword) == "" {
			return nil, fmt.Errorf("new_password is required")
		}
		repo, err := initRepo(ctx, req.Password)
		if err != nil {
			return nil, err
		}
		unlock, _, err := client_adapter.NewExclusiveLock(ctx, repo, client_adapter.RepositoryLockRetry, nil)
		if err != nil {
			return nil, fmt.Errorf("lock repository: %w", err)
		}
		defer unlock()
		originalKeyID := repo.KeyID().String()
		id, err := client_adapter.AddRepositoryKey(
			ctx,
			repo,
			req.NewPassword,
			strings.TrimSpace(req.Username),
			strings.TrimSpace(req.Hostname),
		)
		if err != nil {
			return nil, err
		}
		// AddKey switches the repository's active key to the new one. Restore
		// the caller's existing key so the locally stored password remains the
		// one the app continues to use.
		if err := repo.SearchKey(ctx, req.Password, 0, originalKeyID); err != nil {
			return nil, fmt.Errorf("key added but the original password no longer unlocks: %w", err)
		}
		return map[string]interface{}{"id": id}, nil
	})
}

//export ResticRemoveKey
func ResticRemoveKey(inputJSON *C.char) *C.char {
	return runKeyRequest(inputJSON, func(ctx context.Context, req *keyRequest) (interface{}, error) {
		if strings.TrimSpace(req.ID) == "" {
			return nil, fmt.Errorf("id is required")
		}
		repo, err := initRepo(ctx, req.Password)
		if err != nil {
			return nil, err
		}
		unlock, _, err := client_adapter.NewExclusiveLock(ctx, repo, client_adapter.RepositoryLockRetry, nil)
		if err != nil {
			return nil, fmt.Errorf("lock repository: %w", err)
		}
		defer unlock()
		if err := client_adapter.RemoveRepositoryKey(ctx, repo, req.ID); err != nil {
			return nil, err
		}
		return map[string]interface{}{"removed": req.ID}, nil
	})
}
