//go:build !js

package engine

import (
	"strings"
	"testing"
)

// Input checks run before any session or vault is needed, so they test here
// without a server. The reply never repeats the document it refused.
func TestAccountDocumentInputErrors(t *testing.T) {
	resetAccountService(t)
	cases := []struct {
		name string
		out  string
		code string
	}{
		{"unknown kind get", AccountDocumentGet(`{"key":"not_a_kind"}`), "document_key_invalid"},
		{"unknown kind set", AccountDocumentSet(`{"key":"not_a_kind","value":{}}`), "document_key_invalid"},
		{"array value", AccountDocumentSet(`{"key":"appearance_settings","value":["secret-marker-7e"]}`), "document_invalid"},
		{"scalar value", AccountDocumentSet(`{"key":"appearance_settings","value":"secret-marker-7e"}`), "document_invalid"},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			success, code, _ := accountEnvelope(t, c.out)
			if success || code != c.code {
				t.Fatalf("got success=%v code=%q, want code %q", success, code, c.code)
			}
			if strings.Contains(c.out, "secret-marker-7e") {
				t.Fatalf("reply repeats the refused value: %s", c.out)
			}
		})
	}
}

// Without a session the read refuses; it never returns a stored document.
func TestAccountDocumentGetWithoutSessionRefuses(t *testing.T) {
	resetAccountService(t)
	success, code, data := accountEnvelope(t, AccountDocumentGet(`{"key":"appearance_settings"}`))
	if success || code == "" {
		t.Fatalf("got success=%v code=%q data=%v, want a refusal", success, code, data)
	}
	if _, ok := data["value"]; ok {
		t.Fatal("refused read returned a value")
	}
}
