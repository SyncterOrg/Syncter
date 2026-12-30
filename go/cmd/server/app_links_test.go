package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"os"
	"strings"
	"testing"
)

// The web app answers every unknown path with its start page. The phones need JSON
// that names the same apps as the files on syncter.com.
func TestAppLinkFilesNameTheApps(t *testing.T) {
	ts := newAccountTestServer(t)
	mux := http.NewServeMux()
	ts.registerRoutes(mux)
	for path, app := range map[string]string{
		"/.well-known/assetlinks.json":            "CB:9D:83:2B:C3:F6:F3:44:FD:AF:A6:65:37:73:4C:09:77:E2:9E:1D:48:E4:94:3F:4A:56:45:90:D0:AB:A3:BA",
		"/.well-known/apple-app-site-association": "9LCLYGBRUP.org.syncter.app",
	} {
		recorder := httptest.NewRecorder()
		mux.ServeHTTP(recorder, httptest.NewRequest(http.MethodGet, path, nil))
		accountTestExpectStatus(t, recorder, http.StatusOK)
		if kind := recorder.Header().Get("Content-Type"); kind != "application/json" {
			t.Errorf("%s is sent as %q", path, kind)
		}
		body := recorder.Body.String()
		if !json.Valid([]byte(body)) || !strings.Contains(body, app) {
			t.Errorf("%s = %s", path, body)
		}
		site, err := os.ReadFile("../../../site/public" + path)
		if err != nil {
			t.Fatal(err)
		}
		if !json.Valid(site) || !strings.Contains(string(site), app) {
			t.Errorf("syncter.com%s names another app", path)
		}
	}
}
