//go:build !js

package engine

import (
	"encoding/base64"
	"encoding/json"
	"path/filepath"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/vault"
)

// resetAccountService drops the process account service so each test starts
// with no vault open.
func resetAccountService(t *testing.T) {
	t.Helper()
	accountMu.Lock()
	accountSvc = nil
	accountMu.Unlock()
	t.Cleanup(func() {
		accountMu.Lock()
		accountSvc = nil
		accountMu.Unlock()
	})
}

// accountEnvelope decodes an account export's reply.
func accountEnvelope(t *testing.T, raw string) (success bool, code string, data map[string]any) {
	t.Helper()
	var env struct {
		Success bool           `json:"success"`
		Code    string         `json:"code"`
		Data    map[string]any `json:"data"`
	}
	if err := json.Unmarshal([]byte(raw), &env); err != nil {
		t.Fatalf("envelope %q: %v", raw, err)
	}
	return env.Success, env.Code, env.Data
}

func TestAccountStatusWithoutVault(t *testing.T) {
	resetAccountService(t)
	ok, _, data := accountEnvelope(t, AccountStatus("{}"))
	if !ok || data["vaultOpen"] != false || data["signedIn"] != false {
		t.Fatalf("status without vault = %v", data)
	}
}

func TestAccountNeedsVaultAndKeyFormat(t *testing.T) {
	resetAccountService(t)
	ok, code, _ := accountEnvelope(t, AccountSignUp(`{"email":"a@example.com","accountPassword":"correct horse battery","deviceName":"Mac"}`))
	if ok || code != "vault_not_open" {
		t.Fatalf("sign-up without vault: ok=%v code=%q", ok, code)
	}
	ok, code, _ = accountEnvelope(t, AccountOpenVault(`{"vaultKeyB64":"not base64!"}`))
	if ok || code != "vault_key_invalid" {
		t.Fatalf("bad vault key: ok=%v code=%q", ok, code)
	}
	ok, code, _ = accountEnvelope(t, AccountOpenVault(`[1,2`))
	if ok || code != "invalid_request" {
		t.Fatalf("bad input: ok=%v code=%q", ok, code)
	}
}

func TestAccountOpenVaultAndStatus(t *testing.T) {
	resetAccountService(t)
	path := filepath.Join(t.TempDir(), "vault.json")
	v, _, err := vault.Create(path, "vault password for tests", false, vault.TestKDF)
	if err != nil {
		t.Fatal(err)
	}
	key := v.KeyCopy()
	input, _ := json.Marshal(map[string]string{
		"vaultPath":   path,
		"vaultKeyB64": base64.StdEncoding.EncodeToString(key),
	})
	ok, _, data := accountEnvelope(t, AccountOpenVault(string(input)))
	if !ok || data["opened"] != true {
		t.Fatalf("open vault = %v", data)
	}
	ok, _, data = accountEnvelope(t, AccountStatus("{}"))
	if !ok || data["vaultOpen"] != true || data["bundleOpen"] != false {
		t.Fatalf("status with vault = %v", data)
	}
	raw := AccountStatus("{}")
	if strings.Contains(raw, base64.StdEncoding.EncodeToString(key)) {
		t.Fatal("status output contains the vault key")
	}
}

func TestAccountLockWithoutSession(t *testing.T) {
	resetAccountService(t)
	ok, _, data := accountEnvelope(t, AccountLock("{}"))
	if !ok || data["bundleOpen"] != false {
		t.Fatalf("lock = %v", data)
	}
}

// TestAccountRecoveryExportsNeedSession checks that the recovery exports fail
// without a vault and a session, and that confirm needs a session too.
func TestAccountRecoveryExportsNeedSession(t *testing.T) {
	resetAccountService(t)
	ok, code, _ := accountEnvelope(t, AccountRenewRecoveryKey("{}"))
	if ok || code != "vault_not_open" {
		t.Fatalf("renew without vault: ok=%v code=%q", ok, code)
	}
	ok, code, _ = accountEnvelope(t, AccountConfirmRecoveryKeySaved("{}"))
	if ok || code != "vault_not_open" {
		t.Fatalf("confirm without vault: ok=%v code=%q", ok, code)
	}
}

func TestAccountPasswordAndStartOverExportsNeedVault(t *testing.T) {
	resetAccountService(t)
	for name, out := range map[string]string{
		"ChangePassword":      AccountChangePassword(`{"accountPassword":"old password 2026","newAccountPassword":"new password 2026"}`),
		"ResetPassword":       AccountResetPassword(`{"email":"a@example.com","code":"","accountPassword":"new password 2026"}`),
		"SetPasswordCopy":     AccountSetPasswordCopy(`{"accountPassword":"new password 2026"}`),
		"StartOverCode":       AccountStartOverCode("{}"),
		"StartOver":           AccountStartOver(`{"code":"123456"}`),
		"TryPreviousRecovery": AccountTryPreviousRecoveryKey(`{"recoveryKey":"23456789ABCDEFGHJKMNPQRSTVWXYZ23"}`),
	} {
		ok, code, _ := accountEnvelope(t, out)
		want := "vault_not_open"
		if name == "ResetPassword" {
			want = "code_required"
		}
		if ok || code != want {
			t.Fatalf("%s without vault: ok=%v code=%q, want %s", name, ok, code, want)
		}
	}
}
