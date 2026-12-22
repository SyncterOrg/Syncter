package accounts

import (
	"context"
	"database/sql"
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/foldersync"
	"github.com/SyncterOrg/Syncter/go/internal/maintenance"
	"github.com/SyncterOrg/Syncter/go/internal/scheduler"
	"github.com/SyncterOrg/Syncter/go/internal/session"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	fsconfig "github.com/rclone/rclone/fs/config"
	"golang.org/x/net/webdav"
)

// TestBackgroundWorkUsesAccountKeysAgainstRealServer: signing in moves the keys
// of the backups and the storage logins into the account, and the app keeps
// only the login's token and its display fields in the database. A process that
// never opened the connection still runs the scheduled backup, the clean-up,
// the health check, the CLI's connect and an encrypted folder pair.
func TestBackgroundWorkUsesAccountKeysAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	const email = "background@example.test"
	dir, data := t.TempDir(), t.TempDir()
	useDevice(t, dir)
	dbPath := appdirs.DatabasePath()
	must(t, store.Create(dbPath, ""))
	source := filepath.Join(data, "source")
	must(t, os.MkdirAll(source, 0o700))
	must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte("first"), 0o600))

	const storagePassword = "a storage password"
	storageDir := filepath.Join(data, "storage")
	must(t, os.MkdirAll(storageDir, 0o700))
	dav := &webdav.Handler{FileSystem: webdav.Dir(storageDir), LockSystem: webdav.NewMemLS()}
	srv := httptest.NewServer(http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		if _, pass, _ := r.BasicAuth(); pass != storagePassword {
			w.WriteHeader(http.StatusUnauthorized)
			return
		}
		dav.ServeHTTP(w, r)
	}))
	defer srv.Close()

	key := randomVaultKey(t)
	vaultPath := filepath.Join(dir, "vault.json")
	engineData(t, engine.VaultCreateLocal(mustJSON(map[string]any{"vaultPath": vaultPath, "vaultKeyB64": key})))
	const remote = "background-dav"
	t.Cleanup(func() { fsconfig.DeleteRemote(remote) })
	token := engineData(t, engine.KeyStoreRegisterLogin(mustJSON(map[string]any{
		"remoteName": remote,
		"config":     map[string]string{"type": "webdav", "url": srv.URL, "vendor": "other", "user": "u", "pass": storagePassword},
	})))["token"]
	engineData(t, engine.RcloneInitForBackup(remote, "repo", "b1"))
	row := mustJSON(map[string]any{"type": "webdav", "url": srv.URL, "user": "u", "loginToken": token})

	st, err := store.Open(dbPath)
	must(t, err)
	defer st.Close()
	must(t, st.UpsertRepository(store.Repository{ID: "b1", Name: "b1", Path: "repo", Type: "webdav", RemoteName: remote, RcloneConfig: row}))
	insertConnectionRow(t, dbPath, remote, row)
	ends := func(v any) json.RawMessage { return json.RawMessage(mustJSON(v)) }
	must(t, st.SaveSyncPair(store.SyncPair{
		ID: "p1", Name: "p1", Mode: "mirror", Enabled: true, ScheduleType: "manual", Status: "idle", EncryptionMode: "required",
		TrashEnabled: true, TrashPath: "_syncter-trash", TrashRetentionDays: 30, MaxDeleteCount: 100,
		Sources:      ends([]map[string]string{{"kind": "local", "localPath": source}}),
		Destinations: ends([]map[string]string{{"kind": "remote", "connectionId": remote, "path": "pair"}}),
		UpdatedAt:    time.Now().UnixMilli(),
	}))

	work := func(when string) {
		fsconfig.DeleteRemote(remote) // a process that never opened the connection
		v, err := vault.UnlockWithKey(vaultPath, mustBase64(t, key))
		must(t, err)
		repo, err := st.Repository("b1")
		must(t, err)
		ctx := context.Background()
		if _, err := session.Connect(ctx, st, v, repo); err != nil {
			t.Errorf("%s: CLI connect: %v", when, err)
		}
		fsconfig.DeleteRemote(remote)
		must(t, os.WriteFile(filepath.Join(source, "note.txt"), []byte(when), 0o600))
		if _, err := scheduler.EngineBackup(st, v)(ctx, repo, []string{source}); err != nil {
			t.Errorf("%s: scheduled backup: %v", when, err)
		}
		fsconfig.DeleteRemote(remote)
		ops := maintenance.EngineOps(st, v)
		if healthy, detail, err := ops.Check(ctx, repo); err != nil || !healthy {
			t.Errorf("%s: health check: %v %s", when, err, detail)
		}
		if _, err := ops.Forget(ctx, repo, maintenance.Retention{Daily: 1}); err != nil {
			t.Errorf("%s: clean-up: %v", when, err)
		}
		if err := ops.Prune(ctx, repo); err != nil {
			t.Errorf("%s: prune: %v", when, err)
		}
		fsconfig.DeleteRemote(remote)
		runner := &foldersync.Runner{Store: st, Vault: v, WorkDir: filepath.Join(dir, "bisync"), PollInterval: 20 * time.Millisecond}
		if run, err := runner.Run(ctx, "p1", foldersync.Options{}); err != nil || run.Status != "success" {
			t.Errorf("%s: folder pair: %v %s", when, err, run.ErrorMessage)
		}
	}
	work("no account")
	engineData(t, engine.AccountSignUp(mustJSON(map[string]any{
		"email": email, "accountPassword": accountPassword, "deviceName": "First device",
		"platform": "linux", "serverUrl": root,
	})))
	engineData(t, engine.AccountConfirmEmail(mustJSON(map[string]any{"code": waitCode(t, logs, email, "signup_verify")})))
	v, err := vault.UnlockWithKey(vaultPath, mustBase64(t, key))
	must(t, err)
	if _, ok := v.BackupKey("b1"); ok {
		t.Fatal("the key is still in the vault; the test proves nothing")
	}
	work("signed in")
}

func insertConnectionRow(t *testing.T, dbPath, id, config string) {
	t.Helper()
	db, err := sql.Open("sqlite3", dbPath)
	must(t, err)
	defer db.Close()
	_, err = db.Exec(`INSERT INTO connections (id, provider, display_name, rclone_config, created_at, updated_at) VALUES (?, 'webdav', ?, ?, 1, 1)`, id, id, config)
	must(t, err)
}
