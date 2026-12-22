// Package session connects the shared engine to the app's repositories and
// cloud remotes the way the Flutter app does: rclone configs come from the
// database, an expiring cloud sign-in is refreshed first, and repository
// passwords come from the vault. The syncter CLI and daemon both use it.
package session

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/oauthrefresh"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// Warnf reports a problem that does not stop the operation, such as a cloud
// sign-in that could not be refreshed. The CLI prints it; tests ignore it.
var Warnf = func(format string, args ...any) {}

// EngineError is a failed engine envelope. Error() appends the machine code
// so a terminal message stays actionable without hiding the cause.
type EngineError struct {
	Code     string
	Message  string
	ExitCode int
}

func (e *EngineError) Error() string {
	if e.Code != "" {
		return e.Message + " (" + e.Code + ")"
	}
	return e.Message
}

type envelope struct {
	Success  bool            `json:"success"`
	ExitCode int             `json:"exit_code"`
	Data     json.RawMessage `json:"data"`
	Error    string          `json:"error"`
	Code     string          `json:"code"`
}

// ParseEnvelope decodes an engine response. On success it returns the data
// payload; on failure an *EngineError with the code, message and exit code.
// Invalid JSON maps to code BAD_RESPONSE.
func ParseEnvelope(raw string) (json.RawMessage, error) {
	var env envelope
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		return nil, &EngineError{
			Code:    "BAD_RESPONSE",
			Message: "invalid engine response: " + err.Error(),
		}
	}
	if !env.Success {
		msg := env.Error
		if msg == "" {
			msg = "operation failed"
		}
		return nil, &EngineError{Code: env.Code, Message: msg, ExitCode: env.ExitCode}
	}
	return env.Data, nil
}

// MustJSON marshals v, panicking on error: inputs are our own values.
func MustJSON(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return string(b)
}

var (
	configureOnce sync.Once
	configureMu   sync.Mutex
	configureDone bool
	configureErr  error
)

func applyConfigure(cacheDir, tempDir string) error {
	if cacheDir == "" {
		cacheDir = filepath.Join(appdirs.CacheDir(), "restic")
	}
	if tempDir == "" {
		tempDir = filepath.Join(os.TempDir(), "syncter-restic")
	}
	_, err := ParseEnvelope(engine.SyncterConfigure(MustJSON(map[string]any{
		"cache_dir":     cacheDir,
		"temp_dir":      tempDir,
		"debug_logging": false,
	})))
	return err
}

// ConfigurePaths applies explicit cache/temp engine directories. Passing
// empty values uses the platform defaults. It is safe to call again when the
// app supplies its own directories.
func ConfigurePaths(cacheDir, tempDir string) error {
	err := applyConfigure(cacheDir, tempDir)
	if cacheDir != "" || tempDir != "" {
		configureMu.Lock()
		configureDone = true
		configureErr = err
		configureMu.Unlock()
	}
	return err
}

// Configure applies the process-wide engine settings exactly once with the
// platform defaults, unless ConfigurePaths already supplied explicit dirs.
func Configure() error {
	configureOnce.Do(func() {
		configureMu.Lock()
		defer configureMu.Unlock()
		if configureDone {
			return
		}
		configureErr = applyConfigure("", "")
		configureDone = true
	})
	configureMu.Lock()
	err := configureErr
	configureMu.Unlock()
	return err
}

// EffectiveRemote mirrors the Dart app: an explicit remote name wins, local
// repositories have none, otherwise the repository type names the remote.
func EffectiveRemote(r store.Repository) string {
	if r.RemoteName != "" {
		return r.RemoteName
	}
	if r.Type == "local" || r.Type == "" {
		return ""
	}
	return r.Type
}

// RemoteOrLocal maps an empty remote to the engine's local name.
func RemoteOrLocal(remote string) string {
	if remote == "" {
		return "local"
	}
	return remote
}

// ConfigMap decodes a stored rclone config JSON object into strings. Null
// values are dropped; other non-strings are re-encoded (true => "true").
func ConfigMap(raw string) (map[string]string, error) {
	var obj map[string]any
	if err := json.Unmarshal([]byte(raw), &obj); err != nil {
		return nil, fmt.Errorf("rclone config is not a JSON object: %w", err)
	}
	out := make(map[string]string, len(obj))
	for key, value := range obj {
		if value == nil {
			continue
		}
		if s, ok := value.(string); ok {
			out[key] = s
			continue
		}
		b, err := json.Marshal(value)
		if err != nil {
			return nil, fmt.Errorf("rclone config key %q: %w", key, err)
		}
		out[key] = string(b)
	}
	return out, nil
}

// RegisterRow registers the storage of a database row under name. The row keeps
// the token of its stored login and the fields that are no secret; the login
// itself is in the key store. renew asks for a new cloud sign-in in any case.
func RegisterRow(v *vault.Vault, name string, cfg map[string]string, renew bool) error {
	_, err := engine.StoredLoginRemote(v, name, strings.TrimSpace(cfg["loginToken"]), renew)
	return engineError(err)
}

// engineError gives a failed key or login lookup the type of every other engine
// failure, so callers find its code in one place.
func engineError(err error) error {
	var ae *engine.AccessError
	if errors.As(err, &ae) {
		return &EngineError{Code: ae.Code, Message: ae.Message}
	}
	return err
}

// ServerURL is the Syncter server that refreshes cloud sign-ins:
// SYNCTER_SERVER_URL, else the app's saved server, else the app's default.
func ServerURL(st *store.Store) string {
	if v := strings.TrimSpace(os.Getenv("SYNCTER_SERVER_URL")); v != "" {
		return v
	}
	if st != nil {
		if v, err := st.ServerURL(); err == nil && strings.TrimSpace(v) != "" {
			return strings.TrimSpace(v)
		}
	}
	return store.DefaultServerURL
}

// FreshConfig returns a login that is not stored yet with an expiring cloud
// sign-in refreshed. A failed refresh is only a warning: the old token may still
// work, exactly as in the app.
func FreshConfig(ctx context.Context, st *store.Store, cfg map[string]string) map[string]string {
	if !oauthrefresh.NeedsRefresh(cfg, time.Now()) {
		return cfg
	}
	server, accountToken := ServerURL(st), ""
	if url, token := engine.OAuthServer(); token != "" && url == server {
		accountToken = token
	}
	fresh, err := oauthrefresh.Refresh(ctx, nil, server, accountToken, cfg)
	if err != nil {
		Warnf("cloud sign-in could not be refreshed: %v", err)
		return cfg
	}
	return fresh
}

// IsAuthExpired mirrors the app's check for an expired cloud sign-in.
func IsAuthExpired(err error) bool {
	var ee *EngineError
	if !errors.As(err, &ee) {
		return false
	}
	if ee.Code == "REMOTE_AUTH_EXPIRED" {
		return true
	}
	msg := strings.ToLower(ee.Message)
	for _, s := range []string{"invalid_grant", "token expired", "couldn't fetch token", "could not fetch token", "config reconnect"} {
		if strings.Contains(msg, s) {
			return true
		}
	}
	return false
}

// Repo is a repository the engine is connected to.
type Repo struct {
	Repo     store.Repository
	Remote   string
	Password string
}

// Target is the repository identity every JSON engine request carries.
func (r *Repo) Target() map[string]any {
	return map[string]any{
		"remote":   r.Remote,
		"path":     r.Repo.Path,
		"password": r.Password,
	}
}

// registerStorage registers the storage of repo from its stored login. A local
// repository has none.
func registerStorage(v *vault.Vault, repo store.Repository, renew bool) error {
	remote := EffectiveRemote(repo)
	if remote == "" || remote == "local" {
		return nil
	}
	var cfg map[string]string
	if repo.RcloneConfig != "" {
		var err error
		if cfg, err = ConfigMap(repo.RcloneConfig); err != nil {
			return err
		}
	}
	return RegisterRow(v, remote, cfg, renew)
}

// Target resolves repo's engine target without connecting or changing the
// engine's current UI connection. Scheduler and maintenance requests use it
// with the named remote/path in their JSON request.
func Target(v *vault.Vault, repo store.Repository) (*Repo, error) {
	key, err := backupKey(v, repo)
	if err != nil {
		return nil, err
	}
	if err := registerStorage(v, repo, false); err != nil {
		return nil, err
	}
	return &Repo{Repo: repo, Remote: RemoteOrLocal(EffectiveRemote(repo)), Password: key}, nil
}

// backupKey returns the access key of repo, with the engine configured.
func backupKey(v *vault.Vault, repo store.Repository) (string, error) {
	key, err := engine.BackupKey(v, repo.ID)
	if err != nil {
		return "", fmt.Errorf("no key for repository %q: %w", repo.ID, engineError(err))
	}
	return key, Configure()
}

// Connection is a repository the engine is connected to. It holds no key: the
// engine takes the key from the key store by the repository's ID.
type Connection struct {
	Repo   store.Repository
	Remote string
}

// Connect connects the engine to repo, making it the current UI connection. The
// key is read only to check that the repository has one. An expiring
// cloud sign-in is refreshed first; an expired one that the engine rejects is
// refreshed once more and the connect retried.
func Connect(v *vault.Vault, repo store.Repository) (*Connection, error) {
	if _, err := backupKey(v, repo); err != nil {
		return nil, err
	}
	remote := EffectiveRemote(repo)
	connect := func(renew bool) error {
		if err := registerStorage(v, repo, renew); err != nil {
			return err
		}
		_, err := ParseEnvelope(engine.RcloneConnect(remote, repo.Path))
		return err
	}
	err := connect(false)
	if err != nil && IsAuthExpired(err) {
		err = connect(true)
	}
	if err != nil {
		return nil, err
	}
	return &Connection{Repo: repo, Remote: RemoteOrLocal(remote)}, nil
}
