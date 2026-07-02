package integration

import (
	"context"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
)

func newRcloneBackend(remoteName, path string) (*backend.RcloneBackend, error) {
	return backend.NewRcloneBackend(context.Background(), remoteName, path)
}
