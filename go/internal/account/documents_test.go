package account

import (
	"encoding/json"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// The newer change wins per document when a device's offline copy merges into
// the server bundle, and a document is never dropped by the merge.
func TestDocumentsMergeKeepsNewestPerDocument(t *testing.T) {
	now := time.Now()
	local := Bundle{Documents: keystore.Entries{}}
	local.Documents.Put("appearance_settings", json.RawMessage(`{"theme":"light"}`), now.UnixMilli())
	local.Documents.Put("sync_preferences", json.RawMessage(`{"v":"old"}`), now.Add(-time.Hour).UnixMilli())

	remote := Bundle{Documents: keystore.Entries{}}
	remote.Documents.Put("appearance_settings", json.RawMessage(`{"theme":"dark"}`), now.Add(-time.Minute).UnixMilli())
	remote.Documents.Put("sync_preferences", json.RawMessage(`{"v":"new"}`), now.UnixMilli())
	remote.Documents.Put("folder_sync_pairs", json.RawMessage(`{"pairs":[]}`), now.UnixMilli())

	if err := mergeInto(local)(&remote); err != nil {
		t.Fatal(err)
	}
	live := keystore.Live(remote.Documents)
	if string(live["appearance_settings"]) != `{"theme":"light"}` {
		t.Fatalf("settings = %s, want the newer local change", live["appearance_settings"])
	}
	if string(live["sync_preferences"]) != `{"v":"new"}` {
		t.Fatalf("sync_preferences = %s, want the newer remote change", live["sync_preferences"])
	}
	if _, ok := live["folder_sync_pairs"]; !ok {
		t.Fatal("remote-only document was dropped by the merge")
	}
}

// isJSONObject accepts one object only.
func TestIsJSONObjectRefusesOtherShapes(t *testing.T) {
	for _, raw := range []string{`{}`, ` {"a":1} `} {
		if !isJSONObject(json.RawMessage(raw)) {
			t.Fatalf("%q refused, want accepted", raw)
		}
	}
	for _, raw := range []string{``, `[]`, `"x"`, `12`, `{"a":`, `null`} {
		if isJSONObject(json.RawMessage(raw)) {
			t.Fatalf("%q accepted, want refused", raw)
		}
	}
}
