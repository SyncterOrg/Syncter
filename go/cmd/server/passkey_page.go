package main

import (
	"bytes"
	"crypto/sha256"
	_ "embed"
	"encoding/base64"
	"net/http"
	"time"
)

// passkeyPage is where a desktop app sends the person when the system has no passkey
// prompt for it: on Linux, with a self-hosted server on a Mac, and on old systems. The
// page is on this server because a browser allows a passkey only on its own domain. It
// holds no state: the request is in the part of the address that browsers keep to
// themselves, and the answer goes to the app on the same computer.
//
//go:embed passkey_page.html
var passkeyPage []byte

func registerPasskeyPage(mux *http.ServeMux) {
	sum := sha256.Sum256(embeddedInlineScript.FindSubmatch(passkeyPage)[1])
	policy := "default-src 'none'; style-src 'unsafe-inline'; script-src 'sha256-" + base64.StdEncoding.EncodeToString(sum[:]) +
		"'; base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
	mux.HandleFunc("GET /passkey", func(w http.ResponseWriter, r *http.Request) {
		header := w.Header()
		header.Set("Content-Type", "text/html; charset=utf-8")
		header.Set("Cache-Control", "no-cache")
		header.Set("Content-Security-Policy", policy)
		header.Set("Referrer-Policy", "no-referrer")
		header.Set("X-Content-Type-Options", "nosniff")
		header.Set("X-Frame-Options", "DENY")
		http.ServeContent(w, r, "", time.Time{}, bytes.NewReader(passkeyPage))
	})
}
