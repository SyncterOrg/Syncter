package main

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"time"

	"charm.land/huh/v2"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// engineError is a failed engine envelope. Error() appends the machine code
// so a terminal message stays actionable without hiding the cause.
type engineError struct {
	Code     string
	Message  string
	ExitCode int
}

func (e *engineError) Error() string {
	if e.Code != "" {
		return e.Message + " (" + e.Code + ")"
	}
	return e.Message
}

// envelope is the JSON every engine function returns.
type envelope struct {
	Success  bool            `json:"success"`
	ExitCode int             `json:"exit_code"`
	Data     json.RawMessage `json:"data"`
	Error    string          `json:"error"`
	Code     string          `json:"code"`
}

// parseEnvelope decodes an engine response. On success it returns the data
// payload; on failure it returns an *engineError carrying the code, message
// and exit code. Invalid JSON maps to code BAD_RESPONSE.
func parseEnvelope(raw string) (json.RawMessage, error) {
	var env envelope
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		return nil, &engineError{
			Code:    "BAD_RESPONSE",
			Message: "invalid engine response: " + err.Error(),
		}
	}
	if !env.Success {
		msg := env.Error
		if msg == "" {
			msg = "operation failed"
		}
		return nil, &engineError{Code: env.Code, Message: msg, ExitCode: env.ExitCode}
	}
	return env.Data, nil
}

// mustJSON marshals v, panicking on error: inputs are our own structs.
func mustJSON(v any) string {
	b, err := json.Marshal(v)
	if err != nil {
		panic(err)
	}
	return string(b)
}

var (
	configureOnce sync.Once
	configureErr  error
)

// configureEngine applies the process-wide engine settings exactly once.
func configureEngine() error {
	configureOnce.Do(func() {
		req := map[string]any{
			"cache_dir":     filepath.Join(appdirs.CacheDir(), "restic"),
			"temp_dir":      filepath.Join(os.TempDir(), "syncter-restic"),
			"debug_logging": false,
		}
		_, configureErr = parseEnvelope(engine.SyncterConfigure(mustJSON(req)))
	})
	return configureErr
}

// openStore opens the desktop app's database, hinting at --data-dir when the
// file is missing.
func openStore() (*store.Store, error) {
	st, err := store.Open(appdirs.DatabasePath())
	if err != nil {
		return nil, fmt.Errorf(
			"%w (is the Syncter app installed and set up? use --data-dir to point elsewhere)", err)
	}
	return st, nil
}

// effectiveRemote mirrors the Dart app: an explicit remote name wins, local
// repositories have none, otherwise the repository type names the remote.
func effectiveRemote(r store.Repository) string {
	if r.RemoteName != "" {
		return r.RemoteName
	}
	if r.Type == "local" || r.Type == "" {
		return ""
	}
	return r.Type
}

// remoteConfigMap decodes a stored rclone config JSON object into strings.
// Null values are dropped; non-string values are re-encoded (true => "true",
// 3 => "3"). Anything that is not a JSON object is an error.
func remoteConfigMap(raw string) (map[string]string, error) {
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

// vaultPassword resolves the vault password: environment variable first,
// then the password file (first line, CR trimmed), then an interactive
// prompt when the terminal allows one.
func vaultPassword(file string, getenv func(string) string, interactive bool, prompt func() (string, error)) (string, error) {
	if v := getenv("SYNCTER_VAULT_PASSWORD"); v != "" {
		return v, nil
	}
	if file != "" {
		raw, err := os.ReadFile(file)
		if err != nil {
			return "", fmt.Errorf("read vault password file: %w", err)
		}
		content := string(raw)
		if i := strings.IndexByte(content, '\n'); i >= 0 {
			content = content[:i]
		}
		content = strings.TrimSuffix(content, "\r")
		return content, nil
	}
	if interactive {
		return prompt()
	}
	return "", errors.New("vault password required: set SYNCTER_VAULT_PASSWORD or pass --vault-password-file")
}

// promptVaultPassword asks for the vault password on the terminal. The form
// writes to stderr so stdout stays clean for pipes.
func promptVaultPassword() (string, error) {
	var pw string
	field := huh.NewInput().
		Title("Syncter vault password").
		EchoMode(huh.EchoModePassword).
		Value(&pw)
	if err := huh.NewForm(huh.NewGroup(field)).WithOutput(os.Stderr).Run(); err != nil {
		return "", err
	}
	return pw, nil
}

// repoSession is one connected repository: the resolved row, the remote the
// engine connects with, and the repository password from the vault.
type repoSession struct {
	Repo     store.Repository
	Remote   string
	Password string
}

// openRepo resolves flagRepo (or the single repository), unlocks the vault,
// and connects the engine to the repository.
func openRepo(flagRepo string) (*repoSession, error) {
	st, err := openStore()
	if err != nil {
		return nil, err
	}
	defer st.Close()

	var repo store.Repository
	if flagRepo != "" {
		repo, err = st.Repository(flagRepo)
		if err != nil {
			return nil, err
		}
	} else {
		var list []store.Repository
		if list, err = st.Repositories(); err != nil {
			return nil, err
		}
		switch len(list) {
		case 0:
			return nil, errors.New("no repositories yet; add one in the Syncter app")
		case 1:
			repo = list[0]
		default:
			if !stdinIsTTY() || !stderrIsTTY() {
				return nil, errors.New(
					"several repositories; choose one with -r <name|id> (see: syncter repo list)")
			}
			options := make([]huh.Option[string], 0, len(list))
			for _, r := range list {
				options = append(options, huh.NewOption(r.Name+" ("+shortID(r.ID)+")", r.ID))
			}
			var id string
			sel := huh.NewSelect[string]().Title("Repository").Options(options...).Value(&id)
			if err = huh.NewForm(huh.NewGroup(sel)).WithOutput(os.Stderr).Run(); err != nil {
				return nil, err
			}
			if repo, err = st.Repository(id); err != nil {
				return nil, err
			}
		}
	}

	v, err := vault.Open(appdirs.VaultPath())
	if err != nil {
		return nil, err
	}
	pw, err := vaultPassword(vaultPasswordFile, os.Getenv,
		stdinIsTTY() && stderrIsTTY(), promptVaultPassword)
	if err != nil {
		return nil, err
	}
	if err := v.Unlock(pw); err != nil {
		return nil, err
	}
	key, ok := v.BackupKey(repo.ID)
	if !ok || key == "" {
		return nil, fmt.Errorf("no key for repository %q in the vault", repo.ID)
	}

	if err := configureEngine(); err != nil {
		return nil, err
	}
	remote := effectiveRemote(repo)
	if remote != "" && remote != "local" && repo.RcloneConfig != "" {
		cfg, err := remoteConfigMap(repo.RcloneConfig)
		if err != nil {
			return nil, err
		}
		if len(cfg) > 0 {
			if _, err := parseEnvelope(engine.RcloneRegisterRemote(mustJSON(map[string]any{
				"remoteName": remote,
				"config":     cfg,
			}))); err != nil {
				return nil, err
			}
		}
	}
	if _, err := parseEnvelope(engine.RcloneConnect(remote, repo.Path)); err != nil {
		return nil, err
	}
	return &repoSession{Repo: repo, Remote: remoteOrLocal(remote), Password: key}, nil
}

// remoteOrLocal maps an empty remote to the engine's local name.
func remoteOrLocal(remote string) string {
	if remote == "" {
		return "local"
	}
	return remote
}

// target is the repository identity every JSON engine request carries.
func (s *repoSession) target() map[string]any {
	return map[string]any{
		"remote":   s.Remote,
		"path":     s.Repo.Path,
		"password": s.Password,
	}
}

// snapshotIDs lists the full snapshot IDs of the connected repository.
func (s *repoSession) snapshotIDs() ([]string, error) {
	data, err := parseEnvelope(engine.RcloneListSnapshots())
	if err != nil {
		return nil, err
	}
	var ids []string
	if err := json.Unmarshal(data, &ids); err != nil {
		return nil, &engineError{
			Code:    "BAD_RESPONSE",
			Message: "invalid snapshot list: " + err.Error(),
		}
	}
	return ids, nil
}

// snapshotSummary is one row of RcloneGetSnapshotSummariesBatch.
type snapshotSummary struct {
	ID       string   `json:"id"`
	Time     string   `json:"time"`
	Paths    []string `json:"paths"`
	Hostname string   `json:"hostname"`
	Username string   `json:"username"`
	Tags     []string `json:"tags"`
}

// summaries loads summaries for ids in chunks of 200, sorted by time
// ascending.
func (s *repoSession) summaries(ids []string) ([]snapshotSummary, error) {
	var out []snapshotSummary
	for start := 0; start < len(ids); start += 200 {
		end := start + 200
		if end > len(ids) {
			end = len(ids)
		}
		req := s.target()
		req["snapshotIDs"] = ids[start:end]
		data, err := parseEnvelope(engine.RcloneGetSnapshotSummariesBatch(mustJSON(req)))
		if err != nil {
			return nil, err
		}
		var chunk []snapshotSummary
		if err := json.Unmarshal(data, &chunk); err != nil {
			return nil, &engineError{
				Code:    "BAD_RESPONSE",
				Message: "invalid snapshot summaries: " + err.Error(),
			}
		}
		out = append(out, chunk...)
	}
	// Compare instants, not strings: snapshots from other machines carry other UTC offsets.
	sort.SliceStable(out, func(i, j int) bool { return snapshotTime(out[i]).Before(snapshotTime(out[j])) })
	return out, nil
}

// resolveSnapshot turns "latest" or an ID prefix into a full snapshot ID.
// Prefixes are case-sensitive and need at least 4 characters.
func snapshotTime(s snapshotSummary) time.Time {
	t, _ := time.Parse(time.RFC3339, s.Time)
	return t
}

func (s *repoSession) resolveSnapshot(ref string) (string, error) {
	if ref == "latest" {
		ids, err := s.snapshotIDs()
		if err != nil {
			return "", err
		}
		if len(ids) == 0 {
			return "", errors.New("no snapshots")
		}
		sums, err := s.summaries(ids)
		if err != nil {
			return "", err
		}
		if len(sums) == 0 {
			return "", errors.New("no snapshots")
		}
		return sums[len(sums)-1].ID, nil
	}
	if len(ref) < 4 {
		return "", fmt.Errorf(
			"snapshot reference %q is too short; use at least 4 characters or \"latest\"", ref)
	}
	ids, err := s.snapshotIDs()
	if err != nil {
		return "", err
	}
	var matches []string
	for _, id := range ids {
		if strings.HasPrefix(id, ref) {
			matches = append(matches, id)
		}
	}
	switch len(matches) {
	case 0:
		return "", fmt.Errorf("no snapshot matches %q", ref)
	case 1:
		return matches[0], nil
	default:
		return "", fmt.Errorf("snapshot prefix %q is ambiguous", ref)
	}
}
