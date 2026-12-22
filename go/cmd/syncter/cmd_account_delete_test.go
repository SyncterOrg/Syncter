package main

import (
	"bytes"
	"encoding/json"
	"errors"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/session"
)

// fakeAccountDelete stands in for the engine. It records the deleteBackups flag.
type fakeAccountDelete struct {
	review      string
	email       string
	deleteErr   error
	deleteCalls int
	gotBackups  bool
}

func (f *fakeAccountDelete) Check() (json.RawMessage, error) {
	return json.RawMessage(f.review), nil
}

func (f *fakeAccountDelete) Email() (string, error) {
	return f.email, nil
}

func (f *fakeAccountDelete) Delete(deleteBackups bool) (json.RawMessage, error) {
	f.deleteCalls++
	f.gotBackups = deleteBackups
	if f.deleteErr != nil {
		return nil, f.deleteErr
	}
	return json.RawMessage(`{"deleted":true}`), nil
}

const accountDeleteReviewClear = `{"ownedWorkspaces":[],"storages":["r2"],"backupsAtStorage":2,"backupsOnOtherDevices":1}`

func TestAccountDeleteStopsWhenWorkspaceOwned(t *testing.T) {
	f := &fakeAccountDelete{
		review: `{"ownedWorkspaces":[{"id":"w1","name":"Acme Design"}],"storages":[],"backupsAtStorage":0,"backupsOnOtherDevices":0}`,
		email:  "owner@example.test",
	}
	var out bytes.Buffer
	err := runAccountDelete(accountDeleteOptions{yes: true}, strings.NewReader(""), &out, f)
	if err == nil || !strings.Contains(err.Error(), "hand over ownership of these workspaces first: Acme Design") {
		t.Fatalf("err = %v, want hand-over message", err)
	}
	if f.deleteCalls != 0 {
		t.Fatalf("Delete called %d times, want 0", f.deleteCalls)
	}
}

func TestAccountDeleteEmailMismatchDoesNotDelete(t *testing.T) {
	f := &fakeAccountDelete{review: accountDeleteReviewClear, email: "owner@example.test"}
	var out bytes.Buffer
	err := runAccountDelete(accountDeleteOptions{}, strings.NewReader("someone@example.test\n"), &out, f)
	if err == nil || !strings.Contains(err.Error(), "the email does not match") {
		t.Fatalf("err = %v, want email mismatch", err)
	}
	if f.deleteCalls != 0 {
		t.Fatalf("Delete called %d times, want 0", f.deleteCalls)
	}
}

func TestAccountDeleteEmailMatchIsCaseInsensitive(t *testing.T) {
	f := &fakeAccountDelete{review: accountDeleteReviewClear, email: "owner@example.test"}
	var out bytes.Buffer
	err := runAccountDelete(accountDeleteOptions{deleteBackups: true}, strings.NewReader("Owner@Example.test\n"), &out, f)
	if err != nil {
		t.Fatalf("err = %v", err)
	}
	if f.deleteCalls != 1 || !f.gotBackups {
		t.Fatalf("deleteCalls=%d deleteBackups=%v, want 1 and true", f.deleteCalls, f.gotBackups)
	}
}

func TestAccountDeleteYesSkipsEmailQuestion(t *testing.T) {
	f := &fakeAccountDelete{review: accountDeleteReviewClear, email: "owner@example.test"}
	var out bytes.Buffer
	if err := runAccountDelete(accountDeleteOptions{yes: true}, strings.NewReader(""), &out, f); err != nil {
		t.Fatalf("err = %v", err)
	}
	if f.deleteCalls != 1 || f.gotBackups {
		t.Fatalf("deleteCalls=%d deleteBackups=%v, want 1 and false", f.deleteCalls, f.gotBackups)
	}
	if strings.Contains(out.String(), "Type the account email") {
		t.Fatalf("--yes printed the email question: %q", out.String())
	}
}

func TestAccountDeleteBackupsNotDeletedKeepsAccount(t *testing.T) {
	f := &fakeAccountDelete{
		review:    accountDeleteReviewClear,
		email:     "owner@example.test",
		deleteErr: &session.EngineError{Code: "BACKUPS_NOT_DELETED", Message: "r2: nightly"},
	}
	var out bytes.Buffer
	err := runAccountDelete(accountDeleteOptions{deleteBackups: true, yes: true}, strings.NewReader(""), &out, f)
	if err == nil {
		t.Fatal("err = nil, want account kept error")
	}
	if !strings.Contains(err.Error(), "the account was kept") || !strings.Contains(err.Error(), "r2: nightly") {
		t.Fatalf("err = %v", err)
	}
}

func TestAccountDeleteOtherEngineErrorIsReturned(t *testing.T) {
	f := &fakeAccountDelete{
		review:    accountDeleteReviewClear,
		deleteErr: errors.New("boom"),
	}
	var out bytes.Buffer
	err := runAccountDelete(accountDeleteOptions{yes: true}, strings.NewReader(""), &out, f)
	if err == nil || err.Error() != "boom" {
		t.Fatalf("err = %v, want boom", err)
	}
}
