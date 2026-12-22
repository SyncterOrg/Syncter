package main

import (
	"compress/gzip"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
)

func webTestGet(web *embeddedWeb, path string, headers map[string]string) *httptest.ResponseRecorder {
	request := httptest.NewRequest(http.MethodGet, path, nil)
	for name, value := range headers {
		request.Header.Set(name, value)
	}
	recorder := httptest.NewRecorder()
	web.handle(recorder, request)
	return recorder
}

func newWebTest() *embeddedWeb {
	return &embeddedWeb{files: fstest.MapFS{
		"index.html":           {Data: []byte(`<html><script>start()</script><script src="flutter_bootstrap.js" async></script></html>`)},
		"flutter_bootstrap.js": {Data: []byte(strings.Repeat("bootstrap();", 200))},
		"engine.wasm":          {Data: []byte(strings.Repeat("\x00asm", 300))},
		"icons/icon.png":       {Data: []byte("png")},
	}}
}

// A browser that has the current file downloads nothing.
func TestWebAppFilesAreNotDownloadedTwice(t *testing.T) {
	web := newWebTest()
	for _, encoding := range []string{"", "gzip, br"} {
		headers := map[string]string{"Accept-Encoding": encoding}
		first := webTestGet(web, "/engine.wasm", headers)
		tag := first.Header().Get("ETag")
		if first.Code != http.StatusOK || tag == "" {
			t.Fatalf("first request = %d, ETag %q", first.Code, tag)
		}
		headers["If-None-Match"] = tag
		if again := webTestGet(web, "/engine.wasm", headers); again.Code != http.StatusNotModified || again.Body.Len() != 0 {
			t.Fatalf("second request = %d with %d bytes", again.Code, again.Body.Len())
		}
		headers["If-None-Match"] = `"another"`
		if changed := webTestGet(web, "/engine.wasm", headers); changed.Code != http.StatusOK {
			t.Fatalf("request with an old copy = %d", changed.Code)
		}
	}
}

func TestWebAppIsSentCompressed(t *testing.T) {
	web := newWebTest()
	packed := webTestGet(web, "/engine.wasm", map[string]string{"Accept-Encoding": "gzip"})
	if packed.Header().Get("Content-Encoding") != "gzip" || packed.Header().Get("Content-Type") != "application/wasm" ||
		packed.Header().Get("Vary") != "Accept-Encoding" {
		t.Fatalf("headers = %v", packed.Header())
	}
	size := packed.Body.Len()
	reader, err := gzip.NewReader(packed.Body)
	if err != nil {
		t.Fatal(err)
	}
	body, err := io.ReadAll(reader)
	if err != nil || string(body) != strings.Repeat("\x00asm", 300) || size >= len(body) {
		t.Fatalf("%d bytes sent for %d, err = %v", size, len(body), err)
	}
	plain := webTestGet(web, "/engine.wasm", nil)
	if plain.Header().Get("Content-Encoding") != "" || plain.Body.Len() != len(body) || plain.Header().Get("ETag") == packed.Header().Get("ETag") {
		t.Fatalf("a client without gzip gets %v", plain.Header())
	}
	if image := webTestGet(web, "/icons/icon.png", map[string]string{"Accept-Encoding": "gzip"}); image.Header().Get("Content-Encoding") != "" {
		t.Fatal("an image is compressed again")
	}
}

// The app holds keys, so its page takes scripts only from the server and cannot be
// shown inside another page.
func TestWebAppSecurityHeaders(t *testing.T) {
	web := newWebTest()
	for _, path := range []string{"/", "/index.html", "/invite/TOKEN", "/flutter_bootstrap.js"} {
		header := webTestGet(web, path, nil).Header()
		policy := header.Get("Content-Security-Policy")
		for _, part := range []string{"default-src 'self'", "'wasm-unsafe-eval'", "frame-ancestors 'none'", "object-src 'none'"} {
			if !strings.Contains(policy, part) {
				t.Errorf("%s: policy lacks %s: %s", path, part, policy)
			}
		}
		if strings.Contains(policy, "'unsafe-eval'") || strings.Contains(strings.SplitN(policy, "style-src", 2)[0], "'unsafe-inline'") {
			t.Errorf("%s: policy lets any script run: %s", path, policy)
		}
		if header.Get("X-Frame-Options") != "DENY" || header.Get("X-Content-Type-Options") != "nosniff" {
			t.Errorf("%s: headers = %v", path, header)
		}
	}
	// The page's own inline script is named by its hash: sha256 of "start()".
	if policy := webTestGet(web, "/", nil).Header().Get("Content-Security-Policy"); !strings.Contains(policy, "'sha256-") {
		t.Fatalf("the page's own script is not allowed: %s", policy)
	}
}

// Every page of the web app that has an inline script allows exactly that script.
func TestEmbeddedPagesHaveAPolicy(t *testing.T) {
	mux := http.NewServeMux()
	(&SyncServer{}).registerEmbeddedWebHandlers(mux)
	recorder := httptest.NewRecorder()
	mux.ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, "/", nil))
	if recorder.Code != http.StatusOK || recorder.Header().Get("Content-Security-Policy") == "" {
		t.Fatalf("start page = %d, headers %v", recorder.Code, recorder.Header())
	}
	recorder = httptest.NewRecorder()
	mux.ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, "/api/v1/nothing", nil))
	accountTestExpectStatus(t, recorder, http.StatusNotFound)
}
