package accounts

import (
	"context"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/backend"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/resticops"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
	"github.com/restic/restic/pkg/client_adapter"
)

// wsStore is the key store of a device: the account bundle is its source.
func wsStore(d device) *keystore.Store {
	return keystore.NewWithSource(func() *vault.Vault { return nil }, account.KeySource(d.svc))
}

// wsNewBackup makes a workspace backup: its settings and a new access key in the
// workspace bundle, and a repository in a new folder opened with that key.
// It returns the folder and the access key.
func wsNewBackup(t *testing.T, store *keystore.Store, id, wsID, login string) (string, string) {
	t.Helper()
	dir := t.TempDir()
	must(t, store.PutSettings(id, keystore.BackupSettings{
		Name: id, Connection: login, WorkspaceID: wsID, StorageType: "local", Path: dir,
		SourceFolders: []string{}, ExcludeRules: []string{},
	}))
	must(t, store.CreatePasswordIn(id, wsID))
	pw, err := store.Password(id)
	must(t, err)
	be, err := backend.NewRcloneBackend(context.Background(), "local", dir)
	must(t, err)
	_, err = resticops.InitRepository(context.Background(), be, pw)
	must(t, err)
	return dir, pw
}

// wsSnapshot writes one snapshot of a file to the repository in dir with pw and
// reads it back. It is how a device backs up and checks a backup.
func wsSnapshot(t *testing.T, dir, pw, host string) {
	t.Helper()
	ctx := context.Background()
	be, err := backend.NewRcloneBackend(ctx, "local", dir)
	must(t, err)
	repo, err := resticops.OpenRepository(ctx, be, pw, resticops.OpenOptions{})
	must(t, err)
	src := t.TempDir()
	must(t, os.WriteFile(filepath.Join(src, "file.txt"), []byte(host), 0o600))
	arch := client_adapter.NewArchiver(repo, client_adapter.NewLocalFS(), client_adapter.ArchiverOptions{})
	_, id, _, err := arch.Snapshot(ctx, []string{src}, client_adapter.SnapshotOptions{Time: time.Now(), Hostname: host})
	must(t, err)
	if _, err := client_adapter.LoadSnapshot(ctx, repo, id); err != nil {
		t.Fatalf("snapshot from %s is not readable: %v", host, err)
	}
}

// TestWorkspaceStorageAndBackupsAgainstRealServer: an admin adds a workspace
// login and makes a workspace backup. A second member's device backs up with it.
// A member whose role may not manage storage is refused. A personal login is
// refused for a workspace backup.
func TestWorkspaceStorageAndBackupsAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	owner := signedUp(t, root, logs, "storage-owner@example.test")
	member := signedUp(t, root, logs, "storage-member@example.test")
	reader := signedUp(t, root, logs, "storage-reader@example.test")

	ws, err := owner.svc.CreateWorkspace("Storage team")
	must(t, err)
	wsID := ws.ID
	memberToken, err := owner.svc.InviteLink(wsID, "member")
	must(t, err)
	_, err = member.svc.AcceptInvite(memberToken)
	must(t, err)
	readerToken, err := owner.svc.InviteLink(wsID, "restore_only")
	must(t, err)
	_, err = reader.svc.AcceptInvite(readerToken)
	must(t, err)
	syncOnce(t, owner.svc)
	syncOnce(t, member.svc)
	syncOnce(t, reader.svc)

	// The admin adds the login to the workspace and makes a workspace backup.
	const login = "tok-team-storage"
	adminStore := wsStore(owner)
	must(t, adminStore.PutLoginIn(login, map[string]string{"type": "local"}, wsID))
	dir, pw := wsNewBackup(t, adminStore, "team-backup", wsID, login)
	wsSnapshot(t, dir, pw, "admin")

	// The member's device reads the key and the settings, and backs up with them.
	memberStore := wsStore(member)
	got, err := memberStore.Password("team-backup")
	must(t, err)
	if got != pw {
		t.Fatal("the member's device does not hold the workspace backup's key")
	}
	wsSnapshot(t, dir, got, "member")
	settings, found, err := memberStore.Settings("team-backup")
	must(t, err)
	if !found || settings.WorkspaceID != wsID {
		t.Fatalf("member settings = %+v, found %t", settings, found)
	}

	// A reader cannot manage the workspace's storage, and the server would refuse
	// the bundle write too.
	if err := reader.svc.CheckWorkspaceStorage(wsID); codeOf(err) != "permission_denied" {
		t.Fatalf("reader storage check = %v, want permission_denied", err)
	}
	if err := member.svc.CheckWorkspaceStorage(wsID); err != nil {
		t.Fatalf("member storage check = %v, want none", err)
	}

	// A personal login cannot serve a workspace backup.
	const personal = "tok-personal-storage"
	must(t, adminStore.PutLoginIn(personal, map[string]string{"type": "local"}, ""))
	err = adminStore.PutSettings("other-backup", keystore.BackupSettings{
		Name: "other", Connection: personal, WorkspaceID: wsID, StorageType: "local", Path: t.TempDir(),
		SourceFolders: []string{}, ExcludeRules: []string{},
	})
	if !errors.Is(err, keystore.ErrLoginOtherSpace) {
		t.Fatalf("personal login for a workspace backup: %v, want ErrLoginOtherSpace", err)
	}
	// And the other way round: a team login cannot serve a personal backup.
	err = adminStore.PutSettings("personal-backup", keystore.BackupSettings{
		Name: "personal", Connection: login, StorageType: "local", Path: t.TempDir(),
		SourceFolders: []string{}, ExcludeRules: []string{},
	})
	if !errors.Is(err, keystore.ErrLoginOtherSpace) {
		t.Fatalf("team login for a personal backup: %v, want ErrLoginOtherSpace", err)
	}

	// The login is kept in the workspace bundle, so the member reads it too.
	cfg, err := memberStore.Login(login)
	must(t, err)
	if cfg["type"] != "local" {
		t.Fatalf("member reads login type %q", cfg["type"])
	}
	if space, err := memberStore.LoginSpace(login); err != nil || space != wsID {
		t.Fatalf("login space = %q, %v; want %q", space, err, wsID)
	}
}

// TestRemovedMemberReplacesWorkspaceKeysOnceAgainstRealServer: a member is
// removed. The team key changes and the workspace backup's access key is
// replaced once, even when two devices run the pass at once. The removed
// member's device cannot read the new key; the remaining member backs up with it.
func TestRemovedMemberReplacesWorkspaceKeysOnceAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	owner := signedUp(t, root, logs, "removal-owner@example.test")
	keep := signedUp(t, root, logs, "removal-keep@example.test")
	gone := signedUp(t, root, logs, "removal-gone@example.test")

	ws, err := owner.svc.CreateWorkspace("Removal team")
	must(t, err)
	wsID := ws.ID
	for _, m := range []device{keep, gone} {
		token, err := owner.svc.InviteLink(wsID, "member")
		must(t, err)
		_, err = m.svc.AcceptInvite(token)
		must(t, err)
	}
	syncOnce(t, owner.svc)
	syncOnce(t, keep.svc)
	syncOnce(t, gone.svc)

	const login = "tok-removal-storage"
	ownerStore := wsStore(owner)
	must(t, ownerStore.PutLoginIn(login, map[string]string{"type": "local"}, wsID))
	dir, oldPw := wsNewBackup(t, ownerStore, "removal-backup", wsID, login)
	if got, err := wsStore(gone).Password("removal-backup"); err != nil || got != oldPw {
		t.Fatalf("the member to be removed does not hold the old key: %v", err)
	}

	// The owner removes the member. The owner's pass changes the team key but
	// has no storage hook yet, so the access key waits.
	memberID := userIDFor(t, owner.svc, wsID, "removal-gone@example.test")
	changed, err := owner.svc.RemoveMember(wsID, memberID)
	must(t, err)
	if !changed {
		t.Fatal("removing a member did not set keyChangeNeeded")
	}
	owner.svc.SetBackupStorage(nil)
	if res := syncOnce(t, owner.svc); !containsID(res.Rotated, wsID) {
		t.Fatalf("owner pass = %+v, want the team key changed", res)
	}
	if n := status(t, owner).AccessKeysPending; n != 1 {
		t.Fatalf("pending access keys = %d, want 1 after the key change", n)
	}
	// The remaining member opens the new team key.
	if res := syncOnce(t, keep.svc); !containsID(res.Opened, wsID) {
		t.Fatalf("remaining member pass = %+v, want the new key opened", res)
	}

	// Both devices now replace the key at once, each with a hook to the login.
	owner.svc.SetBackupStorage(akStorage(map[string]bool{login: true}))
	keep.svc.SetBackupStorage(akStorage(map[string]bool{login: true}))
	var wg sync.WaitGroup
	errs := make([]error, 2)
	for i, d := range []device{owner, keep} {
		wg.Add(1)
		go func(i int, d device) {
			defer wg.Done()
			_, errs[i] = d.svc.SyncWorkspaces()
		}(i, d)
	}
	wg.Wait()
	for _, err := range errs {
		must(t, err)
	}
	// Pending counts come from the cache, which only a read refreshes. A pass
	// that lost the repository lock to the other device skipped its read, so
	// one more pass after both are done brings the owner's cache up to date.
	_, err = owner.svc.SyncWorkspaces()
	must(t, err)
	akWaitPending(t, owner, 0)

	newPw, err := ownerStore.PasswordFresh("removal-backup")
	must(t, err)
	if newPw == oldPw {
		t.Fatal("the workspace backup kept its access key")
	}
	if akOpens(t, dir, oldPw) {
		t.Fatal("the old access key still opens the workspace backup")
	}
	if !akOpens(t, dir, newPw) || akKeyCount(t, dir, newPw) != 1 {
		t.Fatal("the workspace backup does not have exactly one working key")
	}

	// The removed member's device has no copy of the new team key.
	goneStore := wsStore(gone)
	// Its pass drops the workspace it no longer belongs to.
	_, _ = gone.svc.SyncWorkspaces()
	if key, err := goneStore.PasswordFresh("removal-backup"); err == nil && key == newPw {
		t.Fatal("the removed member's device reads the new access key")
	}

	// The remaining member backs up with the new key.
	keepStore := wsStore(keep)
	key, err := keepStore.PasswordFresh("removal-backup")
	must(t, err)
	if key != newPw {
		t.Fatal("the remaining member does not hold the new access key")
	}
	wsSnapshot(t, dir, key, "keep")
}

// TestRestoreOnlyMemberLeavesWorkspaceKeysAloneAgainstRealServer: a member whose
// role may not write the workspace's keys never opens a team backup to replace
// its access key; the owner's device does it.
func TestRestoreOnlyMemberLeavesWorkspaceKeysAloneAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	owner := signedUp(t, root, logs, "readonly-owner@example.test")
	reader := signedUp(t, root, logs, "readonly-reader@example.test")
	gone := signedUp(t, root, logs, "readonly-gone@example.test")

	ws, err := owner.svc.CreateWorkspace("Read-only team")
	must(t, err)
	wsID := ws.ID
	for _, m := range []struct {
		d    device
		role string
	}{{reader, "restore_only"}, {gone, "member"}} {
		token, err := owner.svc.InviteLink(wsID, m.role)
		must(t, err)
		_, err = m.d.svc.AcceptInvite(token)
		must(t, err)
	}
	syncOnce(t, owner.svc)
	syncOnce(t, reader.svc)
	syncOnce(t, gone.svc)

	const login = "tok-readonly-storage"
	ownerStore := wsStore(owner)
	must(t, ownerStore.PutLoginIn(login, map[string]string{"type": "local"}, wsID))
	dir, oldPw := wsNewBackup(t, ownerStore, "readonly-backup", wsID, login)

	_, err = owner.svc.RemoveMember(wsID, userIDFor(t, owner.svc, wsID, "readonly-gone@example.test"))
	must(t, err)
	owner.svc.SetBackupStorage(nil)
	syncOnce(t, owner.svc)

	opened := 0
	hook := akStorage(map[string]bool{login: true})
	reader.svc.SetBackupStorage(func(ctx context.Context, set keystore.BackupSettings) (*backend.RcloneBackend, error) {
		opened++
		return hook(ctx, set)
	})
	_, err = reader.svc.SyncWorkspaces()
	must(t, err)
	if opened != 0 {
		t.Fatalf("the restore-only device opened the team backup %d times to replace its key", opened)
	}
	if !akOpens(t, dir, oldPw) || akKeyCount(t, dir, oldPw) != 1 {
		t.Fatal("the restore-only device changed the team backup's keys")
	}

	owner.svc.SetBackupStorage(akStorage(map[string]bool{login: true}))
	_, err = owner.svc.SyncWorkspaces()
	must(t, err)
	if akOpens(t, dir, oldPw) {
		t.Fatal("the owner's pass left the old access key")
	}
}

// TestCompanySignInSetupAgainstRealServer: company sign-in set-up and domains for
// a workspace. The real server checks the issuer over https, so save fails on
// an address that cannot answer; the secret never shows in a reply.
func TestCompanySignInSetupAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	owner := signedUp(t, root, logs, "sso-owner@example.test")
	ws, err := owner.svc.CreateWorkspace("Company team")
	must(t, err)
	wsID := ws.ID

	sso, err := owner.svc.WorkspaceSSOGet(wsID)
	must(t, err)
	if sso != nil {
		t.Fatalf("a new workspace has company sign-in %+v", sso)
	}

	const secret = "client-secret-never-shown"
	_, err = owner.svc.WorkspaceSSOSave(wsID, "https://127.0.0.1:1", "syncter-client", secret, true)
	if err == nil {
		t.Fatal("save with an issuer that cannot answer succeeded")
	}
	if strings.Contains(err.Error(), secret) {
		t.Fatal("the client secret appears in an error")
	}

	domain, err := owner.svc.WorkspaceDomainAdd(wsID, "company-test.invalid")
	must(t, err)
	if domain.DNSName != "_syncter-verify.company-test.invalid" || !strings.HasPrefix(domain.DNSValue, "syncter-verify=") {
		t.Fatalf("TXT record = %q %q", domain.DNSName, domain.DNSValue)
	}
	list, err := owner.svc.WorkspaceDomains(wsID)
	must(t, err)
	if len(list) != 1 || list[0].Verified {
		t.Fatalf("domains = %+v, want one unverified domain", list)
	}
	if _, err := owner.svc.WorkspaceDomainVerify(wsID, "company-test.invalid"); err == nil {
		t.Fatal("a domain with no TXT record verified")
	}
	must(t, owner.svc.WorkspaceDomainRemove(wsID, "company-test.invalid"))
	if list, err := owner.svc.WorkspaceDomains(wsID); err != nil || len(list) != 0 {
		t.Fatalf("domains after remove = %+v, %v", list, err)
	}
}
