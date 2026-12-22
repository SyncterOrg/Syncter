package backend

import "github.com/restic/restic/pkg/client_adapter"

// layoutDirs names the folder of each file type in restic's standard layout,
// which every restic client reads: config, keys/, locks/, snapshots/, index/,
// data/<first two hex digits>/<id>.
var layoutDirs = map[string]string{"data": "data", "key": "keys", "lock": "locks", "snapshot": "snapshots", "index": "index"}

// location returns the folder and the file name of h.
func location(h client_adapter.Handle) (dir, name string) {
	switch {
	case h.Type == client_adapter.ConfigFile:
		return "", "config"
	case h.Type == client_adapter.PackFile && len(h.Name) >= 2:
		return "data/" + h.Name[:2], h.Name
	}
	return layoutDirs[h.Type.String()], h.Name
}
