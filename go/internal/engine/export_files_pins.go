//go:build !js

package engine

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/SyncterOrg/Syncter/go/internal/transfers"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
)

// Pin kinds and states. A pin is "pending" until its job runs, "running" while
// the job fills the copy, and "pinned" from then on, also while the copy is
// brought up to date. A pin without a copy and without a job is "failed".
const (
	pinKindFolder = "folder"
	pinKindFile   = "file"

	pinStatePending = "pending"
	pinStateRunning = "running"
	pinStatePinned  = "pinned"
	pinStateFailed  = "failed"

	// pinPairPrefix keeps the hidden sync pairs of folder pins apart from the
	// pairs the person made: app pair IDs are UUIDs.
	pinPairPrefix = store.HiddenPairPrefix

	// pinPairMinutes is how often a kept folder is brought up to date.
	pinPairMinutes = 60

	// pinTrash is the folder beside the copies that takes what a run replaces
	// or removes: the sync engine mirrors only into a place with a trash. It
	// holds an item for one day.
	pinTrash = ".trash"

	pinLimitSetting = "pin_limit_bytes"
)

// pinRoot is the cache folder that holds every pin's copy.
func pinRoot() string {
	return filepath.Join(appdirs.CacheDir(), "pins")
}

// newPinID returns a random pin ID: "p" and 12 hex characters.
func newPinID() (string, error) {
	b := make([]byte, 6)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return "p" + hex.EncodeToString(b), nil
}

// FilesPin keeps a connection file or folder on this device. The answer comes
// at once; a pin job fills the copy. For an item that is kept already it
// returns that pin, and starts its job again when the copy is not there.
func FilesPin(inputJSON string) string {
	var req struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	r, err := resolveLocation(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	if r.ID.Kind != locations.KindConn || r.ID.Rel == "" {
		return encodeResponse(false, nil, "only a file or folder on a connection can be kept on this device", "INVALID_INPUT")
	}
	if err := locations.Check(locations.ActionRead, r); err != nil {
		return locationsFailure(err)
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	pin, err := st.PinByLocation(r.ID.Format())
	if errors.Is(err, store.ErrNotFound) {
		pin, err = addPin(context.Background(), st, r)
	}
	if err != nil {
		return pinFailure(err)
	}
	if err := queuePin(st, pin, false); err != nil {
		return queueFailure(err)
	}
	locations.Default.Forget(r.ID)
	jobs, err := pinJobs(st)
	if err != nil {
		return encodeResponse(false, nil, "the pins could not be read", "STORE_ERROR")
	}
	return encodeResponse(true, map[string]any{"pin": pinDescription(pin, jobs)}, "", "")
}

// pinFailure reports an error of addPin. An error of the database has no code.
func pinFailure(err error) string {
	var le *locations.Error
	if errors.As(err, &le) {
		return locationsFailure(err)
	}
	return encodeResponse(false, nil, "the pin could not be recorded", "STORE_ERROR")
}

// addPin records a new pin of r with the size of what it will copy.
func addPin(ctx context.Context, st *store.Store, r locations.Resolved) (store.Pin, error) {
	info, exists, err := locations.Stat(ctx, r)
	if err != nil {
		return store.Pin{}, err
	}
	if !exists {
		return store.Pin{}, &locations.Error{Code: "NOT_FOUND", Message: "the item is not there"}
	}
	pin := store.Pin{Location: r.ID.Format(), Kind: pinKindFile, State: pinStatePending, EstBytes: info.Size, CreatedAt: nowText()}
	if info.IsDir {
		pin.Kind = pinKindFolder
		if pin.EstBytes, err = folderBytes(ctx, r); err != nil {
			return store.Pin{}, err
		}
	}
	if pin.ID, err = newPinID(); err != nil {
		return store.Pin{}, err
	}
	pin.CachePath = filepath.Join(pinRoot(), pin.ID)
	if pin.Kind == pinKindFolder {
		pin.PairID = pinPairPrefix + pin.ID
		if err := savePinPair(st, pin, r.Remote); err != nil {
			return store.Pin{}, err
		}
	}
	if err := st.SavePin(pin); err != nil {
		removePinPair(st, pin)
		return store.Pin{}, err
	}
	return pin, nil
}

// queuePin queues the job that fills the copy of a pin, unless one is waiting
// or running or the copy is there already. refresh queues it for a copy that is
// there but differs from the storage.
func queuePin(st *store.Store, pin store.Pin, refresh bool) error {
	jobs, err := pinJobs(st)
	if err != nil {
		return err
	}
	if s := jobs[pin.ID].State; s == transfers.StateQueued || s == transfers.StateRunning {
		transferManager().Kick()
		return nil
	}
	if _, err := os.Stat(pin.CachePath); err == nil && pin.PinnedAt != "" && !refresh {
		return nil
	}
	_, err = transferManager().AddPin(pin.Location, pin.ID)
	return err
}

// pinJobs returns the newest job of each pin, by pin ID.
func pinJobs(st *store.Store) (map[string]store.TransferJob, error) {
	jobs, err := st.TransferJobs()
	if err != nil {
		return nil, err
	}
	out := map[string]store.TransferJob{}
	for _, j := range jobs { // oldest first
		if j.Kind == transfers.KindPin {
			out[jobPinID(j)] = j
		}
	}
	return out, nil
}

// jobPinID is the ID of the pin that a pin job fills.
func jobPinID(j store.TransferJob) string {
	return strings.TrimPrefix(j.Dest, "pin:")
}

// pinState is how far a pin is. A complete copy counts as kept, also while a
// job brings it up to date.
func pinState(p store.Pin, jobs map[string]store.TransferJob) string {
	if p.PinnedAt != "" {
		return pinStatePinned
	}
	switch jobs[p.ID].State {
	case transfers.StateQueued:
		return pinStatePending
	case transfers.StateRunning:
		return pinStateRunning
	}
	return pinStateFailed
}

// folderBytes is the size of the files below a folder, for the pin limit.
func folderBytes(ctx context.Context, r locations.Resolved) (int64, error) {
	var total int64
	err := locations.ListFolder(r, true)(ctx, func(it locations.Item) {
		if !it.IsFolder {
			total += it.Size
		}
	})
	return total, err
}

// savePinPair stores the hidden pair of a folder pin: a one-way mirror of the
// connection folder in the pin's cache folder, on a timer. The source is named
// by its remote alone. A kept folder has no connection row to look up: the
// connection may be known from its login only. Nothing is written when the pair
// is stored like this already.
func savePinPair(st *store.Store, pin store.Pin, remote string) error {
	id, err := locations.Parse(pin.Location)
	if err != nil {
		return err
	}
	from := drive.PairEndpoint{Kind: "remote", RemoteName: remote, Path: id.Rel}
	old, err := st.SyncPair(pin.PairID)
	if err != nil && !errors.Is(err, store.ErrNotFound) {
		return err
	}
	if old.Mode == "mirror" && old.IntervalMinutes == pinPairMinutes && slices.Equal(pinPairSources(old), []drive.PairEndpoint{from}) {
		return nil
	}
	src, err := json.Marshal([]drive.PairEndpoint{from})
	if err != nil {
		return err
	}
	dst, err := json.Marshal([]drive.PairEndpoint{{Kind: "local", LocalPath: pin.CachePath}})
	if err != nil {
		return err
	}
	return st.SaveSyncPair(store.SyncPair{
		ID:                 pin.PairID,
		Name:               "Pin " + pin.ID,
		Mode:               "mirror",
		Enabled:            true,
		ScheduleType:       "interval",
		IntervalMinutes:    pinPairMinutes,
		Status:             "idle",
		Sources:            src,
		Destinations:       dst,
		TrashEnabled:       true,
		TrashPath:          pinTrash,
		TrashRetentionDays: 1,
		EncryptionMode:     "none",
		LastRunID:          old.LastRunID,
		UpdatedAt:          time.Now().UnixMilli(),
	})
}

// pinPairSources reads the sources of a hidden pair.
func pinPairSources(pair store.SyncPair) []drive.PairEndpoint {
	var out []drive.PairEndpoint
	_ = json.Unmarshal(pair.Sources, &out) // unreadable: none
	return out
}

// removePinPair deletes the hidden pair of a folder pin, if it has one.
func removePinPair(st *store.Store, pin store.Pin) {
	if pin.PairID != "" {
		_ = st.DeleteSyncPair(pin.PairID, time.Now())
	}
}

// readyPins prepares the kept items when the queue starts. Pairs that an older
// version stored as a single copy become the mirror on a timer. The copy of an
// item that is not kept any more goes: a copy that ran while it was removed can
// have left some of it.
func readyPins() {
	st, err := openDriveStore()
	if err != nil {
		return
	}
	defer st.Close()
	pins, err := st.Pins()
	if err != nil {
		return
	}
	kept := map[string]bool{pinTrash: true}
	for _, p := range pins {
		kept[filepath.Base(p.CachePath)] = true
		if p.PairID == "" {
			continue
		}
		pair, err := st.SyncPair(p.PairID)
		if err != nil {
			continue // its job stores the pair again
		}
		if src := pinPairSources(pair); len(src) == 1 {
			if err := savePinPair(st, p, drive.PairRemote(src[0])); err != nil {
				debuglog.Printf("[Files] kept folder not put on the timer: %v", err)
			}
		}
	}
	for _, dir := range []string{pinRoot(), filepath.Join(pinRoot(), pinTrash)} {
		entries, _ := os.ReadDir(dir)
		for _, e := range entries {
			if !kept[e.Name()] {
				_ = os.RemoveAll(filepath.Join(dir, e.Name()))
			}
		}
	}
}

// FilesUnpin stops keeping an item on this device, named by its pin's ID or by
// its Location: its job stops, its hidden pair goes and its copy is removed.
// Files on the connection are not touched. An item inside a kept folder is kept
// with that folder, so the answer names the folder.
func FilesUnpin(inputJSON string) string {
	var req struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	pins, err := st.Pins()
	if err != nil {
		return encodeResponse(false, nil, "the pins could not be read", "STORE_ERROR")
	}
	item, _ := locations.Parse(req.ID) // a pin's ID is no Location
	var pin store.Pin
	folder := ""
	for _, p := range pins {
		id, err := locations.Parse(p.Location)
		switch {
		case p.ID == req.ID, item.Head != "" && p.Location == item.Format():
			pin = p
		case err == nil && item.Kind == id.Kind && item.Head == id.Head && locations.Pinned(id.Rel, p.Kind == pinKindFolder, item.Rel):
			folder = path.Base(id.Rel)
		}
	}
	if pin.ID == "" && folder != "" {
		return encodeResponse(false, nil, "this item is kept with the folder \""+folder+"\"", "KEPT_WITH_FOLDER")
	}
	if pin.ID == "" {
		return encodeResponse(false, nil, "that item is not kept on this device", "NOT_FOUND")
	}

	jobs, err := pinJobs(st)
	if err != nil {
		return encodeResponse(false, nil, "the pins could not be read", "STORE_ERROR")
	}
	if j, ok := jobs[pin.ID]; ok {
		_ = transferManager().CancelAndWait(j.ID) // an ended job has nothing to stop
	}
	removePinPair(st, pin)
	if _, err := st.DeletePin(pin.ID); err != nil {
		return encodeResponse(false, nil, "the pin could not be removed", "STORE_ERROR")
	}
	if err := removePinCache(pin.CachePath); err != nil {
		// The next start of the queue removes what is left.
		debuglog.Printf("[Files] kept copy not removed: %v", err)
	}
	transferManager().Kick() // another item may have waited for the room
	if id, err := locations.Parse(pin.Location); err == nil {
		locations.Default.Forget(id)
	}
	return encodeResponse(true, map[string]any{"removed": true}, "", "")
}

// removePinCache deletes one pin's cache folder, and what its runs replaced.
// Only a folder inside the pin cache is removed.
func removePinCache(dir string) error {
	root := filepath.Clean(pinRoot())
	clean := filepath.Clean(dir)
	if !strings.HasPrefix(clean, root+string(filepath.Separator)) {
		return nil
	}
	return errors.Join(os.RemoveAll(clean), os.RemoveAll(filepath.Join(root, pinTrash, filepath.Base(clean))))
}

// FilesPins lists the pins with the space the pin limit and the device leave.
func FilesPins() string {
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	pins, err := st.Pins()
	if err != nil {
		return encodeResponse(false, nil, "the pins could not be read", "STORE_ERROR")
	}
	jobs, err := pinJobs(st)
	if err != nil {
		return encodeResponse(false, nil, "the pins could not be read", "STORE_ERROR")
	}
	out := make([]map[string]any, 0, len(pins))
	for _, p := range pins {
		out = append(out, pinDescription(p, jobs))
	}
	data := map[string]any{
		"pins":        out,
		"used_bytes":  pinsUsed(pins, jobs),
		"limit_bytes": pinLimit(st),
	}
	if free, ok := pinFreeBytes(); ok {
		data["free_bytes"] = free
		data["low_space"] = locations.LowSpace(free)
	}
	return encodeResponse(true, data, "", "")
}

// pinsUsed is the size of the copies that are here or being made.
func pinsUsed(pins []store.Pin, jobs map[string]store.TransferJob) int64 {
	var used int64
	for _, p := range pins {
		if s := pinState(p, jobs); s == pinStatePinned || s == pinStateRunning {
			used += p.EstBytes
		}
	}
	return used
}

// pinFreeBytes is the free space where the copies are; ok is false when the
// system does not say.
func pinFreeBytes() (free int64, ok bool) {
	if err := os.MkdirAll(pinRoot(), 0o700); err != nil {
		return 0, false
	}
	return locations.FreeBytes(pinRoot())
}

// FilesSetPinLimit sets the most bytes the pins may take; 0 means no limit.
// Pins that wait for room start when it is raised or the limit is cleared.
func FilesSetPinLimit(inputJSON string) string {
	var req struct {
		Limit *int64 `json:"limit_bytes"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	if req.Limit == nil {
		return encodeResponse(false, nil, "limit_bytes is missing", "INVALID_INPUT")
	}
	if *req.Limit < 0 {
		return encodeResponse(false, nil, "the limit cannot be negative", "INVALID_INPUT")
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	if err := st.SetSetting(pinLimitSetting, strconv.FormatInt(*req.Limit, 10)); err != nil {
		return encodeResponse(false, nil, "the limit could not be saved", "STORE_ERROR")
	}
	transferManager().Kick()
	return encodeResponse(true, map[string]any{"limit_bytes": *req.Limit}, "", "")
}

// pinLimit reads the pin limit; 0 when none is set.
func pinLimit(st *store.Store) int64 {
	v, ok, err := st.Setting(pinLimitSetting)
	if err != nil || !ok {
		return 0
	}
	n, err := strconv.ParseInt(v, 10, 64)
	if err != nil || n < 0 {
		return 0
	}
	return n
}

// pinDescription is the JSON of one pin. The cache path stays out of it.
func pinDescription(p store.Pin, jobs map[string]store.TransferJob) map[string]any {
	out := map[string]any{
		"id":         p.ID,
		"location":   p.Location,
		"kind":       p.Kind,
		"state":      pinState(p, jobs),
		"bytes":      p.EstBytes,
		"created_at": p.CreatedAt,
	}
	if p.PinnedAt != "" {
		out["pinned_at"] = p.PinnedAt
	}
	return out
}

// pinFits reports whether a queued pin may start: the device has room for what
// is still to copy, and the pins that are kept or filling stay within the limit
// with this one. A pin that is gone may start: its job then ends.
func pinFits(j store.TransferJob) bool {
	st, err := openDriveStore()
	if err != nil {
		return false
	}
	defer st.Close()
	pin, err := st.PinByID(jobPinID(j))
	if err != nil {
		return errors.Is(err, store.ErrNotFound)
	}
	if free, ok := pinFreeBytes(); ok && pin.EstBytes-dirBytes(pin.CachePath) > free {
		return false
	}
	limit := pinLimit(st)
	if limit <= 0 {
		return true
	}
	pins, err := st.Pins()
	if err != nil {
		return false
	}
	jobs, err := pinJobs(st)
	if err != nil {
		return false
	}
	others := slices.DeleteFunc(pins, func(p store.Pin) bool { return p.ID == pin.ID })
	return pinsUsed(others, jobs)+pin.EstBytes <= limit
}

// dirBytes is the size of the files in a folder on this device.
func dirBytes(dir string) int64 {
	var total int64
	_ = filepath.WalkDir(dir, func(_ string, e os.DirEntry, err error) error {
		if err != nil {
			return nil // a part that cannot be read counts as empty
		}
		if info, err := e.Info(); err == nil && info.Mode().IsRegular() {
			total += info.Size()
		}
		return nil
	})
	return total
}

// runPinJob fills the copy of a pin or brings it up to date. A fill that
// stopped halfway goes on with the files that are missing.
func runPinJob(ctx context.Context, j store.TransferJob) error {
	st, err := openDriveStore()
	if err != nil {
		return err
	}
	defer st.Close()
	pin, err := st.PinByID(jobPinID(j))
	if errors.Is(err, store.ErrNotFound) {
		return &locations.Error{Code: "NOT_FOUND", Message: "the item is not kept any more"}
	}
	if err != nil {
		return err
	}
	// This also registers the connection, which the sync pair needs.
	r, wait, err := resolveOrWait(pin.Location)
	if err != nil {
		return jobError(err, wait)
	}
	if err := fillPin(ctx, st, pin, r); err != nil {
		return err
	}
	pin.State = pinStatePinned
	pin.PinnedAt = nowText()
	pin.EstBytes = dirBytes(pin.CachePath)
	if _, err := st.FinishPin(pin); err != nil {
		return err
	}
	locations.Default.Forget(r.ID)
	return nil
}

// fillPin copies the pinned item into the pin's cache folder: a folder through
// its sync pair, a file with one copy.
func fillPin(ctx context.Context, st *store.Store, pin store.Pin, r locations.Resolved) error {
	if err := os.MkdirAll(pin.CachePath, 0o700); err != nil {
		return err
	}
	if pin.Kind == pinKindFolder {
		if err := savePinPair(st, pin, r.Remote); err != nil {
			return err
		}
		if _, active, err := st.ActiveSyncRun(pin.PairID, 30*time.Second); err != nil {
			return err
		} else if active {
			return transfers.ErrNotReady // the timer runs the pair now
		}
		run, err := runFolderSync(ctx, st, pin.PairID, false)
		if err != nil {
			return err
		}
		if run.ErrorMessage != "" {
			return errors.New(run.ErrorMessage)
		}
		return nil
	}
	dir, name := r.Split()
	src, err := rclone.NewRcloneFS(ctx, r.Remote, dir)
	if err != nil {
		return err
	}
	dst, err := fs.NewFs(ctx, pin.CachePath)
	if err != nil {
		return err
	}
	return operations.CopyFile(src.OpContext(ctx), dst, src.Fs, name, name)
}

// nowText is the time stored with pins and jobs.
func nowText() string {
	return time.Now().UTC().Format(time.RFC3339Nano)
}
