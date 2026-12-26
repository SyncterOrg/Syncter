//go:build !js

package engine

import (
	"context"
	"errors"
	"runtime"
	"sync"
	"testing"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/crash"
	"github.com/restic/restic/pkg/client_adapter"
)

// A request for a file that is already being extracted waits for that
// extraction and gets its result, instead of downloading the file again.
// One that shows progress turns progress on for the running extraction.
func TestExtractionOfSameFileIsShared(t *testing.T) {
	running := &extraction{done: make(chan struct{})}
	extractionsMu.Lock()
	extractions["snap:/media/photo.jpg"] = running
	extractionsMu.Unlock()
	t.Cleanup(func() {
		extractionsMu.Lock()
		delete(extractions, "snap:/media/photo.jpg")
		extractionsMu.Unlock()
	})

	type outcome struct {
		result singleFileExtractResult
		err    error
	}
	got := make(chan outcome, 1)
	go func() {
		// No repository: a shared request must not touch it.
		result, _, err := extractSingleFileFromTree(context.Background(), nil, "snap", "/media/photo.jpg", "test-*", true, &client_adapter.Tree{})
		got <- outcome{result, err}
	}()

	deadline := time.Now().Add(5 * time.Second)
	for !running.track.Load() {
		if time.Now().After(deadline) {
			t.Fatal("waiting request did not turn progress on")
		}
		time.Sleep(time.Millisecond)
	}
	select {
	case <-got:
		t.Fatal("returned before the running extraction finished")
	case <-time.After(20 * time.Millisecond):
	}

	running.result = singleFileExtractResult{path: "/tmp/x/photo.jpg", blobCount: 8}
	close(running.done)
	select {
	case o := <-got:
		if o.err != nil || o.result.path != "/tmp/x/photo.jpg" || o.result.blobCount != 8 {
			t.Fatalf("got %+v, %v; want the running extraction's result", o.result, o.err)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("did not return after the running extraction finished")
	}
}

// A waiting request gives up when its own context ends.
func TestSharedExtractionWaitHonoursContext(t *testing.T) {
	running := &extraction{done: make(chan struct{})}
	extractionsMu.Lock()
	extractions["snap:/big.bin"] = running
	extractionsMu.Unlock()
	t.Cleanup(func() {
		extractionsMu.Lock()
		delete(extractions, "snap:/big.bin")
		extractionsMu.Unlock()
		close(running.done)
	})

	ctx, cancel := context.WithCancel(context.Background())
	cancel()
	if _, _, err := extractSingleFileFromTree(ctx, nil, "snap", "/big.bin", "test-*", false, &client_adapter.Tree{}); err == nil {
		t.Fatal("want the context's error")
	}
	if running.track.Load() {
		t.Fatal("a request without progress turned progress on")
	}
}

// A panic while the file is written is an error for the request that waits too:
// it does not get an empty path.
func TestSharedExtractionThatPanicsIsAnError(t *testing.T) {
	if runtime.GOOS == "windows" {
		t.Skip("see TestIndexReloadGoesOnAfterAPanic")
	}
	home := t.TempDir()
	t.Setenv("HOME", home)
	t.Setenv("USERPROFILE", home)
	t.Setenv("XDG_CACHE_HOME", home)
	t.Setenv("LocalAppData", home)
	// A file with content and no repository to read it from.
	tree := &client_adapter.Tree{Nodes: []*client_adapter.Node{
		{Name: "a.bin", Type: "file", Content: []client_adapter.ID{{}}},
	}}
	extract := func(trackProgress bool) (path, code string, err error, panicked any) {
		defer func() { panicked = recover() }()
		result, code, err := extractSingleFileFromTree(context.Background(), nil, "snap", "/a.bin", "test-*", trackProgress, tree)
		return result.path, code, err, nil
	}
	running := func() *extraction {
		extractionsMu.Lock()
		defer extractionsMu.Unlock()
		return extractions["snap:/a.bin"]
	}

	extractProgressMu.Lock() // the first request stops here until the second one waits
	goOn := sync.OnceFunc(extractProgressMu.Unlock)
	defer goOn()
	first := make(chan any, 1)
	go func() {
		_, _, _, panicked := extract(false)
		first <- panicked
	}()
	waitFor(t, "the first request", func() bool { return running() != nil })
	shared := running()
	type outcome struct {
		path, code string
		err        error
	}
	second := make(chan outcome, 1)
	go func() {
		path, code, err, _ := extract(true)
		second <- outcome{path, code, err}
	}()
	waitFor(t, "the second request", shared.track.Load)
	goOn()

	if <-first == nil {
		t.Fatal("the first request did not panic")
	}
	if got := <-second; !errors.Is(got.err, crash.Err) || got.code != crash.Code || got.path != "" {
		t.Fatalf("the waiting request got path %q, code %q, error %v", got.path, got.code, got.err)
	}
}
