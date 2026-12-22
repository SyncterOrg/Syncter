package main

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"sort"
	"strings"
	"time"

	"charm.land/huh/v2"
	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// The engine plumbing lives in internal/session, shared with the daemon.
type engineError = session.EngineError

var (
	parseEnvelope   = session.ParseEnvelope
	mustJSON        = session.MustJSON
	configureEngine = session.Configure
	effectiveRemote = session.EffectiveRemote
	remoteConfigMap = session.ConfigMap
	remoteOrLocal   = session.RemoteOrLocal
)

// openStore opens the desktop app's database, creating it when the app was
// never run here (a headless install).
func openStore() (*store.Store, error) {
	st, err := store.OpenOrCreate(appdirs.DatabasePath(), session.ServerURL(nil))
	if err != nil {
		return nil, fmt.Errorf("%w (use --data-dir to point at another Syncter data folder)", err)
	}
	return st, nil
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

// repoSession is one connected repository: the resolved row and the remote the
// engine connects with. It holds no repository key; the engine reads the key
// from the key store by the repository's ID.
type repoSession struct {
	Repo   store.Repository
	Remote string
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
			return nil, errors.New("no repositories yet; add one with `syncter repo add` or in the Syncter app")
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

	v, err := unlockVault()
	if err != nil {
		return nil, err
	}
	r, err := session.Connect(context.Background(), st, v, repo)
	if err != nil {
		return nil, err
	}
	return &repoSession{Repo: r.Repo, Remote: r.Remote}, nil
}

// target is the repository identity every JSON engine request carries. The
// backup ID names the key; the request carries no password.
func (s *repoSession) target() map[string]any {
	return map[string]any{
		"remote":   s.Remote,
		"path":     s.Repo.Path,
		"backupId": s.Repo.ID,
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
		data, err := parseEnvelope(engine.RcloneGetSnapshotSummariesBatchByBackup(mustJSON(req)))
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
	if missing := len(ids) - len(out); missing > 0 {
		fmt.Fprintf(os.Stderr, "warning: %d snapshot(s) could not be read and are not listed; check the repository with: syncter check\n", missing)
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
