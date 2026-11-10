package resticwebdav

import (
	"context"
	"io"
	"net/http"
	"testing"

	appbackend "github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/restic/restic/pkg/client_adapter"
)

func TestWebDAVAuthAndRoot(t *testing.T) {
	ctx := context.Background()
	be, err := appbackend.NewRcloneBackend(ctx, "", t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	repo, err := client_adapter.InitRepository(ctx, be, "test-password")
	if err != nil {
		t.Fatal(err)
	}
	server, err := Start(ctx, repo)
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()

	response, err := http.Get(server.URL())
	if err != nil {
		t.Fatal(err)
	}
	_ = response.Body.Close()
	if response.StatusCode != http.StatusUnauthorized {
		t.Fatalf("unauthenticated status = %d", response.StatusCode)
	}

	request, err := http.NewRequest("PROPFIND", server.URL()+"?token="+server.Token(), nil)
	if err != nil {
		t.Fatal(err)
	}
	request.Header.Set("Depth", "1")
	response, err = http.DefaultClient.Do(request)
	if err != nil {
		t.Fatal(err)
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusMultiStatus {
		body, _ := io.ReadAll(response.Body)
		t.Fatalf("authenticated status = %d, want 207: %s", response.StatusCode, body)
	}
}
