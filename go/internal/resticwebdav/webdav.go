// Package resticwebdav serves restic snapshots read-only over WebDAV.
package resticwebdav

import (
	"context"
	"crypto/rand"
	"crypto/subtle"
	"encoding/hex"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"path"
	"sort"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/restic/restic/pkg/client_adapter"
	"golang.org/x/net/webdav"
)

type Server struct {
	httpServer *http.Server
	listener   net.Listener
	url        string
	token      string
	unlock     func()
	once       sync.Once
}

func Start(ctx context.Context, repo *client_adapter.Repository) (*Server, error) {
	tokenBytes := make([]byte, 24)
	if _, err := rand.Read(tokenBytes); err != nil {
		return nil, err
	}
	token := hex.EncodeToString(tokenBytes)
	unlock, _, err := resticops.LockForRead(ctx, repo)
	if err != nil {
		return nil, err
	}
	fs := &fileSystem{repo: repo, ctx: ctx}
	handler := &webdav.Handler{
		Prefix:     "/",
		FileSystem: fs,
		LockSystem: webdav.NewMemLS(),
		Logger: func(r *http.Request, err error) {
			if err != nil {
				fmt.Printf("webdav error %s %s: %v\n", r.Method, r.URL.Path, err)
			}
		},
	}
	mux := http.NewServeMux()
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		provided := strings.TrimPrefix(r.Header.Get("Authorization"), "Bearer ")
		if provided == "" {
			provided = r.URL.Query().Get("token")
		}
		if subtle.ConstantTimeCompare([]byte(provided), []byte(token)) != 1 {
			http.Error(w, "unauthorized", http.StatusUnauthorized)
			return
		}
		w.Header().Set("Accept-Ranges", "bytes")
		handler.ServeHTTP(w, r)
	})
	listener, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		unlock()
		return nil, err
	}
	server := &Server{
		httpServer: &http.Server{
			Handler:           mux,
			ReadHeaderTimeout: 10 * time.Second,
			IdleTimeout:       2 * time.Minute,
		},
		listener: listener,
		url:      fmt.Sprintf("http://%s/", listener.Addr().String()),
		token:    token,
		unlock:   unlock,
	}
	go func() { _ = server.httpServer.Serve(listener) }()
	return server, nil
}

func (s *Server) URL() string   { return s.url }
func (s *Server) Token() string { return s.token }

func (s *Server) Close() error {
	var err error
	s.once.Do(func() {
		err = s.httpServer.Close()
		if s.unlock != nil {
			s.unlock()
		}
	})
	return err
}

type fileSystem struct {
	repo *client_adapter.Repository
	ctx  context.Context
}

type resolved struct {
	name     string
	node     *client_adapter.Node
	treeID   client_adapter.ID
	modTime  time.Time
	isRoot   bool
	snapshot *client_adapter.Snapshot
}

func (fs *fileSystem) resolve(name string) (*resolved, error) {
	parts := split(name)
	if len(parts) == 0 {
		return &resolved{name: "/", isRoot: true, modTime: time.Now()}, nil
	}
	if parts[0] != "snapshots" {
		return nil, os.ErrNotExist
	}
	if len(parts) == 1 {
		return &resolved{name: "snapshots", node: &client_adapter.Node{Name: "snapshots", Type: client_adapter.NodeTypeDir}, isRoot: true, modTime: time.Now()}, nil
	}
	id, err := client_adapter.ParseID(parts[1])
	if err != nil {
		return nil, os.ErrNotExist
	}
	sn, err := client_adapter.LoadSnapshot(fs.ctx, fs.repo, id)
	if err != nil || sn.Tree == nil {
		return nil, os.ErrNotExist
	}
	current := &resolved{name: parts[1], treeID: *sn.Tree, modTime: sn.Time, snapshot: sn}
	if len(parts) == 2 {
		current.node = &client_adapter.Node{Name: parts[1], Type: client_adapter.NodeTypeDir}
		return current, nil
	}
	tree, err := client_adapter.LoadTree(fs.ctx, fs.repo, *sn.Tree)
	if err != nil {
		return nil, err
	}
	for index, part := range parts[2:] {
		var found *client_adapter.Node
		for _, node := range tree.Nodes {
			if node.Name == part {
				found = node
				break
			}
		}
		if found == nil {
			return nil, os.ErrNotExist
		}
		current.node = found
		if found.Type != client_adapter.NodeTypeDir || index == len(parts[2:])-1 {
			return current, nil
		}
		if found.Subtree == nil {
			return nil, os.ErrNotExist
		}
		tree, err = client_adapter.LoadTree(fs.ctx, fs.repo, *found.Subtree)
		if err != nil {
			return nil, err
		}
	}
	return current, nil
}

func split(name string) []string {
	cleaned := path.Clean("/" + name)
	cleaned = strings.TrimPrefix(cleaned, "/")
	if cleaned == "" || cleaned == "." {
		return nil
	}
	return strings.Split(cleaned, "/")
}

func (fs *fileSystem) Mkdir(context.Context, string, os.FileMode) error { return os.ErrPermission }
func (fs *fileSystem) RemoveAll(context.Context, string) error          { return os.ErrPermission }
func (fs *fileSystem) Rename(context.Context, string, string) error     { return os.ErrPermission }

func (fs *fileSystem) Stat(ctx context.Context, name string) (os.FileInfo, error) {
	resolved, err := fs.resolve(name)
	if err != nil {
		return nil, err
	}
	return infoFor(resolved)
}

func (fs *fileSystem) OpenFile(ctx context.Context, name string, flag int, _ os.FileMode) (webdav.File, error) {
	if flag&(os.O_WRONLY|os.O_RDWR|os.O_APPEND|os.O_CREATE|os.O_TRUNC) != 0 {
		return nil, os.ErrPermission
	}
	resolved, err := fs.resolve(name)
	if err != nil {
		return nil, err
	}
	if resolved.isRoot || (resolved.node != nil && resolved.node.Type == client_adapter.NodeTypeDir) {
		infos, err := fs.readDir(name)
		if err != nil {
			return nil, err
		}
		info, _ := infoFor(resolved)
		return &dirFile{info: info, entries: infos}, nil
	}
	if resolved.node == nil {
		return nil, os.ErrNotExist
	}
	return newFileReader(fs.ctx, fs.repo, resolved.node)
}

func (fs *fileSystem) readDir(name string) ([]os.FileInfo, error) {
	parts := split(name)
	if len(parts) == 0 {
		return []os.FileInfo{&fileInfo{name: "snapshots", dir: true, mode: 0o555, modTime: time.Now()}}, nil
	}
	if parts[0] != "snapshots" {
		return nil, os.ErrNotExist
	}
	if len(parts) == 1 {
		var infos []os.FileInfo
		err := client_adapter.ForAllSnapshots(fs.ctx, fs.repo, nil, func(id client_adapter.ID, sn *client_adapter.Snapshot, err error) error {
			if client_adapter.IsInvalidData(err) {
				return nil
			}
			if err != nil {
				return err
			}
			infos = append(infos, &fileInfo{name: id.String(), dir: true, mode: 0o555, modTime: sn.Time})
			return nil
		})
		return infos, err
	}
	resolved, err := fs.resolve(name)
	if err != nil {
		return nil, err
	}
	if resolved.node == nil || resolved.node.Type != client_adapter.NodeTypeDir {
		return nil, os.ErrInvalid
	}
	treeID := resolved.treeID
	if resolved.node.Subtree != nil {
		treeID = *resolved.node.Subtree
	}
	tree, err := client_adapter.LoadTree(fs.ctx, fs.repo, treeID)
	if err != nil {
		return nil, err
	}
	infos := make([]os.FileInfo, 0, len(tree.Nodes))
	for _, node := range tree.Nodes {
		infos = append(infos, nodeInfo(node, resolved.modTime))
	}
	return infos, nil
}

func infoFor(resolved *resolved) (os.FileInfo, error) {
	if resolved == nil {
		return nil, os.ErrNotExist
	}
	if resolved.isRoot || resolved.node == nil || resolved.node.Type == client_adapter.NodeTypeDir {
		name := resolved.name
		if name == "" {
			name = "/"
		}
		return &fileInfo{name: name, dir: true, mode: 0o555, modTime: resolved.modTime}, nil
	}
	return nodeInfo(resolved.node, resolved.modTime), nil
}

func nodeInfo(node *client_adapter.Node, modTime time.Time) os.FileInfo {
	return &fileInfo{
		name:    node.Name,
		size:    int64(node.Size),
		dir:     node.Type == client_adapter.NodeTypeDir,
		mode:    node.Mode,
		modTime: node.ModTime,
	}
}

type fileInfo struct {
	name    string
	size    int64
	dir     bool
	mode    os.FileMode
	modTime time.Time
}

func (f *fileInfo) Name() string       { return f.name }
func (f *fileInfo) Size() int64        { return f.size }
func (f *fileInfo) Mode() os.FileMode  { return f.mode }
func (f *fileInfo) ModTime() time.Time { return f.modTime }
func (f *fileInfo) IsDir() bool        { return f.dir }
func (f *fileInfo) Sys() any           { return nil }

type dirFile struct {
	info    os.FileInfo
	entries []os.FileInfo
	offset  int
}

func (d *dirFile) Close() error                   { return nil }
func (d *dirFile) Read([]byte) (int, error)       { return 0, os.ErrInvalid }
func (d *dirFile) Write([]byte) (int, error)      { return 0, os.ErrPermission }
func (d *dirFile) Seek(int64, int) (int64, error) { return 0, os.ErrInvalid }
func (d *dirFile) Stat() (os.FileInfo, error)     { return d.info, nil }
func (d *dirFile) Readdir(count int) ([]os.FileInfo, error) {
	if count <= 0 || d.offset >= len(d.entries) {
		result := d.entries[d.offset:]
		d.offset = len(d.entries)
		return result, nil
	}
	end := d.offset + count
	if end > len(d.entries) {
		end = len(d.entries)
	}
	result := d.entries[d.offset:end]
	d.offset = end
	return result, nil
}

type chunk struct {
	id    client_adapter.ID
	start int64
	size  int64
}

type fileReader struct {
	ctx        context.Context
	repo       *client_adapter.Repository
	node       *client_adapter.Node
	chunks     []chunk
	offset     int64
	cacheChunk int
	cacheData  []byte
}

// newFileReader fails when a piece of the file is not in the repository: without the
// piece everything after it would move forward and read as another file's bytes.
func newFileReader(ctx context.Context, repo *client_adapter.Repository, node *client_adapter.Node) (*fileReader, error) {
	reader := &fileReader{ctx: ctx, repo: repo, node: node, cacheChunk: -1}
	err := resticops.WithIndexReload(ctx, repo, func() error {
		reader.chunks = make([]chunk, 0, len(node.Content))
		var start int64
		for _, id := range node.Content {
			size, found := repo.LookupBlobSize(client_adapter.BlobHandle{ID: id, Type: client_adapter.DataBlob})
			if !found {
				return fmt.Errorf("load blob %s: not found in repository", id)
			}
			reader.chunks = append(reader.chunks, chunk{id: id, start: start, size: int64(size)})
			start += int64(size)
		}
		return nil
	})
	if err != nil {
		return nil, err
	}
	return reader, nil
}

func (f *fileReader) Close() error { return nil }

func (f *fileReader) Stat() (os.FileInfo, error) {
	return &fileInfo{name: f.node.Name, size: int64(f.node.Size), mode: f.node.Mode, modTime: f.node.ModTime}, nil
}

func (f *fileReader) Readdir(int) ([]os.FileInfo, error) { return nil, os.ErrInvalid }
func (f *fileReader) Write([]byte) (int, error)          { return 0, os.ErrPermission }

func (f *fileReader) Seek(offset int64, whence int) (int64, error) {
	switch whence {
	case io.SeekStart:
		f.offset = offset
	case io.SeekCurrent:
		f.offset += offset
	case io.SeekEnd:
		f.offset = int64(f.node.Size) + offset
	default:
		return 0, os.ErrInvalid
	}
	if f.offset < 0 {
		f.offset = 0
	}
	return f.offset, nil
}

func (f *fileReader) Read(p []byte) (int, error) {
	if f.offset >= int64(f.node.Size) {
		return 0, io.EOF
	}
	written := 0
	for len(p) > 0 && f.offset < int64(f.node.Size) {
		index := sort.Search(len(f.chunks), func(i int) bool {
			return f.chunks[i].start+f.chunks[i].size > f.offset
		})
		if index >= len(f.chunks) {
			return written, io.EOF
		}
		if f.cacheChunk != index {
			data, err := f.repo.LoadBlob(f.ctx, client_adapter.BlobHandle{ID: f.chunks[index].id, Type: client_adapter.DataBlob}, nil)
			if err != nil {
				return written, err
			}
			f.cacheChunk = index
			f.cacheData = data
		}
		within := f.offset - f.chunks[index].start
		n := copy(p, f.cacheData[within:])
		f.offset += int64(n)
		p = p[n:]
		written += n
		if n == 0 {
			break
		}
	}
	if written == 0 {
		return 0, io.EOF
	}
	return written, nil
}

// OpenNode returns the content of a file node of a snapshot tree. The reader
// seeks, so ranged reads work.
func OpenNode(ctx context.Context, repo *client_adapter.Repository, node *client_adapter.Node) (io.ReadSeekCloser, error) {
	return newFileReader(ctx, repo, node)
}
