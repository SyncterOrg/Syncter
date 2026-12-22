//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"fmt"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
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

func runKeyRequest(inputJSON string, action func(context.Context, *keyRequest) (interface{}, error)) string {
	if inputJSON == "" {
		return encodeResponse(false, nil, "request JSON is required", "INVALID_INPUT")
	}
	var req keyRequest
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, fmt.Sprintf("invalid key request: %v", err), "INVALID_INPUT")
	}
	ctx := context.Background()
	ctx = req.repoTarget.context(ctx)
	result, err := action(ctx, &req)
	if err != nil {
		return encodeResticError(err, err.Error(), resticops.Code(err, "KEY_ERROR"))
	}
	return encodeResponse(true, result, "", "")
}

// openLockedForKeys opens and locks the repository. Work with the returned
// context: it ends when the lock is lost.
func openLockedForKeys(ctx context.Context, password string, exclusive bool) (*client_adapter.Repository, func(), context.Context, error) {
	repo, err := initRepo(ctx, password)
	if err != nil {
		code, _ := resticErrorMetadata(err, "REPO_ERROR") // a wrong password has its own
		return nil, nil, nil, &resticops.Error{Code: code, Err: err}
	}
	unlock, lockedCtx, err := resticops.Lock(ctx, repo, exclusive)
	return repo, unlock, lockedCtx, err
}

func ResticListKeys(inputJSON string) string {
	return runKeyRequest(inputJSON, func(ctx context.Context, req *keyRequest) (interface{}, error) {
		repo, unlock, ctx, err := openLockedForKeys(ctx, req.Password, false)
		if err != nil {
			return nil, err
		}
		defer unlock()
		keys, err := client_adapter.ListRepositoryKeys(ctx, repo)
		if err != nil {
			return nil, err
		}
		return map[string]interface{}{"keys": keys}, nil
	})
}

func ResticAddKey(inputJSON string) string {
	return runKeyRequest(inputJSON, func(ctx context.Context, req *keyRequest) (interface{}, error) {
		if strings.TrimSpace(req.NewPassword) == "" {
			return nil, fmt.Errorf("new_password is required")
		}
		repo, unlock, ctx, err := openLockedForKeys(ctx, req.Password, true)
		if err != nil {
			return nil, err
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

func ResticRemoveKey(inputJSON string) string {
	return runKeyRequest(inputJSON, func(ctx context.Context, req *keyRequest) (interface{}, error) {
		if strings.TrimSpace(req.ID) == "" {
			return nil, fmt.Errorf("id is required")
		}
		repo, unlock, ctx, err := openLockedForKeys(ctx, req.Password, true)
		if err != nil {
			return nil, err
		}
		defer unlock()
		if err := client_adapter.RemoveRepositoryKey(ctx, repo, req.ID); err != nil {
			return nil, err
		}
		return map[string]interface{}{"removed": req.ID}, nil
	})
}
