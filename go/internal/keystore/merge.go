package keystore

import (
	"encoding/json"
	"time"
)

// MarkerTTL is how long a deletion marker is kept. A device that was offline
// for longer than this could bring a deleted entry back; that is accepted.
const MarkerTTL = 30 * 24 * time.Hour

// Entry is one backup key, storage login or backup setting inside the account
// bundle, with the time of its last change in Unix milliseconds. Milliseconds
// keep two changes made in one second in order. A deletion keeps the entry as
// a marker so an older copy from another device cannot bring it back.
type Entry struct {
	Value   json.RawMessage `json:"value,omitempty"`
	At      int64           `json:"at"`
	Deleted bool            `json:"deleted,omitempty"`
}

// Entries maps an ID (backup ID or connection token) to its entry.
type Entries map[string]Entry

// Next is the change time for a new value of id: now, but always later than the value
// it replaces, which a device with a fast clock may have written.
func (e Entries) Next(id string, now time.Time) int64 {
	return max(now.UnixMilli(), e[id].At+1)
}

// Merge combines two copies entry by entry. The entry with the newer change
// time wins. On equal times the remote copy wins, because the server answered
// last for the shared state.
func Merge(local, remote Entries) Entries {
	out := make(Entries, len(local)+len(remote))
	for id, e := range local {
		out[id] = e
	}
	for id, r := range remote {
		l, ok := out[id]
		if !ok || r.At >= l.At {
			out[id] = r
		}
	}
	return out
}

// Expire drops deletion markers older than MarkerTTL at time now. Live entries
// are kept whatever their age.
func Expire(e Entries, now time.Time) Entries {
	cutoff := now.Add(-MarkerTTL).UnixMilli()
	out := make(Entries, len(e))
	for id, entry := range e {
		if entry.Deleted && entry.At < cutoff {
			continue
		}
		out[id] = entry
	}
	return out
}

// Live returns the entries that are not deletion markers.
func Live(e Entries) map[string]json.RawMessage {
	out := map[string]json.RawMessage{}
	for id, entry := range e {
		if !entry.Deleted {
			out[id] = entry.Value
		}
	}
	return out
}

// Put records a new value for id at time at, replacing any marker.
func (e Entries) Put(id string, value json.RawMessage, at int64) {
	e[id] = Entry{Value: value, At: at}
}

// Delete records a deletion marker for id at time at.
func (e Entries) Delete(id string, at int64) {
	e[id] = Entry{At: at, Deleted: true}
}
