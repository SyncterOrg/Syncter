package account

import (
	"bytes"
	"encoding/json"
	"time"
)

// documentKinds are the app documents kept in the key bundle. The server
// stored them before, so it could read them (decision 261 keeps them locked).
// The server keeps its routes until the app switch; it reads none of these.
var documentKinds = map[string]bool{
	"settings":               true,
	"sync_preferences":       true,
	"appearance_settings":    true,
	"global_backup_defaults": true,
	"folder_sync_pairs":      true,
}

// DocumentGet returns the document stored under kind. ok is false when none is
// stored. It reads the device's copy when it is fresh, like every key read.
func (s *Service) DocumentGet(kind string) (value json.RawMessage, ok bool, err error) {
	if !documentKinds[kind] {
		return nil, false, fail("document_key_invalid")
	}
	b, _, err := s.readKeys("", false)
	if err != nil {
		return nil, false, err
	}
	e, found := b.Documents[kind]
	if !found || e.Deleted {
		return nil, false, nil
	}
	return e.Value, true, nil
}

// DocumentSet stores value under kind at the current time. Offline changes stay
// pending on this device and merge when the server is reachable again; on a
// merge the newer change wins per document.
func (s *Service) DocumentSet(kind string, value json.RawMessage, now time.Time) error {
	if !documentKinds[kind] {
		return fail("document_key_invalid")
	}
	if !isJSONObject(value) {
		return fail("document_invalid")
	}
	at := now.UnixMilli()
	return s.changeKeys("", func(b *Bundle) error {
		b.Documents.Put(kind, append(json.RawMessage(nil), value...), at)
		return nil
	})
}

// isJSONObject reports whether raw is one JSON object. Documents are objects, so
// a bare value or an array is refused before it reaches the bundle.
func isJSONObject(raw json.RawMessage) bool {
	trimmed := bytes.TrimSpace(raw)
	if len(trimmed) == 0 || trimmed[0] != '{' {
		return false
	}
	var obj map[string]json.RawMessage
	return json.Unmarshal(trimmed, &obj) == nil
}
