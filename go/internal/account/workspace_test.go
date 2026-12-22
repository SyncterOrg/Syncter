package account

import "testing"

// TestForgetWorkspaceDropsTeamKeyNowOrOnNextOpen checks the removal hook: the
// team key of one workspace leaves the bundle, the personal keys and other
// workspaces stay, and a removal that arrives while the bundle is closed waits
// for the next open.
func TestForgetWorkspaceDropsTeamKeyNowOrOnNextOpen(t *testing.T) {
	f := newFakeServer(t)
	email := "workspace-forget@example.com"
	a, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, a, email)
	mustOK(t, a.UpdateBundle(func(b *Bundle) error {
		b.TeamKeys["ws-one"] = "team-key-one"
		b.TeamKeys["ws-two"] = "team-key-two"
		putBackupKey(b, "backup-1", "personal-restic-password")
		return nil
	}))

	// Open bundle: the server copy changes at once.
	mustOK(t, a.ForgetWorkspace("ws-one"))
	got, err := a.Bundle()
	mustOK(t, err)
	if _, ok := got.TeamKeys["ws-one"]; ok {
		t.Fatal("removed workspace key is still in the open bundle")
	}
	if got.TeamKeys["ws-two"] != "team-key-two" || backupKeyOf(got, "backup-1") != "personal-restic-password" {
		t.Fatalf("other keys changed: %+v", got)
	}

	// Closed bundle: the removal waits in the account setting.
	a.Lock()
	mustOK(t, a.ForgetWorkspace("ws-two"))
	mustOK(t, a.Unlock())
	got, err = a.Bundle()
	mustOK(t, err)
	if _, ok := got.TeamKeys["ws-two"]; ok {
		t.Fatal("workspace key survived the next open")
	}
	if backupKeyOf(got, "backup-1") != "personal-restic-password" {
		t.Fatal("personal backup key was dropped")
	}

	// Another device reads the server copy and sees the same result.
	b, _ := newTestDevice(t, f)
	res := signInPassword(t, f, b, email)
	if res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatalf("second device did not open the bundle: %+v", res)
	}
	other, err := b.Bundle()
	mustOK(t, err)
	if len(other.TeamKeys) != 0 {
		t.Fatalf("server bundle still has team keys: %+v", other.TeamKeys)
	}
	if backupKeyOf(other, "backup-1") != "personal-restic-password" {
		t.Fatal("second device lost the personal backup key")
	}
}

func TestForgetWorkspaceWhenSignedOutDoesNothing(t *testing.T) {
	f := newFakeServer(t)
	a, _ := newTestDevice(t, f)
	mustOK(t, a.ForgetWorkspace("ws-one"))
	st, err := a.Status()
	mustOK(t, err)
	if st.SignedIn {
		t.Fatal("forgetting a workspace signed the device in")
	}
}
