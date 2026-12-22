package maintenance

import (
	"context"
	"encoding/json"
	"errors"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// cancelOwnerOnCancel cancels the owned engine operation when ctx ends. It
// keeps trying until the engine has registered its operation and returns or
// the call ends, so a cancellation that arrives before registration is not
// lost.
func cancelOwnerOnCancel(ctx context.Context, kind, owner string) func() {
	done := make(chan struct{})
	finished := make(chan struct{})
	stop := context.AfterFunc(ctx, func() {
		defer close(finished)
		ticker := time.NewTicker(5 * time.Millisecond)
		defer ticker.Stop()
		for {
			if opcancel.CancelOwner(kind, owner) > 0 {
				return
			}
			select {
			case <-done:
				return
			case <-ticker.C:
			}
		}
	})
	return func() {
		if !stop() {
			close(done)
			<-finished
		}
	}
}

// engineOps runs each step through the engine on the repository's own
// parked target connection, never replacing the UI connection. Callers must
// not run repository steps concurrently.
type engineOps struct {
	st *store.Store
	v  *vault.Vault
}

// EngineOps returns the real Ops for a store/vault pair.
func EngineOps(st *store.Store, v *vault.Vault) Ops {
	return engineOps{st: st, v: v}
}

// maintenanceOwner scopes engine cancels to this repository's scheduled
// maintenance run, never to a UI operation of the same kind.
func maintenanceOwner(repo store.Repository) string {
	return "maintenance:" + repo.ID
}

func (o engineOps) Check(ctx context.Context, repo store.Repository) (bool, string, error) {
	owner := maintenanceOwner(repo)
	stop := cancelOwnerOnCancel(ctx, opcancel.Check, owner)
	defer stop()
	r, err := session.Target(ctx, o.st, o.v, repo)
	if err != nil {
		return false, "", err
	}
	req := r.Target()
	req["read_data"] = false
	req["job_id"] = owner
	data, err := session.ParseEnvelope(engine.ResticCheckAdvanced(session.MustJSON(req)))
	if err != nil {
		return false, "", err
	}
	var out struct {
		Healthy bool     `json:"healthy"`
		Errors  []string `json:"errors"`
		Hints   []string `json:"hints"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return false, "", err
	}
	return out.Healthy, summarizeProblems(out.Errors, out.Hints), nil
}

func (o engineOps) Forget(ctx context.Context, repo store.Repository, ret Retention) (int, error) {
	owner := maintenanceOwner(repo)
	stop := cancelOwnerOnCancel(ctx, opcancel.Forget, owner)
	defer stop()
	r, err := session.Target(ctx, o.st, o.v, repo)
	if err != nil {
		return 0, err
	}
	req := r.Target()
	req["job_id"] = owner
	// The keep counts only; the engine ignores the switch keys the app adds.
	req["dry_run"] = false
	// The app's default grouping (bridge.dart forgetByPolicy): without it the
	// keep counts would span every host and folder, removing far more.
	req["group_by"] = map[string]bool{"host": true, "path": true, "tag": false}
	req["policy"] = map[string]any{
		"hourly":  ret.Hourly,
		"daily":   ret.Daily,
		"weekly":  ret.Weekly,
		"monthly": ret.Monthly,
		"yearly":  ret.Yearly,
	}
	data, err := session.ParseEnvelope(engine.RcloneForgetByPolicy(session.MustJSON(req)))
	if err != nil {
		return 0, err
	}
	var out struct {
		Removed []string `json:"removed"`
	}
	if err := json.Unmarshal(data, &out); err != nil {
		return 0, err
	}
	return len(out.Removed), nil
}

func (o engineOps) Prune(ctx context.Context, repo store.Repository) error {
	owner := maintenanceOwner(repo)
	stop := cancelOwnerOnCancel(ctx, opcancel.Prune, owner)
	defer stop()
	r, err := session.Target(ctx, o.st, o.v, repo)
	if err != nil {
		return err
	}
	req := r.Target()
	req["job_id"] = owner
	// There is no UI field for the prune threshold yet; the app defaults to 5%.
	req["unused_percent"] = "5"
	req["dry_run"] = false
	_, err = session.ParseEnvelope(engine.ResticPruneAdvanced(session.MustJSON(req)))
	return pruneResult(err)
}

// pruneResult drops the refusal to prune a backup without any version: its
// data stays, and the clean-up after the next backup frees the space.
func pruneResult(err error) error {
	var failed *session.EngineError
	if errors.As(err, &failed) && failed.Code == "PRUNE_NO_VERSIONS" {
		return nil
	}
	return err
}

// summarizeProblems is the one-line detail the ledger shows when check found
// something, capped so one bad repository cannot bloat the ledger.
func summarizeProblems(errs, hints []string) string {
	items := append(append([]string{}, errs...), hints...)
	line := strings.Join(items, "; ")
	const max = 200
	if len(line) > max {
		return line[:max] + "…"
	}
	return line
}
