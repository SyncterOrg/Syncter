package resticops

import (
	"archive/zip"
	"context"
	"fmt"
	"io"
	"io/fs"
	"path"
	"sort"
	"strings"

	"github.com/restic/restic/pkg/client_adapter"
)

// SourceReasonSpecialFile marks a socket, pipe or device.
const SourceReasonSpecialFile = "special_file"

// ArchiveItem is one file, folder or link of a version.
type ArchiveItem struct {
	// Path is slash-separated and has no leading slash. A folder's ends with one.
	Path string
	Node *client_adapter.Node
}

// Archive is what a ZIP of a version holds.
type Archive struct {
	Items []ArchiveItem
	Files uint64
	Bytes uint64
	// Skipped are the special files (sockets, pipes, devices): only a restore
	// can make those.
	Skipped *SkippedList
}

// ListArchive walks a version for a ZIP. A nil root is an empty version.
func ListArchive(ctx context.Context, root *client_adapter.ID, loadTree func(context.Context, client_adapter.ID) (*client_adapter.Tree, error)) (*Archive, error) {
	archive := &Archive{Skipped: NewSkippedList()}
	if root == nil {
		return archive, nil
	}
	var walk func(id client_adapter.ID, prefix string) error
	walk = func(id client_adapter.ID, prefix string) error {
		tree, err := loadTree(ctx, id)
		if err != nil {
			return fmt.Errorf("load tree %s: %w", id, err)
		}
		nodes := append([]*client_adapter.Node(nil), tree.Nodes...)
		sort.Slice(nodes, func(i, j int) bool { return nodes[i].Name < nodes[j].Name })
		for _, node := range nodes {
			if node == nil || strings.TrimSpace(node.Name) == "" {
				continue
			}
			location := strings.TrimPrefix(path.Join("/", prefix, node.Name), "/")
			switch node.Type {
			case client_adapter.NodeTypeDir:
				archive.Items = append(archive.Items, ArchiveItem{Path: location + "/", Node: node})
				if node.Subtree != nil {
					if err := walk(*node.Subtree, location); err != nil {
						return err
					}
				}
			case client_adapter.NodeTypeFile:
				archive.AddFile(location, node)
			case client_adapter.NodeTypeSymlink:
				archive.Items = append(archive.Items, ArchiveItem{Path: location, Node: node})
			default:
				archive.Skipped.Add("/"+location, SourceReasonSpecialFile)
			}
		}
		return nil
	}
	return archive, walk(*root, "")
}

// AddFile appends one file.
func (a *Archive) AddFile(location string, node *client_adapter.Node) {
	a.Items = append(a.Items, ArchiveItem{Path: location, Node: node})
	a.Files++
	a.Bytes += node.Size
}

// WriteZip writes the archive to w. onProgress gets the current file and what
// is done so far. The files written are also returned with an error.
func (a *Archive) WriteZip(ctx context.Context, repo *client_adapter.Repository, w io.Writer, onProgress func(current string, files, bytes uint64)) (files uint64, err error) {
	var written uint64
	out := zip.NewWriter(w)
	for _, item := range a.Items {
		header := &zip.FileHeader{Name: item.Path, Method: zip.Store}
		header.SetModTime(item.Node.ModTime)
		switch item.Node.Type {
		case client_adapter.NodeTypeFile:
			header.Method = zip.Deflate
		case client_adapter.NodeTypeSymlink:
			header.SetMode(fs.ModeSymlink | 0o777)
		}
		entry, err := out.CreateHeader(header)
		if err != nil {
			return files, codef("IO_ERROR", "zip entry: %w", err)
		}
		switch item.Node.Type {
		case client_adapter.NodeTypeSymlink:
			// A link in a ZIP is an entry whose content is the target.
			if _, err := io.WriteString(entry, item.Node.LinkTarget); err != nil {
				return files, codef("IO_ERROR", "zip entry: %w", err)
			}
		case client_adapter.NodeTypeFile:
			current := "/" + item.Path
			onProgress(current, files, written)
			err := WriteNodeContent(ctx, repo, item.Node, entry, func(n uint64) {
				written += n
				onProgress(current, files, written)
			})
			if err != nil {
				return files, &Error{Code: "BLOB_ERROR", Err: err}
			}
			files++
			onProgress(current, files, written)
		}
	}
	if err := out.Close(); err != nil {
		return files, codef("IO_ERROR", "zip finalize: %w", err)
	}
	return files, nil
}

// WriteNodeContent writes the content of a file to w. onChunk may be nil.
func WriteNodeContent(ctx context.Context, repo *client_adapter.Repository, node *client_adapter.Node, w io.Writer, onChunk func(uint64)) error {
	if node == nil {
		return fmt.Errorf("missing snapshot node")
	}
	if len(node.Content) == 0 {
		return nil
	}
	return ReadFileContent(ctx, repo, node.Content, func(chunk []byte) error {
		written, err := w.Write(chunk)
		if err != nil {
			return fmt.Errorf("content write: %w", err)
		}
		if onChunk != nil {
			onChunk(uint64(written))
		}
		return nil
	})
}

// ArchiveName is the file name offered for the ZIP of a version.
func ArchiveName(snapshotID string) string {
	name := strings.TrimSpace(snapshotID)
	if len(name) > 12 {
		name = name[:12]
	}
	if name == "" {
		name = "snapshot"
	}
	return fmt.Sprintf("snapshot-%s.zip", name)
}
