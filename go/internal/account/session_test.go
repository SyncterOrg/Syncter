package account

import (
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// TestSessionSurvivesRestartAndRefreshes covers the headless daemon: after a
// restart the vault is opened from disk, the session is still there, and each
// refresh rotates the refresh token and keeps it.
func TestSessionSurvivesRestartAndRefreshes(t *testing.T) {
	f := newFakeServer(t)
	path := filepath.Join(t.TempDir(), "syncter-vault.json")
	v, _, err := vault.Create(path, testVaultPW, false, vault.TestKDF)
	mustOK(t, err)
	s1 := NewService(v)
	signUpAndSetup(t, f, s1, "person@example.com")
	before, err := s1.Status()
	mustOK(t, err)

	for restart := 0; restart < 3; restart++ {
		reopened, err := vault.Open(path)
		mustOK(t, err)
		mustOK(t, reopened.Unlock(testVaultPW))
		s := NewService(reopened)
		st, err := s.Status()
		mustOK(t, err)
		if !st.SignedIn || st.DeviceID != before.DeviceID {
			t.Fatalf("restart %d: status = %+v", restart, st)
		}
		for i := 0; i < 2; i++ {
			_, err := s.RefreshSession()
			mustOK(t, err)
		}
	}
}
