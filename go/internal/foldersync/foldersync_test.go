package foldersync

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/constraints"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	_ "github.com/mattn/go-sqlite3"
)

// newTestStore builds a fresh current-schema database in a temp dir and returns
// the store plus a raw connection for fixture inserts.
func newTestStore(t *testing.T) (*store.Store, *sql.DB) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "syncter.sqlite")
	if err := store.Create(path, ""); err != nil {
		t.Fatalf("store.Create: %v", err)
	}
	st, err := store.Open(path)
	if err != nil {
		t.Fatalf("store.Open: %v", err)
	}
	t.Cleanup(func() { st.Close() })
	raw, err := sql.Open("sqlite3", path)
	if err != nil {
		t.Fatalf("raw open: %v", err)
	}
	t.Cleanup(func() { raw.Close() })
	return st, raw
}

// insertPair inserts a sync pair; cols overrides the defaults.
func insertPair(t *testing.T, raw *sql.DB, id string, cols map[string]any) {
	t.Helper()
	values := map[string]any{
		"id":                    id,
		"repository_id":         "repo-1",
		"name":                  id,
		"mode":                  "copy",
		"enabled":               1,
		"schedule_type":         "manual",
		"interval_minutes":      30,
		"sources_json":          "[]",
		"destinations_json":     "[]",
		"trash_enabled":         1,
		"encryption_mode":       "none",
		"status":                "idle",
		"include_source_folder": 1,
		"conflict_policy":       "ask",
		"conflict_suffix":       ".syncter-conflict",
		"max_delete_count":      100,
		"max_delete_percent":    10.0,
		"trash_path":            "_syncter-trash",
		"trash_retention_days":  30,
		"filters_json":          "[]",
		"created_at":            int64(1000),
		"updated_at":            int64(1000),
	}
	for key, value := range cols {
		values[key] = value
	}
	keys := make([]string, 0, len(values))
	for key := range values {
		keys = append(keys, key)
	}
	sort.Strings(keys)
	placeholders := make([]string, len(keys))
	args := make([]any, len(keys))
	for i, key := range keys {
		placeholders[i] = "?"
		args[i] = values[key]
	}
	query := `INSERT INTO sync_pairs (` + strings.Join(keys, ", ") +
		`) VALUES (` + strings.Join(placeholders, ", ") + `)`
	if _, err := raw.Exec(query, args...); err != nil {
		t.Fatalf("insert pair %s: %v", id, err)
	}
}

func insertConnection(t *testing.T, raw *sql.DB, id, rcloneConfig string) {
	t.Helper()
	if _, err := raw.Exec(
		`INSERT INTO connections
			(id, provider, display_name, rclone_config, created_at, updated_at)
		 VALUES (?, ?, ?, ?, ?, ?)`,
		id, "google", id, rcloneConfig, int64(1000), int64(1000)); err != nil {
		t.Fatalf("insert connection %s: %v", id, err)
	}
}

func insertRun(t *testing.T, raw *sql.DB, id, pairID, status string, startedAt int64) {
	t.Helper()
	if _, err := raw.Exec(
		`INSERT INTO sync_runs
			(id, pair_id, trigger_type, mode, dry_run, status, started_at, heartbeat_at)
		 VALUES (?, ?, 'manual', 'copy', 0, ?, ?, ?)`,
		id, pairID, status, startedAt, startedAt); err != nil {
		t.Fatalf("insert run %s: %v", id, err)
	}
}

// fakeEngine records requests and plays scripted polls.
type fakeEngine struct {
	mu        sync.Mutex
	requests  []map[string]any
	startErr  error
	pollFn    func(runID string) (map[string]any, error)
	cancelErr error
	cancelled []string
}

func (f *fakeEngine) Start(request map[string]any) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.requests = append(f.requests, request)
	return f.startErr
}

func (f *fakeEngine) Poll(runID string) (map[string]any, error) {
	f.mu.Lock()
	fn := f.pollFn
	f.mu.Unlock()
	if fn == nil {
		return map[string]any{"status": "success"}, nil
	}
	return fn(runID)
}

func (f *fakeEngine) Cancel(runID string) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.cancelled = append(f.cancelled, runID)
	return f.cancelErr
}

// fakeSecrets is an in-memory Secrets.
type fakeSecrets struct {
	mu       sync.Mutex
	unlocked bool
	settings map[string]any
	setCalls int
}

func (f *fakeSecrets) Setting(key string) (any, bool) {
	f.mu.Lock()
	defer f.mu.Unlock()
	value, ok := f.settings[key]
	return value, ok
}

func (f *fakeSecrets) SetSetting(key string, value any) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	if f.settings == nil {
		f.settings = map[string]any{}
	}
	f.settings[key] = value
	f.setCalls++
	return nil
}

func (f *fakeSecrets) Unlocked() bool {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.unlocked
}

// remoteRecorder records RegisterRemote calls.
type remoteRecorder struct {
	mu      sync.Mutex
	names   []string
	configs map[string]map[string]string
}

func (r *remoteRecorder) add(name string, cfg map[string]string) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.names = append(r.names, name)
	if r.configs == nil {
		r.configs = map[string]map[string]string{}
	}
	r.configs[name] = cfg
	return nil
}

func (r *remoteRecorder) count(name string) int {
	r.mu.Lock()
	defer r.mu.Unlock()
	n := 0
	for _, got := range r.names {
		if got == name {
			n++
		}
	}
	return n
}

func newRunner(t *testing.T, st *store.Store, eng *fakeEngine, remotes *remoteRecorder) *Runner {
	t.Helper()
	return &Runner{
		Store:          st,
		Engine:         eng,
		RegisterRemote: remotes.add,
		PollInterval:   time.Millisecond,
		WorkDir:        t.TempDir(),
	}
}

func wantCode(t *testing.T, err error, code string) {
	t.Helper()
	var folderErr *Error
	if !errors.As(err, &folderErr) {
		t.Fatalf("error = %v, want *foldersync.Error code %s", err, code)
	}
	if folderErr.Code != code {
		t.Errorf("code = %q, want %q", folderErr.Code, code)
	}
}

func countRuns(t *testing.T, raw *sql.DB, pairID string) int {
	t.Helper()
	var n int
	if err := raw.QueryRow(
		`SELECT COUNT(*) FROM sync_runs WHERE pair_id = ?`, pairID).Scan(&n); err != nil {
		t.Fatalf("count runs: %v", err)
	}
	return n
}

func pairState(t *testing.T, raw *sql.DB, id string) (status, lastRunID string, needsResync int) {
	t.Helper()
	err := raw.QueryRow(
		`SELECT status, COALESCE(last_run_id, ''), needs_resync
		 FROM sync_pairs WHERE id = ?`, id).Scan(&status, &lastRunID, &needsResync)
	if err != nil {
		t.Fatalf("pair state %s: %v", id, err)
	}
	return status, lastRunID, needsResync
}

func runState(t *testing.T, raw *sql.DB, id string) (status string, finishedAt, heartbeatAt int64, errorMessage string) {
	t.Helper()
	err := raw.QueryRow(
		`SELECT status, COALESCE(finished_at, 0), COALESCE(heartbeat_at, 0),
		        COALESCE(error_message, '')
		 FROM sync_runs WHERE id = ?`, id).
		Scan(&status, &finishedAt, &heartbeatAt, &errorMessage)
	if err != nil {
		t.Fatalf("run state %s: %v", id, err)
	}
	return status, finishedAt, heartbeatAt, errorMessage
}

func localEndpoints() (sources, destinations string) {
	return `[{"kind":"local","path":"/data/src"}]`,
		`[{"kind":"local","path":"/data/dst"}]`
}

// TestRunCopyPair covers a copy pair from a local source to a remote
// destination with encryption off: exact request, one registration, the run
// and pair rows, and a recorded conflict.
func TestRunCopyPair(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3","provider":"AWS"}`)
	insertPair(t, raw, "pair-1", map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","connectionId":"conn-1","path":"backups"}]`,
		"filters_json":      `["*.tmp","*.log"]`,
		"conflict_suffix":   ".cc",
		"max_delete_count":  42,
	})

	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{
			"status": "success",
			"conflicts": []any{
				map[string]any{"path": "a.txt", "side": "path1"},
				map[string]any{"path": "", "side": "path2"}, // skipped
			},
		}, nil
	}}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)

	run, err := r.Run(context.Background(), "pair-1", Options{DryRun: true})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if run.TriggerType != "manual" {
		t.Errorf("TriggerType = %q, want manual", run.TriggerType)
	}
	if run.Status != "success" {
		t.Errorf("run status = %q, want success", run.Status)
	}
	if len(eng.requests) != 1 {
		t.Fatalf("Start called %d times, want 1", len(eng.requests))
	}
	req := eng.requests[0]

	if req["runId"] != run.ID {
		t.Errorf("runId = %v, want %s", req["runId"], run.ID)
	}
	if req["mode"] != "copy" {
		t.Errorf("mode = %v, want copy", req["mode"])
	}
	sources, ok := req["sources"].([]map[string]any)
	if !ok || len(sources) != 1 {
		t.Fatalf("sources = %#v", req["sources"])
	}
	if sources[0]["remote"] != "" || sources[0]["path"] != "/data/src" {
		t.Errorf("source = %#v", sources[0])
	}
	destinations, ok := req["destinations"].([]map[string]any)
	if !ok || len(destinations) != 1 {
		t.Fatalf("destinations = %#v", req["destinations"])
	}
	if destinations[0]["remote"] != "conn-1" || destinations[0]["path"] != "backups" {
		t.Errorf("destination = %#v", destinations[0])
	}
	if req["dryRun"] != true {
		t.Errorf("dryRun = %v, want true", req["dryRun"])
	}
	filters, ok := req["filters"].(json.RawMessage)
	if !ok || string(filters) != `["*.tmp","*.log"]` {
		t.Errorf("filters = %#v", req["filters"])
	}
	if req["includeSourceFolder"] != true {
		t.Errorf("includeSourceFolder = %v, want true", req["includeSourceFolder"])
	}
	if req["maxDelete"] != 42 {
		t.Errorf("maxDelete = %v, want 42", req["maxDelete"])
	}
	if req["conflictSuffix"] != ".cc" {
		t.Errorf("conflictSuffix = %v, want .cc", req["conflictSuffix"])
	}
	if req["trashPath"] != "_syncter-trash" {
		t.Errorf("trashPath = %v, want _syncter-trash", req["trashPath"])
	}
	if req["trashRetentionDays"] != 30 {
		t.Errorf("trashRetentionDays = %v, want 30", req["trashRetentionDays"])
	}
	for _, key := range []string{"workdir", "resync", "resyncMode"} {
		if _, ok := req[key]; ok {
			t.Errorf("two-way key %q present in a copy request", key)
		}
	}

	if len(remotes.names) != 1 || remotes.names[0] != "conn-1" {
		t.Errorf("registered remotes = %v, want [conn-1]", remotes.names)
	}
	if cfg := remotes.configs["conn-1"]; cfg["type"] != "s3" {
		t.Errorf("conn-1 config = %#v", cfg)
	}

	status, finishedAt, _, _ := runState(t, raw, run.ID)
	if status != "success" || finishedAt == 0 {
		t.Errorf("run row = status %q finishedAt %d, want success/nonzero", status, finishedAt)
	}
	pairStatus, lastRunID, needsResync := pairState(t, raw, "pair-1")
	if pairStatus != "idle" || lastRunID != run.ID || needsResync != 0 {
		t.Errorf("pair = status %q lastRun %q needsResync %d, want idle/%s/0",
			pairStatus, lastRunID, needsResync, run.ID)
	}

	var conflictRunID, localMeta, remoteMeta string
	err = raw.QueryRow(
		`SELECT run_id, local_meta_json, remote_meta_json
		 FROM sync_conflicts WHERE id = ?`, "pair-1:path1:a.txt").
		Scan(&conflictRunID, &localMeta, &remoteMeta)
	if err != nil {
		t.Fatalf("conflict row: %v", err)
	}
	if conflictRunID != run.ID || localMeta != `{"side":"path1"}` || remoteMeta != "{}" {
		t.Errorf("conflict = run %q local %q remote %q", conflictRunID, localMeta, remoteMeta)
	}
	var skipped int
	if err := raw.QueryRow(
		`SELECT COUNT(*) FROM sync_conflicts WHERE pair_id = ?`, "pair-1").Scan(&skipped); err != nil {
		t.Fatalf("count conflicts: %v", err)
	}
	if skipped != 1 {
		t.Errorf("conflict rows = %d, want 1 (empty path skipped)", skipped)
	}
}

// TestRunEncryption covers the crypt destination: the key is generated once
// and reused, the crypt remote wraps the base remote, and a runner without a
// vault fails before writing any run.
func TestRunEncryption(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	endpoints := map[string]any{
		"sources_json":      `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","connectionId":"conn-1","path":"backups"}]`,
	}
	insertPair(t, raw, "pair-enc", map[string]any{
		"encryption_mode":   "required",
		"sources_json":      endpoints["sources_json"],
		"destinations_json": endpoints["destinations_json"],
	})
	insertPair(t, raw, "pair-novault", map[string]any{
		"encryption_mode":   "required",
		"sources_json":      endpoints["sources_json"],
		"destinations_json": endpoints["destinations_json"],
	})

	secrets := &fakeSecrets{unlocked: true, settings: map[string]any{}}
	eng := &fakeEngine{}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)
	r.Vault = secrets

	run1, err := r.Run(context.Background(), "pair-enc", Options{})
	if err != nil {
		t.Fatalf("first Run: %v", err)
	}
	keyName := "folder_sync_crypt_key::pair-enc"
	value, ok := secrets.Setting(keyName)
	if !ok {
		t.Fatalf("settings = %v, want %s", secrets.settings, keyName)
	}
	key, ok := value.(string)
	if !ok || key == "" {
		t.Fatalf("key = %#v, want non-empty string", value)
	}
	cryptRemote := "syncter_pair_enc_0_crypt"
	cfg, ok := remotes.configs[cryptRemote]
	if !ok {
		t.Fatalf("registered remotes = %v, want %s", remotes.names, cryptRemote)
	}
	if cfg["type"] != "crypt" || cfg["remote"] != "conn-1:backups" ||
		cfg["password"] != key || cfg["filename_encryption"] != "standard" ||
		cfg["directory_name_encryption"] != "true" ||
		cfg["filename_encoding"] != "base64" || cfg["suffix"] != "none" {
		t.Errorf("crypt config = %#v", cfg)
	}
	destinations, ok := eng.requests[0]["destinations"].([]map[string]any)
	if !ok || len(destinations) != 1 {
		t.Fatalf("destinations = %#v", eng.requests[0]["destinations"])
	}
	if destinations[0]["remote"] != cryptRemote || destinations[0]["path"] != "" {
		t.Errorf("destination = %#v, want {\"remote\":%q,\"path\":\"\"}",
			destinations[0], cryptRemote)
	}

	// A second run reuses the stored key instead of generating a new one.
	if _, err := r.Run(context.Background(), "pair-enc", Options{}); err != nil {
		t.Fatalf("second Run: %v", err)
	}
	again, ok := secrets.Setting(keyName)
	if !ok || again != key {
		t.Errorf("key after second run = %#v, want the original", again)
	}
	if secrets.setCalls != 1 {
		t.Errorf("SetSetting called %d times, want 1", secrets.setCalls)
	}
	if n := remotes.count(cryptRemote); n != 2 {
		t.Errorf("crypt remote registered %d times, want 2", n)
	}
	if run1.Status != "success" {
		t.Errorf("first run status = %q, want success", run1.Status)
	}

	// No vault at all: VAULT_LOCKED and no run row.
	noVault := &Runner{
		Store:          st,
		Engine:         eng,
		RegisterRemote: remotes.add,
		PollInterval:   time.Millisecond,
		WorkDir:        t.TempDir(),
	}
	_, err = noVault.Run(context.Background(), "pair-novault", Options{})
	wantCode(t, err, "VAULT_LOCKED")
	if n := countRuns(t, raw, "pair-novault"); n != 0 {
		t.Errorf("sync_runs rows for pair-novault = %d, want 0", n)
	}
	if status, _, _ := pairState(t, raw, "pair-novault"); status != "idle" {
		t.Errorf("pair status = %q, want idle", status)
	}
}

// TestRunTwoWayRequest covers the two-way-only request keys.
func TestRunTwoWayRequest(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	insertPair(t, raw, "pair-2w", map[string]any{
		"mode":                  "twoWay",
		"include_source_folder": 1,
		"max_delete_percent":    12.6,
		"conflict_policy":       "dest",
		"sources_json":          `[{"kind":"local","path":"/data/src"}]`,
		"destinations_json":     `[{"kind":"remote","connectionId":"conn-1","path":"backups"}]`,
	})

	eng := &fakeEngine{}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)

	if _, err := r.Run(context.Background(), "pair-2w", Options{}); err != nil {
		t.Fatalf("Run: %v", err)
	}
	req := eng.requests[0]
	if req["includeSourceFolder"] != false {
		t.Errorf("includeSourceFolder = %v, want false", req["includeSourceFolder"])
	}
	if req["maxDelete"] != 13 {
		t.Errorf("maxDelete = %v, want 13 (rounded percent)", req["maxDelete"])
	}
	if req["resync"] != false || req["resyncMode"] != "none" {
		t.Errorf("resync = %v resyncMode = %v, want false/none", req["resync"], req["resyncMode"])
	}
	if req["conflictResolve"] != "path2" {
		t.Errorf("conflictResolve = %v, want path2", req["conflictResolve"])
	}
	if req["conflictLoser"] != "num" {
		t.Errorf("conflictLoser = %v, want num", req["conflictLoser"])
	}
	if req["resilient"] != true || req["recover"] != true {
		t.Errorf("resilient = %v recover = %v, want true/true", req["resilient"], req["recover"])
	}
	if req["maxLockSeconds"] != 120 {
		t.Errorf("maxLockSeconds = %v, want 120", req["maxLockSeconds"])
	}
	workdir, ok := req["workdir"].(string)
	if !ok {
		t.Fatalf("workdir = %#v", req["workdir"])
	}
	if want := filepath.Join(r.WorkDir, "pair-2w"); workdir != want {
		t.Errorf("workdir = %q, want %q", workdir, want)
	}
	if info, err := os.Stat(workdir); err != nil || !info.IsDir() {
		t.Errorf("workdir stat = %v, want an existing directory", err)
	}

	// With --resync the mode comes from the options (empty means "newer").
	if _, err := r.Run(context.Background(), "pair-2w", Options{Resync: true}); err != nil {
		t.Fatalf("resync Run: %v", err)
	}
	resyncReq := eng.requests[1]
	if resyncReq["resync"] != true || resyncReq["resyncMode"] != "newer" {
		t.Errorf("resync = %v resyncMode = %v, want true/newer",
			resyncReq["resync"], resyncReq["resyncMode"])
	}
}

// TestRunValidationCodes covers the stable start codes.
func TestRunValidationCodes(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	endpoints := map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	}
	insertPair(t, raw, "pair-disabled", map[string]any{"enabled": 0})
	insertPair(t, raw, "pair-trash", map[string]any{
		"mode":              "mirror",
		"trash_enabled":     0,
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	insertPair(t, raw, "pair-empty", map[string]any{})
	insertPair(t, raw, "pair-active", endpoints)
	insertRun(t, raw, "run-live", "pair-active", "running", time.Now().UnixMilli())

	eng := &fakeEngine{}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)
	ctx := context.Background()

	_, err := r.Run(ctx, "no-such-pair", Options{})
	wantCode(t, err, "PAIR_NOT_FOUND")

	_, err = r.Run(ctx, "pair-disabled", Options{})
	wantCode(t, err, "PAIR_DISABLED")
	if n := countRuns(t, raw, "pair-disabled"); n != 0 {
		t.Errorf("runs for pair-disabled = %d, want 0", n)
	}

	_, err = r.Run(ctx, "pair-trash", Options{})
	wantCode(t, err, "TRASH_REQUIRED")

	_, err = r.Run(ctx, "pair-empty", Options{})
	wantCode(t, err, "NO_ENDPOINTS")

	_, err = r.Run(ctx, "pair-active", Options{})
	wantCode(t, err, "ALREADY_RUNNING")
	if n := countRuns(t, raw, "pair-active"); n != 1 {
		t.Errorf("runs for pair-active = %d, want only the seeded one", n)
	}
	if len(eng.requests) != 0 {
		t.Errorf("Start called %d times, want 0", len(eng.requests))
	}
}

// TestRunStartFailure covers a failing Engine.Start: the run fails, the
// pair moves to error, and the engine's code survives.
func TestRunStartFailure(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "pair-start", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})

	eng := &fakeEngine{startErr: &session.EngineError{Code: "X", Message: "boom"}}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)

	run, err := r.Run(context.Background(), "pair-start", Options{})
	wantCode(t, err, "X")
	var folderErr *Error
	if errors.As(err, &folderErr) && folderErr.Message != "boom" {
		t.Errorf("message = %q, want boom", folderErr.Message)
	}
	if run.Status != "failed" {
		t.Errorf("run status = %q, want failed", run.Status)
	}
	status, finishedAt, _, errorMessage := runState(t, raw, run.ID)
	if status != "failed" || finishedAt == 0 || errorMessage != "boom" {
		t.Errorf("run row = %q/%d/%q, want failed/nonzero/boom",
			status, finishedAt, errorMessage)
	}
	pairStatus, lastRunID, _ := pairState(t, raw, "pair-start")
	if pairStatus != "error" || lastRunID != run.ID {
		t.Errorf("pair = %q/%q, want error/%s", pairStatus, lastRunID, run.ID)
	}

	// A plain error keeps the stable fallback code.
	eng.startErr = errors.New("network down")
	run, err = r.Run(context.Background(), "pair-start", Options{})
	wantCode(t, err, "SYNC_START_FAILED")
	if run.Status != "failed" {
		t.Errorf("run status = %q, want failed", run.Status)
	}
	_, _, _, errorMessage = runState(t, raw, run.ID)
	if errorMessage != "network down" {
		t.Errorf("error message = %q, want network down", errorMessage)
	}
}

// TestRunFailedNeedsResync covers an engine error containing needs_resync:
// the pair moves to needsResync with the flag set.
func TestRunFailedNeedsResync(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "pair-resync", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})

	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{
			"status": "failed",
			"error":  "bisync aborted: needs_resync",
		}, nil
	}}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)

	run, err := r.Run(context.Background(), "pair-resync", Options{})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if run.Status != "failed" {
		t.Errorf("run status = %q, want failed", run.Status)
	}
	status, finishedAt, _, errorMessage := runState(t, raw, run.ID)
	if status != "failed" || finishedAt == 0 || !strings.Contains(errorMessage, "needs_resync") {
		t.Errorf("run row = %q/%d/%q", status, finishedAt, errorMessage)
	}
	pairStatus, lastRunID, needsResync := pairState(t, raw, "pair-resync")
	if pairStatus != "needsResync" || needsResync != 1 || lastRunID != run.ID {
		t.Errorf("pair = status %q needsResync %d lastRun %q, want needsResync/1/%s",
			pairStatus, needsResync, lastRunID, run.ID)
	}
}

// TestRunCancelOnContextDone covers ctx cancellation mid-run: the engine is
// cancelled, the run ends cancelled, and the pair is paused.
func TestRunCancelOnContextDone(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "pair-cancel", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	polls := 0
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		polls++
		if polls == 1 {
			cancel()
		}
		return map[string]any{"status": "running"}, nil
	}}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)

	run, err := r.Run(ctx, "pair-cancel", Options{})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if len(eng.cancelled) != 1 || eng.cancelled[0] != run.ID {
		t.Errorf("cancelled = %v, want [%s]", eng.cancelled, run.ID)
	}
	if run.Status != "cancelled" {
		t.Errorf("run status = %q, want cancelled", run.Status)
	}
	status, finishedAt, _, _ := runState(t, raw, run.ID)
	if status != "cancelled" || finishedAt == 0 {
		t.Errorf("run row = %q/%d, want cancelled/nonzero", status, finishedAt)
	}
	pairStatus, lastRunID, _ := pairState(t, raw, "pair-cancel")
	if pairStatus != "paused" || lastRunID != run.ID {
		t.Errorf("pair = %q/%q, want paused/%s", pairStatus, lastRunID, run.ID)
	}
}

// TestRunDue covers the scheduler's due checks: manual, disabled,
// interval-not-due and two-way-without-first-run pairs are skipped, a due
// interval pair runs with the scheduled trigger.
func TestRunDue(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	endpoints := map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	}
	now := time.Now()

	insertPair(t, raw, "a-manual", endpoints)
	insertPair(t, raw, "b-disabled", map[string]any{
		"enabled":           0,
		"schedule_type":     "interval",
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	insertPair(t, raw, "c-not-due", map[string]any{
		"schedule_type":     "interval",
		"interval_minutes":  30,
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	insertRun(t, raw, "run-c", "c-not-due", "success", now.Add(-time.Minute).UnixMilli())
	insertPair(t, raw, "d-tw-norun", map[string]any{
		"mode":              "twoWay",
		"schedule_type":     "interval",
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	insertPair(t, raw, "e-due", map[string]any{
		"schedule_type":     "interval",
		"interval_minutes":  30,
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	insertRun(t, raw, "run-e", "e-due", "success", now.Add(-2*time.Hour).UnixMilli())

	eng := &fakeEngine{}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)

	ran, errs := r.RunDue(context.Background(), now)
	if len(errs) != 0 {
		t.Fatalf("errs = %v, want none", errs)
	}
	if ran != 1 {
		t.Errorf("ran = %d, want 1", ran)
	}
	if len(eng.requests) != 1 {
		t.Fatalf("Start called %d times, want 1", len(eng.requests))
	}
	for pairID, want := range map[string]int{
		"a-manual":   0,
		"b-disabled": 0,
		"c-not-due":  1,
		"d-tw-norun": 0,
		"e-due":      2,
	} {
		if got := countRuns(t, raw, pairID); got != want {
			t.Errorf("runs for %s = %d, want %d", pairID, got, want)
		}
	}

	latest, ok, err := st.LatestSyncRun("e-due")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun(e-due) = %v, %v", ok, err)
	}
	if latest.TriggerType != "scheduled" {
		t.Errorf("trigger = %q, want scheduled", latest.TriggerType)
	}
	if latest.Status != "success" {
		t.Errorf("run status = %q, want success", latest.Status)
	}
	pairStatus, lastRunID, _ := pairState(t, raw, "e-due")
	if pairStatus != "idle" || lastRunID != latest.ID {
		t.Errorf("pair = %q/%q, want idle/%s", pairStatus, lastRunID, latest.ID)
	}
}

// TestRunDueSkipsBlockedPair covers the charging-only gate: a due interval
// pair with charging_only=1 does not run on a low battery and runs on AC.
func TestRunDueSkipsBlockedPair(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "blocked", map[string]any{
		"schedule_type":     "interval",
		"interval_minutes":  30,
		"charging_only":     1,
		"sources_json":      sources,
		"destinations_json": destinations,
	})

	eng := &fakeEngine{}
	remotes := &remoteRecorder{}
	r := newRunner(t, st, eng, remotes)

	original := constraints.ReadPower
	t.Cleanup(func() { constraints.ReadPower = original })

	constraints.ReadPower = func() (constraints.Power, error) {
		return constraints.Power{HasBattery: true, Percent: 15}, nil
	}
	ran, errs := r.RunDue(context.Background(), time.Now())
	if len(errs) != 0 {
		t.Fatalf("errs on battery = %v, want none", errs)
	}
	if ran != 0 || len(eng.requests) != 0 {
		t.Errorf("ran = %d, Start calls = %d on battery, want 0 and 0",
			ran, len(eng.requests))
	}
	if n := countRuns(t, raw, "blocked"); n != 0 {
		t.Errorf("runs for blocked pair on battery = %d, want 0", n)
	}

	constraints.ReadPower = func() (constraints.Power, error) {
		return constraints.Power{HasBattery: true, OnAC: true, Percent: 15}, nil
	}
	ran, errs = r.RunDue(context.Background(), time.Now())
	if len(errs) != 0 {
		t.Fatalf("errs on AC = %v, want none", errs)
	}
	if ran != 1 || len(eng.requests) != 1 {
		t.Errorf("ran = %d, Start calls = %d on AC, want 1 and 1",
			ran, len(eng.requests))
	}
	if n := countRuns(t, raw, "blocked"); n != 1 {
		t.Errorf("runs for blocked pair on AC = %d, want 1", n)
	}
}

// A worker deadline is an interruption, like shutdown, not a user cancel.
func TestRunDeadlineRecordsInterrupted(t *testing.T) {
	st, raw := newTestStore(t)
	sources, destinations := localEndpoints()
	insertPair(t, raw, "pair-deadline", map[string]any{
		"sources_json":      sources,
		"destinations_json": destinations,
	})
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{"status": "running"}, nil
	}}
	r := newRunner(t, st, eng, &remoteRecorder{})
	ctx, cancel := context.WithTimeout(context.Background(), 30*time.Millisecond)
	defer cancel()
	run, err := r.Run(ctx, "pair-deadline", Options{Trigger: "scheduled"})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if run.Status != "interrupted" {
		t.Fatalf("run status = %q, want interrupted", run.Status)
	}
	status, _, _, _ := runState(t, raw, run.ID)
	if status != "interrupted" {
		t.Fatalf("stored run status = %q, want interrupted", status)
	}
	pairStatus, _, _ := pairState(t, raw, "pair-deadline")
	if pairStatus != "idle" {
		t.Fatalf("pair status = %q, want idle", pairStatus)
	}
	if len(eng.cancelled) != 1 || eng.cancelled[0] != run.ID {
		t.Fatalf("engine cancels = %v, want [%s]", eng.cancelled, run.ID)
	}
}
