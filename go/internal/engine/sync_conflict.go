//go:build !js

package engine

// Resolve a two-way sync conflict: the chosen copy takes the file's own name on
// both sides, and everything it replaces goes to the pair's trash. This is
// intentionally a small, explicit file operation: it never touches the restic
// repository and never uses the Syncter cloud.

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"path"
	"slices"
	"strconv"
	"strings"
	"time"

	syncterrclone "github.com/SyncterOrg/Syncter/go/internal/rclone"
	"github.com/rclone/rclone/fs"
	"github.com/rclone/rclone/fs/operations"
)

const (
	defaultConflictSuffix = ".syncter-conflict"
	defaultSyncTrashPath  = "_syncter-trash"
)

type syncConflictResolveRequest struct {
	Source         syncEndpoint `json:"source"`
	Destination    syncEndpoint `json:"destination"`
	Path           string       `json:"path"`
	Choice         string       `json:"choice"` // local | remote | both
	ConflictSuffix string       `json:"conflictSuffix"`
	TrashPath      string       `json:"trashPath"` // "": the usual trash folder
}

type syncConflictResolveResponse struct {
	Original string   `json:"original"`
	Kept     string   `json:"kept"`
	Deleted  []string `json:"deleted"` // moved to the trash
	Renamed  []string `json:"renamed"`
}

// SplitConflictCopy takes the name of a conflict copy apart: the file it
// belongs to and its number. A name that is not a conflict copy is its own
// file, with number 0.
func SplitConflictCopy(name, suffix string) (original string, number int) {
	if strings.TrimSpace(suffix) == "" {
		suffix = defaultConflictSuffix
	}
	marker := "." + suffix
	index := strings.LastIndex(name, marker)
	if index <= 0 || strings.HasSuffix(name[:index], "/") {
		return name, 0
	}
	number, err := strconv.Atoi(name[index+len(marker):])
	if err != nil || number < 1 {
		return name, 0
	}
	return name[:index], number
}

// readSyncConflicts names the files that have conflict copies after a run, each
// once with its newest copy. The listings the run left hold every file of both
// sides, so nothing is listed again.
func readSyncConflicts(base, suffix string) ([]syncConflictInfo, error) {
	newest := map[string]syncConflictInfo{}
	for i, side := range []string{"path1", "path2"} {
		files, err := readBisyncListing(base + bisyncListingSuffixes[i])
		if err != nil {
			return nil, err
		}
		for name := range files {
			original, number := SplitConflictCopy(name, suffix)
			if number == 0 {
				continue
			}
			if _, known := SplitConflictCopy(newest[original].Path, suffix); number > known {
				newest[original] = syncConflictInfo{Path: name, Side: side, Original: original}
			}
		}
	}
	conflicts := make([]syncConflictInfo, 0, len(newest))
	for _, conflict := range newest {
		conflicts = append(conflicts, conflict)
	}
	slices.SortFunc(conflicts, func(a, b syncConflictInfo) int { return strings.Compare(a.Original, b.Original) })
	return conflicts, nil
}

func validateConflictRequest(req *syncConflictResolveRequest) error {
	rawPath := req.Path
	if strings.TrimSpace(rawPath) == "" {
		return fmt.Errorf("conflict path is required")
	}
	if strings.HasPrefix(rawPath, "/") || strings.Contains(rawPath, "\\") {
		return fmt.Errorf("conflict path must be relative and use forward slashes")
	}
	if path.Clean(rawPath) != rawPath {
		return fmt.Errorf("conflict path must be clean")
	}
	for _, segment := range strings.Split(rawPath, "/") {
		if segment == "" || segment == "." || segment == ".." {
			return fmt.Errorf("conflict path must not contain empty, '.' or '..' segments")
		}
	}
	for _, side := range []syncEndpoint{req.Source, req.Destination} {
		// An encrypted folder is a remote of its own, with nothing after it.
		if strings.TrimSpace(side.Path) == "" && strings.TrimSpace(side.Remote) == "" {
			return fmt.Errorf("source and destination are required")
		}
	}
	switch req.Choice = strings.ToLower(strings.TrimSpace(req.Choice)); req.Choice {
	case "local", "remote", "both":
	default:
		return fmt.Errorf("choice must be local, remote or both")
	}
	if strings.TrimSpace(req.ConflictSuffix) == "" {
		req.ConflictSuffix = defaultConflictSuffix
	}
	if strings.TrimSpace(req.TrashPath) == "" {
		req.TrashPath = defaultSyncTrashPath
	}
	return nil
}

// conflictSide is one side of a pair whose conflict is being resolved. Whatever
// ctx overwrites on it goes to its trash.
type conflictSide struct {
	ctx    context.Context
	f      fs.Fs
	trash  fs.Fs
	copies map[int]fs.Object
}

func openConflictSide(ctx context.Context, endpoint syncEndpoint, trashPath, original, suffix string) (*conflictSide, error) {
	f, err := syncterrclone.NewRcloneFS(ctx, endpoint.Remote, endpoint.Path)
	if err != nil {
		return nil, err
	}
	trashDir, err := syncTrashDir(endpoint.Path, trashPath, endpoint.Remote)
	if err != nil {
		return nil, err
	}
	trashRemote, trashFolder := splitRemotePath(trashDir)
	trash, err := syncterrclone.NewRcloneFS(ctx, trashRemote, trashFolder)
	if err != nil {
		return nil, fmt.Errorf("the trash folder: %w", err)
	}
	ctx, ci := fs.AddConfig(withTrashSuffix(ctx))
	ci.BackupDir = trashDir
	side := &conflictSide{ctx: ctx, f: f, trash: trash, copies: map[int]fs.Object{}}

	dir := path.Dir(original)
	if dir == "." {
		dir = ""
	}
	entries, err := f.List(ctx, dir)
	if err != nil && !errors.Is(err, fs.ErrorDirNotFound) {
		return nil, err
	}
	for _, entry := range entries {
		object, isFile := entry.(fs.Object)
		if !isFile {
			continue
		}
		if name, number := SplitConflictCopy(object.Remote(), suffix); number > 0 && name == original {
			side.copies[number] = object
		}
	}
	return side, nil
}

func resolveConflict(ctx context.Context, req *syncConflictResolveRequest) (*syncConflictResolveResponse, error) {
	if err := validateConflictRequest(req); err != nil {
		return nil, err
	}
	original, number := SplitConflictCopy(req.Path, req.ConflictSuffix)
	if number == 0 {
		return nil, fmt.Errorf("%q is not a conflict copy", req.Path)
	}

	// Both sides and both trash folders open before anything changes.
	local, err := openConflictSide(ctx, req.Source, req.TrashPath, original, req.ConflictSuffix)
	if err != nil {
		return nil, fmt.Errorf("open source: %w", err)
	}
	remote, err := openConflictSide(ctx, req.Destination, req.TrashPath, original, req.ConflictSuffix)
	if err != nil {
		return nil, fmt.Errorf("open destination: %w", err)
	}
	sides := []*conflictSide{local, remote}

	var numbers []int
	for _, side := range sides {
		for number := range side.copies {
			if !slices.Contains(numbers, number) {
				numbers = append(numbers, number)
			}
		}
	}
	slices.Sort(numbers)
	count := len(numbers)
	if count == 0 {
		return nil, fmt.Errorf("the conflict copies of %q are gone", original)
	}
	// Each conflict adds two copies, the local one first, and takes the lowest
	// free numbers. A copy that somebody removed breaks this order.
	paired := count%2 == 0 && numbers[count-1] == count

	response := &syncConflictResolveResponse{Original: original, Kept: "both"}
	kept := map[int]string{}
	if req.Choice == "both" {
		stamp := time.Now().Format("20060102-150405")
		name := func(kind string) string { return original + ".syncter-kept-" + kind + "-" + stamp }
		if paired {
			kept[count-1], kept[count] = name("local"), name("remote")
		} else {
			for _, number := range numbers {
				kept[number] = name(strconv.Itoa(number))
			}
		}
	} else {
		if !paired {
			return nil, fmt.Errorf(
				"some conflict copies of %q were removed, so it is not known which side the others came from; keep both instead", original)
		}
		chosen, from, other := count-1, local, remote
		if req.Choice == "remote" {
			chosen, from, other = count, remote, local
		}
		if from.copies[chosen] == nil {
			from = other
		}
		response.Kept = from.copies[chosen].Remote()
		for _, side := range sides {
			if err := operations.CopyFile(side.ctx, side.f, from.f, original, response.Kept); err != nil {
				return nil, fmt.Errorf("keep the %s version: %w", req.Choice, err)
			}
		}
	}

	for _, side := range sides {
		for number, object := range side.copies {
			name := object.Remote()
			if target := kept[number]; target != "" {
				if err := operations.MoveFile(side.ctx, side.f, side.f, target, name); err != nil {
					return nil, fmt.Errorf("keep %q: %w", name, err)
				}
				response.Renamed = append(response.Renamed, target)
				continue
			}
			if err := operations.DeleteFileWithBackupDir(side.ctx, object, side.trash); err != nil {
				return nil, fmt.Errorf("move %q to the trash: %w", name, err)
			}
			response.Deleted = append(response.Deleted, name)
		}
	}
	return response, nil
}

func SyncResolveConflict(inputJSON string) string {
	return syncFFIGuard(func() string {
		if inputJSON == "" {
			return encodeResponse(false, nil, "request JSON is required", syncCodeInvalidInput)
		}
		var req syncConflictResolveRequest
		if err := json.Unmarshal([]byte(inputJSON), &req); err != nil {
			return encodeResponse(false, nil, fmt.Sprintf("invalid conflict request: %v", err), syncCodeInvalidInput)
		}
		response, err := resolveConflict(context.Background(), &req)
		if err != nil {
			return encodeResponse(false, nil, err.Error(), "CONFLICT_RESOLVE_FAILED")
		}
		return encodeResponse(true, response, "", "")
	})
}
