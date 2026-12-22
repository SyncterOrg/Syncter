//go:build !js

package engine

import (
	"context"
	"crypto/rand"
	"encoding/hex"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"runtime"
	"sort"
	"strings"
	"syscall"
	"time"

	"github.com/SyncterOrg/Syncter/go/internal/appdirs"
	"github.com/SyncterOrg/Syncter/go/internal/debuglog"
	"github.com/SyncterOrg/Syncter/go/internal/devicekey"
	"github.com/SyncterOrg/Syncter/go/internal/keystore"
	"github.com/SyncterOrg/Syncter/go/internal/locations"
	"github.com/SyncterOrg/Syncter/go/internal/opcancel"
	"github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/SyncterOrg/Syncter/go/internal/store"
	fsconfig "github.com/rclone/rclone/fs/config"
	"github.com/restic/restic/pkg/client_adapter"
)

// ============================================================================
// FILES LOCATIONS
// ============================================================================

// engineSources is the engine's view of places: local folders, rclone
// connections and the repositories connected now or parked.
type engineSources struct{}

func (engineSources) LocalPlaces() map[string]string { return localPlaces() }

func (engineSources) Remotes() []string {
	var out []string
	for _, name := range fsconfig.FileSections() {
		if name != "" && name != "local" {
			out = append(out, name)
		}
	}
	return out
}

func (engineSources) RemoteType(remote string) string { return rclone.RemoteType(remote) }

func (engineSources) Repositories() []locations.Repository {
	repoStateMu.RLock()
	defer repoStateMu.RUnlock()
	var out []locations.Repository
	if currentRcloneBackend != nil && currentBackendPath != "" {
		out = append(out, locations.Repository{Remote: currentBackendRemote, Path: currentBackendPath})
	}
	for key := range parkedRepos {
		remote, path, _ := strings.Cut(key, "\x00")
		out = append(out, locations.Repository{Remote: remote, Path: path})
	}
	return out
}

// Pair returns the Location IDs of a sync pair's two sides: its first source
// and its first destination. They say which connection a side uses. The side's
// folder comes from pairSideResolved, which knows about encryption.
func (engineSources) Pair(id string) (string, string, bool) { return pairSideIDs(id) }

// localPlaces returns every local Location: the default places, then the
// folders the person added on this device.
func localPlaces() map[string]string {
	out := defaultPlaces()
	for _, f := range addedLocalFolders() {
		out[f.ID] = f.Path
	}
	return out
}

// defaultPlaces returns the folders offered without the person adding them.
// Desktop: the home folder and the standard folders that exist. Phones offer
// none until the person adds a folder. The app data folder is never offered:
// it holds the database and vault. A place can be here that a sandboxed app may
// not read yet; LocationsList keeps those apart.
func defaultPlaces() map[string]string {
	out := map[string]string{}
	if runtime.GOOS == "android" || runtime.GOOS == "ios" {
		return out
	}
	home, err := os.UserHomeDir()
	if err != nil {
		return out
	}
	// The home folder of a sandboxed Mac app is ~/Library/Containers/<app>/Data.
	// The person means the one above it.
	if i := strings.Index(home, "/Library/Containers/"); i > 0 {
		home = home[:i]
	}
	out["home"] = home
	for key, name := range map[string]string{"desktop": "Desktop", "documents": "Documents", "downloads": "Downloads", "pictures": "Pictures"} {
		dir := filepath.Join(home, name)
		if fi, err := os.Stat(dir); err == nil && fi.IsDir() || errors.Is(err, syscall.EPERM) {
			out[key] = dir
		}
	}
	return out
}

// addedLocalFolders lists the folders the person added on this device, in the
// order added. A database that cannot be read gives none.
func addedLocalFolders() []store.LocalFolder {
	st, err := openDriveStore()
	if err != nil {
		return nil
	}
	defer st.Close()
	folders, err := st.LocalFolders()
	if err != nil {
		return nil
	}
	return folders
}

// knownRepoPassword returns the repository password the engine holds for a
// connected or parked repository. Without it the snapshot cannot be read.
func knownRepoPassword(remote, path string) (string, bool) {
	repoStateMu.RLock()
	defer repoStateMu.RUnlock()
	if currentRcloneBackend != nil && currentBackendRemote == remote && currentBackendPath == path && cachedRepoPwd != "" {
		return cachedRepoPwd, true
	}
	if entry, ok := parkedRepos[repoKey(remote, path)]; ok && entry.pwd != "" {
		return entry.pwd, true
	}
	return "", false
}

func locationDescription(r locations.Resolved) map[string]any {
	out := map[string]any{
		"id":           r.ID.Format(),
		"kind":         string(r.ID.Kind),
		"backend":      r.Backend,
		"capabilities": locations.CapabilitiesOf(r),
	}
	// A local place's folder on this device lets the app open typed paths.
	if r.ID.Kind == locations.KindLocal && r.Root != "" {
		out["root"] = r.Root
	}
	return out
}

func locationsFailure(err error) string {
	le := locations.ReadError(err)
	return encodeResponse(false, nil, le.Message, le.Code)
}

// LocationsList returns the local places and connections, with their rows of
// capabilities. Connections are named by token only. needs_access names the
// standard folders that the sandbox keeps closed until the person picks them.
func LocationsList() string {
	src := engineSources{}
	places := defaultPlaces()
	keys := make([]string, 0, len(places))
	for key := range places {
		keys = append(keys, key)
	}
	sort.Strings(keys)

	out := []map[string]any{}
	closed := []map[string]any{}
	for _, key := range keys {
		if folderClosed(places[key]) {
			id := locations.ID{Kind: locations.KindLocal, Head: key}
			closed = append(closed, map[string]any{"id": id.Format(), "root": places[key]})
			continue
		}
		r := locations.Resolved{
			ID:      locations.ID{Kind: locations.KindLocal, Head: key},
			Backend: "local",
			Remote:  "local",
			Root:    places[key],
		}
		out = append(out, locationDescription(r))
	}
	// Folders the person added come after the defaults, in the order added.
	for _, f := range addedLocalFolders() {
		r := locations.Resolved{
			ID:      locations.ID{Kind: locations.KindLocal, Head: f.ID},
			Backend: "local",
			Remote:  "local",
			Root:    f.Path,
		}
		out = append(out, locationDescription(r))
	}
	remotes := src.Remotes()
	sort.Strings(remotes)
	for _, remote := range remotes {
		if strings.HasPrefix(remote, "syncter_") && src.RemoteType(remote) == "crypt" {
			continue // the encryption around a sync pair's destination, not a connection
		}
		r := locations.Resolved{
			ID:      locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(remote)},
			Backend: src.RemoteType(remote),
			Remote:  remote,
		}
		out = append(out, locationDescription(r))
	}
	return encodeResponse(true, map[string]any{"locations": out, "needs_access": closed}, "", "")
}

// LocationsAddLocal adds a folder the person picked on this device. The folder
// itself is not changed. A folder already added is returned as it is.
func LocationsAddLocal(inputJSON string) string {
	var req struct {
		Path string `json:"path"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	key, abs, err := addLocalFolder(req.Path)
	if err != nil {
		return locationsFailure(err)
	}
	r := locations.Resolved{
		ID:      locations.ID{Kind: locations.KindLocal, Head: key},
		Backend: "local",
		Remote:  "local",
		Root:    abs,
	}
	return encodeResponse(true, locationDescription(r), "", "")
}

// LocationsRemoveLocal forgets a folder the person added. The folder and its
// contents stay where they are.
func LocationsRemoveLocal(inputJSON string) string {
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
	if id.Kind != locations.KindLocal || id.Rel != "" {
		return encodeResponse(false, nil, "only a folder you added can be removed", "INVALID_INPUT")
	}
	st, err := openDriveStore()
	if err != nil {
		return encodeResponse(false, nil, "the database could not be opened", "STORE_ERROR")
	}
	defer st.Close()
	removed, err := st.RemoveLocalFolder(id.Head)
	if err != nil {
		return encodeResponse(false, nil, "the folder could not be removed", "STORE_ERROR")
	}
	if !removed {
		if _, ok := defaultPlaces()[id.Head]; ok {
			return encodeResponse(false, nil, "only a folder you added can be removed", "INVALID_INPUT")
		}
		return encodeResponse(false, nil, "no local folder with that ID", "UNKNOWN_LOCATION")
	}
	return encodeResponse(true, nil, "", "")
}

// addLocalFolder checks a folder and records it. It refuses the app's own data
// and any folder inside a backup repository on this device.
func addLocalFolder(raw string) (key, abs string, err error) {
	if raw == "" {
		return "", "", &locations.Error{Code: "INVALID_INPUT", Message: "a folder path is needed"}
	}
	abs, err = filepath.Abs(filepath.Clean(raw))
	if err != nil {
		return "", "", &locations.Error{Code: "INVALID_INPUT", Message: "the folder path is not valid"}
	}
	fi, err := os.Stat(abs)
	if err != nil {
		return "", "", &locations.Error{Code: "NOT_FOUND", Message: "the folder is not there"}
	}
	if !fi.IsDir() {
		return "", "", &locations.Error{Code: "INVALID_INPUT", Message: "that is not a folder"}
	}
	for _, p := range protectedFolders() {
		if locations.WithinLocal(abs, p) {
			return "", "", &locations.Error{Code: "PLACE_REFUSED", Message: "Syncter's own data folder cannot be added"}
		}
	}
	st, err := openDriveStore()
	if err != nil {
		return "", "", &locations.Error{Code: "STORE_ERROR", Message: "the database could not be opened"}
	}
	defer st.Close()
	repos, err := st.Repositories()
	if err != nil {
		return "", "", &locations.Error{Code: "STORE_ERROR", Message: "the database could not be read"}
	}
	for _, repo := range repos {
		if (repo.RemoteName == "" || repo.RemoteName == "local") && locations.WithinLocal(abs, repo.Path) {
			return "", "", &locations.Error{Code: "PLACE_REFUSED", Message: "a folder inside a backup repository cannot be added"}
		}
	}
	for _, repo := range (engineSources{}).Repositories() {
		if repo.Remote == "local" && locations.WithinLocal(abs, repo.Path) {
			return "", "", &locations.Error{Code: "PLACE_REFUSED", Message: "a folder inside a backup repository cannot be added"}
		}
	}
	folders, err := st.LocalFolders()
	if err != nil {
		return "", "", &locations.Error{Code: "STORE_ERROR", Message: "the database could not be read"}
	}
	for _, f := range folders {
		if f.Path == abs {
			return f.ID, abs, nil
		}
	}
	// Picking a standard folder opens it to a sandboxed app; it is no new place.
	for key, dir := range defaultPlaces() {
		if dir == abs {
			return key, abs, nil
		}
	}
	key, err = newPlaceKey()
	if err != nil {
		return "", "", &locations.Error{Code: "STORE_ERROR", Message: "the folder could not be recorded"}
	}
	if err := st.AddLocalFolder(store.LocalFolder{ID: key, Path: abs, AddedAt: time.Now().UTC().Format(time.RFC3339Nano)}); err != nil {
		return "", "", &locations.Error{Code: "STORE_ERROR", Message: "the folder could not be recorded"}
	}
	return key, abs, nil
}

func init() {
	locations.ProtectedFolders = protectedFolders
}

// protectedFolders is the app's own data on this device: its data folder and
// the folder that holds its database. Files never changes them.
func protectedFolders() []string {
	driveMu.Lock()
	dir := driveFolderLocked()
	dbPath := driveDBPath
	driveMu.Unlock()
	if dbPath == "" {
		dbPath = appdirs.DatabasePath()
	}
	return []string{dir, filepath.Dir(dbPath)}
}

// newPlaceKey returns a random key for an added folder.
func newPlaceKey() (string, error) {
	b := make([]byte, 6)
	if _, err := rand.Read(b); err != nil {
		return "", err
	}
	return "f" + hex.EncodeToString(b), nil
}

// resolveLocation is locations.Resolve for a request. A connection this process
// has not registered is registered from its login first, so a device that holds
// only the login token can list, change and transfer on it. A login saved without
// a remote name is registered under a derived name; its ID keeps the token.
func resolveLocation(raw string) (locations.Resolved, error) {
	r, _, err := resolveOrWait(raw)
	return r, err
}

// resolveOrWait is resolveLocation that also reports whether an error can pass
// when the vault opens or the account server answers again. A backup that is
// not connected resolves from the database when the vault holds its password.
func resolveOrWait(raw string) (r locations.Resolved, wait bool, err error) {
	id, err := locations.Parse(raw)
	if err == nil && id.Kind == locations.KindPair {
		r, err = pairSideResolved(raw)
		return r, false, err
	}
	if err != nil || (id.Kind != locations.KindConn && id.Kind != locations.KindSnap) {
		r, err = locations.Resolve(raw, engineSources{})
		return r, false, err
	}
	if id.Kind == locations.KindSnap {
		if r, err = locations.Resolve(raw, engineSources{}); err == nil {
			return r, false, nil
		}
		row, ok, dbErr := driveRepository(id.Head)
		if dbErr != nil || !ok {
			return r, false, err
		}
		if _, ok := driveVaultPassword(row.ID); !ok {
			v := currentDriveVault()
			return r, v == nil || !v.Unlocked(), err
		}
		saved, connErr := savedBackup(id, row)
		return saved, mayPass(connErr), connErr
	}
	remote, loginErr := connectionRemote(id.Head)
	r, err = resolveConnection(raw, id, remote)
	return r, err != nil && mayPass(loginErr), err
}

// mayPass reports whether a login could not be read for now only: the vault is
// locked, the person is not signed in yet, or the account server is not reachable.
func mayPass(err error) bool {
	return errors.Is(err, keystore.ErrNoVault) || errors.Is(err, keystore.ErrNeedsAccount) ||
		errors.Is(err, keystore.ErrOffline) || errors.Is(err, devicekey.ErrUnavailable)
}

// savedBackup is the address of a backup in the database. Its storage is
// registered from its login when rclone does not hold it yet.
func savedBackup(id locations.ID, row store.Repository) (locations.Resolved, error) {
	remote, backend := row.RemoteName, "local"
	if remote == "" {
		remote = "local"
	}
	if remote != "local" {
		if _, err := connectionRemote(locations.ConnectionToken(remote)); err != nil {
			return locations.Resolved{}, err
		}
		backend = rclone.RemoteType(remote)
	}
	return locations.Resolved{ID: id, Backend: backend, Remote: remote,
		Repo: &locations.Repository{Remote: remote, Path: row.Path}}, nil
}

// backupPassword returns the password of the backup r belongs to: the one it
// is connected with, else the one in the open vault.
func backupPassword(r locations.Resolved) (string, bool) {
	if pwd, ok := knownRepoPassword(r.Repo.Remote, r.Repo.Path); ok {
		return pwd, true
	}
	row, ok, err := driveRepository(r.ID.Head)
	if err != nil || !ok {
		return "", false
	}
	return driveVaultPassword(row.ID)
}

// resolveConnection resolves a connection's Location, which rclone holds as remote.
func resolveConnection(raw string, id locations.ID, remote string) (locations.Resolved, error) {
	if remote == "" || locations.ConnectionToken(remote) == id.Head {
		return locations.Resolve(raw, engineSources{})
	}
	alias := locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(remote), Rel: id.Rel}
	r, err := locations.Resolve(alias.Format(), engineSources{})
	if err != nil {
		return r, err
	}
	r.ID.Head = id.Head
	return r, nil
}

// connectionRemote returns the rclone remote of the connection with token,
// registering it from its login when rclone does not hold it yet.
func connectionRemote(token string) (string, error) {
	remote, err := connectLoginRemote(token)
	if err == nil {
		return remote, nil
	}
	// A login that cannot be read now may still be registered in this process.
	// One that was read and refused is not used.
	var refused *AccessError
	if errors.As(err, &refused) {
		return "", err
	}
	for _, remote := range (engineSources{}).Remotes() {
		if locations.ConnectionToken(remote) == token {
			return remote, nil
		}
	}
	debuglog.Printf("[Locations] connection not registered from its login: %v", err)
	return "", err
}

// LocationsConnectionID returns the Location ID of a registered connection.
func LocationsConnectionID(inputJSON string) string {
	var req struct {
		RemoteName string `json:"remoteName"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	for _, remote := range (engineSources{}).Remotes() {
		if remote == req.RemoteName {
			id := locations.ID{Kind: locations.KindConn, Head: locations.ConnectionToken(remote)}
			return encodeResponse(true, map[string]string{"id": id.Format()}, "", "")
		}
	}
	return encodeResponse(false, nil, "connection is not registered", "UNKNOWN_LOCATION")
}

// LocationsResolve checks an ID and returns what it names.
func LocationsResolve(inputJSON string) string {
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
	data := locationDescription(r)
	data["rel"] = r.ID.Rel
	return encodeResponse(true, data, "", "")
}

// LocationsListStart begins a streamed listing of a folder Location.
func LocationsListStart(inputJSON string) string {
	var req struct {
		ID        string `json:"id"`
		Recursive bool   `json:"recursive"`
		Refresh   bool   `json:"refresh"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	if id, err := locations.Parse(req.ID); err == nil && id.Kind == locations.KindPair {
		return listStartPair(id, req.Recursive, req.Refresh)
	}
	r, err := resolveLocation(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	if err := locations.Check(locations.ActionRead, r); err != nil {
		return locationsFailure(err)
	}

	var produce locations.Producer
	if r.ID.Kind == locations.KindSnap {
		if req.Recursive {
			return encodeResponse(false, nil, "recursive listing is not offered for backups", "INVALID_INPUT")
		}
		pwd, ok := backupPassword(r)
		if !ok {
			return encodeResponse(false, nil, "connect the repository first", "REPOSITORY_NOT_CONNECTED")
		}
		produce = snapshotListing(r, pwd)
	} else {
		produce = locations.ListFolder(r, req.Recursive)
	}
	if r.ID.Kind == locations.KindConn {
		produce = withPinState(r, orKeptItems(r, produce))
	}
	produce = withNameIndex(r, req.Recursive, produce)

	res, err := locations.Default.Start(locations.StartOptions{
		Key:     r.ID.Format(),
		Cache:   !req.Recursive,
		Refresh: req.Refresh,
	}, produce)
	if err != nil {
		return locationsFailure(err)
	}
	return encodeResponse(true, map[string]any{
		"listing_id": res.ListingID,
		"listed_at":  res.ListedAt.UTC().Format(time.RFC3339),
		"cached":     res.Cached,
	}, "", "")
}

// LocationsListNext returns the next batch of a listing. The last batch has
// offline set when the storage could not be reached and the listing holds only
// the items this device keeps.
func LocationsListNext(listingID string) string {
	items, done, err := locations.Default.Next(listingID)
	offline := errors.Is(err, locations.ErrKeptOnly)
	if err != nil && !offline {
		return locationsFailure(err)
	}
	if items == nil {
		items = []locations.Item{}
	}
	data := map[string]any{"items": items, "done": done}
	if offline {
		data["offline"] = true
	}
	return encodeResponse(true, data, "", "")
}

// LocationsListCancel stops a listing. An unknown ID is not an error.
func LocationsListCancel(listingID string) string {
	locations.Default.Cancel(listingID)
	return encodeResponse(true, nil, "", "")
}

// snapshotListing lists one folder of a snapshot from its tree. The
// repository password stays in the closure; nothing returns it.
func snapshotListing(r locations.Resolved, pwd string) locations.Producer {
	return func(ctx context.Context, emit func(locations.Item)) error {
		ctx = repoTarget{Remote: r.Repo.Remote, Path: r.Repo.Path}.context(ctx)
		repo, err := initRepo(ctx, pwd)
		if err != nil {
			return repoError("open", err)
		}
		parsedID, err := client_adapter.ParseID(r.ID.Snapshot)
		if err != nil {
			return &locations.Error{Code: "INVALID_LOCATION", Message: "invalid snapshot ID"}
		}
		sn, err := getOrLoadSnapshot(ctx, repo, r.ID.Snapshot, parsedID)
		if err != nil {
			debuglog.Printf("[Locations] load snapshot: %v", err)
			return &locations.Error{Code: "NOT_FOUND", Message: "this backup version could not be opened"}
		}
		absDir := "/" + r.ID.Rel
		tree, err := loadTreeAtPath(ctx, repo, r.ID.Snapshot, sn.Tree, absDir)
		if err != nil {
			debuglog.Printf("[Locations] list a backup folder: %v", err)
			return &locations.Error{Code: "NOT_FOUND", Message: "the folder is not in this backup version"}
		}
		// A failed check of the newest snapshot leaves the marks off; the list
		// still shows.
		gone, _ := snapshotGone(ctx, repo, r.ID.Snapshot, absDir)
		for _, node := range tree.Nodes {
			it := locations.NewItem(r, r.ID.Rel, node.Name, node.Type == "dir", int64(node.Size), node.ModTime, "")
			it.DeletedSince = gone != nil && gone(node.Name)
			emit(it)
		}
		return nil
	}
}

// LocationsLocalCopy gives a path on this device for a file the app opens or
// previews: the file itself when it is on this device, its cached copy when it
// is on a connection. A file that is kept on this device needs no storage and no
// download. Another file above max_bytes (when set) is refused with
// TOO_LARGE, so the app can download it instead. request_id names the call for
// LocationsLocalCopyCancel.
func LocationsLocalCopy(inputJSON string) string {
	var req struct {
		ID        string `json:"id"`
		MaxBytes  int64  `json:"max_bytes"`
		RequestID string `json:"request_id"`
	}
	if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
		return encodeResponse(false, nil, "invalid JSON: "+err.Error(), "INVALID_INPUT")
	}
	r, err := resolveLocation(req.ID)
	if err != nil {
		return locationsFailure(err)
	}
	ctx, done := opcancel.StartOwned(context.Background(), locations.LocalCopyKind, req.RequestID)
	defer done()
	cache := locations.Cache{Dir: filepath.Join(appdirs.CacheDir(), "files"), Limit: locations.CacheLimit}
	var got locations.LocalCopy
	if kept, ok := freshKeptFile(ctx, r); ok {
		got, err = locations.KeptFile(ctx, cache, r, kept) // no download, so no size is too large
	} else {
		got, err = locations.LocalFile(ctx, cache, r, req.MaxBytes)
	}
	if err != nil {
		return locationsFailure(err)
	}
	return encodeResponse(true, got, "", "")
}

// LocationsLocalCopyCancel stops the local copy started with that request_id.
// Nothing is stopped for an empty ID.
func LocationsLocalCopyCancel(requestID string) string {
	n := 0
	if requestID != "" {
		n = opcancel.CancelOwner(locations.LocalCopyKind, requestID)
	}
	return encodeResponse(true, map[string]any{"cancelled": n}, "", "")
}
