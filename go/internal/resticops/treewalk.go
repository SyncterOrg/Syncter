package resticops

import (
	"context"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/restic/restic/pkg/client_adapter"
)

// BrowserEntry is one directory entry as the snapshot browser shows it.
type BrowserEntry struct {
	Name         string `json:"name"`
	Type         string `json:"type"`
	Size         uint64 `json:"size"`
	Mtime        string `json:"mtime"`
	ParentTreeID string `json:"_parent_tree_id,omitempty"`
	SubtreeID    string `json:"_subtree_id,omitempty"`
}

// BrowserDirectory is a directory listing keyed by its (immutable) tree ID.
type BrowserDirectory struct {
	TreeID  string         `json:"tree_id"`
	Entries []BrowserEntry `json:"entries"`
}

func browserEntry(node *client_adapter.Node, parentTreeID string) BrowserEntry {
	entry := BrowserEntry{
		Name:         node.Name,
		Type:         "file",
		Size:         node.Size,
		Mtime:        node.ModTime.Format(time.RFC3339),
		ParentTreeID: parentTreeID,
	}
	if node.Type == client_adapter.NodeTypeDir {
		entry.Type = "dir"
		if node.Subtree != nil {
			entry.SubtreeID = node.Subtree.String()
		}
	}
	return entry
}

// DirectoryForTree converts a loaded tree into a browser listing.
func DirectoryForTree(treeID client_adapter.ID, tree *client_adapter.Tree) BrowserDirectory {
	dir := BrowserDirectory{TreeID: treeID.String(), Entries: []BrowserEntry{}}
	if tree == nil {
		return dir
	}
	parent := treeID.String()
	for _, node := range tree.Nodes {
		dir.Entries = append(dir.Entries, browserEntry(node, parent))
	}
	return dir
}

// WalkSnapshotTree loads the whole tree rooted at treeID (in parallel; file
// contents are never read) and returns path → listing for every directory.
// Directories are sorted folders first, then case-insensitively by name.
// Unreadable subtrees are skipped; the walk error, if any, is returned with
// the partial result.
func WalkSnapshotTree(ctx context.Context, repo *client_adapter.Repository, treeID client_adapter.ID, rootPath string) (map[string]BrowserDirectory, error) {
	result := make(map[string]BrowserDirectory)

	// treeID → paths, so worker goroutines can resolve each tree's paths.
	var pathMu sync.Mutex
	pathMap := map[client_adapter.ID][]string{treeID: {rootPath}}
	var resultMu sync.Mutex
	seen := client_adapter.NewIDSet()

	err := client_adapter.StreamTrees(ctx, repo, []client_adapter.ID{treeID}, nil,
		func(id client_adapter.ID) bool {
			// skip runs single-threaded; visit identical subtrees once.
			if seen.Has(id) {
				return true
			}
			seen.Insert(id)
			return false
		},
		func(id client_adapter.ID, loadErr error, nodes client_adapter.TreeNodeIterator) error {
			if loadErr != nil {
				if nodes != nil {
					for range nodes {
					}
				}
				return nil
			}
			pathMu.Lock()
			paths := append([]string(nil), pathMap[id]...)
			pathMu.Unlock()
			if len(paths) == 0 {
				for range nodes {
				}
				return nil
			}

			parent := id.String()
			entries := make([]BrowserEntry, 0, 64)
			for item := range nodes {
				if item.Error != nil {
					return item.Error
				}
				node := item.Node
				if node == nil {
					continue
				}
				if node.Type == client_adapter.NodeTypeDir && node.Subtree != nil {
					pathMu.Lock()
					for _, parentPath := range paths {
						pathMap[*node.Subtree] = append(pathMap[*node.Subtree], joinBrowserPath(parentPath, node.Name))
					}
					pathMu.Unlock()
				}
				entries = append(entries, browserEntry(node, parent))
			}
			sort.SliceStable(entries, func(i, j int) bool {
				if entries[i].Type != entries[j].Type {
					return entries[i].Type == "dir"
				}
				return strings.ToLower(entries[i].Name) < strings.ToLower(entries[j].Name)
			})

			directory := BrowserDirectory{TreeID: parent, Entries: entries}
			resultMu.Lock()
			for _, path := range paths {
				result[path] = directory
			}
			resultMu.Unlock()
			return nil
		},
	)
	fillDuplicateSubtreePaths(result)
	return result, err
}

func joinBrowserPath(parent, name string) string {
	if parent == "/" {
		return "/" + name
	}
	return parent + "/" + name
}

// fillDuplicateSubtreePaths completes a walk result. StreamTrees visits each
// distinct tree once, so an identical subtree that occurs at several paths
// is only recorded under the paths known when it was processed (for example
// /a/x is missing when /b/y/x, with the same tree ID, was visited first).
func fillDuplicateSubtreePaths(result map[string]BrowserDirectory) {
	byTree := make(map[string]BrowserDirectory, len(result))
	pending := make([]string, 0, len(result))
	for path, directory := range result {
		byTree[directory.TreeID] = directory
		pending = append(pending, path)
	}
	for len(pending) > 0 {
		parent := pending[len(pending)-1]
		pending = pending[:len(pending)-1]
		for _, entry := range result[parent].Entries {
			if entry.Type != "dir" || entry.SubtreeID == "" {
				continue
			}
			child := joinBrowserPath(parent, entry.Name)
			if _, ok := result[child]; ok {
				continue
			}
			if directory, ok := byTree[entry.SubtreeID]; ok {
				result[child] = directory
				pending = append(pending, child)
			}
		}
	}
}
