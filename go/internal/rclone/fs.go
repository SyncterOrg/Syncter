package rclone

import (
	"context"
	"fmt"
	"os"
	"path/filepath"
	"runtime"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/rclone/rclone/fs"
	fsconfig "github.com/rclone/rclone/fs/config"
	rclonelog "github.com/rclone/rclone/fs/log"
)

// RcloneFS wraps rclone's fs.Fs with context management
type RcloneFS struct {
	fs.Fs  // Embedded interface
	ctx    context.Context
	remote string // "b2backup", "s3backup", etc.
	path   string // "mybucket/restic", "mybucket/path", etc.
	// remoteType is the rclone backend type ("s3", "sftp", "local", ...).
	remoteType string
}

// RemoteType returns the rclone backend type of a configured remote ("local"
// for local paths).
func RemoteType(remoteName string) string {
	if remoteName == "" || remoteName == "local" {
		return "local"
	}
	t, _ := fsconfig.FileGetValue(remoteName, "type")
	return t
}

// BackendType is RemoteType seen through single-remote wrappers (crypt,
// alias, chunker, compress, hasher) to the backend that stores the data. Folder sync wraps encrypted destinations in a crypt remote; the
// storage behind it decides how many parallel requests it takes.
func BackendType(remoteName string) string {
	for range 8 { // a wrapper can wrap a wrapper; bound the walk
		t := RemoteType(remoteName)
		switch t {
		case "crypt", "alias", "chunker", "compress", "hasher":
		default:
			return t
		}
		inner, _ := fsconfig.FileGetValue(remoteName, "remote")
		name, _, found := strings.Cut(inner, ":")
		if !found || name == "" {
			return "local" // a plain path: the wrapper stores on local disk
		}
		if strings.HasPrefix(name, ":") || strings.Contains(name, ",") {
			return t // an inline backend spec; not worth parsing here
		}
		remoteName = name
	}
	return RemoteType(remoteName)
}

// SessionBased reports backends reached over one long-lived connection per
// stream (local disk, SFTP, SMB, FTP). Extra parallel streams there cost a
// handshake each, and rclone already pipelines their reads, so only
// HTTP-based remotes (object stores, cloud drives, WebDAV) get them.
func SessionBased(remoteType string) bool {
	switch remoteType {
	case "local", "sftp", "smb", "ftp":
		return true
	}
	return false
}

// ObjectStore reports S3-style object stores, which take many parallel
// requests without throttling.
func ObjectStore(remoteType string) bool {
	switch remoteType {
	case "s3", "b2", "azureblob", "googlecloudstorage", "swift":
		return true
	}
	return false
}

func init() {
	// Bound the memory multipart uploads may buffer in total (each S3
	// multipart upload holds 4 x 5 MiB). Folder sync runs up to 64 transfers
	// at once; without a cap, 64 large files would buffer 1.3 GB. rclone reads
	// this once, when its buffer pool is first used.
	limit := fs.SizeSuffix(256 << 20)
	if runtime.GOOS == "android" || runtime.GOOS == "ios" {
		limit = 64 << 20
	}
	fs.GetConfig(context.Background()).MaxBufferMemory = limit

	// Developer switch for rclone's own log (throttling, retries), e.g.
	// SYNCTER_RCLONE_LOG_LEVEL=DEBUG for tool/perf/app_perf.sh --rclone-log.
	// Off by default: rclone logs paths and remote names.
	if level := os.Getenv("SYNCTER_RCLONE_LOG_LEVEL"); level != "" {
		var l fs.LogLevel
		if err := l.Set(level); err == nil {
			fs.GetConfig(context.Background()).LogLevel = l
			// rclone's own slog handler filters by level too.
			rclonelog.Handler.SetLevel(fs.LogLevelToSlog(l))
		}
	}
}

// NewRcloneFS creates filesystem from rclone remote
func NewRcloneFS(ctx context.Context, remoteName, path string) (*RcloneFS, error) {
	return newRcloneFS(ctx, remoteName, path, false)
}

// NewRepositoryFS is NewRcloneFS tuned for a restic repository, which writes
// one file at a time and waits for each (locks, index, snapshots).
func NewRepositoryFS(ctx context.Context, remoteName, path string) (*RcloneFS, error) {
	return newRcloneFS(ctx, remoteName, path, true)
}

func newRcloneFS(ctx context.Context, remoteName, path string, repository bool) (*RcloneFS, error) {
	startedAt := time.Now()
	// remoteName example: "b2backup" (configured in rclone config), or "local" / "" for local fs
	// path example: "mybucket/restic-backups" or "/home/user/backups"

	// Build the rclone fs path.
	// For local paths use the inline-config syntax ":local:path" so rclone uses
	// the built-in local backend rather than looking for a remote named "local"
	// in the config file (which would fail with "didn't find section in config").
	var fsPath string
	if remoteName == "" || remoteName == "local" {
		fsPath = ":local:" + path
		remoteName = "local" // normalise for storage
	} else {
		fsPath = remoteName + ":" + path
		switch RemoteType(remoteName) {
		case "s3":
			// Skip the HEAD rclone sends after every upload: one round trip
			// per file (~130 ms on R2). rclone still checks the ETag (MD5)
			// returned for single-part uploads, and restic verifies every
			// file it reads; restic's own S3 backend never sends this HEAD.
			// The trailing slash marks the root as a directory, which skips
			// the HEAD rclone sends on connect to check for a file there.
			fsPath = remoteName + ",no_head=true:" + strings.TrimSuffix(path, "/") + "/"
		case "sftp":
			if repository {
				// restic never reads modification times; setting one costs
				// a Chtimes and a stat per uploaded file. Folder sync keeps
				// it: it compares modification times.
				fsPath = remoteName + ",set_modtime=false:" + path
			}
		case "dropbox":
			if repository {
				// Dropbox batches uploads and commits a batch only when it is
				// full or idle for 500 ms, so every lock, index and snapshot
				// upload would wait 500 ms. Folder sync keeps batching: it
				// uploads many files at once.
				fsPath = remoteName + ",batch_mode=off:" + path
			}
		case "crypt":
			// rclone keeps the storage below an encryption remote open and
			// gives it to the next user, with the settings of the first. A
			// listing that takes the storage's own times opens one of its own,
			// or a sync run after it would compare those times. The description
			// makes it another storage for rclone; override. alone does not.
			if fs.GetConfig(ctx).UseServerModTime {
				inner, _ := fsconfig.FileGetValue(remoteName, "remote")
				if name, below, _ := strings.Cut(inner, ":"); RemoteType(name) != "" && name != "" {
					inner = name + ",description=listing,override.use_server_modtime=true:" + below
					fsPath = remoteName + `,remote="` + strings.ReplaceAll(inner, `"`, `""`) + `":` + path
				}
				var ci *fs.ConfigInfo
				ctx, ci = fs.AddConfig(ctx)
				ci.UseServerModTime = false
			}
		}
	}

	debuglog.Printf("[DEBUG NewRcloneFS] remoteName=%q path=%q fsPath=%q", remoteName, path, fsPath)

	// Keep directory traversal optimized without exposing legacy tuning names.
	newCtx, ci := fs.AddConfig(ctx)
	ci.UseListR = true
	ctx = newCtx

	fsInstance, err := fs.NewFs(ctx, fsPath)
	if err != nil {
		debuglog.Printf("[DEBUG NewRcloneFS] fs.NewFs ERROR: %v", err)
		return nil, fmt.Errorf("failed to create fs from remote %s:%s: %w",
			remoteName, path, err)
	}
	debuglog.Printf("[DEBUG NewRcloneFS] fs.NewFs OK: %s", fsInstance.String())
	debuglog.Printf("[DEBUG NewRcloneFS] elapsed=%dms remoteName=%q path=%q", time.Since(startedAt).Milliseconds(), remoteName, path)

	// Step 3: Wrap and return
	return &RcloneFS{
		Fs:         fsInstance,
		ctx:        ctx,
		remote:     remoteName,
		path:       path,
		remoteType: RemoteType(remoteName),
	}, nil
}

// Type returns the rclone backend type ("s3", "sftp", "local", ...).
func (rfs *RcloneFS) Type() string {
	return rfs.remoteType
}

// LocalPath returns the operating system path of name when the storage is a
// local folder.
func (rfs *RcloneFS) LocalPath(name string) (string, bool) {
	if rfs.remoteType != "local" || rfs.path == "" {
		return "", false
	}
	return filepath.Join(rfs.path, filepath.FromSlash(name)), true
}

// Context returns the context associated with this FS
func (rfs *RcloneFS) Context() context.Context {
	return rfs.ctx
}

// OpContext returns a context that is cancelled with ctx but carries this
// filesystem's rclone configuration (set up via fs.AddConfig in NewRcloneFS).
// Use it for every operation so callers can cancel transfers.
func (rfs *RcloneFS) OpContext(ctx context.Context) context.Context {
	if ctx == nil {
		return rfs.ctx
	}
	return fs.CopyConfig(ctx, rfs.ctx)
}

// FullPath returns the full remote path
func (rfs *RcloneFS) FullPath() string {
	return rfs.remote + ":" + rfs.path
}
