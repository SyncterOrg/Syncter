package main

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// sharedSettings is what the account's other devices read about a backup.
func sharedSettings(t *testing.T, repoID string) map[string]any {
	t.Helper()
	data, err := parseEnvelope(engine.KeyStoreBackupSettingsGet(mustJSON(map[string]string{"backupId": repoID})))
	if err != nil {
		t.Fatal(err)
	}
	var got struct {
		Settings map[string]any `json:"settings"`
	}
	if err := json.Unmarshal(data, &got); err != nil {
		t.Fatal(err)
	}
	return got.Settings
}

func storedRepo(t *testing.T, name string) store.Repository {
	t.Helper()
	st, err := openStore()
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	repo, err := st.Repository(name)
	if err != nil {
		t.Fatal(err)
	}
	return repo
}

func TestBackupSettingsReachTheOtherDevices(t *testing.T) {
	_, src := newLocalRepo(t, 0)
	repo := storedRepo(t, "r")
	if got := sharedSettings(t, repo.ID); got["name"] != "r" || got["path"] != repo.Path {
		t.Fatalf("settings after repo add = %v", got)
	}

	mustRunCLI(t, "policy", "set", "--source", src, "--trigger", "scheduled", "--schedule", "@weekly", "--keep-daily", "9")
	mustRunCLI(t, "repo", "edit", "r", "--name", "papers", "--exclude-pattern", "*.tmp")
	got := sharedSettings(t, repo.ID)
	schedule, _ := got["schedule"].(map[string]any)
	retention, _ := got["retention"].(map[string]any)
	folders, _ := got["sourceFolders"].([]any)
	rules, _ := got["excludeRules"].([]any)
	if got["name"] != "papers" || schedule["trigger"] != "scheduled" || schedule["cronExpression"] != "@weekly" ||
		retention["daily"] != float64(9) || len(folders) != 1 || folders[0] != src || len(rules) != 1 || rules[0] != "*.tmp" {
		t.Fatalf("settings = %v", got)
	}

	mustRunCLI(t, "repo", "remove", "papers", "--yes")
	if got := sharedSettings(t, repo.ID); len(got) != 0 {
		t.Fatalf("settings after repo remove = %v, want none", got)
	}
}

func TestRepoAddKeepsTheStorageLoginOutOfTheDatabase(t *testing.T) {
	newSandboxDB(t)
	mustRunCLI(t, "vault", "init")
	cfgFile := filepath.Join(t.TempDir(), "login.json")
	if err := os.WriteFile(cfgFile, []byte(`{"type":"memory","region":"eu","secret_access_key":"top-secret-value"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	mustRunCLI(t, "repo", "add", "--name", "cloud", "--path", "bucket/backup", "--type", "memory", "--remote", "store", "--rclone-config", cfgFile, "--init")

	repo := storedRepo(t, "cloud")
	var stored map[string]string
	if err := json.Unmarshal([]byte(repo.RcloneConfig), &stored); err != nil {
		t.Fatal(err)
	}
	if strings.Contains(repo.RcloneConfig, "top-secret-value") || stored[loginTokenField] == "" || stored["region"] != "eu" {
		t.Fatalf("stored login = %v", stored)
	}
	if got := sharedSettings(t, repo.ID); got["connection"] != stored[loginTokenField] {
		t.Fatalf("settings = %v, want the login's token", got)
	}

	// The saved login serves the next backup, and no other login may replace it.
	add := []string{"repo", "add", "--path", "bucket/second", "--type", "memory", "--remote", "store", "--init", "--name"}
	mustRunCLI(t, append(add, "second")...)
	_, _, err := runCLICapture(t, append(add, "third", "--rclone-config", cfgFile)...)
	if err == nil || !strings.Contains(err.Error(), "is saved already") {
		t.Fatalf("err = %v, want the saved login kept", err)
	}
	if saved, err := savedLogin("store"); err != nil || saved == "" {
		t.Fatalf("the login is gone: %q, %v", saved, err)
	}
}

func TestAFailedRepoAddLeavesNoLogin(t *testing.T) {
	newSandboxDB(t)
	mustRunCLI(t, "vault", "init")
	cfgFile := filepath.Join(t.TempDir(), "login.json")
	if err := os.WriteFile(cfgFile, []byte(`{"type":"memory"}`), 0o600); err != nil {
		t.Fatal(err)
	}
	t.Setenv("SYNCTER_REPO_PASSWORD", "a password")
	if _, _, err := runCLICapture(t, "repo", "add", "--name", "none", "--path", "empty/repo", "--type", "memory",
		"--remote", "nothing-there", "--rclone-config", cfgFile, "--existing"); err == nil {
		t.Fatal("a backup that is not there was added")
	}
	if saved, err := savedLogin("nothing-there"); err != nil || saved != "" {
		t.Fatalf("login left behind: %q, %v", saved, err)
	}
}

func TestRepoEditRenamesAndSetsTheCompression(t *testing.T) {
	newLocalRepo(t, 0)
	mustRunCLI(t, "repo", "edit", "r", "--name", "papers", "--compression", "max")
	if repo := storedRepo(t, "papers"); repo.DefaultCompression != "max" {
		t.Fatalf("compression = %q, want max", repo.DefaultCompression)
	}
	if _, _, err := runCLICapture(t, "repo", "edit", "papers", "--compression", "best"); err == nil {
		t.Fatal("an unknown compression was accepted")
	}
}

func TestPolicySetRefusesASchedulerCannotRun(t *testing.T) {
	_, path := newSandboxDB(t)
	createPolicyRepo(t, path, "repo-schedule", "main")
	for _, schedule := range []string{"0 3 * * *", "@monthly", ""} {
		_, _, err := runCLICapture(t, "policy", "set", "main", "--schedule", schedule)
		if err == nil || !strings.Contains(err.Error(), "--schedule must be @hourly, @daily or @weekly") {
			t.Errorf("--schedule %q: err = %v", schedule, err)
		}
	}
	assertNoPolicy(t, path, "repo-schedule")

	var policy map[string]any
	if err := json.Unmarshal([]byte(mustRunCLI(t, "policy", "set", "main", "--schedule", "@daily", "--json")), &policy); err != nil {
		t.Fatalf("policy set --json: %v", err)
	}
	if policy["cronExpression"] != "@daily" {
		t.Fatalf("policy = %v", policy)
	}
}

func TestBackupWithoutPathsUsesTheSavedFolders(t *testing.T) {
	repoDir, src := newLocalRepo(t, 0)
	_, _, err := runCLICapture(t, "backup")
	if err == nil || !strings.Contains(err.Error(), "syncter policy set --source") {
		t.Fatalf("err = %v, want the way to save folders", err)
	}
	if err := os.WriteFile(filepath.Join(src, "f.txt"), []byte("hello"), 0o600); err != nil {
		t.Fatal(err)
	}
	// The saved folder holds the backup itself, which must not go into the backup.
	mustRunCLI(t, "policy", "set", "--source", src, "--source", filepath.Dir(repoDir))
	mustRunCLI(t, "backup")
	if list := mustRunCLI(t, "ls", "latest", src); !strings.Contains(list, "f.txt") {
		t.Fatalf("the saved folder is not in the backup: %s", list)
	}
	if list := mustRunCLI(t, "ls", "latest", filepath.Dir(repoDir)); strings.Contains(list, filepath.Base(repoDir)) {
		t.Fatalf("the backup holds itself: %s", list)
	}
}

func TestAnUnreadablePatternIsRefusedBeforeItIsSaved(t *testing.T) {
	_, src := newLocalRepo(t, 0)
	for _, args := range [][]string{
		{"repo", "edit", "r", "--exclude-pattern", "[a-"},
		{"backup", src, "--exclude-pattern", "[a-"},
	} {
		if _, _, err := runCLICapture(t, args...); err == nil || !strings.Contains(err.Error(), "[a-") {
			t.Errorf("%v: err = %v, want the pattern refused", args, err)
		}
	}
	if repo := storedRepo(t, "r"); strings.Contains(string(repo.ExcludeJSON), "[a-") {
		t.Fatalf("saved rules = %s", repo.ExcludeJSON)
	}
}

// A saved rule that cannot be read must not turn a good backup into a failure.
func TestASavedSnapshotIsASuccessWhateverItsWarnings(t *testing.T) {
	_, src := newLocalRepo(t, 0)
	if err := os.WriteFile(filepath.Join(src, "f.txt"), []byte("hello"), 0o600); err != nil {
		t.Fatal(err)
	}
	st, err := openStore()
	if err != nil {
		t.Fatal(err)
	}
	repo, err := st.Repository("r")
	if err != nil {
		t.Fatal(err)
	}
	repo.ExcludeJSON = json.RawMessage(`{"entries":[{"kind":"pattern","value":"[a-"}]}`)
	err = st.UpsertRepository(repo)
	st.Close()
	if err != nil {
		t.Fatal(err)
	}
	out, stderr, err := runCLICapture(t, "backup", src)
	if err != nil {
		t.Fatalf("backup: %v (stderr %q)", err, stderr)
	}
	ids := snapshotIDs(t)
	if len(ids) != 1 || !strings.Contains(out, shortID(ids[0])) {
		t.Fatalf("snapshots = %v, output = %q", ids, out)
	}
	if !strings.Contains(stderr, "[a-") {
		t.Errorf("stderr = %q, want the pattern named", stderr)
	}
}

func TestALinkIsNoBackupSource(t *testing.T) {
	_, src := newLocalRepo(t, 0)
	link := filepath.Join(t.TempDir(), "link")
	if err := os.Symlink(src, link); err != nil {
		t.Skip("no links here:", err)
	}
	for _, args := range [][]string{{"policy", "set", "--source", link}, {"backup", link}} {
		if _, _, err := runCLICapture(t, args...); err == nil || !strings.Contains(err.Error(), "a link; choose ") {
			t.Errorf("%v: %v", args, err)
		}
	}
}
