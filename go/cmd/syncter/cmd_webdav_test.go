package main

import (
	"context"
	"io"
	"net/http"
	"os"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
)

func TestWebDAVServesTheSnapshotsUntilItIsStopped(t *testing.T) {
	newLocalRepo(t, 1)
	s, err := openRepo("")
	if err != nil {
		t.Fatal(err)
	}
	// The ID of a backup is not its password.
	req := s.target()
	req["password"] = s.Repo.ID
	if _, err := parseEnvelope(engine.WebDAVStart(mustJSON(req))); err == nil {
		t.Error("the backup opened with its ID as the password")
	}

	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	stdout := os.Stdout
	os.Stdout = w
	defer func() { os.Stdout = stdout }()
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	done := make(chan error, 1)
	go func() { done <- serveWebDAV(ctx, s) }()
	line := make([]byte, 512)
	n, err := r.Read(line)
	if err != nil {
		t.Fatal(err)
	}
	address := strings.TrimSpace(string(line[:n]))
	base, _, found := strings.Cut(address, "?token=")
	if !found {
		t.Fatal("no address was printed")
	}
	list := func(address string) (int, string) {
		req, err := http.NewRequest("PROPFIND", address, nil)
		if err != nil {
			t.Fatal(err)
		}
		req.Header.Set("Depth", "1")
		resp, err := http.DefaultClient.Do(req)
		if err != nil {
			return 0, ""
		}
		defer resp.Body.Close()
		body, _ := io.ReadAll(resp.Body)
		return resp.StatusCode, string(body)
	}
	if code, body := list(address); code != http.StatusMultiStatus || strings.Count(body, "<D:response>") != 2 {
		t.Errorf("the address answers %d: %s", code, body)
	}
	if code, _ := list(base); code != http.StatusUnauthorized {
		t.Errorf("without the token it answers %d", code)
	}
	cancel()
	if err := <-done; err != nil {
		t.Error(err)
	}
	if code, _ := list(address); code != 0 {
		t.Errorf("after the stop it still answers %d", code)
	}
}

func TestWebDAVAsksForAnApproval(t *testing.T) {
	newLocalRepo(t, 1)
	useApprovals(t, &fakeRestoreAccount{workspace: "w1", count: 1, required: true})
	if _, _, err := runCLICapture(t, "webdav"); err == nil || !strings.Contains(err.Error(), "--scope "+scopeWholeBackup) {
		t.Errorf("without an approval: %v", err)
	}
}
