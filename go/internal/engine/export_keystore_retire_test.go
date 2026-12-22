//go:build !js

package engine

import (
	"strings"
	"testing"
)

// TestLocalRecoveryKeyStaysUntilTheAccountConfirms: with no account signed in
// nothing is retired, so the local recovery key keeps opening every backup.
func TestLocalRecoveryKeyStaysUntilTheAccountConfirms(t *testing.T) {
	e := newRotationEnv(t)
	if err := RetireLocalRecoveryKey(); err != nil {
		t.Fatalf("retire without an account: %v", err)
	}
	s := keyStore()
	if len(s.RecoverySlots()) != 2 {
		t.Fatalf("recovery slots = %d, want 2 until the account confirms", len(s.RecoverySlots()))
	}
	if !s.LocalRecoveryWorking() {
		t.Fatal("the local recovery key stopped working before the account confirmed")
	}
	if !opens(e.repoA, oldRecoveryPassword(e)) {
		t.Fatal("the local recovery key no longer opens backup A")
	}
}

// TestLocalRecoveryRetireResumesAfterInterruption: a backup that cannot be
// reached keeps its local recovery key on the pending list. The retirement
// stays unfinished (the key still works) until a later call removes it.
func TestLocalRecoveryRetireResumesAfterInterruption(t *testing.T) {
	e := newRotationEnv(t)
	s := storeFor(currentKeyVault())

	restore := failRemoveFor(e.repoB)
	if err := retireLocalRecoveryKeys(s); err != nil {
		t.Fatalf("first retire: %v", err)
	}
	restore()
	if n := len(s.RecoverySlots()); n != 0 {
		t.Fatalf("slots after retire = %d, want 0: they moved to the pending list", n)
	}
	pending := s.PendingRemovals()
	if len(pending) != 1 || pending[0].BackupID != e.idB {
		t.Fatalf("pending = %+v, want the local key of backup B", pending)
	}
	if !s.LocalRecoveryWorking() {
		t.Fatal("status says the key stopped working while backup B still holds it")
	}
	if !opens(e.repoB, oldRecoveryPassword(e)) {
		t.Fatal("the local key should still open backup B until it is removed")
	}

	if err := retireLocalRecoveryKeys(s); err != nil {
		t.Fatalf("resumed retire: %v", err)
	}
	if s.LocalRecoveryWorking() {
		t.Fatal("the local recovery key still works after the retirement finished")
	}
	if got := e.keyCount(e.idA, e.repoA); got != 1 {
		t.Fatalf("backup A has %d keys, want 1 (owner only)", got)
	}
	if got := e.keyCount(e.idB, e.repoB); got != 1 {
		t.Fatalf("backup B has %d keys, want 1 (owner only)", got)
	}
	if opens(e.repoA, oldRecoveryPassword(e)) || opens(e.repoB, oldRecoveryPassword(e)) {
		t.Fatal("the local recovery key still opens a backup after the retirement")
	}

	out := KeyStoreLocalRecoveryKeyStatus("{}")
	mustEnvelope(t, out)
	if working := keyTestEnvelope(t, out)["data"].(map[string]any)["working"]; working != false {
		t.Fatalf("status working = %v, want false", working)
	}
	if strings.Contains(out, e.recovery) || strings.Contains(out, oldRecoveryPassword(e)) {
		t.Fatal("status output carries the recovery key or its password")
	}
}
