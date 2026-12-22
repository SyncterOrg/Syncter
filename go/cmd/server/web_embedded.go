package main

import (
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"embed"
	"encoding/base64"
	"encoding/hex"
	"io/fs"
	"log"
	"mime"
	"net/http"
	"path"
	"regexp"
	"strings"
	"sync"
	"time"
)

//go:embed embedded_web
var embeddedWebFiles embed.FS

// embeddedWebPolicy limits what the web app may load and who may show it. The app
// holds keys, so scripts come only from this server: wasm-unsafe-eval lets CanvasKit
// and the engine compile WebAssembly, and nothing else is evaluated. Connections stay
// open, because people name their own storage addresses. {scripts} takes the hashes
// of a page's own inline scripts.
const embeddedWebPolicy = "default-src 'self'; " +
	"script-src 'self' 'wasm-unsafe-eval'{scripts}; " +
	"style-src 'self' 'unsafe-inline'; " +
	"img-src 'self' data: blob: https:; " +
	"media-src 'self' data: blob:; " +
	"font-src 'self' data:; " +
	"connect-src 'self' data: blob: http: https: ws: wss:; " +
	"worker-src 'self' blob:; " +
	"object-src 'none'; base-uri 'self'; form-action 'self'; frame-ancestors 'none'"

// embeddedWebCompressed lists the text and code files that are sent compressed. Images
// and fonts gain little.
var embeddedWebCompressed = map[string]bool{
	".js": true, ".mjs": true, ".wasm": true, ".json": true, ".html": true, ".css": true, ".svg": true,
}

var embeddedInlineScript = regexp.MustCompile(`(?s)<script>(.*?)</script>`)

// embeddedWebFile is one file of the web app, ready to send. Embedded files have no
// modification time, so the ETag is what lets a browser keep its copy.
type embeddedWebFile struct {
	body   []byte
	gzip   []byte
	hash   string
	policy string
}

func loadEmbeddedWebFile(webFS fs.FS, name string) (*embeddedWebFile, error) {
	body, err := fs.ReadFile(webFS, name)
	if err != nil {
		return nil, err
	}
	sum := sha256.Sum256(body)
	file := &embeddedWebFile{body: body, hash: hex.EncodeToString(sum[:16])}
	scripts := ""
	if path.Ext(name) == ".html" {
		for _, script := range embeddedInlineScript.FindAllSubmatch(body, -1) {
			sum := sha256.Sum256(script[1])
			scripts += " 'sha256-" + base64.StdEncoding.EncodeToString(sum[:]) + "'"
		}
	}
	file.policy = strings.Replace(embeddedWebPolicy, "{scripts}", scripts, 1)
	if embeddedWebCompressed[path.Ext(name)] {
		var packed bytes.Buffer
		writer := gzip.NewWriter(&packed)
		if _, err := writer.Write(body); err != nil {
			return nil, err
		}
		if err := writer.Close(); err != nil {
			return nil, err
		}
		file.gzip = packed.Bytes()
	}
	return file, nil
}

// embeddedWeb serves the web app. Each file is hashed and compressed at its first
// request and kept.
type embeddedWeb struct {
	files fs.FS
	ready sync.Map // name to func() (*embeddedWebFile, error)
}

func (web *embeddedWeb) file(name string) (*embeddedWebFile, error) {
	load, _ := web.ready.LoadOrStore(name, sync.OnceValues(func() (*embeddedWebFile, error) {
		return loadEmbeddedWebFile(web.files, name)
	}))
	return load.(func() (*embeddedWebFile, error))()
}

func (web *embeddedWeb) has(name string) bool {
	info, err := fs.Stat(web.files, name)
	return err == nil && !info.IsDir()
}

func (web *embeddedWeb) serve(w http.ResponseWriter, r *http.Request, name string) {
	file, err := web.file(name)
	if err != nil {
		http.Error(w, `{"error":"Embedded web assets are unavailable"}`, http.StatusServiceUnavailable)
		return
	}
	header := w.Header()
	// Flutter web emits stable (unhashed) entrypoint names like main.dart.js and
	// flutter_bootstrap.js, so browsers would otherwise heuristic-cache a stale
	// deploy. Force revalidation on every request; the ETag then saves the download.
	header.Set("Cache-Control", "no-cache")
	header.Set("X-Content-Type-Options", "nosniff")
	header.Set("X-Frame-Options", "DENY")
	header.Set("Content-Security-Policy", file.policy)
	if kind := mime.TypeByExtension(path.Ext(name)); kind != "" {
		header.Set("Content-Type", kind)
	}
	body, tag := file.body, file.hash
	if file.gzip != nil {
		header.Set("Vary", "Accept-Encoding")
		if strings.Contains(r.Header.Get("Accept-Encoding"), "gzip") {
			header.Set("Content-Encoding", "gzip")
			body, tag = file.gzip, file.hash+"-gzip"
		}
	}
	header.Set("ETag", `"`+tag+`"`)
	http.ServeContent(w, r, name, time.Time{}, bytes.NewReader(body))
}

// serveIndex sends the app's start page, or a note when the server was built without
// the web app.
func (web *embeddedWeb) serveIndex(w http.ResponseWriter, r *http.Request) {
	if web.has("index.html") {
		web.serve(w, r, "index.html")
		return
	}
	web.serve(w, r, "placeholder.html")
}

func (s *SyncServer) registerEmbeddedWebHandlers(mux *http.ServeMux) {
	webFS, err := fs.Sub(embeddedWebFiles, "embedded_web")
	if err != nil {
		log.Printf("embedded web assets unavailable: %v", err)
		return
	}
	web := &embeddedWeb{files: webFS}
	mux.HandleFunc("/", web.handle)
}

func (web *embeddedWeb) handle(w http.ResponseWriter, r *http.Request) {
	if strings.HasPrefix(r.URL.Path, "/api/") {
		http.NotFound(w, r)
		return
	}
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
		return
	}

	cleaned := strings.TrimPrefix(path.Clean(r.URL.Path), "/")
	switch {
	case cleaned == "" || cleaned == "." || cleaned == "index.html":
		web.serveIndex(w, r)
	case web.has(cleaned):
		web.serve(w, r, cleaned)
	case strings.Contains(path.Base(cleaned), "."):
		http.NotFound(w, r)
	default:
		web.serveIndex(w, r)
	}
}
