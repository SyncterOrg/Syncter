package account

import "testing"

// TestSealForReadersOpensOnlyForListedReaders checks that each listed reader
// opens the value with their own key, and that nobody else does: not a
// reader's key for another reader, and not an unlisted user.
func TestSealForReadersOpensOnlyForListedReaders(t *testing.T) {
	pubA, privA, err := newX25519()
	mustOK(t, err)
	pubB, privB, err := newX25519()
	mustOK(t, err)
	sealed, err := sealForReaders([]byte("restore report.pdf"), map[string]string{
		"user-a": b64(pubA),
		"user-b": b64(pubB),
	})
	mustOK(t, err)

	got, err := openForReader(sealed, "user-a", privA)
	mustOK(t, err)
	if string(got) != "restore report.pdf" {
		t.Fatalf("reader a opened %q", got)
	}
	if _, err := openForReader(sealed, "user-a", privB); err == nil {
		t.Fatal("reader a's entry opened with reader b's key")
	}
	if _, err := openForReader(sealed, "user-c", privA); codeOf(err) != "not_recipient" {
		t.Fatalf("unlisted user error = %v, want not_recipient", err)
	}
	if _, err := openForReader("bm90IGpzb24=", "user-a", privA); err == nil {
		t.Fatal("a blob that is not a recipient blob opened")
	}
	if _, err := sealForReaders([]byte("x"), map[string]string{}); codeOf(err) != "recipients_missing" {
		t.Fatalf("empty readers error = %v, want recipients_missing", err)
	}
}

// TestMatchesAuditText checks the text search across the action code, the
// target, the actor and file names, without case.
func TestMatchesAuditText(t *testing.T) {
	e := auditEntry{
		Kind:   auditRestore,
		Action: actRestoreRequested,
		Actor:  auditActor{UserID: "user-1", Email: "admin@example.com"},
		Target: &auditTarget{BackupID: "backup-march", BackupName: "March photos"},
		Files:  []string{"Q3-Budget.xlsx"},
	}
	for text, want := range map[string]bool{
		"":        true,
		"restore": true,
		"MARCH":   true,
		"photos":  true,
		"budget":  true,
		"admin@":  true,
		"nothing": false,
	} {
		if got := matchesAudit(e, text); got != want {
			t.Fatalf("matchesAudit(%q) = %v, want %v", text, got, want)
		}
	}
}
