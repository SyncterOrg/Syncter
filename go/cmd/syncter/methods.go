package main

import (
	"encoding/json"
	"fmt"
	"strings"

	"github.com/SyncterOrg/Syncter/go/internal/engine"
)

type methodKind int

const (
	// methodNone takes no parameters.
	methodNone methodKind = iota
	// methodStrings takes a JSON array of exactly arity strings.
	methodStrings
	// methodJSON takes a JSON object.
	methodJSON
)

// method is one callable engine entry. fn holds the engine function with the
// signature its kind implies: func() string, func(string, ...) string.
type method struct {
	kind  methodKind
	arity int
	fn    any
}

func mNone(fn func() string) method       { return method{kind: methodNone, fn: fn} }
func mStrings(arity int, fn any) method   { return method{kind: methodStrings, arity: arity, fn: fn} }
func mJSON(fn func(string) string) method { return method{kind: methodJSON, fn: fn} }

// methods is the dispatch table for `syncter call`. Its keys must equal the
// engine functions exported by cmd/ffi (see methods_test.go).
var methods = map[string]method{
	// Zero-argument methods.
	"ResticRepositoryLayout":                mNone(engine.ResticRepositoryLayout),
	"ResticUpgradeRepositoryLayoutProgress": mNone(engine.ResticUpgradeRepositoryLayoutProgress),
	"RcloneGetExtractProgress":              mNone(engine.RcloneGetExtractProgress),
	"RcloneGetBackupProgress":               mNone(engine.RcloneGetBackupProgress),
	"RcloneCancelBackup":                    mNone(engine.RcloneCancelBackup),
	"RcloneDisconnect":                      mNone(engine.RcloneDisconnect),
	"RcloneGetSyncProgress":                 mNone(engine.RcloneGetSyncProgress),
	"RcloneListSnapshots":                   mNone(engine.RcloneListSnapshots),
	"ResticCopyCancel":                      mNone(engine.ResticCopyCancel),
	"SyncterCancelOperation":                mStrings(1, engine.CancelOperation),
	"ResticCopyProgress":                    mNone(engine.ResticCopyProgress),
	"WebDAVStop":                            mNone(engine.WebDAVStop),

	// One-string-argument methods.
	"ResticCheck":             mStrings(1, engine.ResticCheck),
	"RclonePrepareRepository": mStrings(1, engine.RclonePrepareRepository),
	"SyncPoll":                mStrings(1, engine.SyncPoll),
	"SyncCancel":              mStrings(1, engine.SyncCancel),

	// Two-string-argument methods.
	"RcloneBackup":      mStrings(2, engine.RcloneBackup),
	"RcloneConnect":     mStrings(2, engine.RcloneConnect),
	"RcloneGetSnapshot": mStrings(2, engine.RcloneGetSnapshot),
	"ResticPrune":       mStrings(2, engine.ResticPrune),

	// Three-string-argument methods.
	"RcloneListDir":     mStrings(3, engine.RcloneListDir),
	"RcloneExtractFile": mStrings(3, engine.RcloneExtractFile),
	"RcloneRestore":     mStrings(3, engine.RcloneRestore),
	"RcloneInit":        mStrings(3, engine.RcloneInit),

	// JSON-object methods.
	"RcloneExportSnapshotArchive":      mJSON(engine.RcloneExportSnapshotArchive),
	"SyncterConfigure":                 mJSON(engine.SyncterConfigure),
	"ResticUpgradeRepositoryLayout":    mJSON(engine.ResticUpgradeRepositoryLayout),
	"ResticCheckAdvanced":              mJSON(engine.ResticCheckAdvanced),
	"RcloneDiffSnapshots":              mJSON(engine.RcloneDiffSnapshots),
	"RcloneExtractFileWithProgress":    mJSON(engine.RcloneExtractFileWithProgress),
	"RcloneExtractSelection":           mJSON(engine.RcloneExtractSelection),
	"RcloneRestoreAdvanced":            mJSON(engine.RcloneRestoreAdvanced),
	"RcloneBackupAdvanced":             mJSON(engine.RcloneBackupAdvanced),
	"RcloneGetRepoStats":               mJSON(engine.RcloneGetRepoStats),
	"RcloneUpdateOptimizationSettings": mJSON(engine.RcloneUpdateOptimizationSettings),
	"RcloneForgetSnapshots":            mJSON(engine.RcloneForgetSnapshots),
	"RcloneForgetByPolicy":             mJSON(engine.RcloneForgetByPolicy),
	"RcloneSync":                       mJSON(engine.RcloneSync),
	"RcloneCopy":                       mJSON(engine.RcloneCopy),
	"RcloneBisync":                     mJSON(engine.RcloneBisync),
	"RcloneCheckRemote":                mJSON(engine.RcloneCheckRemote),
	"RcloneBisyncResync":               mJSON(engine.RcloneBisyncResync),
	"RclonePublicShareLink":            mJSON(engine.RclonePublicShareLink),
	"RcloneGetSnapshotSummariesBatch":  mJSON(engine.RcloneGetSnapshotSummariesBatch),
	"ResticRepairIndex":                mJSON(engine.ResticRepairIndex),
	"ResticPruneAdvanced":              mJSON(engine.ResticPruneAdvanced),
	"ResticListKeys":                   mJSON(engine.ResticListKeys),
	"ResticAddKey":                     mJSON(engine.ResticAddKey),
	"ResticRemoveKey":                  mJSON(engine.ResticRemoveKey),
	"ResticRepairSnapshots":            mJSON(engine.ResticRepairSnapshots),
	"RcloneRegisterRemote":             mJSON(engine.RcloneRegisterRemote),
	"ResticCopy":                       mJSON(engine.ResticCopy),
	"SyncStart":                        mJSON(engine.SyncStart),
	"RcloneRewriteSnapshot":            mJSON(engine.RcloneRewriteSnapshot),
	"SyncResolveConflict":              mJSON(engine.SyncResolveConflict),
	"WebDAVStart":                      mJSON(engine.WebDAVStart),
	"ResticUnlock":                     mJSON(engine.ResticUnlock),
}

// dispatchMethod validates params against the method's kind and calls the
// engine function. It never prints; the caller owns output.
func dispatchMethod(name, params string) (string, error) {
	m, ok := methods[name]
	if !ok {
		return "", fmt.Errorf("unknown method %q (see: syncter call --list)", name)
	}
	switch m.kind {
	case methodNone:
		switch strings.TrimSpace(params) {
		case "", "null", "[]":
		default:
			return "", fmt.Errorf("%s takes no parameters", name)
		}
		return m.fn.(func() string)(), nil
	case methodStrings:
		var args []string
		if strings.TrimSpace(params) != "" {
			if err := json.Unmarshal([]byte(params), &args); err != nil {
				return "", fmt.Errorf("%s expects a JSON array of %d strings", name, m.arity)
			}
		}
		if len(args) != m.arity {
			return "", fmt.Errorf("%s expects %d string parameter(s), got %d",
				name, m.arity, len(args))
		}
		switch m.arity {
		case 1:
			return m.fn.(func(string) string)(args[0]), nil
		case 2:
			return m.fn.(func(string, string) string)(args[0], args[1]), nil
		case 3:
			return m.fn.(func(string, string, string) string)(args[0], args[1], args[2]), nil
		}
		return "", fmt.Errorf("%s: unsupported arity %d", name, m.arity)
	case methodJSON:
		p := strings.TrimSpace(params)
		if p == "" {
			p = "{}"
		}
		var obj map[string]any
		if err := json.Unmarshal([]byte(p), &obj); err != nil || obj == nil {
			return "", fmt.Errorf("%s expects a JSON object parameter", name)
		}
		return m.fn.(func(string) string)(p), nil
	}
	return "", fmt.Errorf("method %q cannot be called", name)
}

// mergeRepoTarget fills remote/path/password into a JSON-object method's
// parameters when -r selected a repository. Keys the caller already set win.
func mergeRepoTarget(name, params string, s *repoSession) (string, error) {
	if s == nil {
		return params, nil
	}
	m, ok := methods[name]
	if !ok || m.kind != methodJSON {
		return params, nil
	}
	p := strings.TrimSpace(params)
	if p == "" {
		p = "{}"
	}
	var obj map[string]any
	if err := json.Unmarshal([]byte(p), &obj); err != nil || obj == nil {
		return "", fmt.Errorf("%s expects a JSON object parameter", name)
	}
	target := s.target()
	for _, key := range []string{"remote", "path", "password"} {
		if _, present := obj[key]; !present {
			obj[key] = target[key]
		}
	}
	encoded, err := json.Marshal(obj)
	if err != nil {
		return "", fmt.Errorf("encode parameters: %w", err)
	}
	return string(encoded), nil
}
