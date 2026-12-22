package account

import (
	"encoding/json"
	"regexp"
	"strings"
	"testing"
)

// TestRecoveryKeyAlphabetLeavesOutLookAlikes checks the alphabet: 30 characters,
// no U, and a typed U reads as V.
func TestRecoveryKeyAlphabetLeavesOutLookAlikes(t *testing.T) {
	if len(recoveryAlphabet) != 30 || recoveryMaxByte != 8*len(recoveryAlphabet) {
		t.Fatalf("alphabet %d characters, rejection threshold %d", len(recoveryAlphabet), recoveryMaxByte)
	}
	for _, bad := range []byte{'0', '1', 'I', 'L', 'O', 'U'} {
		if strings.IndexByte(recoveryAlphabet, bad) >= 0 {
			t.Fatalf("alphabet contains %c", bad)
		}
	}
	for i := 0; i < 50; i++ {
		display, normalized, err := newRecoveryKey()
		mustOK(t, err)
		if !regexp.MustCompile(`^([2-9A-HJ-KM-NP-TV-Z]{4}-){7}[2-9A-HJ-KM-NP-TV-Z]{4}$`).MatchString(display) {
			t.Fatalf("display %q", display)
		}
		if strings.ContainsRune(string(normalized), 'U') {
			t.Fatalf("normalized key contains U: %s", normalized)
		}
	}
}

func TestRecoveryKeyTypedUReadsAsV(t *testing.T) {
	back, err := parseRecoveryKey(strings.Repeat("U", 32))
	mustOK(t, err)
	if string(back) != strings.Repeat("V", 32) {
		t.Fatalf("typed U parsed to %s", back)
	}
	back, err = parseRecoveryKey("uuuu-2222-3333-4444-5555-6666-7777-8888")
	mustOK(t, err)
	if string(back) != "VVVV2222333344445555666677778888" {
		t.Fatalf("lower-case typed u parsed to %s", back)
	}
}

// TestRenewRecoveryKeyReplacesCopy covers the renew rules with the fake
// server: the first key is unconfirmed, confirm clears the flag, renew makes a
// new key that opens the bundle and the old key stops working.
func TestRenewRecoveryKeyReplacesCopy(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	const email = "person@example.com"
	first := signUpAndSetup(t, f, s, email)

	st, err := s.Status()
	mustOK(t, err)
	if !st.RecoveryKeyUnconfirmed {
		t.Fatal("first recovery key is not flagged unconfirmed")
	}
	mustOK(t, s.ConfirmRecoveryKeySaved())
	st, err = s.Status()
	mustOK(t, err)
	if st.RecoveryKeyUnconfirmed {
		t.Fatal("flag still set after confirm")
	}

	second, err := s.RenewRecoveryKey()
	mustOK(t, err)
	if second == first || second == "" {
		t.Fatal("renew did not make a new key")
	}
	st, err = s.Status()
	mustOK(t, err)
	if !st.RecoveryKeyUnconfirmed {
		t.Fatal("renewed key is not flagged unconfirmed")
	}
	raw, err := json.Marshal(st)
	mustOK(t, err)
	if strings.Contains(string(raw), strings.ReplaceAll(second, "-", "")) || strings.Contains(string(raw), second) {
		t.Fatal("status output contains the recovery key")
	}

	s.Lock()
	mustErr(t, s.UnlockWithRecoveryKey(first), "recovery_key_wrong")
	mustOK(t, s.UnlockWithRecoveryKey(second))
	if !s.BundleOpen() {
		t.Fatal("bundle not open with the renewed key")
	}
}

// TestRenewRecoveryKeyRetriesAfterConflict checks the compare-and-set: a write
// that loses a race reads the bundle again and tries once more.
func TestRenewRecoveryKeyRetriesAfterConflict(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, s, "person@example.com")

	f.mu.Lock()
	f.bundleConflicts = 1
	f.mu.Unlock()
	key, err := s.RenewRecoveryKey()
	mustOK(t, err)
	s.Lock()
	mustOK(t, s.UnlockWithRecoveryKey(key))
}

// TestUpdateBundleRetriesConflictsThenGivesUp covers the UpdateBundle 409 path:
// a stale write is read again and mutate runs on the fresh bundle. After the
// last retry the conflict is returned.
func TestUpdateBundleRetriesConflictsThenGivesUp(t *testing.T) {
	f := newFakeServer(t)
	s, _ := newTestDevice(t, f)
	signUpAndSetup(t, f, s, "person@example.com")

	f.mu.Lock()
	f.bundleConflicts = 2
	f.mu.Unlock()
	calls := 0
	err := s.UpdateBundle(func(b *Bundle) error {
		calls++
		putBackupKey(b, "backup-1", "restic-secret")
		return nil
	})
	mustOK(t, err)
	if calls != 3 {
		t.Fatalf("mutate ran %d times, want 3 (two conflicts, then success)", calls)
	}
	b, err := s.Bundle()
	mustOK(t, err)
	if backupKeyOf(b, "backup-1") != "restic-secret" {
		t.Fatal("update not stored in the open bundle")
	}

	f.mu.Lock()
	f.bundleConflicts = 10
	f.mu.Unlock()
	err = s.UpdateBundle(func(b *Bundle) error { return nil })
	mustErr(t, err, "generation_conflict")
}
