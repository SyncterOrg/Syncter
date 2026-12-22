package main

import (
	"bytes"
	"errors"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

type fakePasskeys struct {
	list    []account.PasskeyView
	renamed string
	removed string
	err     error
	// code is what the server wants for a removal; "" wants none.
	code string
}

func (f *fakePasskeys) PasskeyList() ([]account.PasskeyView, error) { return f.list, f.err }
func (f *fakePasskeys) PasskeyRename(id, name string) (account.PasskeyView, error) {
	f.renamed = id + "=" + name
	return account.PasskeyView{ID: id, Name: name}, f.err
}
func (f *fakePasskeys) PasskeyRemove(id, code string) error {
	if code != f.code {
		return &account.Error{Code: "second_step_required", Message: "Enter a code"}
	}
	f.removed = id
	return f.err
}

// TestPasskeysListShowsKeyKindAndUnlock checks list text: name, kind and whether the passkey opens keys.
func TestPasskeysListShowsKeyKindAndUnlock(t *testing.T) {
	f := &fakePasskeys{list: []account.PasskeyView{
		{ID: "cred-1", Kind: "passkey", Name: "Laptop", PRFCopy: true},
		{ID: "cred-2", Kind: "security_key", Name: "Yubi"},
	}}
	var out bytes.Buffer
	if err := runPasskeysList(f, &out); err != nil {
		t.Fatal(err)
	}
	for _, want := range []string{"cred-1", "Laptop", "passkey", "opens keys", "cred-2", "Yubi", "security key", "second step only"} {
		if !strings.Contains(out.String(), want) {
			t.Fatalf("list lacks %q: %q", want, out.String())
		}
	}
}

// TestPasskeysRenameAndRemoveCallService checks the id and name reach the service.
func TestPasskeysRenameAndRemoveCallService(t *testing.T) {
	f := &fakePasskeys{}
	var out bytes.Buffer
	if err := runPasskeysRename(f, "cred-1", "Work", &out); err != nil {
		t.Fatal(err)
	}
	if f.renamed != "cred-1=Work" {
		t.Fatalf("rename call = %q", f.renamed)
	}
	if err := runPasskeysRemove(f, "cred-1", true, nil, &out); err != nil {
		t.Fatal(err)
	}
	if f.removed != "cred-1" {
		t.Fatalf("remove call = %q", f.removed)
	}
}

// TestPasskeysRemoveAsksForACode checks that a code is asked for only when the server
// wants one.
func TestPasskeysRemoveAsksForACode(t *testing.T) {
	f := &fakePasskeys{code: "123456"}
	var out bytes.Buffer
	if err := runPasskeysRemove(f, "cred-1", true, nil, &out); err == nil || f.removed != "" {
		t.Fatalf("without a code source: err = %v, removed %q", err, f.removed)
	}
	code := func() (string, error) { return "123456", nil }
	if err := runPasskeysRemove(f, "cred-1", true, code, &out); err != nil || f.removed != "cred-1" {
		t.Fatalf("with a code: err = %v, removed %q", err, f.removed)
	}
}

// TestPasskeysErrorsReturned checks service errors come back unchanged.
func TestPasskeysErrorsReturned(t *testing.T) {
	f := &fakePasskeys{err: errors.New("passkey_not_found")}
	var out bytes.Buffer
	if err := runPasskeysRemove(f, "x", true, nil, &out); err == nil || err.Error() != "passkey_not_found" {
		t.Fatalf("err = %v", err)
	}
}
