package main

import (
	"crypto/ecdh"
	"crypto/rand"
	"encoding/base64"
	"encoding/json"
	"io"
	"net/http"
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// Two shares of the same file the app made, for a throwaway device: one with a
// link, one for an account.
const (
	appLinkKey        = "omqdiMCUL3DVWkl-JknOw3WemDJDTuu0hztNxikDa-I="
	appLinkPayload    = `{"nonce":"gf7GhchxcUL7SRWU","mac":"rcxuHmUCz0J/n8K4JmYgcw==","name":{"nonce":"hsPe6TfC7La++eNi","cipher":"Tgwec0QEYRcT/h5vfjUD6EJF","mac":"8p8aluR66Lp/NA4+MamoiA=="},"cipher":"Vc6i982A7qQMqSSVTjfZ"}`
	appAccountPayload = `{"nonce":"/+A8xWgDPHUfX5eM","mac":"RhqTUNvPxrbwgUl7kAhVWg==","name":{"nonce":"DGHlUSUF2OVNLD41","cipher":"gKhfbTeBBsmYJFpuJ34W2yOs","mac":"Q511LeMh288VikcCRMVw7w=="},"cipher":"MoAjq4TJIg9sPwGYcAcw"}`
	appWrappedKey     = `{"sender":"muhaa8VJBVGo+ocWjkM+VlraeaLaYJnOwe10kgymMGE=","wraps":[{"nonce":"tiQ3ij2rDt0gEi3G","cipher":"FU+tVqFO0Q+WclTKL07Fs6pKnopAerB0wjPrpWYOGOA=","mac":"fQ9zRLMdwWSIiWSp2sRWqw=="}]}`
	appDevicePrivate  = "ABA49u/6atU28rz6DT/2GdNKnWoWiykEAOWvT72udHk="
)

// unwrapShareKey opens a wrapped key as the recipient's app does.
func unwrapShareKey(t *testing.T, wrapped, private string) []byte {
	t.Helper()
	var in struct {
		Sender []byte      `json:"sender"`
		Wraps  []sealedBox `json:"wraps"`
	}
	if err := json.Unmarshal([]byte(wrapped), &in); err != nil {
		t.Fatal(err)
	}
	raw, err := base64.StdEncoding.DecodeString(private)
	if err != nil {
		t.Fatal(err)
	}
	own, err := ecdh.X25519().NewPrivateKey(raw)
	if err != nil {
		t.Fatal(err)
	}
	sender, err := ecdh.X25519().NewPublicKey(in.Sender)
	if err != nil {
		t.Fatal(err)
	}
	shared, err := sharedShareKey(own, sender)
	if err != nil {
		t.Fatal(err)
	}
	for _, wrap := range in.Wraps {
		if key, err := wrap.open(shared); err == nil {
			return key
		}
	}
	t.Fatal("no wrap opens with this device")
	return nil
}

func TestSharesOfTheAppOpen(t *testing.T) {
	linkKey, err := base64.URLEncoding.DecodeString(appLinkKey)
	if err != nil {
		t.Fatal(err)
	}
	for payload, key := range map[string][]byte{
		appLinkPayload:    linkKey,
		appAccountPayload: unwrapShareKey(t, appWrappedKey, appDevicePrivate),
	} {
		name, content, err := openShare([]byte(payload), key)
		if err != nil || name != "Söme file (1).txt" || string(content) != "made by the app" {
			t.Errorf("opened %q with %q (%v)", name, content, err)
		}
	}
	if _, _, err := openShare([]byte(appLinkPayload), make([]byte, 32)); err == nil {
		t.Error("another key opened the share")
	}
}

// fakeShares is the share part of the server.
type fakeShares struct {
	mu       sync.Mutex
	keys     []string // the recipient's devices
	refuse   bool     // no room for the content
	noTerms  bool     // the account did not agree yet
	made     map[string]map[string]any
	contents map[string][]byte
	calls    []string
}

func newFakeShares(t *testing.T) *fakeShares {
	t.Helper()
	newSandboxDB(t)
	f := &fakeShares{made: map[string]map[string]any{}, contents: map[string][]byte{}}
	srv := httptest.NewServer(f)
	t.Cleanup(srv.Close)
	old := shareServer
	shareServer = func() (string, string, error) { return srv.URL, "session-token", nil }
	t.Cleanup(func() { shareServer = old })
	return f
}

func (f *fakeShares) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	f.mu.Lock()
	defer f.mu.Unlock()
	body, _ := io.ReadAll(r.Body)
	call := r.Method + " " + strings.TrimPrefix(r.URL.Path, "/api/v1/shares")
	f.calls = append(f.calls, call)
	method, rest, _ := strings.Cut(call, " ")
	id, action, _ := strings.Cut(strings.TrimPrefix(rest, "/"), "/")
	fail := func(status int, text string) {
		w.WriteHeader(status)
		_, _ = io.WriteString(w, mustJSON(map[string]string{"error": text}))
	}
	if action != "download" && r.Header.Get("Authorization") != "Bearer session-token" {
		fail(http.StatusUnauthorized, "Unauthorized")
		return
	}
	var out any = map[string]any{}
	switch {
	case method == "GET" && id == "key":
		if len(f.keys) == 0 {
			fail(http.StatusNotFound, "Recipient has not published a sharing key")
			return
		}
		out = map[string]any{"public_keys": f.keys}
	case method == "PUT" && id == "terms":
		f.noTerms = false
	case method == "POST" && f.noTerms:
		fail(http.StatusForbidden, "Agree to the terms of use before you share")
		return
	case method == "POST":
		in := map[string]any{}
		_ = json.Unmarshal(body, &in)
		id = "5a1e0000-share-" + string(rune('a'+len(f.made)))
		in["id"], in["owner"], in["created_at"] = id, true, time.Now()
		in["expires_at"] = time.Unix(int64(in["expires_at"].(float64)), 0)
		f.made[id] = in
		out = map[string]string{"id": id}
	case method == "GET" && id == "":
		list := []any{}
		for _, s := range f.made {
			s["ready"] = f.contents[s["id"].(string)] != nil
			list = append(list, s)
		}
		out = map[string]any{"shares": list}
	case method == "PUT" && action == "content":
		if f.refuse {
			fail(http.StatusRequestEntityTooLarge, "Share storage quota exceeded")
			return
		}
		if r.ContentLength != int64(len(body)) {
			fail(http.StatusBadRequest, "no size")
			return
		}
		f.contents[id] = body
	case method == "GET" && action == "download":
		_, _ = w.Write(f.contents[id])
		return
	case method == "DELETE":
		delete(f.made, id)
		delete(f.contents, id)
	default:
		fail(http.StatusNotFound, "Share not found")
		return
	}
	_, _ = io.WriteString(w, mustJSON(out))
}

func TestShareWithALink(t *testing.T) {
	f := newFakeShares(t)
	file := filepath.Join(t.TempDir(), "report.txt")
	writeTestFile(t, file, "secret text")
	out, stderr, err := runCLICapture(t, "share", "create", file, "--days", "2")
	if err != nil {
		t.Fatal(err)
	}
	link := strings.TrimSpace(out)
	_, key, _ := strings.Cut(link, "#key=")
	if len(key) != 44 {
		t.Fatal("the command printed no link with a key")
	}
	// The key is in the link and nowhere else.
	if strings.Contains(stderr+mustJSON(f.made), key) {
		t.Error("the key went to the server or to stderr")
	}
	for _, content := range f.contents {
		if strings.Contains(string(content), "secret text") {
			t.Error("the content is not encrypted")
		}
	}
	if list := mustRunCLI(t, "share", "list"); !strings.Contains(list, "report.txt") || !strings.Contains(list, "anyone with the link") || !strings.Contains(list, "active") {
		t.Errorf("list printed %q", list)
	}

	folder := t.TempDir()
	stdinFrom(t, link+"\n")
	mustRunCLI(t, "share", "open", folder, "--link-stdin")
	wantFile(t, filepath.Join(folder, "report.txt"), "secret text")
	stdinFrom(t, link+"\n")
	if _, _, err := runCLICapture(t, "share", "open", folder, "--link-stdin"); err == nil || !strings.Contains(err.Error(), "pass --force") {
		t.Errorf("over an existing file: %v", err)
	}
	stdinFrom(t, strings.TrimSuffix(link, key)+"\n")
	if _, _, err := runCLICapture(t, "share", "open", folder, "--link-stdin"); err == nil || !strings.Contains(err.Error(), "has no key") {
		t.Errorf("a link without its key: %v", err)
	}

	if _, _, err := runCLICapture(t, "share", "stop", "5a1e"); err == nil || !strings.Contains(err.Error(), "report.txt can no longer be opened") {
		t.Errorf("stop without --yes: %v", err)
	}
	mustRunCLI(t, "share", "stop", "5a1e", "--yes")
	if len(f.made) != 0 {
		t.Error("the share is still there")
	}
}

func TestShareWithAnAccount(t *testing.T) {
	f := newFakeShares(t)
	file := filepath.Join(t.TempDir(), "report.txt")
	writeTestFile(t, file, "for one person")
	if _, _, err := runCLICapture(t, "share", "create", file, "--with", "sam@example.com"); err == nil || !strings.Contains(err.Error(), "can't receive shares yet") {
		t.Errorf("a person without a key: %v", err)
	}
	var private []string
	for range 2 {
		device, err := ecdh.X25519().GenerateKey(rand.Reader)
		if err != nil {
			t.Fatal(err)
		}
		private = append(private, base64.StdEncoding.EncodeToString(device.Bytes()))
		f.keys = append(f.keys, base64.StdEncoding.EncodeToString(device.PublicKey().Bytes()))
	}
	if out := mustRunCLI(t, "share", "create", file, "--with", "sam@example.com"); strings.Contains(out, "#key=") {
		t.Error("a share for one account printed a link")
	}
	for id, s := range f.made {
		for _, device := range private {
			_, content, err := openShare(f.contents[id], unwrapShareKey(t, s["wrapped_key"].(string), device))
			if err != nil || string(content) != "for one person" {
				t.Errorf("a device of the recipient read %q (%v)", content, err)
			}
		}
	}
	if len(f.made) != 1 {
		t.Errorf("%d shares made", len(f.made))
	}
}

func TestTheFirstShareNeedsTheTerms(t *testing.T) {
	f := newFakeShares(t)
	f.noTerms = true
	file := filepath.Join(t.TempDir(), "report.txt")
	writeTestFile(t, file, "text")
	if _, _, err := runCLICapture(t, "share", "create", file); err == nil || !strings.Contains(err.Error(), "--agree-terms") {
		t.Errorf("a share before the terms: %v", err)
	}
	mustRunCLI(t, "share", "create", file, "--agree-terms")
	if len(f.made) != 1 {
		t.Errorf("%d shares made", len(f.made))
	}
}

func TestShareThatDoesNotUploadIsTakenBack(t *testing.T) {
	f := newFakeShares(t)
	f.refuse = true
	file := filepath.Join(t.TempDir(), "report.txt")
	writeTestFile(t, file, "x")
	if _, _, err := runCLICapture(t, "share", "create", file); err == nil || !strings.Contains(err.Error(), "no room left") {
		t.Errorf("err = %v", err)
	}
	if len(f.made) != 0 {
		t.Error("an empty share stays in the list")
	}
	calls := len(f.calls)
	writeTestFile(t, file, "")
	if _, _, err := runCLICapture(t, "share", "create", file); err == nil || len(f.calls) != calls {
		t.Errorf("an empty file: %v", err)
	}
}

func TestSharedFileNameStaysInTheFolder(t *testing.T) {
	for name, want := range map[string]string{
		"../../a.txt": "a.txt", `..\..\a.txt`: "a.txt", "/etc/passwd": "passwd", "..": "shared-file",
		"": "shared-file", ".": "shared-file", "a\x1b[2Jb.txt": "a[2Jb.txt",
	} {
		if got := sharedFileName(name); got != want {
			t.Errorf("%q became %q, want %q", name, got, want)
		}
	}
}

func TestShareCloudLink(t *testing.T) {
	newFilesHome(t)
	address, dir := newDAVServer(t)
	stdinFrom(t, davLogin(address, davPassword))
	mustRunCLI(t, "connection", "add", "webdav", "--name", "Home")
	storedConnections(t)
	file := filepath.Join(t.TempDir(), "a.txt")
	writeTestFile(t, file, "x")
	if _, _, err := runCLICapture(t, "share", "cloud-link", file, "Home"); err == nil || !strings.Contains(err.Error(), "<connection>:<path>") {
		t.Errorf("without a path: %v", err)
	}
	// This storage gives no links; the command says so.
	if _, _, err := runCLICapture(t, "share", "cloud-link", file, "Home:docs/"); err == nil || !strings.Contains(err.Error(), "public link") {
		t.Errorf("a storage without links: %v", err)
	}
	if _, err := os.Stat(filepath.Join(dir, "docs", "a.txt")); err != nil {
		t.Errorf("the file did not go to the named folder: %v", err)
	}
	st, err := openStore()
	if err != nil {
		t.Fatal(err)
	}
	defer st.Close()
	if err := st.SaveConnection(store.Connection{ID: "gdrive-1", Provider: "google", DisplayName: "Drive", RcloneConfig: `{"type":"drive"}`}); err != nil {
		t.Fatal(err)
	}
	if _, _, err := runCLICapture(t, "share", "cloud-link", file, "Drive:docs/", "--days", "3"); err == nil || !strings.Contains(err.Error(), "no end date") {
		t.Errorf("--days for a Google Drive link: %v", err)
	}
}
