package account

import (
	"encoding/json"
	"errors"
	"fmt"
	"strings"
	"testing"
	"time"
)

// TestAuditEntryCarriesCodesAndFields checks that an entry holds the actor, the
// action code and the target, and that the wire form has no English text.
func TestAuditEntryCarriesCodesAndFields(t *testing.T) {
	versionAt := time.Date(2026, 12, 1, 9, 0, 0, 0, time.UTC)
	e := auditEntry{
		Kind:      auditRestore,
		Action:    actRestoreRequested,
		At:        time.Date(2026, 12, 20, 10, 0, 0, 0, time.UTC),
		Actor:     auditActor{UserID: "u-1", Email: "lee@example.com"},
		Target:    &auditTarget{BackupID: "b-1", BackupName: "Photos"},
		VersionAt: &versionAt,
		Scope:     ScopeBulkDownload,
	}
	e.setFiles([]string{"a.jpg", "b.jpg"})
	raw, err := json.Marshal(e)
	mustOK(t, err)
	var wire map[string]any
	mustOK(t, json.Unmarshal(raw, &wire))
	if wire["action"] != actRestoreRequested || wire["kind"] != auditRestore {
		t.Fatalf("wire codes = %v", wire)
	}
	actor := wire["actor"].(map[string]any)
	if actor["userId"] != "u-1" || actor["email"] != "lee@example.com" {
		t.Fatalf("actor = %v", actor)
	}
	target := wire["target"].(map[string]any)
	if target["backupId"] != "b-1" || target["backupName"] != "Photos" {
		t.Fatalf("target = %v", target)
	}
	if wire["fileCount"] != float64(2) || wire["scope"] != ScopeBulkDownload {
		t.Fatalf("fields = %v", wire)
	}
	if strings.Contains(string(raw), " ") {
		t.Fatalf("wire form has a space, so English text: %s", raw)
	}
}

// TestSetFilesKeepsFiftyAndCountsAll checks the cap on file names.
func TestSetFilesKeepsFiftyAndCountsAll(t *testing.T) {
	var many []string
	for i := range 120 {
		many = append(many, fmt.Sprintf("file-%03d.txt", i))
	}
	var e auditEntry
	e.setFiles(many)
	if len(e.Files) != maxAuditFiles || e.FileCount != 120 {
		t.Fatalf("kept %d names, count %d; want %d kept and 120 counted", len(e.Files), e.FileCount, maxAuditFiles)
	}
	if e.Files[len(e.Files)-1] != "file-049.txt" {
		t.Fatalf("last kept name = %q", e.Files[len(e.Files)-1])
	}
	var few auditEntry
	few.setFiles(many[:3])
	if len(few.Files) != 3 || few.FileCount != 3 {
		t.Fatalf("short list kept %d, count %d", len(few.Files), few.FileCount)
	}
}

// TestAuditEntryOpensOnlyWithItsGeneration checks that an entry sealed to an
// audit public key opens with its private key and no other.
func TestAuditEntryOpensOnlyWithItsGeneration(t *testing.T) {
	pub, priv, err := newX25519()
	mustOK(t, err)
	_, other, err := newX25519()
	mustOK(t, err)
	raw, err := json.Marshal(auditEntry{Kind: auditMember, Action: actMemberRemoved})
	mustOK(t, err)
	sealed, err := sealForDevice(pub, raw)
	mustOK(t, err)
	e, ok := openAuditEntry(sealed, priv)
	if !ok || e.Action != actMemberRemoved {
		t.Fatalf("entry did not open with its key: %v %+v", ok, e)
	}
	if _, ok := openAuditEntry(sealed, other); ok {
		t.Fatal("entry opened with another key")
	}
}

// TestAuditKeysCopyHoldsEveryGeneration checks that a copy opens to all private
// keys it holds, so a reader added later reads the whole history.
func TestAuditKeysCopyHoldsEveryGeneration(t *testing.T) {
	pub, priv, err := newX25519()
	mustOK(t, err)
	keys := auditKeys{1: []byte("first-private-key-material-32-by"), 2: []byte("second-private-key-material-32-b")}
	wrapped, err := sealAuditKeys(b64(pub), keys)
	mustOK(t, err)
	got, err := openAuditKeys(priv, wrapped)
	mustOK(t, err)
	if len(got) != 2 || string(got[1]) != string(keys[1]) || string(got[2]) != string(keys[2]) {
		t.Fatalf("copy opened to %d keys, not the two sealed", len(got))
	}
}

// TestFlushQueueKeepsOrderAndStopsAtFailure checks that a failed post keeps the
// entry and everything after it for the same workspace, and that other
// workspaces still post.
func TestFlushQueueKeepsOrderAndStopsAtFailure(t *testing.T) {
	queue := []queuedAudit{
		{WorkspaceID: "ws-a", Entry: auditEntry{Action: "one"}},
		{WorkspaceID: "ws-b", Entry: auditEntry{Action: "b-one"}},
		{WorkspaceID: "ws-a", Entry: auditEntry{Action: "two"}},
		{WorkspaceID: "ws-a", Entry: auditEntry{Action: "three"}},
	}
	var posted []string
	down := errors.New("network down")
	left, err := flushQueue(queue, "ws-a", func(q queuedAudit) error {
		posted = append(posted, q.Entry.Action)
		if q.Entry.Action == "two" {
			return down
		}
		return nil
	})
	if !errors.Is(err, down) {
		t.Fatalf("flush error = %v, want the network error", err)
	}
	if strings.Join(posted, ",") != "one,two" {
		t.Fatalf("posted %v, want one then two (stop at the failure)", posted)
	}
	var kept []string
	for _, q := range left {
		kept = append(kept, q.Entry.Action)
	}
	if strings.Join(kept, ",") != "b-one,two,three" {
		t.Fatalf("queue after failure = %v", kept)
	}
}

// TestFlushQueueDropsEntriesTheWorkspaceRefuses checks that an entry the log
// does not take (log off, workspace gone, entry refused) is dropped, and the
// entries after it still post.
func TestFlushQueueDropsEntriesTheWorkspaceRefuses(t *testing.T) {
	queue := []queuedAudit{
		{WorkspaceID: "ws-a", Entry: auditEntry{Action: "off"}},
		{WorkspaceID: "ws-a", Entry: auditEntry{Action: "kept"}},
	}
	left, err := flushQueue(queue, "ws-a", func(q queuedAudit) error {
		if q.Entry.Action == "off" {
			return fail("audit_log_off")
		}
		return nil
	})
	mustOK(t, err)
	if len(left) != 0 {
		t.Fatalf("queue left %d entries, want none", len(left))
	}
}
