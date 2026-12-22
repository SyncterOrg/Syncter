package accounts

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/account"
)

// TestDocumentsMoveIntoBundleAgainstRealServer writes synced documents on one
// device and reads them on another through the key bundle. The server holds
// only the locked bundle, so none of the document text appears in what it
// returns.
func TestDocumentsMoveIntoBundleAgainstRealServer(t *testing.T) {
	root, logs := startServer(t, buildServer(t))
	const email = "documents@example.com"
	owner := signedUp(t, root, logs, email)

	must(t, owner.svc.DocumentSet("appearance_settings", json.RawMessage(`{"theme":"dark","marker":"doc-marker-7e-a"}`), time.Now()))
	must(t, owner.svc.DocumentSet("folder_sync_pairs", json.RawMessage(`{"pairs":[{"name":"doc-marker-7e-b"}]}`), time.Now()))

	// Device B signs in and reads what device A wrote.
	keeper := newDevice(t)
	if res := signInOn(t, keeper, root, email, accountPassword); !opened(res) {
		t.Fatal("second device did not open the keys")
	}
	assertDocument(t, keeper, "appearance_settings", "doc-marker-7e-a")
	assertDocument(t, keeper, "folder_sync_pairs", "doc-marker-7e-b")
	if _, ok, err := keeper.svc.DocumentGet("global_backup_defaults"); err != nil || ok {
		t.Fatalf("unset document: ok=%v err=%v, want not stored", ok, err)
	}

	// Device B changes one document; device A keeps the other one it wrote and
	// sees the change once its bundle is read again.
	must(t, keeper.svc.DocumentSet("appearance_settings", json.RawMessage(`{"theme":"light","marker":"doc-marker-7e-c"}`), time.Now()))
	must(t, owner.svc.DocumentSet("sync_preferences", json.RawMessage(`{"marker":"doc-marker-7e-d"}`), time.Now()))
	must(t, owner.svc.UpdateBundle(func(*account.Bundle) error { return nil }))
	assertDocument(t, owner, "appearance_settings", "doc-marker-7e-c")
	assertDocument(t, owner, "folder_sync_pairs", "doc-marker-7e-b")
	assertDocument(t, owner, "sync_preferences", "doc-marker-7e-d")

	// The server keeps the bundle only as ciphertext.
	access, err := owner.svc.AccessToken()
	must(t, err)
	status, body := call(t, http.MethodGet, root+"/api/v1/accounts/keys", access.AccessToken, nil)
	if status != http.StatusOK {
		t.Fatalf("read bundle: status %d", status)
	}
	for _, marker := range []string{"doc-marker-7e", `"theme"`, `"pairs"`} {
		if strings.Contains(string(body), marker) {
			t.Fatalf("server response holds document text %q", marker)
		}
	}
}

// assertDocument checks that kind holds a value with marker.
func assertDocument(t *testing.T, d device, kind, marker string) {
	t.Helper()
	value, ok, err := d.svc.DocumentGet(kind)
	must(t, err)
	if !ok || !strings.Contains(string(value), marker) {
		t.Fatalf("%s = %q (stored %v), want marker %s", kind, value, ok, marker)
	}
}
