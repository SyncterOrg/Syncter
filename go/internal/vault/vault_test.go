package vault

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

const (
	testPassword   = "correct horse battery staple"
	dartVectorPath = "testdata/dart_vault.json"
)

type interopVector struct {
	Password     string          `json:"password"`
	RecoveryCode string          `json:"recoveryCode"`
	Record       json.RawMessage `json:"record"`
}

func loadVector(t *testing.T, path string) interopVector {
	t.Helper()
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read vector %s: %v", path, err)
	}
	var vec interopVector
	if err := json.Unmarshal(raw, &vec); err != nil {
		t.Fatalf("parse vector %s: %v", path, err)
	}
	return vec
}

func TestReadsDartVault(t *testing.T) {
	vec := loadVector(t, dartVectorPath)
	rec, err := DecodeRecord(vec.Record)
	if err != nil {
		t.Fatalf("decode record: %v", err)
	}
	path := filepath.Join(t.TempDir(), "vault.json")
	if err := Save(path, rec); err != nil {
		t.Fatalf("save: %v", err)
	}

	v, err := Open(path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	if err := v.Unlock(vec.Password); err != nil {
		t.Fatalf("unlock: %v", err)
	}
	if got, ok := v.BackupKey("repo-1"); !ok || got != "secret-1" {
		t.Fatalf("BackupKey(repo-1) = %q, %v; want secret-1", got, ok)
	}
	if got, ok := v.Setting("theme"); !ok || got != "dark" {
		t.Fatalf("Setting(theme) = %v, %v; want dark", got, ok)
	}

	v.Lock()
	err = v.Unlock("wrong password")
	var ve *Error
	if !errors.As(err, &ve) || ve.Code != "vault_bad_credentials" {
		t.Fatalf("wrong password error = %v; want vault_bad_credentials", err)
	}

	v2, err := Open(path)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	if err := v2.UnlockWithRecovery(vec.RecoveryCode); err != nil {
		t.Fatalf("unlock with recovery: %v", err)
	}
	if got, ok := v2.BackupKey("repo-1"); !ok || got != "secret-1" {
		t.Fatalf("recovery BackupKey(repo-1) = %q, %v; want secret-1", got, ok)
	}
	if got, ok := v2.Setting("theme"); !ok || got != "dark" {
		t.Fatalf("recovery Setting(theme) = %v, %v; want dark", got, ok)
	}
}

func TestRoundTrip(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	v, code, err := Create(path, testPassword, true, TestKDF)
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if code == "" {
		t.Fatal("create returned no recovery code")
	}
	if !v.Unlocked() {
		t.Fatal("vault should be unlocked after create")
	}
	if v.Record.Generation != 1 {
		t.Fatalf("generation after create = %d; want 1", v.Record.Generation)
	}

	if err := v.SetBackupKey("repo-1", "secret-1"); err != nil {
		t.Fatalf("SetBackupKey: %v", err)
	}
	if v.Record.Generation != 2 {
		t.Fatalf("generation after SetBackupKey = %d; want 2", v.Record.Generation)
	}

	if err := v.SetSetting("theme", "dark"); err != nil {
		t.Fatalf("SetSetting: %v", err)
	}
	if v.Record.Generation != 3 {
		t.Fatalf("generation after SetSetting = %d; want 3", v.Record.Generation)
	}

	v2, err := Open(path)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	if v2.Record.Generation != 3 {
		t.Fatalf("generation on disk = %d; want 3", v2.Record.Generation)
	}
	if err := v2.Unlock(testPassword); err != nil {
		t.Fatalf("unlock: %v", err)
	}
	if got, ok := v2.BackupKey("repo-1"); !ok || got != "secret-1" {
		t.Fatalf("BackupKey(repo-1) = %q, %v; want secret-1", got, ok)
	}
	if got, ok := v2.Setting("theme"); !ok || got != "dark" {
		t.Fatalf("Setting(theme) = %v, %v; want dark", got, ok)
	}
}

func TestRebaseAcrossHandles(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	if _, _, err := Create(path, testPassword, false, TestKDF); err != nil {
		t.Fatalf("create: %v", err)
	}
	a, err := Open(path)
	if err != nil {
		t.Fatalf("open handle A: %v", err)
	}
	if err := a.Unlock(testPassword); err != nil {
		t.Fatalf("unlock A: %v", err)
	}
	b, err := Open(path)
	if err != nil {
		t.Fatalf("open handle B: %v", err)
	}
	if err := b.Unlock(testPassword); err != nil {
		t.Fatalf("unlock B: %v", err)
	}

	if err := a.SetBackupKey("r1", "k1"); err != nil {
		t.Fatalf("A.SetBackupKey: %v", err)
	}
	if err := b.SetBackupKey("r2", "k2"); err != nil {
		t.Fatalf("B.SetBackupKey: %v", err)
	}
	if b.Record.Generation != 3 {
		t.Fatalf("B generation after rebase = %d; want 3", b.Record.Generation)
	}

	c, err := Open(path)
	if err != nil {
		t.Fatalf("open handle C: %v", err)
	}
	if err := c.Unlock(testPassword); err != nil {
		t.Fatalf("unlock C: %v", err)
	}
	if c.Record.Generation != 3 {
		t.Fatalf("generation on disk = %d; want 3", c.Record.Generation)
	}
	if got, ok := c.BackupKey("r1"); !ok || got != "k1" {
		t.Fatalf("BackupKey(r1) = %q, %v; want k1", got, ok)
	}
	if got, ok := c.BackupKey("r2"); !ok || got != "k2" {
		t.Fatalf("BackupKey(r2) = %q, %v; want k2", got, ok)
	}
}

func TestChangePasswordAfterConcurrentWrite(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	if _, _, err := Create(path, testPassword, false, TestKDF); err != nil {
		t.Fatalf("create: %v", err)
	}
	a, err := Open(path)
	if err != nil {
		t.Fatalf("open handle A: %v", err)
	}
	if err := a.Unlock(testPassword); err != nil {
		t.Fatalf("unlock A: %v", err)
	}
	b, err := Open(path)
	if err != nil {
		t.Fatalf("open handle B: %v", err)
	}
	if err := b.Unlock(testPassword); err != nil {
		t.Fatalf("unlock B: %v", err)
	}

	if err := a.SetBackupKey("repo-a", "key-a"); err != nil {
		t.Fatalf("A.SetBackupKey: %v", err)
	}
	newPassword := "a brand new vault password"
	if err := b.ChangePassword(newPassword); err != nil {
		t.Fatalf("B.ChangePassword: %v", err)
	}
	if b.Record.Generation != 3 {
		t.Fatalf("B generation after ChangePassword = %d; want 3", b.Record.Generation)
	}

	c, err := Open(path)
	if err != nil {
		t.Fatalf("open handle C: %v", err)
	}
	if err := c.Unlock(newPassword); err != nil {
		t.Fatalf("unlock C with new password: %v", err)
	}
	if got, ok := c.BackupKey("repo-a"); !ok || got != "key-a" {
		t.Fatalf("BackupKey(repo-a) = %q, %v; want key-a", got, ok)
	}
	if err := c.Unlock(testPassword); err == nil {
		t.Fatal("unlock C with old password should fail")
	}
}

func TestReplacedVaultConflict(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	// The replacement starts at generation 1 like the original: the data
	// envelope nonce, not the generation, tells them apart.
	if _, _, err := Create(path, testPassword, false, TestKDF); err != nil {
		t.Fatalf("create: %v", err)
	}
	b, err := Open(path)
	if err != nil {
		t.Fatalf("open handle B: %v", err)
	}
	if err := b.Unlock(testPassword); err != nil {
		t.Fatalf("unlock B: %v", err)
	}

	if err := os.Remove(path); err != nil {
		t.Fatalf("remove vault: %v", err)
	}
	_ = os.Remove(path + ".bak")
	otherPassword := "another vault password"
	if _, _, err := Create(path, otherPassword, false, TestKDF); err != nil {
		t.Fatalf("create replacement: %v", err)
	}

	err = b.SetBackupKey("repo-2", "secret-2")
	var ve *Error
	if !errors.As(err, &ve) || ve.Code != "vault_conflict" {
		t.Fatalf("mutation on replaced vault error = %v; want vault_conflict", err)
	}
}

func TestLockFileCreated(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	v, _, err := Create(path, testPassword, false, TestKDF)
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if err := v.SetBackupKey("repo-1", "secret-1"); err != nil {
		t.Fatalf("SetBackupKey: %v", err)
	}
	if _, err := os.Stat(path + ".lock"); err != nil {
		t.Fatalf("lock file after write: %v", err)
	}
}

func TestRecoveryCode(t *testing.T) {
	code := NewRecoveryCode()
	if strings.Count(code, "-") != 8 {
		t.Fatalf("code %q should be nine groups of four", code)
	}
	normalized, err := NormalizeRecoveryCode(code)
	if err != nil {
		t.Fatalf("normalize: %v", err)
	}
	if normalized != code {
		t.Fatalf("normalize(code) = %q; want %q", normalized, code)
	}

	lower := strings.ToLower(code)
	got, err := NormalizeRecoveryCode(lower)
	if err != nil || got != code {
		t.Fatalf("normalize(lowercase) = %q, %v; want %q", got, err, code)
	}

	// Find a code that contains both digits so the substitutions bite.
	var subSource string
	for i := 0; i < 1000; i++ {
		c := NewRecoveryCode()
		if strings.Contains(c, "0") && strings.Contains(c, "1") {
			subSource = c
			break
		}
	}
	if subSource == "" {
		t.Fatal("no recovery code with both 0 and 1 in 1000 tries")
	}
	withOI := strings.NewReplacer("0", "O", "1", "I").Replace(subSource)
	got, err = NormalizeRecoveryCode(withOI)
	if err != nil || got != subSource {
		t.Fatalf("normalize(O/I substitutions) = %q, %v; want %q", got, err, subSource)
	}
	withOL := strings.NewReplacer("0", "O", "1", "L").Replace(subSource)
	got, err = NormalizeRecoveryCode(strings.ToLower(withOL))
	if err != nil || got != subSource {
		t.Fatalf("normalize(lowercase O/L substitutions) = %q, %v; want %q", got, err, subSource)
	}

	last := subSource[len(subSource)-1]
	replacement := "0"
	if last == '0' {
		replacement = "1"
	}
	broken := subSource[:len(subSource)-1] + replacement
	_, err = NormalizeRecoveryCode(broken)
	var ve *Error
	if !errors.As(err, &ve) || ve.Code != "recovery_bad_checksum" {
		t.Fatalf("broken checksum error = %v; want recovery_bad_checksum", err)
	}
}

func TestWritesGoVector(t *testing.T) {
	if os.Getenv("WRITE_GO_VECTOR") != "1" {
		t.Skip("set WRITE_GO_VECTOR=1 to write testdata/go_vault.json")
	}
	path := filepath.Join(t.TempDir(), "vault.json")
	v, code, err := Create(path, "go side password 123", true, TestKDF)
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if err := v.SetBackupKey("repo-go", "secret-go"); err != nil {
		t.Fatalf("SetBackupKey: %v", err)
	}
	if err := v.SetSetting("from", "go"); err != nil {
		t.Fatalf("SetSetting: %v", err)
	}
	raw, err := os.ReadFile(path)
	if err != nil {
		t.Fatalf("read vault file: %v", err)
	}
	vec := struct {
		Password     string          `json:"password"`
		RecoveryCode string          `json:"recoveryCode"`
		Record       json.RawMessage `json:"record"`
	}{
		Password:     "go side password 123",
		RecoveryCode: code,
		Record:       raw,
	}
	out, err := json.Marshal(vec)
	if err != nil {
		t.Fatalf("encode vector: %v", err)
	}
	if err := os.MkdirAll("testdata", 0o755); err != nil {
		t.Fatalf("create testdata: %v", err)
	}
	if err := os.WriteFile("testdata/go_vault.json", out, 0o644); err != nil {
		t.Fatalf("write vector: %v", err)
	}
}

func TestRefreshSeesOtherHandlesWrites(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	a, _, err := Create(path, testPassword, false, TestKDF)
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	b, err := Open(path)
	if err != nil {
		t.Fatalf("open: %v", err)
	}
	if err := b.Unlock(testPassword); err != nil {
		t.Fatalf("unlock: %v", err)
	}
	if err := a.SetBackupKey("repo-1", "secret-1"); err != nil {
		t.Fatalf("SetBackupKey: %v", err)
	}
	if _, ok := b.BackupKey("repo-1"); ok {
		t.Fatal("B sees the key before Refresh")
	}
	if err := b.Refresh(); err != nil {
		t.Fatalf("Refresh: %v", err)
	}
	if got, ok := b.BackupKey("repo-1"); !ok || got != "secret-1" {
		t.Fatalf("after Refresh BackupKey = %q, %v", got, ok)
	}
}

func TestUnlockWithKeyUnderFileLock(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	v, _, err := Create(path, testPassword, false, TestKDF)
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	if err := v.SetBackupKey("repo-1", "secret-1"); err != nil {
		t.Fatal(err)
	}
	key := v.KeyCopy()
	if len(key) != 32 {
		t.Fatalf("key length = %d, want 32", len(key))
	}
	unlocked, err := UnlockWithKey(path, key)
	if err != nil {
		t.Fatalf("UnlockWithKey: %v", err)
	}
	if got, ok := unlocked.BackupKey("repo-1"); !ok || got != "secret-1" {
		t.Fatalf("BackupKey = %q, %v, want secret-1", got, ok)
	}
	wrong := append([]byte(nil), key...)
	wrong[0] ^= 0xff
	if _, err := UnlockWithKey(path, wrong); err == nil {
		t.Fatal("wrong key unlocked the vault")
	}
	if _, err := UnlockWithKey(path, key[:16]); err == nil {
		t.Fatal("short key unlocked the vault")
	}
	unlocked.Lock()
	if unlocked.Unlocked() || unlocked.KeyCopy() != nil {
		t.Fatal("Lock kept the key in memory")
	}
}
