//go:build !js

package main

import "C"

import "github.com/SyncterOrg/Syncter/go/internal/engine"

//export RcloneExportSnapshotArchive
func RcloneExportSnapshotArchive(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneExportSnapshotArchive(C.GoString(inputJSON)))
}

//export SyncterConfigure
func SyncterConfigure(inputJSON *C.char) *C.char {
	return C.CString(engine.SyncterConfigure(C.GoString(inputJSON)))
}

//export ResticRepositoryLayout
func ResticRepositoryLayout() *C.char {
	return C.CString(engine.ResticRepositoryLayout())
}

//export ResticUpgradeRepositoryLayout
func ResticUpgradeRepositoryLayout(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticUpgradeRepositoryLayout(C.GoString(inputJSON)))
}

//export ResticUpgradeRepositoryLayoutProgress
func ResticUpgradeRepositoryLayoutProgress() *C.char {
	return C.CString(engine.ResticUpgradeRepositoryLayoutProgress())
}

//export ResticCheck
func ResticCheck(password *C.char) *C.char {
	return C.CString(engine.ResticCheck(C.GoString(password)))
}

//export ResticCheckAdvanced
func ResticCheckAdvanced(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticCheckAdvanced(C.GoString(inputJSON)))
}

//export RcloneDiffSnapshots
func RcloneDiffSnapshots(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneDiffSnapshots(C.GoString(inputJSON)))
}

//export RcloneListDir
func RcloneListDir(snapshotID *C.char, browseDir *C.char, password *C.char) *C.char {
	return C.CString(engine.RcloneListDir(C.GoString(snapshotID), C.GoString(browseDir), C.GoString(password)))
}

//export RcloneExtractFile
func RcloneExtractFile(snapshotID *C.char, filePath *C.char, password *C.char) *C.char {
	return C.CString(engine.RcloneExtractFile(C.GoString(snapshotID), C.GoString(filePath), C.GoString(password)))
}

//export RcloneExtractFileWithProgress
func RcloneExtractFileWithProgress(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneExtractFileWithProgress(C.GoString(inputJSON)))
}

//export RcloneGetExtractProgress
func RcloneGetExtractProgress() *C.char {
	return C.CString(engine.RcloneGetExtractProgress())
}

//export RcloneExtractSelection
func RcloneExtractSelection(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneExtractSelection(C.GoString(inputJSON)))
}

//export RcloneRestore
func RcloneRestore(snapshotID *C.char, destPath *C.char, password *C.char) *C.char {
	return C.CString(engine.RcloneRestore(C.GoString(snapshotID), C.GoString(destPath), C.GoString(password)))
}

//export RcloneRestoreAdvanced
func RcloneRestoreAdvanced(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneRestoreAdvanced(C.GoString(inputJSON)))
}

//export RcloneBackup
func RcloneBackup(sourcePath *C.char, password *C.char) *C.char {
	return C.CString(engine.RcloneBackup(C.GoString(sourcePath), C.GoString(password)))
}

//export RcloneBackupAdvanced
func RcloneBackupAdvanced(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneBackupAdvanced(C.GoString(inputJSON)))
}

//export RcloneGetBackupProgress
func RcloneGetBackupProgress() *C.char {
	return C.CString(engine.RcloneGetBackupProgress())
}

//export RcloneCancelBackup
func RcloneCancelBackup() *C.char {
	return C.CString(engine.RcloneCancelBackup())
}

//export RcloneConnect
func RcloneConnect(remoteName *C.char, path *C.char) *C.char {
	return C.CString(engine.RcloneConnect(C.GoString(remoteName), C.GoString(path)))
}

//export RcloneDisconnect
func RcloneDisconnect() *C.char {
	return C.CString(engine.RcloneDisconnect())
}

//export RcloneInit
func RcloneInit(remoteName *C.char, path *C.char, password *C.char) *C.char {
	return C.CString(engine.RcloneInit(C.GoString(remoteName), C.GoString(path), C.GoString(password)))
}

//export RcloneGetRepoStats
func RcloneGetRepoStats(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneGetRepoStats(C.GoString(inputJSON)))
}

//export RcloneUpdateOptimizationSettings
func RcloneUpdateOptimizationSettings(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneUpdateOptimizationSettings(C.GoString(inputJSON)))
}

//export RcloneForgetSnapshots
func RcloneForgetSnapshots(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneForgetSnapshots(C.GoString(inputJSON)))
}

//export RcloneForgetByPolicy
func RcloneForgetByPolicy(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneForgetByPolicy(C.GoString(inputJSON)))
}

//export RcloneSync
func RcloneSync(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneSync(C.GoString(inputJSON)))
}

//export RcloneCopy
func RcloneCopy(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneCopy(C.GoString(inputJSON)))
}

//export RcloneBisync
func RcloneBisync(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneBisync(C.GoString(inputJSON)))
}

//export RcloneCheckRemote
func RcloneCheckRemote(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneCheckRemote(C.GoString(inputJSON)))
}

//export RcloneBisyncResync
func RcloneBisyncResync(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneBisyncResync(C.GoString(inputJSON)))
}

//export RcloneGetSyncProgress
func RcloneGetSyncProgress() *C.char {
	return C.CString(engine.RcloneGetSyncProgress())
}

//export RclonePublicShareLink
func RclonePublicShareLink(inputJSON *C.char) *C.char {
	return C.CString(engine.RclonePublicShareLink(C.GoString(inputJSON)))
}

//export RcloneListSnapshots
func RcloneListSnapshots() *C.char {
	return C.CString(engine.RcloneListSnapshots())
}

//export RclonePrepareRepository
func RclonePrepareRepository(password *C.char) *C.char {
	return C.CString(engine.RclonePrepareRepository(C.GoString(password)))
}

//export RcloneGetSnapshot
func RcloneGetSnapshot(snapshotID *C.char, password *C.char) *C.char {
	return C.CString(engine.RcloneGetSnapshot(C.GoString(snapshotID), C.GoString(password)))
}

//export RcloneGetSnapshotSummariesBatch
func RcloneGetSnapshotSummariesBatch(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneGetSnapshotSummariesBatch(C.GoString(inputJSON)))
}

//export ResticRepairIndex
func ResticRepairIndex(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticRepairIndex(C.GoString(inputJSON)))
}

//export ResticPrune
func ResticPrune(password *C.char, unusedPercent *C.char) *C.char {
	return C.CString(engine.ResticPrune(C.GoString(password), C.GoString(unusedPercent)))
}

//export ResticPruneAdvanced
func ResticPruneAdvanced(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticPruneAdvanced(C.GoString(inputJSON)))
}

//export ResticListKeys
func ResticListKeys(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticListKeys(C.GoString(inputJSON)))
}

//export ResticAddKey
func ResticAddKey(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticAddKey(C.GoString(inputJSON)))
}

//export ResticRemoveKey
func ResticRemoveKey(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticRemoveKey(C.GoString(inputJSON)))
}

//export ResticRepairSnapshots
func ResticRepairSnapshots(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticRepairSnapshots(C.GoString(inputJSON)))
}

//export RcloneRegisterRemote
func RcloneRegisterRemote(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneRegisterRemote(C.GoString(inputJSON)))
}

//export SyncterCancelOperation
func SyncterCancelOperation(kind *C.char) *C.char {
	return C.CString(engine.CancelOperation(C.GoString(kind)))
}

//export ResticCopyCancel
func ResticCopyCancel() *C.char {
	return C.CString(engine.ResticCopyCancel())
}

//export ResticCopyProgress
func ResticCopyProgress() *C.char {
	return C.CString(engine.ResticCopyProgress())
}

//export ResticCopy
func ResticCopy(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticCopy(C.GoString(inputJSON)))
}

//export SyncStart
func SyncStart(inputJSON *C.char) *C.char {
	return C.CString(engine.SyncStart(C.GoString(inputJSON)))
}

//export SyncPoll
func SyncPoll(runID *C.char) *C.char {
	return C.CString(engine.SyncPoll(C.GoString(runID)))
}

//export SyncCancel
func SyncCancel(runID *C.char) *C.char {
	return C.CString(engine.SyncCancel(C.GoString(runID)))
}

//export RcloneRewriteSnapshot
func RcloneRewriteSnapshot(inputJSON *C.char) *C.char {
	return C.CString(engine.RcloneRewriteSnapshot(C.GoString(inputJSON)))
}

//export SyncResolveConflict
func SyncResolveConflict(inputJSON *C.char) *C.char {
	return C.CString(engine.SyncResolveConflict(C.GoString(inputJSON)))
}

//export WebDAVStart
func WebDAVStart(inputJSON *C.char) *C.char {
	return C.CString(engine.WebDAVStart(C.GoString(inputJSON)))
}

//export WebDAVStop
func WebDAVStop() *C.char {
	return C.CString(engine.WebDAVStop())
}

//export ResticUnlock
func ResticUnlock(inputJSON *C.char) *C.char {
	return C.CString(engine.ResticUnlock(C.GoString(inputJSON)))
}
