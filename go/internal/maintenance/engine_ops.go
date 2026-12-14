package maintenance

import (
	"context"
	"encoding/json"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// engineOps runs each step through the engine, connecting to the
// repository's own target like scheduler.EngineBackup. The engine holds one
// repository connection per process, so callers must not run steps
// concurrently.
type engineOps struct {
	st *store.Store
	v  *vault.Vault
}

// EngineOps returns the real Ops for a store/vault pair.
func EngineOps(st *store.Store, v *vault.Vault) Ops {
	return engineOps{st: st, v: v}
}

func (o engineOps) Check(ctx context.Context, repo store.Repository) (bool, string, error) {
	stop := context.AfterFunc(ctx, func() { engine.CancelOperation("") })
	defer stop()
	r, err := session.Connect(ctx, o.st, o.v, repo)
	if err != nil {
		return false, "", err
	}
	req := r.Target()
	req["read_data"] = false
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
	stop := context.AfterFunc(ctx, func() { engine.CancelOperation("") })
	defer stop()
	r, err := session.Connect(ctx, o.st, o.v, repo)
	if err != nil {
		return 0, err
	}
	req := r.Target()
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
	stop := context.AfterFunc(ctx, func() { engine.CancelOperation("") })
	defer stop()
	r, err := session.Connect(ctx, o.st, o.v, repo)
	if err != nil {
		return err
	}
	req := r.Target()
	// There is no UI field for the prune threshold yet; the app defaults to 5%.
	req["unused_percent"] = "5"
	req["dry_run"] = false
	_, err = session.ParseEnvelope(engine.ResticPruneAdvanced(session.MustJSON(req)))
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
