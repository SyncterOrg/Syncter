package accounts

import (
	"sync"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// localBackup keeps a backup's key in d's own vault, as a device without an account does.
func localBackup(t *testing.T, d device, id, password string) {
	t.Helper()
	must(t, keystore.New(func() *vault.Vault { return d.v }).PutPassword(id, password))
}

// wantBackups checks the backups whose keys the account holds, as d reads them now.
func wantBackups(t *testing.T, d device, want ...string) {
	t.Helper()
	if got := liveBackupIDs(t, account.KeySource(d.svc)); !equalIDs(got, want) {
		t.Fatalf("the account holds the keys of %v, want %v", got, want)
	}
}

// signUpOnly makes an account on d and never confirms its email.
func signUpOnly(t *testing.T, d device, root, email string) {
	t.Helper()
	_, err := d.svc.SignUp(account.SignUpInput{
		Email: email, Password: accountPassword, DeviceName: "Old Mac", Platform: "macos", ServerURL: root,
	})
	must(t, err)
}

func resetPassword(t *testing.T, d device, logs *syncBuffer, root, email string) {
	t.Helper()
	_, err := d.svc.RequestPasswordReset(email, root)
	must(t, err)
	must(t, d.svc.ResetPassword(account.ResetPasswordInput{
		Email: email, Code: waitCode(t, logs, email, "password_reset"), Password: resetAccountPassword, ServerURL: root,
	}))
}

// TestResetOfAnUnconfirmedAccountMakesItsKeysAgainstRealServer: a person signs up, never
// types the code and resets the password later. Signing in on the same device makes the
// account's keys, shows a recovery key and takes the device's backups along.
func TestResetOfAnUnconfirmedAccountMakesItsKeysAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "unconfirmed-reset@example.com"
	old := newDevice(t)
	localBackup(t, old, "backup-1", "pw-1")
	signUpOnly(t, old, root, email)
	localBackup(t, old, "backup-2", "pw-2")

	other := newDevice(t)
	resetPassword(t, other, logs, root, email)
	// The old device may meet the ended session before the person signs in again.
	_, _ = old.svc.Pass()

	res := signInOn(t, old, root, email, resetAccountPassword)
	if !opened(res) || res.RecoveryKey == "" || res.BackupsMoved != 2 {
		t.Fatalf("sign-in = open %v, recovery key shown %v, moved %d; want open keys, a recovery key and 2 backups",
			opened(res), res.RecoveryKey != "", res.BackupsMoved)
	}
	wantBackups(t, old, "backup-1", "backup-2")

	b := newDevice(t)
	if r := signInOn(t, b, root, email, resetAccountPassword); !opened(r) || r.RecoveryKey != "" {
		t.Fatalf("second device = open %v, recovery key shown %v; want open keys only", opened(r), r.RecoveryKey != "")
	}
	wantBackups(t, b, "backup-1", "backup-2")

	deleteCopy(t, b, "password")
	c := newDevice(t)
	if opened(signInOn(t, c, root, email, resetAccountPassword)) {
		t.Fatal("setup: the keys opened without the password copy")
	}
	must(t, c.svc.UnlockWithRecoveryKey(res.RecoveryKey))
	wantBackups(t, c, "backup-1", "backup-2")
}

// TestTwoDevicesMakeTheFirstKeysAgainstRealServer signs two devices in at the same time
// to an account without keys. Both end with the same keys and each other's backups, and
// only one recovery key is shown.
func TestTwoDevicesMakeTheFirstKeysAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "first-keys-race@example.com"
	signUpOnly(t, newDevice(t), root, email)
	resetPassword(t, newDevice(t), logs, root, email)

	devices := []device{newDevice(t), newDevice(t)}
	localBackup(t, devices[0], "backup-1", "pw-1")
	localBackup(t, devices[1], "backup-2", "pw-2")
	results := make([]account.SignInResult, len(devices))
	errs := make([]error, len(devices))
	var wg sync.WaitGroup
	for i, d := range devices {
		wg.Go(func() {
			results[i], errs[i] = d.svc.SignIn(account.SignInInput{
				Email: email, Password: resetAccountPassword, DeviceName: "Device", Platform: "macos", ServerURL: root,
			})
		})
	}
	wg.Wait()
	recovery := ""
	for i, d := range devices {
		must(t, errs[i])
		if !opened(results[i]) {
			_, err := d.svc.Pass()
			must(t, err)
		}
		if key := results[i].RecoveryKey; key != "" {
			if recovery != "" {
				t.Fatal("both devices show a recovery key")
			}
			recovery = key
		}
	}
	if recovery == "" {
		t.Fatal("no device shows a recovery key")
	}
	wantBackups(t, devices[0], "backup-1", "backup-2")
	wantBackups(t, devices[1], "backup-1", "backup-2")

	deleteCopy(t, devices[0], "password")
	c := newDevice(t)
	signInOn(t, c, root, email, resetAccountPassword)
	must(t, c.svc.UnlockWithRecoveryKey(recovery))
}
