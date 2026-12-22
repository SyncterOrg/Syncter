package main

import (
	"encoding/json"
	"errors"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

func TestParseEnvelopeSuccessWithData(t *testing.T) {
	data, err := parseEnvelope(`{"success":true,"exit_code":0,"data":{"n":3}}`)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	var got map[string]int
	if err := json.Unmarshal(data, &got); err != nil {
		t.Fatalf("data: %v", err)
	}
	if got["n"] != 3 {
		t.Fatalf("data = %v, want n=3", got)
	}
}

func TestParseEnvelopeFailureCarriesDetails(t *testing.T) {
	_, err := parseEnvelope(`{"success":false,"exit_code":7,"error":"boom","code":"NOPE"}`)
	var ee *engineError
	if !errors.As(err, &ee) {
		t.Fatalf("error type = %T, want *engineError", err)
	}
	if ee.Code != "NOPE" {
		t.Errorf("code = %q, want NOPE", ee.Code)
	}
	if ee.Message != "boom" {
		t.Errorf("message = %q, want boom", ee.Message)
	}
	if ee.ExitCode != 7 {
		t.Errorf("exit code = %d, want 7", ee.ExitCode)
	}
	if ee.Error() != "boom (NOPE)" {
		t.Errorf("Error() = %q", ee.Error())
	}
}

func TestParseEnvelopeFailureDefaultMessage(t *testing.T) {
	_, err := parseEnvelope(`{"success":false,"exit_code":1}`)
	var ee *engineError
	if !errors.As(err, &ee) {
		t.Fatalf("error type = %T, want *engineError", err)
	}
	if ee.Message != "operation failed" {
		t.Errorf("message = %q, want operation failed", ee.Message)
	}
}

func TestParseEnvelopeInvalidJSON(t *testing.T) {
	_, err := parseEnvelope(`not json`)
	var ee *engineError
	if !errors.As(err, &ee) {
		t.Fatalf("error type = %T, want *engineError", err)
	}
	if ee.Code != "BAD_RESPONSE" {
		t.Errorf("code = %q, want BAD_RESPONSE", ee.Code)
	}
}

func TestEffectiveRemote(t *testing.T) {
	cases := []struct {
		name string
		repo store.Repository
		want string
	}{
		{"remoteName wins", store.Repository{RemoteName: "gdrive", Type: "s3"}, "gdrive"},
		{"type local", store.Repository{Type: "local"}, ""},
		{"empty type", store.Repository{}, ""},
		{"type as remote", store.Repository{Type: "s3"}, "s3"},
	}
	for _, c := range cases {
		if got := effectiveRemote(c.repo); got != c.want {
			t.Errorf("%s: effectiveRemote = %q, want %q", c.name, got, c.want)
		}
	}
}

func TestRemoteConfigMap(t *testing.T) {
	raw := `{"type":"drive","token":"{\"a\":1}","x":null,"n":3,"b":true}`
	got, err := remoteConfigMap(raw)
	if err != nil {
		t.Fatalf("unexpected error: %v", err)
	}
	if got["type"] != "drive" {
		t.Errorf("type = %q, want drive", got["type"])
	}
	if got["token"] != `{"a":1}` {
		t.Errorf("token = %q, want {\"a\":1}", got["token"])
	}
	if _, ok := got["x"]; ok {
		t.Error("x should be dropped")
	}
	if got["n"] != "3" {
		t.Errorf("n = %q, want 3", got["n"])
	}
	if got["b"] != "true" {
		t.Errorf("b = %q, want true", got["b"])
	}

	if _, err := remoteConfigMap("[]"); err == nil {
		t.Error("expected an error for a non-object config")
	}

	empty, err := remoteConfigMap("{}")
	if err != nil {
		t.Fatalf("empty object: %v", err)
	}
	if len(empty) != 0 {
		t.Errorf("empty object = %v, want empty map", empty)
	}
}
