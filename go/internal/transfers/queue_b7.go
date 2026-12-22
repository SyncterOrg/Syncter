package transfers

import (
	"context"

	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// AddSync queues a run of a sync pair: the Files "Sync now" when dryRun is
// false, "Dry run" when true. A pair that already has a sync waiting or running
// gets that job back instead of a second one.
func (m *Manager) AddSync(pairID string, dryRun bool) (store.TransferJob, error) {
	if pairID == "" {
		return store.TransferJob{}, fail("INVALID_INPUT", "a sync pair is needed")
	}
	a := locations.ID{Kind: locations.KindPair, Head: pairID, Side: "a"}.Format()
	b := locations.ID{Kind: locations.KindPair, Head: pairID, Side: "b"}.Format()
	m.mu.Lock()
	if err := m.openLocked(); err != nil {
		m.mu.Unlock()
		return store.TransferJob{}, err
	}
	if _, err := m.st.SyncPair(pairID); err != nil {
		m.mu.Unlock()
		return store.TransferJob{}, fail("UNKNOWN_LOCATION", "no sync pair with that ID")
	}
	jobs, err := m.st.TransferJobs()
	m.mu.Unlock()
	if err != nil {
		return store.TransferJob{}, err
	}
	for _, j := range jobs {
		if j.Kind == KindSync && j.Source == a && (j.State == StateQueued || j.State == StateRunning) {
			return j, nil
		}
	}
	return m.addHookJob(KindSync, a, b, cursor{DryRun: dryRun})
}

// AddPin queues the fill of a pin's cache copy. The pin's connection path is
// the source; the destination names the pin, which is not a Location.
func (m *Manager) AddPin(location, pinID string) (store.TransferJob, error) {
	return m.addHookJob(KindPin, location, "pin:"+pinID, cursor{})
}

// AddRestore queues a restore of one item of a backup into the folder dest.
// The item is staged first and then copied as an upload, so it lands next to
// any item of the same name.
func (m *Manager) AddRestore(ctx context.Context, snapshot, dest string) (store.TransferJob, error) {
	src, err := locations.Resolve(snapshot, m.sources)
	if err != nil {
		return store.TransferJob{}, err
	}
	if src.ID.Kind != locations.KindSnap {
		return store.TransferJob{}, fail("INVALID_INPUT", "only a backup item can be restored")
	}
	if src.ID.Rel == "" {
		return store.TransferJob{}, fail("INVALID_INPUT", "pick an item inside the backup, not the backup itself")
	}
	dst, err := locations.Resolve(dest, m.sources)
	if err != nil {
		return store.TransferJob{}, err
	}
	// The item is not statted here: a backup's Location is not a folder on
	// this device. Staging reports an item that is not in the backup.
	if err := locations.Check(locations.ActionRead, src); err != nil {
		return store.TransferJob{}, err
	}
	if err := locations.Check(locations.ActionWrite, dst); err != nil {
		return store.TransferJob{}, err
	}
	info, ok, err := locations.Stat(ctx, dst)
	if err != nil {
		return store.TransferJob{}, err
	}
	if !ok || !info.IsDir {
		return store.TransferJob{}, fail("NOT_FOUND", "the destination is not a folder")
	}
	if err := locations.GuardWrite(ctx, m.sources, locations.ActionWrite, dst); err != nil {
		return store.TransferJob{}, err
	}
	return m.addHookJob(KindRestore, src.ID.Format(), dst.ID.Format(), cursor{})
}

// addHookJob stores a queued job of a hook kind and starts what fits.
func (m *Manager) addHookJob(kind, source, dest string, cur cursor) (store.TransferJob, error) {
	id, err := newID()
	if err != nil {
		return store.TransferJob{}, err
	}
	m.mu.Lock()
	defer m.mu.Unlock()
	if err := m.openLocked(); err != nil {
		return store.TransferJob{}, err
	}
	now := m.stamp()
	j := store.TransferJob{
		ID: id, Kind: kind, Source: source, Dest: dest,
		State: StateQueued, Cursor: cur.encode(), CreatedAt: now, UpdatedAt: now,
	}
	if err := m.st.SaveTransferJob(j); err != nil {
		return store.TransferJob{}, err
	}
	m.pumpLocked()
	return j, nil
}

// Kick starts the queued jobs that fit now. The engine calls it when a pin
// limit or free space changes, since a waiting pin then may start.
func (m *Manager) Kick() {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.pumpLocked()
}
