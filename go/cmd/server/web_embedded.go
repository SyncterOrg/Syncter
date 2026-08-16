package main

import (
	"embed"
	"io/fs"
	"log"
	"net/http"
	"path"
	"strings"
)

//go:embed embedded_web
var embeddedWebFiles embed.FS

func (s *SyncServer) registerEmbeddedWebHandlers(mux *http.ServeMux) {
	webFS, err := fs.Sub(embeddedWebFiles, "embedded_web")
	if err != nil {
		log.Printf("embedded web assets unavailable: %v", err)
		return
	}

	fileServer := http.FileServer(http.FS(webFS))
	mux.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/api/") {
			http.NotFound(w, r)
			return
		}

		if r.Method != http.MethodGet && r.Method != http.MethodHead {
			http.Error(w, `{"error":"Method not allowed"}`, http.StatusMethodNotAllowed)
			return
		}

		// Flutter web emits stable (unhashed) entrypoint names like
		// main.dart.js and flutter_bootstrap.js, so browsers would otherwise
		// heuristic-cache a stale deploy. Force revalidation on every request;
		// conditional requests still save bandwidth via Last-Modified.
		w.Header().Set("Cache-Control", "no-cache")

		cleaned := strings.TrimPrefix(path.Clean(r.URL.Path), "/")
		if cleaned == "" || cleaned == "." {
			s.serveEmbeddedWebIndex(w, webFS)
			return
		}

		stat, statErr := fs.Stat(webFS, cleaned)
		if statErr == nil && !stat.IsDir() {
			fileServer.ServeHTTP(w, r)
			return
		}

		if strings.Contains(path.Base(cleaned), ".") {
			http.NotFound(w, r)
			return
		}

		s.serveEmbeddedWebIndex(w, webFS)
	})
}

func (s *SyncServer) serveEmbeddedWebIndex(w http.ResponseWriter, webFS fs.FS) {
	fileName := "index.html"
	if _, err := fs.Stat(webFS, fileName); err != nil {
		fileName = "placeholder.html"
	}

	body, err := fs.ReadFile(webFS, fileName)
	if err != nil {
		http.Error(w, `{"error":"Embedded web assets are unavailable"}`, http.StatusServiceUnavailable)
		return
	}

	w.Header().Set("Content-Type", "text/html; charset=utf-8")
	if fileName == "placeholder.html" {
		w.Header().Set("Cache-Control", "no-store")
	}
	_, _ = w.Write(body)
}
