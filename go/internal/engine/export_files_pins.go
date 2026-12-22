//go:build !js

package engine

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"os"
	"path"
	"path/filepath"
	"strconv"
	"strings"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/drive"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
)

// Pin kinds and states, as the store keeps them. A pin is "pending" until its
// job has filled the cache copy, then "pinned"; a pin whose fill failed is
// "failed" and a pin waiting for room is "pending" as well.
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

// FilesPin keeps a connection file or folder on this device. The pin is queued
// as a pin job; it is idempotent for a path that is already pinned.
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
	canonical := r.ID.Format()
	if existing, err := st.PinByLocation(canonical); err == nil {
		return encodeResponse(true, pinDescription(existing), "", "")
	}

	ctx := context.Background()
	info, exists, err := locations.Stat(ctx, r)
	if err != nil {
		return locationsFailure(err)
	}
	if !exists {
		return encodeResponse(false, nil, "the item is not there", "NOT_FOUND")
	}
	pin := store.Pin{Location: canonical, Kind: pinKindFile, State: pinStatePending, EstBytes: info.Size, CreatedAt: nowText()}
	if info.IsDir {
		pin.Kind = pinKindFolder
		pin.EstBytes, err = folderBytes(ctx, r)
		if err != nil {
			return locationsFailure(err)
		}
	}
	pin.ID, err = newPinID()
	if err != nil {
		return encodeResponse(false, nil, "the pin could not be recorded", "STORE_ERROR")
	}
	pin.CachePath = filepath.Join(pinRoot(), pin.ID)
	if pin.Kind == pinKindFolder {
		pin.PairID = pinPairPrefix + pin.ID
		if err := saveFolderPinPair(st, pin, r); err != nil {
			return encodeResponse(false, nil, "the pin could not be recorded", "STORE_ERROR")
		}
	}
	if err := st.SavePin(pin); err != nil {
		removePinPair(st, pin)
		return encodeResponse(false, nil, "the pin could not be recorded", "STORE_ERROR")
	}
	job, err := transferManager().AddPin(canonical, pin.ID)
	if err != nil {
		_, _ = st.DeletePin(pin.ID)
		removePinPair(st, pin)
		return queueFailure(err)
	}
	pin.JobID = job.ID
	if err := st.SavePin(pin); err != nil {
		return encodeResponse(false, nil, "the pin could not be recorded", "STORE_ERROR")
	}
	return encodeResponse(true, pinDescription(pin), "", "")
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

// saveFolderPinPair stores the hidden one-way copy pair of a folder pin: the
// connection folder is copied into the pin's cache folder.
func saveFolderPinPair(st *store.Store, pin store.Pin, r locations.Resolved) error {
	src, err := json.Marshal([]drive.PairEndpoint{{
		Kind:         "remote",
		ConnectionID: r.ID.Head,
		RemoteName:   r.Remote,
		Path:         r.ID.Rel,
	}})
	if err != nil {
		return err
	}
	dst, err := json.Marshal([]drive.PairEndpoint{{Kind: "local", LocalPath: pin.CachePath}})
	if err != nil {
		return err
	}
	now := time.Now()
	return st.SaveSyncPair(store.SyncPair{
		ID:             pin.PairID,
		Name:           "Pin " + pin.ID,
		Mode:           "copy",
		Enabled:        true,
		ScheduleType:   "manual",
		Status:         "idle",
		Sources:        src,
		Destinations:   dst,
		EncryptionMode: "none",
		UpdatedAt:      now.UnixMilli(),
	})
}

// removePinPair deletes the hidden pair of a folder pin, if it has one.
func removePinPair(st *store.Store, pin store.Pin) {
	if pin.PairID != "" {
		_ = st.DeleteSyncPair(pin.PairID, time.Now())
	}
}

// FilesUnpin stops keeping a path on this device: its queued or running job
// stops, its hidden pair goes and its cache copy is removed. Files on the
// connection are not touched.
func FilesUnpin(inputJSON string) string {
	var req struct {
		ID string `json:"id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	id, err := locations.Parse(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	pin, err := st.PinByLocation(id.Format())
	if err != nil {
		return encodeResponse(false, nil, "that item is not kept on this device", "NOT_FOUND")
	}
	if pin.JobID != "" {
		_ = transferManager().Cancel(pin.JobID)
	}
	removePinPair(st, pin)
	if err := removePinCache(pin.CachePath); err != nil {
		return encodeResponse(false, nil, "the copy on this device could not be removed", "IO_ERROR")
	}
	if _, err := st.DeletePin(pin.ID); err != nil {
		return encodeResponse(false, nil, "the pin could not be removed", "STORE_ERROR")
	}
	return encodeResponse(true, nil, "", "")
}

// removePinCache deletes one pin's cache folder. Only a folder inside the pin
// cache is removed.
func removePinCache(dir string) error {
	root := filepath.Clean(pinRoot())
	clean := filepath.Clean(dir)
	if !strings.HasPrefix(clean, root+string(filepath.Separator)) {
		return nil
	}
	return os.RemoveAll(clean)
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
	limit := pinLimit(st)
	var used int64
	out := make([]map[string]any, 0, len(pins))
	for _, p := range pins {
		if p.State == pinStatePinned || p.State == pinStateRunning {
			used += p.EstBytes
		}
		out = append(out, pinDescription(p))
	}
	data := map[string]any{
		"pins":        out,
		"used_bytes":  used,
		"limit_bytes": limit,
	}
	if err := os.MkdirAll(pinRoot(), 0o700); err == nil {
		if free, ok := locations.FreeBytes(pinRoot()); ok {
			data["free_bytes"] = free
			data["low_space"] = locations.LowSpace(free)
		}
	}
	return encodeResponse(true, data, "", "")
}

// FilesSetPinLimit sets the most bytes the pins may take; 0 means no limit.
// Pins that wait for room start when it is raised or the limit is cleared.
func FilesSetPinLimit(inputJSON string) string {
	var req struct {
		Bytes int64 `json:"bytes"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	if req.Bytes < 0 {
		return encodeResponse(false, nil, "the limit cannot be negative", "INVALID_INPUT")
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	if err := st.SetSetting(pinLimitSetting, strconv.FormatInt(req.Bytes, 10)); err != nil {
		return encodeResponse(false, nil, "the limit could not be saved", "STORE_ERROR")
	}
	transferManager().Kick()
	return encodeResponse(true, map[string]any{"limit_bytes": req.Bytes}, "", "")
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
func pinDescription(p store.Pin) map[string]any {
	out := map[string]any{
		"id":         p.ID,
		"location":   p.Location,
		"kind":       p.Kind,
		"state":      p.State,
		"est_bytes":  p.EstBytes,
		"created_at": p.CreatedAt,
	}
	if p.PinnedAt != "" {
		out["pinned_at"] = p.PinnedAt
	}
	return out
}

// pinFits reports whether a queued pin may start: the pins that are kept or
// filling, plus this one, stay within the limit.
func pinFits(j store.TransferJob) bool {
	st, err := openDriveStore()
	if err != nil {
		return false
	}
	defer st.Close()
	pin, err := st.PinByID(strings.TrimPrefix(j.Dest, "pin:"))
	if err != nil {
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
	var used int64
	for _, p := range pins {
		if p.ID != pin.ID && (p.State == pinStatePinned || p.State == pinStateRunning) {
			used += p.EstBytes
		}
	}
	return used+pin.EstBytes <= limit
}

// runPinJob fills the cache copy of a pin. An interrupted fill starts again
// from zero on the next run.
func runPinJob(ctx context.Context, j store.TransferJob) error {
	st, err := openDriveStore()
	if err != nil {
		return err
	}
	defer st.Close()
	pin, err := st.PinByID(strings.TrimPrefix(j.Dest, "pin:"))
	if err != nil {
		return &locations.Error{Code: "NOT_FOUND", Message: "the pin was removed"}
	}
	pin.State = pinStateRunning
	if err := st.SavePin(pin); err != nil {
		return err
	}
	err = fillPin(ctx, st, pin)
	if err != nil {
		if ctx.Err() == nil {
			pin.State = pinStateFailed
		} else {
			pin.State = pinStatePending
		}
		_ = st.SavePin(pin)
		return err
	}
	pin.State = pinStatePinned
	pin.PinnedAt = nowText()
	return st.SavePin(pin)
}

// fillPin copies the pinned item into the pin's cache folder: a folder through
// its sync pair, a file with one copy.
func fillPin(ctx context.Context, st *store.Store, pin store.Pin) error {
	if err := os.MkdirAll(pin.CachePath, 0o700); err != nil {
		return &locations.Error{Code: "IO_ERROR", Message: "the cache folder could not be made"}
	}
	if pin.Kind == pinKindFolder {
		run, err := runFolderSync(ctx, st, pin.PairID, false)
		if err != nil {
			return err
		}
		if run.ErrorMessage != "" {
			return &locations.Error{Code: "IO_ERROR", Message: "the pin did not finish"}
		}
		return nil
	}
	r, err := resolveLocation(pin.Location)
	if err != nil {
		return err
	}
	name := path.Base(r.ID.Rel)
	src, err := rclone.NewRcloneFS(ctx, r.Remote, path.Dir(r.Path()))
	if err != nil {
		return &locations.Error{Code: "IO_ERROR", Message: "the pin did not finish"}
	}
	dst, err := fs.NewFs(ctx, pin.CachePath)
	if err != nil {
		return &locations.Error{Code: "IO_ERROR", Message: "the pin did not finish"}
	}
	if err := operations.CopyFile(src.OpContext(ctx), dst, src.Fs, name, name); err != nil {
		return &locations.Error{Code: "IO_ERROR", Message: "the pin did not finish"}
	}
	return nil
}

// nowText is the time stored with pins and jobs.
func nowText() string {
	return time.Now().UTC().Format(time.RFC3339Nano)
}
