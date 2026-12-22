//go:build !js

package engine

import (
	"encoding/json"
	"os"
	"path/filepath"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// startPhone starts the engine as the app of one phone does: with its own data
// folder and key store. copyDir is what the phone's backup carries.
func startPhone(t *testing.T, copyDir string) {
	t.Helper()
	t.Cleanup(devicekey.Use(devicekey.NewMemoryCredentials(), false))
	setKeyVault(nil)
	t.Cleanup(func() {
		setKeyVault(nil)
		phoneCopyDir = ""
	})
	t.Setenv("SYNCTER_DATA_DIR", "")
	mustEnvelope(t, SyncterConfigure(jsonOf(map[string]any{
		"data_dir": filepath.Join(t.TempDir(), "data"), "phone_copy_dir": copyDir,
	})))
}

func fillPhone(t *testing.T) {
	t.Helper()
	st, err := store.OpenOrCreate(appdirs.DatabasePath(), "https://sync.example")
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	for _, err := range []error{
		st.UpsertRepository(store.Repository{ID: "backup", Name: "Photos", Path: "photos", Type: "rclone"}),
		st.SaveConnection(store.Connection{ID: "c1", Provider: "sftp", DisplayName: "NAS", RcloneConfig: `{"loginToken":"t"}`}),
		st.SetPreference("sync_policy::backup", `{"trigger":"scheduled"}`),
		st.SetPreference("activity_ledger_v1", `["holiday.jpg"]`),
		st.SetPreference("folder_bookmark:/DCIM", "x"),
		st.SetSetting("pin_limit_bytes", "5"),
		st.SetSetting("indexed::backup", "all"),
	} {
		if err != nil {
			t.Fatal(err)
		}
	}
}

func writeCopy(t *testing.T) (written bool) {
	t.Helper()
	out := PhoneCopyWrite("{}")
	mustEnvelope(t, out)
	data := keyTestEnvelope(t, out)["data"].(map[string]any)
	return data["written"].(bool)
}

func TestANewPhoneStartsFromTheCopy(t *testing.T) {
	copyDir := filepath.Join(t.TempDir(), "phone_copy")
	startPhone(t, copyDir)
	fillPhone(t)
	if writeCopy(t) {
		t.Fatal("a copy was written without an open vault")
	}
	recovery := keyTestDataString(t, VaultCreateLocal("{}"), "recoveryKey")
	if !writeCopy(t) || exists(filepath.Join(copyDir, phoneCopyVault)) {
		t.Fatal("want a copy, without the vault whose recovery key was not saved yet")
	}
	mustEnvelope(t, VaultConfirmRecoveryKeySaved("{}"))
	if !writeCopy(t) || !exists(filepath.Join(copyDir, phoneCopyVault)) {
		t.Fatal("want a copy with the vault")
	}

	startPhone(t, copyDir) // a new phone, without the old one's key
	st, err := store.Open(appdirs.DatabasePath())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if r, err := st.Repository("backup"); err != nil || r.Name != "Photos" {
		t.Errorf("backup = %+v, %v", r, err)
	}
	if c, err := st.Connection("c1"); err != nil || c.DisplayName != "NAS" {
		t.Errorf("connection = %+v, %v", c, err)
	}
	if url, _ := st.ServerURL(); url != "https://sync.example" {
		t.Errorf("server = %q", url)
	}
	prefs, err := st.Preferences()
	if err != nil {
		t.Fatal(err)
	}
	if raw, _ := json.Marshal(prefs); string(raw) != `{"sync_policy::backup":"{\"trigger\":\"scheduled\"}"}` {
		t.Errorf("preferences = %s, want the policy only", raw)
	}
	if v, ok, _ := st.Setting("pin_limit_bytes"); !ok || v != "5" {
		t.Errorf("pin limit = %q", v)
	}
	if _, ok, _ := st.Setting("indexed::backup"); ok {
		t.Error("the new phone thinks it has the search index")
	}

	// Before the vault is open here, going to the background changes nothing.
	if writeCopy(t) || !exists(filepath.Join(copyDir, phoneCopyVault)) {
		t.Fatal("the copy lost the vault that is still to be opened")
	}
	mustEnvelope(t, VaultReopenWithRecoveryKey(jsonOf(map[string]any{"recoveryKey": recovery})))
}

// The keys of an account come from the server. A copy of its session would make
// two phones the same device.
func TestTheCopyOfAnAccountHasNoVault(t *testing.T) {
	copyDir := filepath.Join(t.TempDir(), "phone_copy")
	startPhone(t, copyDir)
	fillPhone(t)
	mustEnvelope(t, VaultCreateLocal("{}"))
	mustEnvelope(t, VaultConfirmRecoveryKeySaved("{}"))
	writeCopy(t)
	if err := currentKeyVault().SetSetting("account", map[string]any{"email": "a@example.com"}); err != nil {
		t.Fatal(err)
	}
	if !writeCopy(t) || exists(filepath.Join(copyDir, phoneCopyVault)) {
		t.Fatal("the copy still has a vault after the sign-in")
	}
}

func TestAPhoneWithDataKeepsIt(t *testing.T) {
	copyDir := filepath.Join(t.TempDir(), "phone_copy")
	startPhone(t, copyDir)
	fillPhone(t)
	mustEnvelope(t, VaultCreateLocal("{}"))
	writeCopy(t)

	st, err := store.Open(appdirs.DatabasePath())
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := st.SetPreference("activity_ledger_v1", "newer"); err != nil {
		t.Fatal(err)
	}
	mustEnvelope(t, SyncterConfigure(jsonOf(map[string]any{"phone_copy_dir": copyDir})))
	if v, err := st.Preference("activity_ledger_v1"); err != nil || v != "newer" {
		t.Fatalf("the phone's own data was replaced: %q, %v", v, err)
	}
}

// A copy that cannot be read must not stop the app from starting.
func TestABrokenCopyIsIgnored(t *testing.T) {
	copyDir := t.TempDir()
	if err := os.WriteFile(filepath.Join(copyDir, phoneCopyDatabase), []byte("not a database"), 0o600); err != nil {
		t.Fatal(err)
	}
	startPhone(t, copyDir)
	if exists(appdirs.DatabasePath()) {
		t.Fatal("a broken copy was put in place")
	}
}
