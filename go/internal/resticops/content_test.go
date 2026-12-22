package resticops

import (
	"bytes"
	"context"
	"math/rand"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/restic/restic/pkg/client_adapter"
)

func TestReadFileContentStreamsWholeFileInOrder(t *testing.T) {
	ctx := context.Background()
	repo, err := InitRepository(ctx, newBackend(t, t.TempDir()), testPassword)
	if err != nil {
		t.Fatal(err)
	}
	// 40 MiB spans several windows; the repeated segment yields duplicate
	// blobs within the file.
	segment := make([]byte, 12<<20)
	rand.New(rand.NewSource(1)).Read(segment)
	tail := make([]byte, 16<<20)
	rand.New(rand.NewSource(2)).Read(tail)
	want := append(append(append([]byte{}, segment...), segment...), tail...)
	src := t.TempDir()
	if err := os.WriteFile(filepath.Join(src, "big.bin"), want, 0o644); err != nil {
		t.Fatal(err)
	}
	snapshotID := backup(t, repo, src)

	sn, err := client_adapter.LoadSnapshot(ctx, repo, snapshotID)
	if err != nil {
		t.Fatal(err)
	}
	treeID := *sn.Tree
	var node *client_adapter.Node
	for _, name := range strings.Split(strings.Trim(filepath.ToSlash(filepath.Join(src, "big.bin")), "/"), "/") {
		// restic stores a Windows drive letter as a component without the
		// colon (archiver/tree.go pathComponents: "C:" becomes "C"), so the
		// walk must look the snapshot up the way the archiver wrote it.
		if len(name) == 2 && name[1] == ':' {
			if letter := name[0]; (letter >= 'A' && letter <= 'Z') || (letter >= 'a' && letter <= 'z') {
				name = name[:1]
			}
		}
		tree, err := client_adapter.LoadTree(ctx, repo, treeID)
		if err != nil {
			t.Fatal(err)
		}
		for _, n := range tree.Nodes {
			if n.Name == name {
				node = n
			}
		}
		if node == nil || node.Name != name {
			t.Fatalf("%s not in snapshot", name)
		}
		if node.Subtree != nil {
			treeID = *node.Subtree
		}
	}

	var got bytes.Buffer
	if err := ReadFileContent(ctx, repo, node.Content, func(chunk []byte) error {
		got.Write(chunk)
		return nil
	}); err != nil {
		t.Fatal(err)
	}
	if !bytes.Equal(got.Bytes(), want) {
		t.Fatalf("content differs: got %d bytes, want %d", got.Len(), len(want))
	}
}

// Blobs of one pack more than restic's gap apart are separate reads, which
// loadBlobs runs in parallel; closer ones stay in one read.
func TestSplitPackPartsFollowsResticGaps(t *testing.T) {
	blob := func(n byte, offset, length uint) *client_adapter.PackedBlob {
		b := &client_adapter.PackedBlob{}
		b.Blob.ID[0] = n
		b.Blob.Type = client_adapter.DataBlob
		b.Blob.Offset, b.Blob.Length = offset, length
		return b
	}
	const mib = 1 << 20
	// Out of order on purpose: the index does not sort them.
	parts := splitPackParts(client_adapter.ID{9}, []*client_adapter.PackedBlob{
		blob(3, 6*mib, mib),             // 2 MiB after blob 2: new part
		blob(1, 0, mib),                 //
		blob(2, mib+mib/2, 2*mib),       // 0.5 MiB gap: same part as blob 1
		blob(4, 7*mib+packReadGap, mib), // exactly the gap: same part as 3
	})
	var got [][]byte
	for _, p := range parts {
		if p.pack != (client_adapter.ID{9}) {
			t.Fatalf("part of pack %s", p.pack)
		}
		var ids []byte
		for _, h := range p.blobs {
			ids = append(ids, h.ID[0])
		}
		got = append(got, ids)
	}
	if len(got) != 2 || !bytes.Equal(got[0], []byte{1, 2}) || !bytes.Equal(got[1], []byte{3, 4}) {
		t.Fatalf("parts = %v, want [[1 2] [3 4]]", got)
	}
}
