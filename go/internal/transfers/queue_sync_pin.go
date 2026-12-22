package transfers

import (
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// AddSync queues a run of a sync pair: the Files "Sync now" when dryRun is
// false, "Dry run" when true. A pair that already has such a sync waiting or
// running gets that job back instead of a second one.
func (m *Manager) AddSync(pairID string, dryRun bool) (store.TransferJob, error) {
	if pairID == "" {
		return store.TransferJob{}, fail("INVALID_INPUT", "a sync pair is needed")
	}
	a := locations.ID{Kind: locations.KindPair, Head: pairID, Side: "a"}.Format()
	b := locations.ID{Kind: locations.KindPair, Head: pairID, Side: "b"}.Format()
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return store.TransferJob{}, err
	}
	if _, err := m.st.SyncPair(pairID); err != nil {
		return store.TransferJob{}, fail("UNKNOWN_LOCATION", "no sync pair with that ID")
	}
	jobs, err := m.st.TransferJobs()
	if err != nil {
		return store.TransferJob{}, err
	}
	for _, j := range jobs {
		// A dry run that waits does not stand in for a sync.
		if j.Kind == KindSync && j.Source == a && (j.State == StateQueued || j.State == StateRunning) && (dryRun || !readDryRun(j.Cursor)) {
			return j, nil
		}
	}
	jobs, err = m.queueLocked(store.TransferJob{Kind: KindSync, Source: a, Dest: b, Cursor: cursor{DryRun: dryRun}.encode()})
	if err != nil {
		return store.TransferJob{}, err
	}
	return jobs[0], nil
}

// AddPin queues the fill of a pin's cache copy. The pin's connection path is
// the source; the destination names the pin, which is not a Location.
func (m *Manager) AddPin(location, pinID string) (store.TransferJob, error) {
	jobs, err := m.queue(store.TransferJob{Kind: KindPin, Source: location, Dest: "pin:" + pinID})
	if err != nil {
		return store.TransferJob{}, err
	}
	return jobs[0], nil
}

// Kick starts the queued jobs that fit now, and tries the ones that waited for
// a place again. The engine calls it when a pin limit or free space changes,
// since a waiting pin then may start.
func (m *Manager) Kick() {
	m.mu.Lock()
	defer m.mu.Unlock()
	clear(m.waiting)
	m.pumpLocked()
}
