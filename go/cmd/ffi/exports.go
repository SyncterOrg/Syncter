//go:build !js

package main

import "C"

import "github.com/SyncterOrg/Syncter/go/internal/engine"

//export SyncterConfigure
func SyncterConfigure(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.SyncterConfigure(C.GoString(inputJSON)))
}

//export ResticRepositoryLayout
func ResticRepositoryLayout() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticRepositoryLayout())
}

//export ResticUpgradeRepositoryLayoutProgress
func ResticUpgradeRepositoryLayoutProgress() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticUpgradeRepositoryLayoutProgress())
}

//export RcloneGetExtractProgress
func RcloneGetExtractProgress() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneGetExtractProgress())
}

//export RcloneDetectIgnoreFiles
func RcloneDetectIgnoreFiles(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.DetectIgnoreFiles(C.GoString(inputJSON)))
}

//export RcloneGetBackupProgress
func RcloneGetBackupProgress() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneGetBackupProgress())
}

//export RcloneCancelBackup
func RcloneCancelBackup() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneCancelBackup())
}

//export RcloneConnect
func RcloneConnect(remoteName *C.char, path *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneConnect(C.GoString(remoteName), C.GoString(path)))
}

//export RcloneDisconnect
func RcloneDisconnect() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneDisconnect())
}

//export RcloneUpdateOptimizationSettings
func RcloneUpdateOptimizationSettings(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneUpdateOptimizationSettings(C.GoString(inputJSON)))
}

//export RcloneSync
func RcloneSync(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneSync(C.GoString(inputJSON)))
}

//export RcloneCopy
func RcloneCopy(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneCopy(C.GoString(inputJSON)))
}

//export RcloneBisync
func RcloneBisync(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneBisync(C.GoString(inputJSON)))
}

//export RcloneCheckRemote
func RcloneCheckRemote(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneCheckRemote(C.GoString(inputJSON)))
}

//export RcloneBisyncResync
func RcloneBisyncResync(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneBisyncResync(C.GoString(inputJSON)))
}

//export RcloneGetSyncProgress
func RcloneGetSyncProgress() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneGetSyncProgress())
}

//export RclonePublicShareLink
func RclonePublicShareLink(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RclonePublicShareLink(C.GoString(inputJSON)))
}

//export RcloneListSnapshots
func RcloneListSnapshots() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneListSnapshots())
}

//export RcloneRegisterRemote
func RcloneRegisterRemote(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneRegisterRemote(C.GoString(inputJSON)))
}

//export SyncterCancelOperation
func SyncterCancelOperation(kind *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.CancelOperation(C.GoString(kind)))
}

//export ResticCopyCancel
func ResticCopyCancel() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticCopyCancel())
}

//export ResticCopyProgress
func ResticCopyProgress() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticCopyProgress())
}

//export SyncStart
func SyncStart(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.SyncStart(C.GoString(inputJSON)))
}

//export SyncPoll
func SyncPoll(runID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.SyncPoll(C.GoString(runID)))
}

//export SyncCancel
func SyncCancel(runID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.SyncCancel(C.GoString(runID)))
}

//export SyncLoadReview
func SyncLoadReview(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.SyncLoadReview(C.GoString(inputJSON)))
}

//export SyncResolveConflict
func SyncResolveConflict(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.SyncResolveConflict(C.GoString(inputJSON)))
}

//export WebDAVStart
func WebDAVStart(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.WebDAVStart(C.GoString(inputJSON)))
}

//export WebDAVStop
func WebDAVStop() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.WebDAVStop())
}

//export LocationsList
func LocationsList() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsList())
}

//export LocationsConnectionID
func LocationsConnectionID(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsConnectionID(C.GoString(inputJSON)))
}

//export LocationsResolve
func LocationsResolve(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsResolve(C.GoString(inputJSON)))
}

//export LocationsListStart
func LocationsListStart(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsListStart(C.GoString(inputJSON)))
}

//export LocationsListNext
func LocationsListNext(listingID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsListNext(C.GoString(listingID)))
}

//export LocationsListCancel
func LocationsListCancel(listingID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsListCancel(C.GoString(listingID)))
}

//export LocationsAddLocal
func LocationsAddLocal(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsAddLocal(C.GoString(inputJSON)))
}

//export LocationsRemoveLocal
func LocationsRemoveLocal(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsRemoveLocal(C.GoString(inputJSON)))
}

//export FilesNewFolder
func FilesNewFolder(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesNewFolder(C.GoString(inputJSON)))
}

//export FilesRename
func FilesRename(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesRename(C.GoString(inputJSON)))
}

//export FilesDelete
func FilesDelete(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesDelete(C.GoString(inputJSON)))
}

//export TransfersStart
func TransfersStart() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersStart())
}

//export TransfersStop
func TransfersStop() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersStop())
}

//export TransfersAdd
func TransfersAdd(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersAdd(C.GoString(inputJSON)))
}

//export TransfersAddUpload
func TransfersAddUpload(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersAddUpload(C.GoString(inputJSON)))
}

//export TransfersList
func TransfersList() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersList())
}

//export TransfersAnswer
func TransfersAnswer(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersAnswer(C.GoString(inputJSON)))
}

//export TransfersPause
func TransfersPause(id *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersPause(C.GoString(id)))
}

//export TransfersResume
func TransfersResume(id *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersResume(C.GoString(id)))
}

//export TransfersRetry
func TransfersRetry(id *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersRetry(C.GoString(id)))
}

//export TransfersCancel
func TransfersCancel(id *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersCancel(C.GoString(id)))
}

//export TransfersPauseAll
func TransfersPauseAll() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersPauseAll())
}

//export TransfersResumeAll
func TransfersResumeAll() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersResumeAll())
}

//export TransfersClearFinished
func TransfersClearFinished() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersClearFinished())
}

//export DriveStatus
func DriveStatus() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.DriveStatus())
}

//export DriveStart
func DriveStart() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.DriveStart())
}

//export DriveStop
func DriveStop() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.DriveStop())
}

//export DriveMount
func DriveMount() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.DriveMount())
}

//export DriveWindowsLimit
func DriveWindowsLimit() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.DriveWindowsLimit())
}

//export DriveWindowsLimitFix
func DriveWindowsLimitFix() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.DriveWindowsLimitFix())
}

//export AccountOpenVault
func AccountOpenVault(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountOpenVault(C.GoString(inputJSON)))
}

//export AccountStatus
func AccountStatus(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountStatus(C.GoString(inputJSON)))
}

//export AccountSignUp
func AccountSignUp(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignUp(C.GoString(inputJSON)))
}

//export AccountConfirmEmail
func AccountConfirmEmail(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountConfirmEmail(C.GoString(inputJSON)))
}

//export AccountResendCode
func AccountResendCode(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountResendCode(C.GoString(inputJSON)))
}

//export AccountSignIn
func AccountSignIn(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignIn(C.GoString(inputJSON)))
}

//export AccountSignInMFA
func AccountSignInMFA(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignInMFA(C.GoString(inputJSON)))
}

//export AccountRefreshSession
func AccountRefreshSession(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRefreshSession(C.GoString(inputJSON)))
}

//export AccountSignOutThisDevice
func AccountSignOutThisDevice(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignOutThisDevice(C.GoString(inputJSON)))
}

//export AccountListDevices
func AccountListDevices(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountListDevices(C.GoString(inputJSON)))
}

//export AccountRenameDevice
func AccountRenameDevice(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRenameDevice(C.GoString(inputJSON)))
}

//export AccountSignOutDevice
func AccountSignOutDevice(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignOutDevice(C.GoString(inputJSON)))
}

//export AccountUnlock
func AccountUnlock(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountUnlock(C.GoString(inputJSON)))
}

//export AccountUnlockWithPassword
func AccountUnlockWithPassword(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountUnlockWithPassword(C.GoString(inputJSON)))
}

//export AccountUnlockWithRecoveryKey
func AccountUnlockWithRecoveryKey(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountUnlockWithRecoveryKey(C.GoString(inputJSON)))
}

//export AccountLock
func AccountLock(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountLock(C.GoString(inputJSON)))
}

//export AccountRequestApproval
func AccountRequestApproval(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRequestApproval(C.GoString(inputJSON)))
}

//export AccountApprovalStatus
func AccountApprovalStatus(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountApprovalStatus(C.GoString(inputJSON)))
}

//export AccountApprovalList
func AccountApprovalList(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountApprovalList(C.GoString(inputJSON)))
}

//export AccountApprovalRespond
func AccountApprovalRespond(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountApprovalRespond(C.GoString(inputJSON)))
}

//export AccountConfirmRecoveryKeySaved
func AccountConfirmRecoveryKeySaved(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountConfirmRecoveryKeySaved(C.GoString(inputJSON)))
}

//export AccountRenewRecoveryKey
func AccountRenewRecoveryKey(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRenewRecoveryKey(C.GoString(inputJSON)))
}

//export AccountChangePassword
func AccountChangePassword(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountChangePassword(C.GoString(inputJSON)))
}

//export AccountRequestPasswordReset
func AccountRequestPasswordReset(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRequestPasswordReset(C.GoString(inputJSON)))
}

//export AccountResetPassword
func AccountResetPassword(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountResetPassword(C.GoString(inputJSON)))
}

//export AccountSetPasswordCopy
func AccountSetPasswordCopy(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSetPasswordCopy(C.GoString(inputJSON)))
}

//export AccountStartOverCode
func AccountStartOverCode(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountStartOverCode(C.GoString(inputJSON)))
}

//export AccountStartOver
func AccountStartOver(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountStartOver(C.GoString(inputJSON)))
}

//export AccountTryPreviousRecoveryKey
func AccountTryPreviousRecoveryKey(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTryPreviousRecoveryKey(C.GoString(inputJSON)))
}

//export AccountWorkspaceList
func AccountWorkspaceList(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceList(C.GoString(inputJSON)))
}

//export AccountWorkspaceCreate
func AccountWorkspaceCreate(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceCreate(C.GoString(inputJSON)))
}

//export AccountWorkspaceRename
func AccountWorkspaceRename(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceRename(C.GoString(inputJSON)))
}

//export AccountWorkspaceLeave
func AccountWorkspaceLeave(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceLeave(C.GoString(inputJSON)))
}

//export AccountWorkspaceDelete
func AccountWorkspaceDelete(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceDelete(C.GoString(inputJSON)))
}

//export AccountWorkspaceHandOver
func AccountWorkspaceHandOver(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceHandOver(C.GoString(inputJSON)))
}

//export AccountWorkspaceMembers
func AccountWorkspaceMembers(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceMembers(C.GoString(inputJSON)))
}

//export AccountWorkspaceSetMemberRole
func AccountWorkspaceSetMemberRole(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceSetMemberRole(C.GoString(inputJSON)))
}

//export AccountWorkspaceApproveMember
func AccountWorkspaceApproveMember(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceApproveMember(C.GoString(inputJSON)))
}

//export AccountWorkspaceRemoveMember
func AccountWorkspaceRemoveMember(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceRemoveMember(C.GoString(inputJSON)))
}

//export AccountWorkspaceSSOGet
func AccountWorkspaceSSOGet(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceSSOGet(C.GoString(inputJSON)))
}

//export AccountWorkspaceSSOSave
func AccountWorkspaceSSOSave(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceSSOSave(C.GoString(inputJSON)))
}

//export AccountWorkspaceSSODelete
func AccountWorkspaceSSODelete(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceSSODelete(C.GoString(inputJSON)))
}

//export AccountWorkspaceDomains
func AccountWorkspaceDomains(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceDomains(C.GoString(inputJSON)))
}

//export AccountWorkspaceDomainAdd
func AccountWorkspaceDomainAdd(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceDomainAdd(C.GoString(inputJSON)))
}

//export AccountWorkspaceDomainVerify
func AccountWorkspaceDomainVerify(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceDomainVerify(C.GoString(inputJSON)))
}

//export AccountWorkspaceDomainRemove
func AccountWorkspaceDomainRemove(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceDomainRemove(C.GoString(inputJSON)))
}

//export AccountWorkspaceRoles
func AccountWorkspaceRoles(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceRoles(C.GoString(inputJSON)))
}

//export AccountWorkspaceSaveRole
func AccountWorkspaceSaveRole(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceSaveRole(C.GoString(inputJSON)))
}

//export AccountWorkspaceDeleteRole
func AccountWorkspaceDeleteRole(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceDeleteRole(C.GoString(inputJSON)))
}

//export AccountWorkspacePolicies
func AccountWorkspacePolicies(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspacePolicies(C.GoString(inputJSON)))
}

//export AccountWorkspaceSavePolicies
func AccountWorkspaceSavePolicies(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceSavePolicies(C.GoString(inputJSON)))
}

//export AccountWorkspaceInviteEmail
func AccountWorkspaceInviteEmail(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceInviteEmail(C.GoString(inputJSON)))
}

//export AccountWorkspaceInviteLink
func AccountWorkspaceInviteLink(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceInviteLink(C.GoString(inputJSON)))
}

//export AccountWorkspaceInvites
func AccountWorkspaceInvites(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceInvites(C.GoString(inputJSON)))
}

//export AccountWorkspaceRevokeInvite
func AccountWorkspaceRevokeInvite(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceRevokeInvite(C.GoString(inputJSON)))
}

//export AccountWorkspaceAccept
func AccountWorkspaceAccept(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceAccept(C.GoString(inputJSON)))
}

//export AccountWorkspaceSync
func AccountWorkspaceSync(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountWorkspaceSync(C.GoString(inputJSON)))
}

//export AccountRestoreRequest
func AccountRestoreRequest(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRestoreRequest(C.GoString(inputJSON)))
}

//export AccountRestoreRequests
func AccountRestoreRequests(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRestoreRequests(C.GoString(inputJSON)))
}

//export AccountRestoreStatus
func AccountRestoreStatus(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRestoreStatus(C.GoString(inputJSON)))
}

//export AccountRestoreAnswer
func AccountRestoreAnswer(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRestoreAnswer(C.GoString(inputJSON)))
}

//export AccountRestoreUse
func AccountRestoreUse(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRestoreUse(C.GoString(inputJSON)))
}

//export AccountAuditList
func AccountAuditList(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountAuditList(C.GoString(inputJSON)))
}

//export AccountRestoreApprovers
func AccountRestoreApprovers(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountRestoreApprovers(C.GoString(inputJSON)))
}

//export AccountSetPasswordAfterNotMe
func AccountSetPasswordAfterNotMe(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSetPasswordAfterNotMe(C.GoString(inputJSON)))
}

//export AccountPass
func AccountPass(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountPass(C.GoString(inputJSON)))
}

//export AccountHandoverNotMe
func AccountHandoverNotMe(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountHandoverNotMe(C.GoString(inputJSON)))
}

//export AccountAlertsList
func AccountAlertsList(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountAlertsList(C.GoString(inputJSON)))
}

//export AccountAlertsRead
func AccountAlertsRead(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountAlertsRead(C.GoString(inputJSON)))
}

//export AccountReportBackupKeyExport
func AccountReportBackupKeyExport(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountReportBackupKeyExport(C.GoString(inputJSON)))
}

//export LocationsLocalCopy
func LocationsLocalCopy(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsLocalCopy(C.GoString(inputJSON)))
}

//export LocationsBackupToken
func LocationsBackupToken(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsBackupToken(C.GoString(inputJSON)))
}

//export LocationsLiveItem
func LocationsLiveItem(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsLiveItem(C.GoString(inputJSON)))
}

//export LocationsLocalCopyCancel
func LocationsLocalCopyCancel(requestID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.LocationsLocalCopyCancel(C.GoString(requestID)))
}

//export TransfersAddDownload
func TransfersAddDownload(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersAddDownload(C.GoString(inputJSON)))
}

// Key store exports: ID-based twins of the password exports, and the vault
// exports for a device without an account.
//
//export VaultCreateLocal
func VaultCreateLocal(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.VaultCreateLocal(C.GoString(inputJSON)))
}

//export VaultConfirmRecoveryKeySaved
func VaultConfirmRecoveryKeySaved(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.VaultConfirmRecoveryKeySaved(C.GoString(inputJSON)))
}

//export VaultReopenWithRecoveryKey
func VaultReopenWithRecoveryKey(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.VaultReopenWithRecoveryKey(C.GoString(inputJSON)))
}

//export VaultConvertPasswordVault
func VaultConvertPasswordVault(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.VaultConvertPasswordVault(C.GoString(inputJSON)))
}

//export VaultRenewRecoveryKey
func VaultRenewRecoveryKey(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.VaultRenewRecoveryKey(C.GoString(inputJSON)))
}

//export VaultOpenWithDeviceKey
func VaultOpenWithDeviceKey(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.VaultOpenWithDeviceKey(C.GoString(inputJSON)))
}

//export VaultStatus
func VaultStatus(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.VaultStatus(C.GoString(inputJSON)))
}

//export VaultFinishRecoveryKeyRemovals
func VaultFinishRecoveryKeyRemovals(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.VaultFinishRecoveryKeyRemovals(C.GoString(inputJSON)))
}

//export KeyStoreConnectBackup
func KeyStoreConnectBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreConnectBackup(C.GoString(inputJSON)))
}

//export KeyStoreRegisterLogin
func KeyStoreRegisterLogin(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreRegisterLogin(C.GoString(inputJSON)))
}

//export RcloneRegisterRemoteByLogin
func RcloneRegisterRemoteByLogin(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneRegisterRemoteByLogin(C.GoString(inputJSON)))
}

//export ResticCheckAdvancedByBackup
func ResticCheckAdvancedByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticCheckAdvancedByBackup(C.GoString(inputJSON)))
}

//export RcloneExtractFileWithProgressByBackup
func RcloneExtractFileWithProgressByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneExtractFileWithProgressByBackup(C.GoString(inputJSON)))
}

//export RcloneExtractSelectionByBackup
func RcloneExtractSelectionByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneExtractSelectionByBackup(C.GoString(inputJSON)))
}

//export RcloneRestoreAdvancedByBackup
func RcloneRestoreAdvancedByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneRestoreAdvancedByBackup(C.GoString(inputJSON)))
}

//export RcloneBackupAdvancedByBackup
func RcloneBackupAdvancedByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneBackupAdvancedByBackup(C.GoString(inputJSON)))
}

//export RcloneGetSnapshotSummariesBatchByBackup
func RcloneGetSnapshotSummariesBatchByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneGetSnapshotSummariesBatchByBackup(C.GoString(inputJSON)))
}

//export RcloneGetRepoStatsByBackup
func RcloneGetRepoStatsByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneGetRepoStatsByBackup(C.GoString(inputJSON)))
}

//export RcloneDiffSnapshotsByBackup
func RcloneDiffSnapshotsByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneDiffSnapshotsByBackup(C.GoString(inputJSON)))
}

//export RcloneRewriteSnapshotByBackup
func RcloneRewriteSnapshotByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneRewriteSnapshotByBackup(C.GoString(inputJSON)))
}

//export RcloneForgetSnapshotsByBackup
func RcloneForgetSnapshotsByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneForgetSnapshotsByBackup(C.GoString(inputJSON)))
}

//export RcloneForgetByPolicyByBackup
func RcloneForgetByPolicyByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneForgetByPolicyByBackup(C.GoString(inputJSON)))
}

//export RcloneExportSnapshotArchiveByBackup
func RcloneExportSnapshotArchiveByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneExportSnapshotArchiveByBackup(C.GoString(inputJSON)))
}

//export ResticPruneAdvancedByBackup
func ResticPruneAdvancedByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticPruneAdvancedByBackup(C.GoString(inputJSON)))
}

//export ResticListKeysByBackup
func ResticListKeysByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticListKeysByBackup(C.GoString(inputJSON)))
}

//export ResticRemoveKeyByBackup
func ResticRemoveKeyByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticRemoveKeyByBackup(C.GoString(inputJSON)))
}

//export ResticUnlockByBackup
func ResticUnlockByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticUnlockByBackup(C.GoString(inputJSON)))
}

//export ResticRepairIndexByBackup
func ResticRepairIndexByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticRepairIndexByBackup(C.GoString(inputJSON)))
}

//export ResticRepairSnapshotsByBackup
func ResticRepairSnapshotsByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticRepairSnapshotsByBackup(C.GoString(inputJSON)))
}

//export ResticUpgradeRepositoryLayoutByBackup
func ResticUpgradeRepositoryLayoutByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticUpgradeRepositoryLayoutByBackup(C.GoString(inputJSON)))
}

//export ResticCopyByBackups
func ResticCopyByBackups(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticCopyByBackups(C.GoString(inputJSON)))
}

//export ResticAddKeyByBackup
func ResticAddKeyByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticAddKeyByBackup(C.GoString(inputJSON)))
}

//export ResticCheckByBackup
func ResticCheckByBackup(backupID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticCheckByBackup(C.GoString(backupID)))
}

//export RcloneListDirByBackup
func RcloneListDirByBackup(snapshotID *C.char, browseDir *C.char, backupID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneListDirByBackup(C.GoString(snapshotID), C.GoString(browseDir), C.GoString(backupID)))
}

//export RcloneExtractFileByBackup
func RcloneExtractFileByBackup(snapshotID *C.char, filePath *C.char, backupID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneExtractFileByBackup(C.GoString(snapshotID), C.GoString(filePath), C.GoString(backupID)))
}

//export RcloneRestoreByBackup
func RcloneRestoreByBackup(snapshotID *C.char, destPath *C.char, backupID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneRestoreByBackup(C.GoString(snapshotID), C.GoString(destPath), C.GoString(backupID)))
}

//export RcloneBackupByBackup
func RcloneBackupByBackup(sourcePath *C.char, backupID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneBackupByBackup(C.GoString(sourcePath), C.GoString(backupID)))
}

//export RcloneInitForBackup
func RcloneInitForBackup(remoteName *C.char, path *C.char, backupID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneInitForBackup(C.GoString(remoteName), C.GoString(path), C.GoString(backupID)))
}

//export RclonePrepareRepositoryByBackup
func RclonePrepareRepositoryByBackup(backupID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RclonePrepareRepositoryByBackup(C.GoString(backupID)))
}

//export RcloneGetSnapshotByBackup
func RcloneGetSnapshotByBackup(snapshotID *C.char, backupID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneGetSnapshotByBackup(C.GoString(snapshotID), C.GoString(backupID)))
}

//export ResticPruneByBackup
func ResticPruneByBackup(backupID *C.char, unusedPercent *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.ResticPruneByBackup(C.GoString(backupID), C.GoString(unusedPercent)))
}

//export KeyStoreConnectWithRecoveryKey
func KeyStoreConnectWithRecoveryKey(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreConnectWithRecoveryKey(C.GoString(inputJSON)))
}

//export DriveRename
func DriveRename(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.DriveRename(C.GoString(inputJSON)))
}

//export KeyStoreBackupSettingsGet
func KeyStoreBackupSettingsGet(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreBackupSettingsGet(C.GoString(inputJSON)))
}

//export KeyStoreBackupSettingsPut
func KeyStoreBackupSettingsPut(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreBackupSettingsPut(C.GoString(inputJSON)))
}

//export KeyStoreLocalRecoveryKeyStatus
func KeyStoreLocalRecoveryKeyStatus(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreLocalRecoveryKeyStatus(C.GoString(inputJSON)))
}

//export AccountSignOutCheck
func AccountSignOutCheck(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignOutCheck(C.GoString(inputJSON)))
}

//export KeyStoreBackupSettingsDelete
func KeyStoreBackupSettingsDelete(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreBackupSettingsDelete(C.GoString(inputJSON)))
}

//export KeyStoreBackupsList
func KeyStoreBackupsList(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreBackupsList(C.GoString(inputJSON)))
}

//export KeyStoreOpenBackup
func KeyStoreOpenBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreOpenBackup(C.GoString(inputJSON)))
}

//export KeyStoreLoginDisplay
func KeyStoreLoginDisplay(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreLoginDisplay(C.GoString(inputJSON)))
}

//export KeyStoreLoginUpdate
func KeyStoreLoginUpdate(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreLoginUpdate(C.GoString(inputJSON)))
}

//export AccountAccessToken
func AccountAccessToken(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountAccessToken(C.GoString(inputJSON)))
}

//export AccountDocumentGet
func AccountDocumentGet(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountDocumentGet(C.GoString(inputJSON)))
}

//export AccountDocumentSet
func AccountDocumentSet(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountDocumentSet(C.GoString(inputJSON)))
}

//export KeyStoreForgetLogin
func KeyStoreForgetLogin(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.KeyStoreForgetLogin(C.GoString(inputJSON)))
}

//export AccountSignInSendEmailCode
func AccountSignInSendEmailCode(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignInSendEmailCode(C.GoString(inputJSON)))
}

//export AccountSignInRequestTap
func AccountSignInRequestTap(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignInRequestTap(C.GoString(inputJSON)))
}

//export AccountSignInTapStatus
func AccountSignInTapStatus(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignInTapStatus(C.GoString(inputJSON)))
}

//export AccountTwoStepStatus
func AccountTwoStepStatus(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepStatus(C.GoString(inputJSON)))
}

//export AccountTwoStepAppSetup
func AccountTwoStepAppSetup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepAppSetup(C.GoString(inputJSON)))
}

//export AccountTwoStepAppEnable
func AccountTwoStepAppEnable(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepAppEnable(C.GoString(inputJSON)))
}

//export AccountTwoStepAppDisable
func AccountTwoStepAppDisable(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepAppDisable(C.GoString(inputJSON)))
}

//export AccountTwoStepEmailSend
func AccountTwoStepEmailSend(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepEmailSend(C.GoString(inputJSON)))
}

//export AccountTwoStepEmailEnable
func AccountTwoStepEmailEnable(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepEmailEnable(C.GoString(inputJSON)))
}

//export AccountTwoStepEmailDisable
func AccountTwoStepEmailDisable(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepEmailDisable(C.GoString(inputJSON)))
}

//export AccountTwoStepDeviceEnable
func AccountTwoStepDeviceEnable(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepDeviceEnable(C.GoString(inputJSON)))
}

//export AccountTwoStepDeviceDisable
func AccountTwoStepDeviceDisable(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepDeviceDisable(C.GoString(inputJSON)))
}

//export AccountPasskeyRegisterBegin
func AccountPasskeyRegisterBegin(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountPasskeyRegisterBegin(C.GoString(inputJSON)))
}

//export AccountPasskeyRegisterFinish
func AccountPasskeyRegisterFinish(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountPasskeyRegisterFinish(C.GoString(inputJSON)))
}

//export AccountPasskeyList
func AccountPasskeyList(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountPasskeyList(C.GoString(inputJSON)))
}

//export AccountPasskeyRename
func AccountPasskeyRename(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountPasskeyRename(C.GoString(inputJSON)))
}

//export AccountPasskeyRemove
func AccountPasskeyRemove(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountPasskeyRemove(C.GoString(inputJSON)))
}

//export AccountPasskeyUnlockBegin
func AccountPasskeyUnlockBegin(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountPasskeyUnlockBegin(C.GoString(inputJSON)))
}

//export AccountPasskeyUnlockFinish
func AccountPasskeyUnlockFinish(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountPasskeyUnlockFinish(C.GoString(inputJSON)))
}

//export AccountSignInPasskeyBegin
func AccountSignInPasskeyBegin(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignInPasskeyBegin(C.GoString(inputJSON)))
}

//export AccountSignInPasskeyFinish
func AccountSignInPasskeyFinish(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountSignInPasskeyFinish(C.GoString(inputJSON)))
}

//export AccountTwoStepBackupCodes
func AccountTwoStepBackupCodes(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountTwoStepBackupCodes(C.GoString(inputJSON)))
}

//export RcloneListDirAdvancedByBackup
func RcloneListDirAdvancedByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneListDirAdvancedByBackup(C.GoString(inputJSON)))
}

//export RcloneGetSnapshotAdvancedByBackup
func RcloneGetSnapshotAdvancedByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RcloneGetSnapshotAdvancedByBackup(C.GoString(inputJSON)))
}

//export RclonePrepareRepositoryAdvancedByBackup
func RclonePrepareRepositoryAdvancedByBackup(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.RclonePrepareRepositoryAdvancedByBackup(C.GoString(inputJSON)))
}

//export AccountBrowserProviders
func AccountBrowserProviders(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountBrowserProviders(C.GoString(inputJSON)))
}

//export AccountBrowserSignInStart
func AccountBrowserSignInStart(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountBrowserSignInStart(C.GoString(inputJSON)))
}

//export AccountBrowserSignInCancel
func AccountBrowserSignInCancel(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountBrowserSignInCancel(C.GoString(inputJSON)))
}

//export AccountBrowserSignInFinish
func AccountBrowserSignInFinish(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountBrowserSignInFinish(C.GoString(inputJSON)))
}

//export AccountDeleteCheck
func AccountDeleteCheck(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountDeleteCheck(C.GoString(inputJSON)))
}

//export AccountDelete
func AccountDelete(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountDelete(C.GoString(inputJSON)))
}

//export AccountDeleteProgress
func AccountDeleteProgress(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.AccountDeleteProgress(C.GoString(inputJSON)))
}

//export TransfersAddSync
func TransfersAddSync(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersAddSync(C.GoString(inputJSON)))
}

//export TransfersAddRestore
func TransfersAddRestore(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.TransfersAddRestore(C.GoString(inputJSON)))
}

//export FilesVersions
func FilesVersions(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesVersions(C.GoString(inputJSON)))
}

//export FilesVersionsCancel
func FilesVersionsCancel(requestID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesVersionsCancel(C.GoString(requestID)))
}

//export FilesVersionsProgress
func FilesVersionsProgress() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesVersionsProgress())
}

//export FilesPin
func FilesPin(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesPin(C.GoString(inputJSON)))
}

//export FilesUnpin
func FilesUnpin(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesUnpin(C.GoString(inputJSON)))
}

//export FilesPins
func FilesPins() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesPins())
}

//export FilesSetPinLimit
func FilesSetPinLimit(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesSetPinLimit(C.GoString(inputJSON)))
}

//export FilesIndexOn
func FilesIndexOn(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesIndexOn(C.GoString(inputJSON)))
}

//export FilesIndexOff
func FilesIndexOff(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesIndexOff(C.GoString(inputJSON)))
}

//export FilesIndexRebuild
func FilesIndexRebuild(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesIndexRebuild(C.GoString(inputJSON)))
}

//export FilesIndexCancel
func FilesIndexCancel(requestID *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesIndexCancel(C.GoString(requestID)))
}

//export FilesIndexPlaces
func FilesIndexPlaces() (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesIndexPlaces())
}

//export FilesSearch
func FilesSearch(inputJSON *C.char) (out *C.char) {
	defer guard(&out)
	return C.CString(engine.FilesSearch(C.GoString(inputJSON)))
}
