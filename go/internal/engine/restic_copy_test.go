//go:build !js

package engine

import (
	"context"
	"os"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/restic/restic/pkg/client_adapter"
)

func TestResticCopyEmptyRepositories(t *testing.T) {
	ctx := context.Background()
	srcPath := t.TempDir()
	dstPath := t.TempDir()

	srcBackend, err := backend.NewRcloneBackend(ctx, "", srcPath)
	if err != nil {
		t.Fatal(err)
	}
	dstBackend, err := backend.NewRcloneBackend(ctx, "", dstPath)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := client_adapter.InitRepository(ctx, srcBackend, "source-pw"); err != nil {
		t.Fatal(err)
	}
	if _, err := client_adapter.InitRepository(ctx, dstBackend, "dest-pw"); err != nil {
		t.Fatal(err)
	}

	response, err := runResticCopy(context.Background(), &resticCopyRequest{
		SourcePath:          srcPath,
		SourcePassword:      "source-pw",
		DestinationPath:     dstPath,
		DestinationPassword: "dest-pw",
	})
	if err != nil {
		t.Fatal(err)
	}
	if len(response.Copied) != 0 || response.Stats.Snapshots != 0 {
		t.Fatalf("response = %+v", response)
	}
	_ = os.RemoveAll(srcPath)
}
