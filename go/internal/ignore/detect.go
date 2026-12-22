package ignore

import (
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
)

// FolderDetection is the presence result for one chosen folder.
type FolderDetection struct {
	Path             string `json:"path"`
	HasGitignore     bool   `json:"has_gitignore"`
	HasStignore      bool   `json:"has_stignore"`
	HasSyncterignore bool   `json:"has_syncterignore"`
}

// DetectionResult is the detectIgnoreFiles response data.
type DetectionResult struct {
	Folders          []FolderDetection `json:"folders"`
	HasGitignore     bool              `json:"has_gitignore"`
	HasStignore      bool              `json:"has_stignore"`
	HasSyncterignore bool              `json:"has_syncterignore"`
	// InvalidPatterns are the request's exclude patterns that cannot be read.
	InvalidPatterns []PatternProblem `json:"invalid_patterns,omitempty"`
}

// PatternProblem is an exclude pattern that cannot be read, and why.
type PatternProblem struct {
	Pattern string `json:"pattern"`
	Reason  string `json:"reason"`
}

// CheckPattern refuses an exclude pattern that a backup could not read. Check
// a pattern before it is saved: a backup skips it and warns every time.
func CheckPattern(pattern string) error {
	_, _, err := parseGitPatternLine(pattern, nil)
	return err
}

// CheckPatternsRequest checks the "patterns" of a detectIgnoreFiles request,
// so that an editor can refuse them before saving. Without the field there is
// nothing to check.
func CheckPatternsRequest(raw []byte) ([]PatternProblem, error) {
	var req struct {
		Patterns []string `json:"patterns"`
	}
	if len(strings.TrimSpace(string(raw))) == 0 {
		return nil, nil
	}
	if err := json.Unmarshal(raw, &req); err != nil {
		return nil, errors.New("patterns must be an array of strings")
	}
	var problems []PatternProblem
	for _, pattern := range req.Patterns {
		if err := CheckPattern(pattern); err != nil {
			problems = append(problems, PatternProblem{Pattern: pattern, Reason: err.Error()})
		}
	}
	return problems, nil
}

// ParseDetectLocalRequest decodes the native/embedded detectIgnoreFiles
// request. Unknown fields are ignored; wrong types are INVALID_INPUT.
func ParseDetectLocalRequest(raw []byte) ([]string, bool, error) {
	trimmed := strings.TrimSpace(string(raw))
	if trimmed == "" {
		return nil, false, errors.New("request JSON is required")
	}
	var obj map[string]json.RawMessage
	if err := json.Unmarshal([]byte(trimmed), &obj); err != nil || obj == nil {
		return nil, false, errors.New("invalid detectIgnoreFiles request JSON")
	}
	var paths []string
	if value, ok := obj["paths"]; ok && string(value) != "null" {
		if err := json.Unmarshal(value, &paths); err != nil {
			return nil, false, errors.New("paths must be an array of strings")
		}
	}
	recursive := false
	if value, ok := obj["recursive"]; ok && string(value) != "null" {
		if err := json.Unmarshal(value, &recursive); err != nil {
			return nil, false, errors.New("recursive must be a boolean")
		}
	}
	return paths, recursive, nil
}

// ParseDetectFilesRequest decodes the wasm detectIgnoreFiles request from the
// uploaded relative file list.
func ParseDetectFilesRequest(raw []byte) ([]string, error) {
	trimmed := strings.TrimSpace(string(raw))
	if trimmed == "" {
		return nil, nil
	}
	var obj map[string]json.RawMessage
	if err := json.Unmarshal([]byte(trimmed), &obj); err != nil || obj == nil {
		return nil, errors.New("invalid detectIgnoreFiles request JSON")
	}
	var files []string
	if value, ok := obj["files"]; ok && string(value) != "null" {
		if err := json.Unmarshal(value, &files); err != nil {
			return nil, errors.New("files must be an array of strings")
		}
	}
	return files, nil
}

type presence struct {
	gitignore bool
	stignore  bool
	syncter   bool
}

func (p *presence) addName(name string) {
	switch name {
	case ignoreFileGitignore:
		p.gitignore = true
	case ignoreFileStignore:
		p.stignore = true
	case ignoreFileSyncter:
		p.syncter = true
	}
}

// addNestedName records a name found below a chosen root. A .stignore only
// applies at the root of a chosen folder (contract section 1, as Syncthing),
// so a nested one is never followed and must not be reported.
func (p *presence) addNestedName(name string) {
	if name == ignoreFileStignore {
		return
	}
	p.addName(name)
}

// completeRecursive reports whether the recursive scan has nothing left to
// add: a nested scan can only find .gitignore and .syncterignore.
func (p *presence) completeRecursive() bool { return p.gitignore && p.syncter }

// DetectLocal checks chosen local folders for ignore-file names only. It never
// reads file contents and never fails on unreadable/missing folders.
func DetectLocal(paths []string, recursive bool) DetectionResult {
	result := DetectionResult{Folders: make([]FolderDetection, 0, len(paths))}
	for _, path := range paths {
		found := presence{}
		entries, err := os.ReadDir(path)
		if err == nil {
			for _, entry := range entries {
				if !entry.IsDir() {
					found.addName(entry.Name())
				}
			}
			if recursive && !found.completeRecursive() {
				for _, entry := range entries {
					if entry.IsDir() && entry.Type()&os.ModeSymlink == 0 {
						scanIgnoreNamesRecursive(filepath.Join(path, entry.Name()), &found)
						if found.completeRecursive() {
							break
						}
					}
				}
			}
		}
		result.Folders = append(result.Folders, FolderDetection{
			Path:             path,
			HasGitignore:     found.gitignore,
			HasStignore:      found.stignore,
			HasSyncterignore: found.syncter,
		})
		if found.gitignore {
			result.HasGitignore = true
		}
		if found.stignore {
			result.HasStignore = true
		}
		if found.syncter {
			result.HasSyncterignore = true
		}
	}
	return result
}

func scanIgnoreNamesRecursive(dir string, found *presence) {
	entries, err := os.ReadDir(dir)
	if err != nil {
		return
	}
	for _, entry := range entries {
		if entry.IsDir() {
			continue
		}
		found.addNestedName(entry.Name())
	}
	if found.completeRecursive() {
		return
	}
	for _, entry := range entries {
		if entry.IsDir() && entry.Type()&os.ModeSymlink == 0 {
			scanIgnoreNamesRecursive(filepath.Join(dir, entry.Name()), found)
			if found.completeRecursive() {
				return
			}
		}
	}
}

// DetectFiles computes detection from uploaded relative file paths (wasm).
func DetectFiles(files []string) DetectionResult {
	result := DetectionResult{Folders: []FolderDetection{}}
	index := map[string]int{}
	for _, raw := range files {
		normalized := strings.ReplaceAll(raw, "\\", "/")
		normalized = strings.TrimLeft(normalized, "/")
		for strings.HasPrefix(normalized, "./") {
			normalized = strings.TrimPrefix(normalized, "./")
		}
		if normalized == "" || normalized == "." {
			continue
		}
		parts := strings.Split(normalized, "/")
		prefix := ""
		if len(parts) > 1 {
			prefix = parts[0]
		}
		base := parts[len(parts)-1]
		if base == "" {
			continue
		}
		position, ok := index[prefix]
		if !ok {
			position = len(result.Folders)
			index[prefix] = position
			result.Folders = append(result.Folders, FolderDetection{Path: prefix})
		}
		found := presence{
			gitignore: result.Folders[position].HasGitignore,
			stignore:  result.Folders[position].HasStignore,
			syncter:   result.Folders[position].HasSyncterignore,
		}
		if len(parts) <= 2 {
			found.addName(base)
		} else {
			found.addNestedName(base)
		}
		result.Folders[position].HasGitignore = found.gitignore
		result.Folders[position].HasStignore = found.stignore
		result.Folders[position].HasSyncterignore = found.syncter
		if found.gitignore {
			result.HasGitignore = true
		}
		if found.stignore {
			result.HasStignore = true
		}
		if found.syncter {
			result.HasSyncterignore = true
		}
	}
	return result
}
