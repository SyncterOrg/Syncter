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

func TestConflictGuard(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	v1, _, err := Create(path, testPassword, false, TestKDF)
	if err != nil {
		t.Fatalf("create: %v", err)
	}
	v2, err := Open(path)
	if err != nil {
		t.Fatalf("open second vault: %v", err)
	}
	if err := v2.Unlock(testPassword); err != nil {
		t.Fatalf("unlock second vault: %v", err)
	}

	if err := v1.SetBackupKey("repo-a", "secret-a"); err != nil {
		t.Fatalf("first mutation: %v", err)
	}
	err = v2.SetBackupKey("repo-b", "secret-b")
	var ve *Error
	if !errors.As(err, &ve) || ve.Code != "vault_conflict" {
		t.Fatalf("second mutation error = %v; want vault_conflict", err)
	}

	v3, err := Open(path)
	if err != nil {
		t.Fatalf("reopen: %v", err)
	}
	if err := v3.Unlock(testPassword); err != nil {
		t.Fatalf("unlock: %v", err)
	}
	if got, ok := v3.BackupKey("repo-a"); !ok || got != "secret-a" {
		t.Fatalf("BackupKey(repo-a) = %q, %v; want secret-a", got, ok)
	}
	if _, ok := v3.BackupKey("repo-b"); ok {
		t.Fatal("conflicting mutation must not be written to disk")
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
