package logins

import (
	"errors"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// spaces is an account with a personal bundle and the workspace w1.
type spaces map[string]*keystore.Keys

func (spaces) Available() bool                                    { return true }
func (spaces) DeviceID() string                                   { return "device" }
func (spaces) Workspaces() []string                               { return []string{"w1"} }
func (s spaces) Read(scope string, _ bool) (keystore.Keys, error) { return *s[scope], nil }
func (s spaces) Change(scope string, mutate func(*keystore.Keys) error) error {
	return mutate(s[scope])
}

func accountForTest() *keystore.Store {
	s := spaces{}
	for _, scope := range []string{"", "w1"} {
		s[scope] = &keystore.Keys{BackupKeys: keystore.Entries{}, StorageLogins: keystore.Entries{}, BackupSettings: keystore.Entries{}}
	}
	return keystore.NewWithSource(func() *vault.Vault { return nil }, s)
}

func mayStore(string) error { return nil }

// A workspace's members can read its logins, so an app of one space never serves another.
func TestOwnAppStaysInItsSpace(t *testing.T) {
	keys := accountForTest()
	start := func(space, id string) error {
		_, err := StartOwnApp(keys, mayStore, `{"provider":"google","redirectUri":"http://localhost/cb","workspaceId":"`+space+`","clientId":"`+id+`","clientSecret":"s"}`)
		return err
	}
	saved := func(space string) any {
		t.Helper()
		out, err := OwnApp(keys, `{"provider":"google","workspaceId":"`+space+`"}`)
		if err != nil {
			t.Fatal(err)
		}
		return out["clientId"]
	}
	var missing *OwnAppError
	if err := start("w1", ""); !errors.As(err, &missing) || missing.Code != "OWN_APP_MISSING" {
		t.Fatalf("without an app: %v", err)
	}
	if err := start("", "mine"); err != nil {
		t.Fatal(err)
	}
	if saved("") != "mine" || saved("w1") != "" {
		t.Errorf("personal %q, workspace %q", saved(""), saved("w1"))
	}
	if err := start("w1", "ours"); err != nil {
		t.Fatal(err)
	}
	if saved("") != "mine" || saved("w1") != "ours" {
		t.Errorf("personal %q, workspace %q", saved(""), saved("w1"))
	}

	// Somebody who may not manage the workspace's storage changes nothing.
	denied := errors.New("denied")
	if _, err := StartOwnApp(keys, func(string) error { return denied }, `{"provider":"google","workspaceId":"w1","clientId":"other","clientSecret":"s"}`); err != denied {
		t.Errorf("without the right: %v", err)
	}
	if saved("w1") != "ours" {
		t.Error("the workspace's app was replaced")
	}
}

// A workspace cannot put its own app in the place of a person's.
func TestAWorkspaceCannotPoseAsThePersonsApp(t *testing.T) {
	keys := accountForTest()
	fields := map[string]string{OwnAppKey: "true", "client_id": "theirs", "client_secret": "s"}
	if err := keys.PutLoginIn("own-app:google", fields, "w1"); err != nil {
		t.Fatal(err)
	}
	if out, err := OwnApp(keys, `{"provider":"google"}`); err != nil || out["clientId"] != "" {
		t.Errorf("offers %v, %v", out, err)
	}
}

func TestOwnAppSignInAsksForWhatItNeeds(t *testing.T) {
	keys := accountForTest()
	started, err := StartOwnApp(keys, mayStore, `{"provider":"google","redirectUri":"http://localhost/cb","clientId":" id ","clientSecret":" s "}`)
	if err != nil {
		t.Fatal(err)
	}
	// Only a person's own Google app may open the whole Drive.
	if !strings.Contains(started.AuthorizationURL, "auth%2Fdrive&") || !strings.Contains(started.AuthorizationURL, "client_id=id&") {
		t.Errorf("opens %s", started.AuthorizationURL)
	}
	if strings.Contains(started.AuthorizationURL, started.Verifier) {
		t.Error("the address gives the verifier away")
	}
	var missing *OwnAppError
	if _, err := StartOwnApp(keys, mayStore, `{"provider":"google","clientId":"id"}`); !errors.As(err, &missing) {
		t.Errorf("without a secret: %v", err)
	}
	// Microsoft takes no secret from such an app, and rclone would send a stored one.
	if _, err := StartOwnApp(keys, mayStore, `{"provider":"onedrive","redirectUri":"x","clientId":"ms","clientSecret":"s"}`); err != nil {
		t.Fatal(err)
	}
	if login, err := keys.Login("own-app:onedrive"); err != nil || login["client_secret"] != "" {
		t.Errorf("keeps a secret for OneDrive: %v", err)
	}
	if _, err := OwnApp(keys, `{"provider":"nothing"}`); !errors.As(err, &missing) {
		t.Errorf("an unknown provider: %v", err)
	}
}
