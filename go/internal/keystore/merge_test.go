package keystore

import (
	"encoding/json"
	"strings"
	"testing"
	"time"
)

func val(s string) json.RawMessage { return json.RawMessage(`"` + s + `"`) }

func TestMergeNewestChangeWins(t *testing.T) {
	local := Entries{}
	remote := Entries{}
	local.Put("a", val("local-new"), 200)
	remote.Put("a", val("remote-old"), 100)
	local.Put("b", val("local-old"), 100)
	remote.Put("b", val("remote-new"), 200)
	local.Put("c", val("only-local"), 1)
	remote.Put("d", val("only-remote"), 1)

	got := Merge(local, remote)
	if string(got["a"].Value) != `"local-new"` {
		t.Errorf("a: got %s, want local-new", got["a"].Value)
	}
	if string(got["b"].Value) != `"remote-new"` {
		t.Errorf("b: got %s, want remote-new", got["b"].Value)
	}
	if _, ok := got["c"]; !ok {
		t.Error("c: local-only entry dropped")
	}
	if _, ok := got["d"]; !ok {
		t.Error("d: remote-only entry dropped")
	}
}

func TestMergeEqualTimeKeepsRemote(t *testing.T) {
	local := Entries{}
	remote := Entries{}
	local.Put("a", val("local"), 50)
	remote.Put("a", val("remote"), 50)
	if got := Merge(local, remote); string(got["a"].Value) != `"remote"` {
		t.Errorf("got %s, want remote on a tie", got["a"].Value)
	}
}

func TestDeletionMarkerStopsResurrection(t *testing.T) {
	// The other device still holds the old value at t=100; this device
	// deleted the entry at t=200. The delete must win in both merge orders.
	deleted := Entries{}
	deleted.Delete("a", 200)
	old := Entries{}
	old.Put("a", val("old"), 100)

	for _, got := range []Entries{Merge(deleted, old), Merge(old, deleted)} {
		if !got["a"].Deleted {
			t.Fatalf("entry came back: %+v", got["a"])
		}
		if live := Live(got); len(live) != 0 {
			t.Errorf("live entries after delete: %v", live)
		}
	}
}

func TestNewerWriteBeatsOlderDelete(t *testing.T) {
	deleted := Entries{}
	deleted.Delete("a", 100)
	newer := Entries{}
	newer.Put("a", val("again"), 200)
	if got := Merge(deleted, newer); got["a"].Deleted {
		t.Fatal("newer write did not replace the old marker")
	}
}

func TestExpireDropsOnlyOldMarkers(t *testing.T) {
	now := time.Date(2026, 12, 20, 0, 0, 0, 0, time.UTC)
	old := now.Add(-MarkerTTL - time.Hour).UnixMilli()
	fresh := now.Add(-MarkerTTL + time.Hour).UnixMilli()

	e := Entries{}
	e.Delete("old-marker", old)
	e.Delete("fresh-marker", fresh)
	e.Put("old-live", val("kept"), old)

	got := Expire(e, now)
	if _, ok := got["old-marker"]; ok {
		t.Error("marker past 30 days kept")
	}
	if _, ok := got["fresh-marker"]; !ok {
		t.Error("marker inside 30 days dropped")
	}
	if _, ok := got["old-live"]; !ok {
		t.Error("live entry dropped by expiry")
	}
}

func TestMergeOutputHasNoSecretInStrings(t *testing.T) {
	// Merge moves values only; it must not add fields that carry key text.
	e := Entries{}
	e.Put("a", val("v"), 1)
	raw, err := json.Marshal(Merge(e, Entries{}))
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "password") {
		t.Errorf("unexpected field in %s", raw)
	}
}
