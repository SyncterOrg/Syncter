package resticwebdav

import (
	"bytes"
	"context"
	"io"
	"math/rand"
	"net/http"
	"os"
	"path/filepath"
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

// A file with a lost piece must not open. Reading on after the gap would give the bytes
// that follow it, at the wrong place and without an error.
func TestFileWithAMissingPieceDoesNotOpen(t *testing.T) {
	ctx := context.Background()
	be, err := appbackend.NewRcloneBackend(ctx, "", t.TempDir())
	if err != nil {
		t.Fatal(err)
	}
	repo, err := client_adapter.InitRepository(ctx, be, "test-password")
	if err != nil {
		t.Fatal(err)
	}
	content := make([]byte, 12<<20)
	_, _ = rand.New(rand.NewSource(1)).Read(content)
	folder := t.TempDir()
	if err := os.WriteFile(filepath.Join(folder, "video.bin"), content, 0o600); err != nil {
		t.Fatal(err)
	}
	archiver := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	sn, _, _, err := archiver.Snapshot(ctx, []string{filepath.Join(folder, "video.bin")}, client_adapter.SnapshotOptions{})
	if err != nil {
		t.Fatal(err)
	}
	var node *client_adapter.Node
	for tree := *sn.Tree; node == nil; {
		nodes, err := client_adapter.LoadTree(ctx, repo, tree)
		if err != nil || len(nodes.Nodes) != 1 {
			t.Fatalf("tree = %+v, %v", nodes, err)
		}
		if first := nodes.Nodes[0]; first.Type == client_adapter.NodeTypeDir {
			tree = *first.Subtree
		} else {
			node = first
		}
	}

	reader, err := OpenNode(ctx, repo, node)
	if err != nil {
		t.Fatal(err)
	}
	if got, err := io.ReadAll(reader); err != nil || !bytes.Equal(got, content) {
		t.Fatalf("the whole file: %d bytes, %v", len(got), err)
	}

	if len(node.Content) < 3 {
		t.Fatalf("pieces = %d, want some to lose", len(node.Content))
	}
	node.Content[1][0] ^= 0xff
	if _, err := OpenNode(ctx, repo, node); err == nil {
		t.Fatal("a file with a missing piece opened")
	}
}
