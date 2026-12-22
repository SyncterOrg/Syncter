package keystore

import (
	"strings"
	"testing"
)

func TestDisplayFieldsHoldsNoSecret(t *testing.T) {
	cfg := map[string]string{
		"type":              "s3",
		"provider":          "AWS",
		"bucket":            "backups",
		"region":            "eu-west-1",
		"endpoint":          "https://s3.example.invalid",
		"path":              "syncter",
		"access_key_id":     "AKIA-SECRET-ID",
		"secret_access_key": "SECRET-KEY-VALUE",
		"token":             "OAUTH-TOKEN-VALUE",
	}
	out := DisplayFields(cfg)
	if out["bucket"] != "backups" || out["type"] != "s3" {
		t.Fatalf("display fields lost non-secret keys: %v", out)
	}
	for k, v := range out {
		if strings.Contains(k, "secret") || strings.Contains(k, "token") || strings.Contains(k, "access") {
			t.Fatalf("secret key %q in display", k)
		}
		if strings.Contains(v, "SECRET") || strings.Contains(v, "OAUTH") || strings.Contains(v, "AKIA") {
			t.Fatalf("secret value in display: %v", out)
		}
	}
}

func TestMergeLoginKeepsUnchangedSecrets(t *testing.T) {
	cfg := map[string]string{"type": "s3", "bucket": "old", "secret_access_key": "KEEP-ME"}
	got := MergeLogin(cfg, map[string]string{"bucket": "new"})
	if got["bucket"] != "new" || got["secret_access_key"] != "KEEP-ME" || got["type"] != "s3" {
		t.Fatalf("merge = %v", got)
	}
	if cfg["bucket"] != "old" {
		t.Fatal("merge changed its input")
	}
	got = MergeLogin(cfg, map[string]string{"secret_access_key": ""})
	if _, ok := got["secret_access_key"]; ok {
		t.Fatal("empty value did not remove the key")
	}
}

func TestUpdateLoginByTokenKeepsSecrets(t *testing.T) {
	s := NewMemory()
	if err := s.PutLogin("conn-1", map[string]string{"type": "sftp", "host": "a.example.invalid", "pass": "FIRST-PASS"}); err != nil {
		t.Fatal(err)
	}
	if err := s.UpdateLogin("conn-1", map[string]string{"host": "b.example.invalid"}); err != nil {
		t.Fatal(err)
	}
	cfg, err := s.Login("conn-1")
	if err != nil {
		t.Fatal(err)
	}
	if cfg["host"] != "b.example.invalid" || cfg["pass"] != "FIRST-PASS" {
		t.Fatalf("after update = %v", cfg)
	}
	if err := s.UpdateLogin("missing", map[string]string{"host": "x"}); err != ErrNoLogin {
		t.Fatalf("update of a missing login = %v, want ErrNoLogin", err)
	}
	if err := s.UpdateLogin("conn-1", nil); err == nil {
		t.Fatal("empty update was accepted")
	}
}
