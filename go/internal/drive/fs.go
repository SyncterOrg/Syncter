package drive

import (
	"context"
	"errors"
	"io"
	"mime"
	"net/http"
	"net/url"
	"os"
	"path"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"golang.org/x/net/webdav"
)

// fileSystem adapts the Locations to x/net/webdav. Virtual folders come from
// the catalog; everything else is a Location handled by Files.
type fileSystem struct{ d *Drive }

var _ webdav.FileSystem = (*fileSystem)(nil)

// request is what the calls x/net/webdav makes for one HTTP request share. The
// handler's own rules lose data on a storage that fails or ignores letter
// case, so the file system has to know which request a call belongs to.
type request struct {
	method string
	// failed is set when the storage did not answer. The person's app then gets
	// 503 and tries again, instead of "not found".
	failed bool
	// target is the Destination of a MOVE or COPY. respell is set when it is the
	// moved file itself in another letter case, and replace when an item there
	// has to go once the moved one is in place.
	target  string
	respell bool
	replace bool
	// body is where the bytes of an upload come from: the PUT body, or the file
	// a COPY reads. It is nil when a LOCK creates an empty file.
	body interface{ complete() bool }
	// seen holds the entries a PROPFIND has listed, so that the lookups that
	// follow for each of them ask the storage nothing.
	seen   map[string]*fileInfo
	listed map[string][]os.FileInfo
}

type requestKey struct{}

// requestOf returns the request ctx belongs to; a call outside one gets an
// empty request of its own.
func requestOf(ctx context.Context) *request {
	if req, ok := ctx.Value(requestKey{}).(*request); ok {
		return req
	}
	return &request{}
}

// fail maps err for the WebDAV handler and notes a storage that did not answer.
func fail(ctx context.Context, err error) error {
	err = toOSError(err)
	if err != nil && !errors.Is(err, os.ErrNotExist) && !errors.Is(err, os.ErrPermission) && !errors.Is(err, os.ErrExist) {
		requestOf(ctx).failed = true
	}
	return err
}

// key is a WebDAV path in one spelling, for the entries a request has seen.
func key(parts []string) string { return strings.Join(parts, "/") }

// writeTarget resolves the place a write names. A write needs a Location as
// its parent: the drive's own folders and the backups are read-only here, and
// Files refuses them again.
func (d *Drive) writeTarget(ctx context.Context, name string) (place, error) {
	parts := splitName(name)
	if len(parts) < 2 || parts[0] == topBackups {
		return place{}, os.ErrPermission
	}
	parent, err := d.place(ctx, parts[:len(parts)-1])
	if err != nil {
		return place{}, err
	}
	if parent.virtual {
		return place{}, os.ErrPermission
	}
	child, err := d.place(ctx, parts)
	if err != nil {
		return place{}, err
	}
	if child.virtual {
		return place{}, os.ErrPermission
	}
	return child, nil
}

func (fsys *fileSystem) Mkdir(ctx context.Context, name string, _ os.FileMode) error {
	child, err := fsys.d.writeTarget(ctx, name)
	if err != nil {
		return fail(ctx, err)
	}
	if _, err := fsys.d.files.Stat(ctx, child.id); err == nil {
		return os.ErrExist
	} else if err := fail(ctx, err); !errors.Is(err, os.ErrNotExist) {
		return err
	}
	return fail(ctx, fsys.d.files.Mkdir(ctx, child.id))
}

// RemoveAll deletes an item for a DELETE. A MOVE or COPY calls it to clear its
// target first; there the old item stays until the new one is in its place.
func (fsys *fileSystem) RemoveAll(ctx context.Context, name string) error {
	req := requestOf(ctx)
	if req.method == "MOVE" {
		req.replace = true
		return nil
	}
	p, err := fsys.d.writeTarget(ctx, name)
	if err != nil {
		return fail(ctx, err)
	}
	st, err := fsys.d.files.Stat(ctx, p.id)
	if err != nil {
		return fail(ctx, err)
	}
	if req.method == "COPY" && req.body != nil && !st.IsDir {
		return nil // Create replaces the file when the copy is complete
	}
	return fail(ctx, fsys.d.files.Remove(ctx, p.id, st.IsDir))
}

func (fsys *fileSystem) Rename(ctx context.Context, oldName, newName string) error {
	from, err := fsys.d.writeTarget(ctx, oldName)
	if err != nil {
		return fail(ctx, err)
	}
	to, err := fsys.d.writeTarget(ctx, newName)
	if err != nil {
		return fail(ctx, err)
	}
	if requestOf(ctx).replace {
		return fail(ctx, fsys.d.files.Replace(ctx, from.id, to.id))
	}
	st, err := fsys.d.files.Stat(ctx, from.id)
	if err != nil {
		return fail(ctx, err)
	}
	return fail(ctx, fsys.d.files.Move(ctx, from.id, to.id, st.IsDir))
}

// look returns what a WebDAV path names and its Location ID, which is empty
// for a virtual folder and for an entry the request's listing already gave.
func (fsys *fileSystem) look(ctx context.Context, name string) (*fileInfo, string, error) {
	parts := splitName(name)
	if info := requestOf(ctx).seen[key(parts)]; info != nil {
		return info, "", nil
	}
	p, err := fsys.d.place(ctx, parts)
	if err != nil {
		return nil, "", fail(ctx, err)
	}
	if p.virtual {
		return virtualInfo(baseName(parts)), "", nil
	}
	e, err := fsys.d.files.Stat(ctx, p.id)
	if err != nil {
		return nil, "", fail(ctx, err)
	}
	return infoOf(e), p.id, nil
}

// list returns the entries of a folder and remembers them for the request.
func (fsys *fileSystem) list(ctx context.Context, name string) ([]os.FileInfo, error) {
	req, parts := requestOf(ctx), splitName(name)
	if infos, ok := req.listed[key(parts)]; ok {
		return infos, nil
	}
	p, err := fsys.d.place(ctx, parts)
	if err != nil {
		return nil, fail(ctx, err)
	}
	var found []*fileInfo
	if p.virtual {
		for _, n := range p.names {
			found = append(found, virtualInfo(n))
		}
	} else {
		entries, err := fsys.d.files.List(ctx, p.id)
		if err != nil {
			return nil, fail(ctx, err)
		}
		for _, e := range entries {
			found = append(found, infoOf(e))
		}
	}
	infos := make([]os.FileInfo, len(found))
	for i, info := range found {
		infos[i] = info
		if req.seen != nil {
			req.seen[key(append(parts[:len(parts):len(parts)], info.name))] = info
		}
	}
	if req.listed != nil {
		req.listed[key(parts)] = infos
	}
	return infos, nil
}

func (fsys *fileSystem) Stat(ctx context.Context, name string) (os.FileInfo, error) {
	if req := requestOf(ctx); req.respell && key(splitName(name)) == req.target {
		return nil, os.ErrNotExist // the target is the moved file: nothing is in the way
	}
	info, _, err := fsys.look(ctx, name)
	if err != nil {
		return nil, err
	}
	return info, nil
}

func (fsys *fileSystem) OpenFile(ctx context.Context, name string, flag int, _ os.FileMode) (webdav.File, error) {
	req, parts := requestOf(ctx), splitName(name)
	if flag&(os.O_WRONLY|os.O_RDWR|os.O_APPEND|os.O_CREATE|os.O_TRUNC) != 0 {
		if req.method == "LOCK" && req.failed {
			return nil, errNoAnswer // the lookup failed: the file may be there, so do not empty it
		}
		p, err := fsys.d.writeTarget(ctx, name)
		if err != nil {
			return nil, fail(ctx, err)
		}
		return newUpload(ctx, fsys.d.files, p.id, baseName(parts), req.body), nil
	}
	info, id, err := fsys.look(ctx, name)
	if err != nil {
		return nil, err
	}
	if info.dir {
		if req.method == "COPY" {
			req.body = nil
		}
		return &dirFile{info: info, list: func() ([]os.FileInfo, error) { return fsys.list(ctx, name) }}, nil
	}
	f := &fileReader{ctx: ctx, fsys: fsys, name: name, id: id, info: info}
	if req.method == "COPY" {
		req.body = f
	}
	return f, nil
}

// baseName is the last path part, or "/" for the root.
func baseName(parts []string) string {
	if len(parts) == 0 {
		return "/"
	}
	return path.Base(parts[len(parts)-1])
}

// fileInfo is os.FileInfo for drive entries.
type fileInfo struct {
	name    string
	size    int64
	mode    os.FileMode
	modTime time.Time
	dir     bool
}

func infoOf(e Entry) *fileInfo {
	mode := os.FileMode(0o644)
	if e.IsDir {
		mode = 0o755
	}
	return &fileInfo{name: e.Name, size: e.Size, mode: mode, modTime: e.ModTime, dir: e.IsDir}
}

// virtualInfo describes a folder the drive makes up.
func virtualInfo(name string) *fileInfo {
	return &fileInfo{name: name, dir: true, mode: 0o555, modTime: time.Now()}
}

// ContentType comes from the name, so a listing never opens a file to guess it.
func (f *fileInfo) ContentType(context.Context) (string, error) { return contentType(f.name), nil }

func contentType(name string) string {
	if t := mime.TypeByExtension(path.Ext(name)); t != "" {
		return t
	}
	return "application/octet-stream"
}

func (f *fileInfo) Name() string       { return f.name }
func (f *fileInfo) Size() int64        { return f.size }
func (f *fileInfo) Mode() os.FileMode  { return f.mode }
func (f *fileInfo) ModTime() time.Time { return f.modTime }
func (f *fileInfo) IsDir() bool        { return f.dir }
func (f *fileInfo) Sys() any           { return nil }

// dirFile is an open folder. x/net/webdav opens folders it does not list, so
// the listing waits until its entries are read.
type dirFile struct {
	info  os.FileInfo
	list  func() ([]os.FileInfo, error)
	infos []os.FileInfo
	read  bool
	pos   int
}

func (d *dirFile) Close() error                   { return nil }
func (d *dirFile) Read([]byte) (int, error)       { return 0, os.ErrInvalid }
func (d *dirFile) Write([]byte) (int, error)      { return 0, os.ErrPermission }
func (d *dirFile) Seek(int64, int) (int64, error) { return 0, os.ErrInvalid }
func (d *dirFile) Stat() (os.FileInfo, error)     { return d.info, nil }

func (d *dirFile) Readdir(count int) ([]os.FileInfo, error) {
	if !d.read {
		infos, err := d.list()
		if err != nil {
			return nil, err
		}
		d.infos, d.read = infos, true
	}
	rest := d.infos[d.pos:]
	if count <= 0 {
		d.pos = len(d.infos)
		return rest, nil
	}
	if len(rest) == 0 {
		return nil, io.EOF
	}
	if count > len(rest) {
		count = len(rest)
	}
	d.pos += count
	return rest[:count], nil
}

// fileReader reads a file. It opens the content at the current offset, so
// a Seek (a ranged GET) reopens it there.
type fileReader struct {
	ctx  context.Context
	fsys *fileSystem
	name string
	id   string // Location ID; looked up at the first read when empty
	info *fileInfo
	rc   io.ReadCloser
	pos  int64
	eof  bool
}

// complete reports whether the content was read to its end.
func (f *fileReader) complete() bool { return f.eof }

func (f *fileReader) Close() error {
	if f.rc != nil {
		return f.rc.Close()
	}
	return nil
}

func (f *fileReader) Read(p []byte) (int, error) {
	if f.rc == nil {
		if f.id == "" {
			p, err := f.fsys.d.place(f.ctx, splitName(f.name))
			if err != nil {
				return 0, fail(f.ctx, err)
			}
			f.id = p.id
		}
		rc, err := f.fsys.d.files.Open(f.ctx, f.id, f.pos)
		if err != nil {
			return 0, fail(f.ctx, err)
		}
		f.rc = rc
	}
	n, err := f.rc.Read(p)
	f.pos += int64(n)
	f.eof = err == io.EOF
	return n, err
}

func (f *fileReader) Seek(offset int64, whence int) (int64, error) {
	var next int64
	switch whence {
	case io.SeekStart:
		next = offset
	case io.SeekCurrent:
		next = f.pos + offset
	case io.SeekEnd:
		next = f.info.size + offset
	default:
		return 0, os.ErrInvalid
	}
	if next < 0 {
		return 0, os.ErrInvalid
	}
	if next != f.pos && f.rc != nil {
		f.rc.Close()
		f.rc = nil
	}
	f.pos = next
	return next, nil
}

func (f *fileReader) Readdir(int) ([]os.FileInfo, error) { return nil, os.ErrInvalid }
func (f *fileReader) Stat() (os.FileInfo, error)         { return f.info, nil }
func (f *fileReader) Write([]byte) (int, error)          { return 0, os.ErrPermission }

// errIncomplete ends an upload whose bytes did not all arrive.
var errIncomplete = errors.New("the content did not arrive in full")

// errNoAnswer stops a write that would follow a failed lookup.
var errNoAnswer = errors.New("the storage did not answer")

// bodyReader notes whether a request body arrived in full.
type bodyReader struct {
	io.ReadCloser
	eof bool
}

func (b *bodyReader) Read(p []byte) (int, error) {
	n, err := b.ReadCloser.Read(p)
	b.eof = b.eof || err == io.EOF
	return n, err
}

func (b *bodyReader) complete() bool { return b.eof }

// upload streams a PUT body, or the file a COPY reads, into Files.Create. The
// write runs while the bytes arrive; Close waits for it and returns its error.
type upload struct {
	ctx  context.Context
	pw   *io.PipeWriter
	done chan error
	name string
	n    int64
	body interface{ complete() bool }
}

func newUpload(ctx context.Context, files Files, id, name string, body interface{ complete() bool }) *upload {
	pr, pw := io.Pipe()
	u := &upload{ctx: ctx, pw: pw, done: make(chan error, 1), name: name, body: body}
	go func() {
		err := func() (err error) {
			defer crash.Catch("drive upload", &err)
			return files.Create(ctx, id, pr)
		}()
		// A failed create must unblock the writer, or the request hangs.
		pr.CloseWithError(err)
		u.done <- err
	}()
	return u
}

func (u *upload) Write(p []byte) (int, error) {
	n, err := u.pw.Write(p)
	u.n += int64(n)
	return n, err
}

// Close ends the upload. x/net/webdav closes it the same way after a body that
// was cut off, so the pipe ends with an error then and Create keeps the old file.
func (u *upload) Close() error {
	if u.body != nil && !u.body.complete() {
		u.pw.CloseWithError(errIncomplete)
		<-u.done
		return errIncomplete
	}
	u.pw.Close()
	return fail(u.ctx, <-u.done)
}

func (u *upload) Read([]byte) (int, error)       { return 0, os.ErrInvalid }
func (u *upload) Seek(int64, int) (int64, error) { return 0, os.ErrInvalid }
func (u *upload) Readdir(int) ([]os.FileInfo, error) {
	return nil, os.ErrInvalid
}

// Stat reports the file as written so far; WebDAV reads it before Close.
func (u *upload) Stat() (os.FileInfo, error) {
	return &fileInfo{name: u.name, size: u.n, mode: 0o644, modTime: time.Now()}, nil
}

// fileHandler is the WebDAV handler over the file system; the server wraps it
// in authentication.
func fileHandler(d *Drive) http.Handler {
	fsys, locks := &fileSystem{d: d}, webdav.NewMemLS()
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		req := &request{method: r.Method}
		r = r.WithContext(context.WithValue(r.Context(), requestKey{}, req))
		prefix := prefixOf(r.Context())
		name := strings.TrimPrefix(r.URL.Path, prefix)
		if u, err := url.Parse(r.Header.Get("Destination")); err == nil && u.Path != "" {
			req.target = key(splitName(strings.TrimPrefix(u.Path, prefix)))
		}
		if status := fsys.prepare(r.Context(), r, name); status != 0 {
			http.Error(w, http.StatusText(status), status)
			return
		}
		switch r.Method {
		case "PUT":
			body := &bodyReader{ReadCloser: r.Body}
			r.Body, req.body = body, body
		case "GET", "HEAD":
			w.Header().Set("Content-Type", contentType(name))
		}
		// The folder a client mounted is part of every address in the answers.
		h := &webdav.Handler{Prefix: prefix, FileSystem: fsys, LockSystem: locks}
		h.ServeHTTP(&answer{ResponseWriter: w, req: req}, r)
	})
}

// answer turns the status of a request whose storage did not answer into 503.
// x/net/webdav reports such a failure as 404, 405 or 403, and a client takes
// those as the truth about the file.
type answer struct {
	http.ResponseWriter
	req *request
}

func (a *answer) WriteHeader(status int) {
	if status >= http.StatusBadRequest {
		a.Header().Del("Content-Type")
		if a.req.failed {
			status = http.StatusServiceUnavailable
		}
	}
	a.ResponseWriter.WriteHeader(status)
}

// prepare runs the checks x/net/webdav lacks before it handles a request, and
// returns the status to answer with, or 0 to go on.
func (fsys *fileSystem) prepare(ctx context.Context, r *http.Request, name string) int {
	d, req := fsys.d, requestOf(ctx)
	var writes []string
	switch r.Method {
	case "PUT", "MKCOL", "DELETE", "PROPPATCH", "LOCK", "UNLOCK":
		writes = []string{name}
	case "MOVE":
		writes = []string{name}
	case "PROPFIND":
		req.seen, req.listed = map[string]*fileInfo{}, map[string][]os.FileInfo{}
		return fsys.preload(ctx, name, r.Header.Get("Depth") != "0")
	}
	if (r.Method == "MOVE" || r.Method == "COPY") && req.target != "" {
		writes = append(writes, req.target)
	}
	// x/net/webdav reports every failed open as 404, which would hide a refused
	// write behind "not found".
	for _, w := range writes {
		if _, err := d.writeTarget(ctx, w); errors.Is(err, os.ErrPermission) {
			return http.StatusForbidden
		}
	}
	if (r.Method == "MOVE" || r.Method == "COPY") && req.target != "" {
		return fsys.checkTarget(ctx, r.Method, splitName(name), splitName(req.target))
	}
	return 0
}

// preload reads the entry a PROPFIND asks for, and its children, before the
// answer starts. An error after that would show an empty folder as the truth.
func (fsys *fileSystem) preload(ctx context.Context, name string, children bool) int {
	info, _, err := fsys.look(ctx, name)
	if err == nil {
		requestOf(ctx).seen[key(splitName(name))] = info
		if info.dir && children {
			_, err = fsys.list(ctx, name)
		}
	}
	switch {
	case err == nil:
		return 0
	case errors.Is(err, os.ErrNotExist):
		return http.StatusNotFound
	case errors.Is(err, os.ErrPermission):
		return http.StatusForbidden
	}
	return http.StatusServiceUnavailable
}

// checkTarget compares the two items of a MOVE or COPY. x/net/webdav compares
// only the text of the paths and clears the target first, which would delete
// the source when both name one item. A rename that changes only the letter
// case goes on.
func (fsys *fileSystem) checkTarget(ctx context.Context, method string, src, dst []string) int {
	from, err := fsys.d.place(ctx, src)
	if err != nil || from.virtual {
		return 0 // the handler reports a missing source
	}
	to, err := fsys.d.place(ctx, dst)
	if err != nil {
		return 0
	}
	if len(dst) > len(src) && key(dst[:len(src)]) == key(src) {
		return http.StatusForbidden // into itself
	}
	if !fsys.d.files.Same(ctx, from.id, to.id) {
		return 0
	}
	if method == "MOVE" && baseName(src) != baseName(dst) && strings.EqualFold(baseName(src), baseName(dst)) {
		requestOf(ctx).respell = true
		return 0
	}
	return http.StatusForbidden
}
