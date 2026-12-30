package main

import (
	"net/http"
	"strings"
	"time"
)

// The phone apps open https://api.syncter.com/invite/<token> themselves. Before Android
// and iOS allow that, they ask the host which apps may do it. The answers name Syncter's
// own signed apps, which claim no other host. For an app you build for your own domain,
// let your proxy serve your own files (deploy/selfhost/well-known).
const (
	androidAppLinks = `[{"relation":["delegate_permission/common.handle_all_urls"],"target":{"namespace":"android_app","package_name":"org.syncter.app","sha256_cert_fingerprints":["CB:9D:83:2B:C3:F6:F3:44:FD:AF:A6:65:37:73:4C:09:77:E2:9E:1D:48:E4:94:3F:4A:56:45:90:D0:AB:A3:BA"]}}]`
	appleAppLinks   = `{"applinks":{"details":[{"appIDs":["9LCLYGBRUP.org.syncter.app"],"components":[{"/":"/invite/*"}]}]}}`
)

func registerAppLinkRoutes(mux *http.ServeMux) {
	for path, answer := range map[string]string{
		"GET /.well-known/assetlinks.json":            androidAppLinks,
		"GET /.well-known/apple-app-site-association": appleAppLinks,
	} {
		mux.HandleFunc(path, func(w http.ResponseWriter, r *http.Request) {
			w.Header().Set("Content-Type", "application/json")
			http.ServeContent(w, r, "", time.Time{}, strings.NewReader(answer))
		})
	}
}
