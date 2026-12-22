package account

import (
	"testing"
)

// TestPreviousKeysMoveBackupsIntoCurrentBundle checks that an old recovery key
// moves the backups of the archived bundle into the current bundle, keeps the
// current keys of backups the current bundle already has, and reports only the
// backups that came back.
func TestPreviousKeysMoveBackupsIntoCurrentBundle(t *testing.T) {
	f := newFakeServer(t)
	email := "previous-keys@example.com"
	a, _ := newTestDevice(t, f)
	oldRecovery := signUpAndSetup(t, f, a, email)
	mustOK(t, a.UpdateBundle(func(b *Bundle) error {
		putBackupKey(b, "backup-old", "old-restic-password")
		putBackupKey(b, "backup-shared", "old-shared-password")
		return nil
	}))
	aDevice := a.mustStatusDevice(t)

	// Start over on a device that holds no key: drop the password copy and
	// the first device's device copy.
	f.deleteCopy(email, "password|")
	f.deleteCopy(email, "device|"+aDevice)
	c, _ := newTestDevice(t, f)
	signInPassword(t, f, c, email)
	_, err := c.StartOverCode()
	mustOK(t, err)
	_, err = c.StartOver(StartOverInput{Code: fakeStartOverCode})
	mustOK(t, err)

	// The current bundle already has backup-shared with a new key.
	mustOK(t, c.UpdateBundle(func(b *Bundle) error {
		putBackupKey(b, "backup-shared", "new-shared-password")
		return nil
	}))

	prev, err := c.TryPreviousRecoveryKey(oldRecovery)
	mustOK(t, err)
	if len(prev.RestoredBackups) != 1 || prev.RestoredBackups[0] != "backup-old" {
		t.Fatalf("restored backups = %v, want only backup-old", prev.RestoredBackups)
	}
	got, err := c.Bundle()
	mustOK(t, err)
	if backupKeyOf(got, "backup-old") != "old-restic-password" {
		t.Fatal("backup-old did not come back into the current bundle")
	}
	if backupKeyOf(got, "backup-shared") != "new-shared-password" {
		t.Fatal("a backup the current bundle holds was overwritten by an old key")
	}

	// A second run moves nothing: the backup is already back.
	again, err := c.TryPreviousRecoveryKey(oldRecovery)
	mustOK(t, err)
	if len(again.RestoredBackups) != 0 {
		t.Fatalf("second run restored %v", again.RestoredBackups)
	}
}

// TestPreviousKeysNeedOpenBundle checks that the merge is refused while the
// current bundle is closed, since it writes that bundle.
func TestPreviousKeysNeedOpenBundle(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	oldRecovery := signUpAndSetup(t, f, a, "previous-closed@example.com")
	aDevice := a.mustStatusDevice(t)
	f.deleteCopy("previous-closed@example.com", "password|")
	f.deleteCopy("previous-closed@example.com", "device|"+aDevice)
	c, _ := newTestDevice(t, f)
	signInPassword(t, f, c, "previous-closed@example.com")
	_, err := c.StartOverCode()
	mustOK(t, err)
	_, err = c.StartOver(StartOverInput{Code: fakeStartOverCode})
	mustOK(t, err)
	c.Lock()
	_, err = c.TryPreviousRecoveryKey(oldRecovery)
	mustErr(t, err, "bundle_locked")
}
