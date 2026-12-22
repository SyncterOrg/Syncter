package accounts

import (
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// webKeys is the web build's key store over one in-memory account service: no
// vault, so the bundle is the only source of keys.
func webKeys(svc *account.Service) *keystore.Store {
	return keystore.NewWithSource(func() *vault.Vault { return nil }, account.KeySource(svc))
}

// TestWebAccountMemoryAgainstRealServer runs the web build's account path on the
// host: sign-up, a backup key written and read back, sign-in on a second
// browser session, and sign-out leaving nothing signed in.
func TestWebAccountMemoryAgainstRealServer(t *testing.T) {
	bin := buildServer(t)
	root, logs := startServer(t, bin)
	email := "web-memory-test@example.test"

	web := account.NewMemoryService()
	signUp, err := web.SignUp(account.SignUpInput{Email: email, Password: accountPassword, DeviceName: "Web browser", Platform: "web", ServerURL: root})
	if err != nil {
		t.Fatalf("sign-up: %v", err)
	}
	if _, err := web.ConfirmEmail(waitCode(t, logs, email, "signup_verify")); err != nil {
		t.Fatalf("confirm: %v", err)
	}
	if st, err := web.Status(); err != nil || !st.SignedIn || !st.BundleOpen {
		t.Fatalf("status after setup: %+v, %v", st, err)
	}
	if signUp.DeviceID == "" {
		t.Fatal("sign-up returned no deviceId for the browser to keep")
	}

	const backupID = "web-backup-1"
	const backupKey = "web key value 2026"
	if err := webKeys(web).PutPassword(backupID, backupKey); err != nil {
		t.Fatalf("put key: %v", err)
	}
	if got, err := webKeys(web).Password(backupID); err != nil || got != backupKey {
		t.Fatalf("read key back: err %v, match %v", err, got == backupKey)
	}

	// A second browser session signs in with the password and reads the key
	// from the bundle, so the bundle really is on the server.
	second := account.NewMemoryService()
	// The browser names its last device entry, so the new one replaces it.
	res, err := second.SignIn(account.SignInInput{Email: email, Password: accountPassword, DeviceName: "Web browser", Platform: "web", ServerURL: root, DeviceID: signUp.DeviceID})
	if err != nil {
		t.Fatalf("second sign-in: %v", err)
	}
	if res.Status != "signed_in" || res.BundleOpen == nil || !*res.BundleOpen {
		t.Fatalf("second sign-in = %+v, want the bundle open", res)
	}
	if res.DeviceID == "" {
		t.Fatal("second sign-in returned no deviceId")
	}
	if st, err := second.Status(); err != nil || st.DeviceID != res.DeviceID {
		t.Fatalf("status device id %q, want the sign-in's %q (err %v)", st.DeviceID, res.DeviceID, err)
	}
	devices, err := second.ListDevices()
	if err != nil || len(devices) != 1 {
		t.Fatalf("devices after the second session = %d, want one browser (err %v)", len(devices), err)
	}
	if got, err := webKeys(second).Password(backupID); err != nil || got != backupKey {
		t.Fatalf("second session key: err %v, match %v", err, got == backupKey)
	}

	if _, err := second.SignOutThisDevice(); err != nil {
		t.Fatalf("sign-out: %v", err)
	}
	if st, _ := second.Status(); st.SignedIn || st.BundleOpen {
		t.Fatalf("after sign-out status = %+v, want signed out", st)
	}
	if _, err := webKeys(second).Password(backupID); !errors.Is(err, keystore.ErrNoVault) {
		t.Fatalf("signed-out key read err = %v, want ErrNoVault", err)
	}
	if _, err := web.SignOutThisDevice(); err != nil {
		t.Fatalf("first sign-out: %v", err)
	}
}

// TestWebBuildWritesNoBrowserStorage checks that nothing under go/cmd/wasm uses
// browser storage, so keys, bundles and tokens never reach it.
func TestWebBuildWritesNoBrowserStorage(t *testing.T) {
	forbidden := []string{"localStorage", "sessionStorage", "indexedDB", "document.cookie", "caches."}
	err := filepath.Walk(filepath.Join("..", "..", "cmd", "wasm"), func(path string, info os.FileInfo, err error) error {
		if err != nil || info.IsDir() || !strings.HasSuffix(path, ".go") {
			return err
		}
		body, err := os.ReadFile(path)
		if err != nil {
			return err
		}
		for _, word := range forbidden {
			if strings.Contains(string(body), word) {
				t.Errorf("%s uses %s", filepath.Base(path), word)
			}
		}
		return nil
	})
	if err != nil {
		t.Fatalf("walk cmd/wasm: %v", err)
	}
}
