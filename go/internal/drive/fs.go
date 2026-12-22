package drive

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/url"
	"os"
	"path"
	"time"

	"golang.org/x/net/webdav"
)

// fileSystem adapts the Locations to x/net/webdav. Virtual folders come from
// the catalog; everything else is a Location handled by Files.
type fileSystem struct{ d *Drive }

var _ webdav.FileSystem = (*fileSystem)(nil)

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
		return err
	}
	if _, err := fsys.d.files.Stat(ctx, child.id); err == nil {
		return os.ErrExist
	}
	return toOSError(fsys.d.files.Mkdir(ctx, child.id))
}

func (fsys *fileSystem) RemoveAll(ctx context.Context, name string) error {
	p, err := fsys.d.writeTarget(ctx, name)
	if err != nil {
		return err
	}
	st, err := fsys.d.files.Stat(ctx, p.id)
	if err != nil {
		return toOSError(err)
	}
	return toOSError(fsys.d.files.Remove(ctx, p.id, st.IsDir))
}

func (fsys *fileSystem) Rename(ctx context.Context, oldName, newName string) error {
	from, err := fsys.d.writeTarget(ctx, oldName)
	if err != nil {
		return err
	}
	to, err := fsys.d.writeTarget(ctx, newName)
	if err != nil {
		return err
	}
	st, err := fsys.d.files.Stat(ctx, from.id)
	if err != nil {
		return toOSError(err)
	}
	return toOSError(fsys.d.files.Move(ctx, from.id, to.id, st.IsDir))
}

func (fsys *fileSystem) Stat(ctx context.Context, name string) (os.FileInfo, error) {
	parts := splitName(name)
	p, err := fsys.d.place(ctx, parts)
	if err != nil {
		return nil, err
	}
	if p.virtual {
		return &fileInfo{name: baseName(parts), dir: true, mode: 0o555, modTime: time.Now()}, nil
	}
	e, err := fsys.d.files.Stat(ctx, p.id)
	if err != nil {
		return nil, toOSError(err)
	}
	return infoOf(e), nil
}

func (fsys *fileSystem) OpenFile(ctx context.Context, name string, flag int, _ os.FileMode) (webdav.File, error) {
	parts := splitName(name)
	if flag&(os.O_WRONLY|os.O_RDWR|os.O_APPEND|os.O_CREATE|os.O_TRUNC) != 0 {
		p, err := fsys.d.writeTarget(ctx, name)
		if err != nil {
			return nil, err
		}
		return newUpload(ctx, fsys.d.files, p.id, baseName(parts)), nil
	}
	p, err := fsys.d.place(ctx, parts)
	if err != nil {
		return nil, err
	}
	if p.virtual {
		infos := make([]os.FileInfo, 0, len(p.names))
		for _, n := range p.names {
			infos = append(infos, &fileInfo{name: n, dir: true, mode: 0o555, modTime: time.Now()})
		}
		return &dirFile{info: &fileInfo{name: baseName(parts), dir: true, mode: 0o555, modTime: time.Now()}, infos: infos}, nil
	}
	e, err := fsys.d.files.Stat(ctx, p.id)
	if err != nil {
		return nil, toOSError(err)
	}
	if e.IsDir {
		entries, err := fsys.d.files.List(ctx, p.id)
		if err != nil {
			return nil, toOSError(err)
		}
		infos := make([]os.FileInfo, 0, len(entries))
		for _, c := range entries {
			infos = append(infos, infoOf(c))
		}
		return &dirFile{info: infoOf(e), infos: infos}, nil
	}
	return &fileReader{ctx: ctx, files: fsys.d.files, id: p.id, info: infoOf(e)}, nil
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

func (f *fileInfo) Name() string       { return f.name }
func (f *fileInfo) Size() int64        { return f.size }
func (f *fileInfo) Mode() os.FileMode  { return f.mode }
func (f *fileInfo) ModTime() time.Time { return f.modTime }
func (f *fileInfo) IsDir() bool        { return f.dir }
func (f *fileInfo) Sys() any           { return nil }

// dirFile is an open folder: its entries come from one listing.
type dirFile struct {
	info  os.FileInfo
	infos []os.FileInfo
	pos   int
}

func (d *dirFile) Close() error                   { return nil }
func (d *dirFile) Read([]byte) (int, error)       { return 0, os.ErrInvalid }
func (d *dirFile) Write([]byte) (int, error)      { return 0, os.ErrPermission }
func (d *dirFile) Seek(int64, int) (int64, error) { return 0, os.ErrInvalid }
func (d *dirFile) Stat() (os.FileInfo, error)     { return d.info, nil }

func (d *dirFile) Readdir(count int) ([]os.FileInfo, error) {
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
	ctx   context.Context
	files Files
	id    string
	info  *fileInfo
	rc    io.ReadCloser
	pos   int64
}

func (f *fileReader) Close() error {
	if f.rc != nil {
		return f.rc.Close()
	}
	return nil
}

func (f *fileReader) Read(p []byte) (int, error) {
	if f.rc == nil {
		rc, err := f.files.Open(f.ctx, f.id, f.pos)
		if err != nil {
			return 0, toOSError(err)
		}
		f.rc = rc
	}
	n, err := f.rc.Read(p)
	f.pos += int64(n)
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

// upload streams a PUT body into Files.Create. The write runs while the
// request body arrives; Close waits for it and returns its error.
type upload struct {
	pw   *io.PipeWriter
	done chan error
	name string
	n    int64
}

func newUpload(ctx context.Context, files Files, id, name string) *upload {
	pr, pw := io.Pipe()
	u := &upload{pw: pw, done: make(chan error, 1), name: name}
	go func() {
		err := files.Create(ctx, id, pr)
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

func (u *upload) Close() error {
	u.pw.Close()
	return toOSError(<-u.done)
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
	h := &webdav.Handler{
		Prefix:     "/",
		FileSystem: &fileSystem{d: d},
		LockSystem: webdav.NewMemLS(),
	}
	return gateWrites(d, h)
}

// gateWrites answers 403 to a write the drive refuses, before WebDAV runs.
// x/net/webdav reports every failed open as 404, which would hide a refused
// write behind "not found".
func gateWrites(d *Drive, next http.Handler) http.Handler {
	return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		targets := []string{}
		switch r.Method {
		case "PUT", "MKCOL", "DELETE", "PROPPATCH", "LOCK", "UNLOCK":
			targets = append(targets, r.URL.Path)
		case "MOVE", "COPY":
			targets = append(targets, r.URL.Path)
			if dest, err := url.Parse(r.Header.Get("Destination")); err == nil && dest.Path != "" {
				targets = append(targets, dest.Path)
			}
		}
		for _, name := range targets {
			if _, err := d.writeTarget(r.Context(), name); errors.Is(err, os.ErrPermission) {
				http.Error(w, "forbidden", http.StatusForbidden)
				return
			}
		}
		next.ServeHTTP(w, r)
	})
}
