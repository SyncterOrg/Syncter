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
	kind   methodKind
	arity  int
	fn     any
	secret bool
}

func mNone(fn func() string) method       { return method{kind: methodNone, fn: fn} }
func mStrings(arity int, fn any) method   { return method{kind: methodStrings, arity: arity, fn: fn} }
func mJSON(fn func(string) string) method { return method{kind: methodJSON, fn: fn} }

// mSecret is a JSON-object method whose reply carries a one-time secret. The
// CLI refuses it: the reply would reach a terminal or a log.
func mSecret(fn func(string) string) method {
	return method{kind: methodJSON, fn: fn, secret: true}
}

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
	"LocationsList":                         mNone(engine.LocationsList),
	"ResticCopyCancel":                      mNone(engine.ResticCopyCancel),
	"SyncterCancelOperation":                mStrings(1, engine.CancelOperation),
	"ResticCopyProgress":                    mNone(engine.ResticCopyProgress),
	"WebDAVStop":                            mNone(engine.WebDAVStop),

	// One-string-argument methods.
	"SyncPoll":            mStrings(1, engine.SyncPoll),
	"SyncCancel":          mStrings(1, engine.SyncCancel),
	"LocationsListNext":   mStrings(1, engine.LocationsListNext),
	"LocationsListCancel": mStrings(1, engine.LocationsListCancel),

	// Two-string-argument methods.
	"RcloneConnect": mStrings(2, engine.RcloneConnect),

	// Three-string-argument methods.

	// JSON-object methods.
	"SyncterConfigure":                 mJSON(engine.SyncterConfigure),
	"RcloneDetectIgnoreFiles":          mJSON(engine.DetectIgnoreFiles),
	"RcloneUpdateOptimizationSettings": mJSON(engine.RcloneUpdateOptimizationSettings),
	"RcloneSync":                       mJSON(engine.RcloneSync),
	"RcloneCopy":                       mJSON(engine.RcloneCopy),
	"RcloneBisync":                     mJSON(engine.RcloneBisync),
	"RcloneCheckRemote":                mJSON(engine.RcloneCheckRemote),
	"RcloneBisyncResync":               mJSON(engine.RcloneBisyncResync),
	"RclonePublicShareLink":            mJSON(engine.RclonePublicShareLink),
	"RcloneRegisterRemote":             mJSON(engine.RcloneRegisterRemote),
	"SyncStart":                        mJSON(engine.SyncStart),
	"SyncLoadReview":                   mJSON(engine.SyncLoadReview),
	"SyncResolveConflict":              mJSON(engine.SyncResolveConflict),
	"WebDAVStart":                      mJSON(engine.WebDAVStart),
	"LocationsConnectionID":            mJSON(engine.LocationsConnectionID),
	"LocationsResolve":                 mJSON(engine.LocationsResolve),
	"LocationsListStart":               mJSON(engine.LocationsListStart),
	"DriveStatus":                      mNone(engine.DriveStatus),
	"DriveStart":                       mNone(engine.DriveStart),
	"DriveStop":                        mNone(engine.DriveStop),
	"DriveMount":                       mNone(engine.DriveMount),
	"DriveRename":                      mJSON(engine.DriveRename),
	"DriveWindowsLimit":                mNone(engine.DriveWindowsLimit),
	"DriveWindowsLimitFix":             mNone(engine.DriveWindowsLimitFix),

	// Account methods. Keys never leave the engine; AccountConfirmEmail returns
	// the recovery key once, so it is blocked here.
	"AccountOpenVault": mJSON(engine.AccountOpenVault),

	// Vault and key store methods. The two that return a recovery key are
	// blocked like AccountConfirmEmail.
	"VaultCreateLocal":                        mSecret(engine.VaultCreateLocal),
	"VaultConvertPasswordVault":               mSecret(engine.VaultConvertPasswordVault),
	"KeyStoreConnectBackup":                   mJSON(engine.KeyStoreConnectBackup),
	"KeyStoreRegisterLogin":                   mJSON(engine.KeyStoreRegisterLogin),
	"FolderSyncCryptRemote":                   mJSON(engine.FolderSyncCryptRemote),
	"KeyStoreLoginDisplay":                    mJSON(engine.KeyStoreLoginDisplay),
	"KeyStoreLoginUpdate":                     mJSON(engine.KeyStoreLoginUpdate),
	"KeyStoreConnectWithRecoveryKey":          mJSON(engine.KeyStoreConnectWithRecoveryKey),
	"KeyStoreBackupSettingsGet":               mJSON(engine.KeyStoreBackupSettingsGet),
	"KeyStoreLocalRecoveryKeyStatus":          mJSON(engine.KeyStoreLocalRecoveryKeyStatus),
	"KeyStoreBackupSettingsPut":               mJSON(engine.KeyStoreBackupSettingsPut),
	"KeyStoreBackupSettingsDelete":            mJSON(engine.KeyStoreBackupSettingsDelete),
	"KeyStoreBackupsList":                     mJSON(engine.KeyStoreBackupsList),
	"KeyStoreOpenBackup":                      mJSON(engine.KeyStoreOpenBackup),
	"RcloneListDirAdvancedByBackup":           mJSON(engine.RcloneListDirAdvancedByBackup),
	"RcloneGetSnapshotAdvancedByBackup":       mJSON(engine.RcloneGetSnapshotAdvancedByBackup),
	"RclonePrepareRepositoryAdvancedByBackup": mJSON(engine.RclonePrepareRepositoryAdvancedByBackup),
	"RcloneRegisterRemoteByLogin":             mJSON(engine.RcloneRegisterRemoteByLogin),
	"ResticCheckAdvancedByBackup":             mJSON(engine.ResticCheckAdvancedByBackup),
	"RcloneExtractFileWithProgressByBackup":   mJSON(engine.RcloneExtractFileWithProgressByBackup),
	"RcloneExtractSelectionByBackup":          mJSON(engine.RcloneExtractSelectionByBackup),
	"RcloneRestoreAdvancedByBackup":           mJSON(engine.RcloneRestoreAdvancedByBackup),
	"RcloneBackupAdvancedByBackup":            mJSON(engine.RcloneBackupAdvancedByBackup),
	"RcloneGetSnapshotSummariesBatchByBackup": mJSON(engine.RcloneGetSnapshotSummariesBatchByBackup),
	"RcloneGetRepoStatsByBackup":              mJSON(engine.RcloneGetRepoStatsByBackup),
	"RcloneDiffSnapshotsByBackup":             mJSON(engine.RcloneDiffSnapshotsByBackup),
	"RcloneRewriteSnapshotByBackup":           mJSON(engine.RcloneRewriteSnapshotByBackup),
	"RcloneForgetSnapshotsByBackup":           mJSON(engine.RcloneForgetSnapshotsByBackup),
	"RcloneForgetByPolicyByBackup":            mJSON(engine.RcloneForgetByPolicyByBackup),
	"RcloneExportSnapshotArchiveByBackup":     mJSON(engine.RcloneExportSnapshotArchiveByBackup),
	"ResticPruneAdvancedByBackup":             mJSON(engine.ResticPruneAdvancedByBackup),
	"ResticListKeysByBackup":                  mJSON(engine.ResticListKeysByBackup),
	"ResticRemoveKeyByBackup":                 mJSON(engine.ResticRemoveKeyByBackup),
	"ResticUnlockByBackup":                    mJSON(engine.ResticUnlockByBackup),
	"ResticRepairIndexByBackup":               mJSON(engine.ResticRepairIndexByBackup),
	"ResticRepairSnapshotsByBackup":           mJSON(engine.ResticRepairSnapshotsByBackup),
	"ResticUpgradeRepositoryLayoutByBackup":   mJSON(engine.ResticUpgradeRepositoryLayoutByBackup),
	"ResticCopyByBackups":                     mJSON(engine.ResticCopyByBackups),
	"ResticCheckByBackup":                     mStrings(1, engine.ResticCheckByBackup),
	"RcloneListDirByBackup":                   mStrings(3, engine.RcloneListDirByBackup),
	"RcloneExtractFileByBackup":               mStrings(3, engine.RcloneExtractFileByBackup),
	"RcloneRestoreByBackup":                   mStrings(3, engine.RcloneRestoreByBackup),
	"RcloneBackupByBackup":                    mStrings(2, engine.RcloneBackupByBackup),
	"RcloneInitForBackup":                     mStrings(3, engine.RcloneInitForBackup),
	"RclonePrepareRepositoryByBackup":         mStrings(1, engine.RclonePrepareRepositoryByBackup),
	"RcloneGetSnapshotByBackup":               mStrings(2, engine.RcloneGetSnapshotByBackup),
	"ResticPruneByBackup":                     mStrings(2, engine.ResticPruneByBackup),
	"VaultRenewRecoveryKey":                   mSecret(engine.VaultRenewRecoveryKey),
	"VaultConfirmRecoveryKeySaved":            mJSON(engine.VaultConfirmRecoveryKeySaved),
	"VaultReopenWithRecoveryKey":              mJSON(engine.VaultReopenWithRecoveryKey),
	"VaultOpenWithDeviceKey":                  mJSON(engine.VaultOpenWithDeviceKey),
	"VaultFinishRecoveryKeyRemovals":          mJSON(engine.VaultFinishRecoveryKeyRemovals),
	"VaultStatus":                             mJSON(engine.VaultStatus),
	"ResticAddKeyByBackup":                    mJSON(engine.ResticAddKeyByBackup),
	"AccountStatus":                           mJSON(engine.AccountStatus),
	"AccountSignUp":                           mJSON(engine.AccountSignUp),
	"AccountConfirmEmail":                     mSecret(engine.AccountConfirmEmail),
	"AccountRenewRecoveryKey":                 mSecret(engine.AccountRenewRecoveryKey),
	"AccountConfirmRecoveryKeySaved":          mJSON(engine.AccountConfirmRecoveryKeySaved),
	"AccountResendCode":                       mJSON(engine.AccountResendCode),
	"AccountSignIn":                           mJSON(engine.AccountSignIn),
	"AccountSignInMFA":                        mJSON(engine.AccountSignInMFA),
	"AccountRefreshSession":                   mJSON(engine.AccountRefreshSession),
	"AccountSignOutThisDevice":                mJSON(engine.AccountSignOutThisDevice),
	"AccountSignOutCheck":                     mJSON(engine.AccountSignOutCheck),
	"AccountAccessToken":                      mSecret(engine.AccountAccessToken),
	"AccountListDevices":                      mJSON(engine.AccountListDevices),
	"AccountRenameDevice":                     mJSON(engine.AccountRenameDevice),
	"AccountSignOutDevice":                    mJSON(engine.AccountSignOutDevice),
	"AccountUnlock":                           mJSON(engine.AccountUnlock),
	"AccountUnlockWithPassword":               mJSON(engine.AccountUnlockWithPassword),
	"AccountUnlockWithRecoveryKey":            mJSON(engine.AccountUnlockWithRecoveryKey),
	"AccountLock":                             mJSON(engine.AccountLock),
	"AccountRequestApproval":                  mJSON(engine.AccountRequestApproval),
	"AccountApprovalStatus":                   mJSON(engine.AccountApprovalStatus),
	"AccountApprovalList":                     mJSON(engine.AccountApprovalList),
	"AccountApprovalRespond":                  mJSON(engine.AccountApprovalRespond),
	"AccountChangePassword":                   mJSON(engine.AccountChangePassword),
	"AccountRequestPasswordReset":             mJSON(engine.AccountRequestPasswordReset),
	"AccountResetPassword":                    mJSON(engine.AccountResetPassword),
	"AccountSetPasswordCopy":                  mJSON(engine.AccountSetPasswordCopy),
	"AccountStartOverCode":                    mJSON(engine.AccountStartOverCode),
	"AccountStartOver":                        mSecret(engine.AccountStartOver),
	"AccountTryPreviousRecoveryKey":           mJSON(engine.AccountTryPreviousRecoveryKey),
	"AccountWorkspaceList":                    mJSON(engine.AccountWorkspaceList),
	"AccountWorkspaceCreate":                  mJSON(engine.AccountWorkspaceCreate),
	"AccountWorkspaceRename":                  mJSON(engine.AccountWorkspaceRename),
	"AccountWorkspaceLeave":                   mJSON(engine.AccountWorkspaceLeave),
	"AccountWorkspaceDelete":                  mJSON(engine.AccountWorkspaceDelete),
	"AccountWorkspaceHandOver":                mJSON(engine.AccountWorkspaceHandOver),
	"AccountWorkspaceMembers":                 mJSON(engine.AccountWorkspaceMembers),
	"AccountWorkspaceSetMemberRole":           mJSON(engine.AccountWorkspaceSetMemberRole),
	"AccountWorkspaceApproveMember":           mJSON(engine.AccountWorkspaceApproveMember),
	"AccountWorkspaceRemoveMember":            mJSON(engine.AccountWorkspaceRemoveMember),
	"AccountWorkspaceSSOGet":                  mJSON(engine.AccountWorkspaceSSOGet),
	"AccountWorkspaceSSOSave":                 mJSON(engine.AccountWorkspaceSSOSave),
	"AccountWorkspaceSSODelete":               mJSON(engine.AccountWorkspaceSSODelete),
	"AccountWorkspaceDomains":                 mJSON(engine.AccountWorkspaceDomains),
	"AccountWorkspaceDomainAdd":               mJSON(engine.AccountWorkspaceDomainAdd),
	"AccountWorkspaceDomainVerify":            mJSON(engine.AccountWorkspaceDomainVerify),
	"AccountWorkspaceDomainRemove":            mJSON(engine.AccountWorkspaceDomainRemove),
	"AccountWorkspaceRoles":                   mJSON(engine.AccountWorkspaceRoles),
	"AccountWorkspaceSaveRole":                mJSON(engine.AccountWorkspaceSaveRole),
	"AccountWorkspaceDeleteRole":              mJSON(engine.AccountWorkspaceDeleteRole),
	"AccountWorkspacePolicies":                mJSON(engine.AccountWorkspacePolicies),
	"AccountWorkspaceSavePolicies":            mJSON(engine.AccountWorkspaceSavePolicies),
	"AccountWorkspaceInviteEmail":             mJSON(engine.AccountWorkspaceInviteEmail),
	"AccountWorkspaceInviteLink":              mJSON(engine.AccountWorkspaceInviteLink),
	"AccountWorkspaceInvites":                 mJSON(engine.AccountWorkspaceInvites),
	"AccountWorkspaceRevokeInvite":            mJSON(engine.AccountWorkspaceRevokeInvite),
	"AccountWorkspaceAccept":                  mJSON(engine.AccountWorkspaceAccept),
	"AccountWorkspaceSync":                    mJSON(engine.AccountWorkspaceSync),
	"AccountRestoreRequest":                   mJSON(engine.AccountRestoreRequest),
	"AccountRestoreRequests":                  mJSON(engine.AccountRestoreRequests),
	"AccountRestoreStatus":                    mJSON(engine.AccountRestoreStatus),
	"AccountRestoreAnswer":                    mJSON(engine.AccountRestoreAnswer),
	"AccountRestoreUse":                       mJSON(engine.AccountRestoreUse),
	"AccountAuditList":                        mJSON(engine.AccountAuditList),
	"AccountRestoreApprovers":                 mJSON(engine.AccountRestoreApprovers),
	"AccountSetPasswordAfterNotMe":            mJSON(engine.AccountSetPasswordAfterNotMe),
	"AccountDocumentGet":                      mJSON(engine.AccountDocumentGet),
	"AccountDocumentSet":                      mJSON(engine.AccountDocumentSet),
	"AccountSignInSendEmailCode":              mJSON(engine.AccountSignInSendEmailCode),
	"KeyStoreForgetLogin":                     mJSON(engine.KeyStoreForgetLogin),
	"AccountSignInRequestTap":                 mJSON(engine.AccountSignInRequestTap),
	"AccountSignInTapStatus":                  mJSON(engine.AccountSignInTapStatus),
	"AccountTwoStepStatus":                    mJSON(engine.AccountTwoStepStatus),
	"AccountTwoStepAppSetup":                  mSecret(engine.AccountTwoStepAppSetup),
	"AccountTwoStepAppEnable":                 mJSON(engine.AccountTwoStepAppEnable),
	"AccountTwoStepAppDisable":                mJSON(engine.AccountTwoStepAppDisable),
	"AccountTwoStepEmailSend":                 mJSON(engine.AccountTwoStepEmailSend),
	"AccountTwoStepEmailEnable":               mJSON(engine.AccountTwoStepEmailEnable),
	"AccountTwoStepEmailDisable":              mJSON(engine.AccountTwoStepEmailDisable),
	"AccountTwoStepDeviceEnable":              mJSON(engine.AccountTwoStepDeviceEnable),
	"AccountTwoStepDeviceDisable":             mJSON(engine.AccountTwoStepDeviceDisable),
	"AccountTwoStepBackupCodes":               mSecret(engine.AccountTwoStepBackupCodes),
	"AccountPasskeyRegisterBegin":             mJSON(engine.AccountPasskeyRegisterBegin),
	"AccountPasskeyRegisterFinish":            mJSON(engine.AccountPasskeyRegisterFinish),
	"AccountPasskeyList":                      mJSON(engine.AccountPasskeyList),
	"AccountPasskeyRename":                    mJSON(engine.AccountPasskeyRename),
	"AccountPasskeyRemove":                    mJSON(engine.AccountPasskeyRemove),
	"AccountPasskeyUnlockBegin":               mJSON(engine.AccountPasskeyUnlockBegin),
	"AccountPasskeyUnlockFinish":              mJSON(engine.AccountPasskeyUnlockFinish),
	"AccountSignInPasskeyBegin":               mJSON(engine.AccountSignInPasskeyBegin),
	"AccountSignInPasskeyFinish":              mSecret(engine.AccountSignInPasskeyFinish),
	"AccountBrowserProviders":                 mJSON(engine.AccountBrowserProviders),
	"AccountBrowserSignInStart":               mJSON(engine.AccountBrowserSignInStart),
	"AccountBrowserSignInCancel":              mJSON(engine.AccountBrowserSignInCancel),
	"AccountBrowserSignInFinish":              mSecret(engine.AccountBrowserSignInFinish),
	"AccountPass":                             mJSON(engine.AccountPass),
	"AccountHandoverNotMe":                    mJSON(engine.AccountHandoverNotMe),
	"AccountAlertsList":                       mJSON(engine.AccountAlertsList),
	"AccountAlertsRead":                       mJSON(engine.AccountAlertsRead),
	"AccountReportBackupKeyExport":            mJSON(engine.AccountReportBackupKeyExport),

	// Files: places, actions and the transfer queue.
	"LocationsAddLocal":        mJSON(engine.LocationsAddLocal),
	"LocationsRemoveLocal":     mJSON(engine.LocationsRemoveLocal),
	"FilesNewFolder":           mJSON(engine.FilesNewFolder),
	"FilesRename":              mJSON(engine.FilesRename),
	"FilesDelete":              mJSON(engine.FilesDelete),
	"TransfersStart":           mNone(engine.TransfersStart),
	"TransfersStop":            mNone(engine.TransfersStop),
	"TransfersAdd":             mJSON(engine.TransfersAdd),
	"TransfersAddUpload":       mJSON(engine.TransfersAddUpload),
	"TransfersAddDownload":     mJSON(engine.TransfersAddDownload),
	"TransfersAddSync":         mJSON(engine.TransfersAddSync),
	"TransfersAddRestore":      mJSON(engine.TransfersAddRestore),
	"FilesVersions":            mJSON(engine.FilesVersions),
	"FilesVersionsCancel":      mStrings(1, engine.FilesVersionsCancel),
	"FilesVersionsProgress":    mNone(engine.FilesVersionsProgress),
	"FilesPin":                 mJSON(engine.FilesPin),
	"FilesUnpin":               mJSON(engine.FilesUnpin),
	"FilesPins":                mNone(engine.FilesPins),
	"FilesSetPinLimit":         mJSON(engine.FilesSetPinLimit),
	"FilesIndexOn":             mJSON(engine.FilesIndexOn),
	"FilesIndexOff":            mJSON(engine.FilesIndexOff),
	"FilesIndexRebuild":        mJSON(engine.FilesIndexRebuild),
	"FilesIndexCancel":         mStrings(1, engine.FilesIndexCancel),
	"FilesIndexPlaces":         mNone(engine.FilesIndexPlaces),
	"FilesSearch":              mJSON(engine.FilesSearch),
	"LocationsLocalCopy":       mJSON(engine.LocationsLocalCopy),
	"LocationsLocalCopyCancel": mStrings(1, engine.LocationsLocalCopyCancel),
	"LocationsBackupToken":     mJSON(engine.LocationsBackupToken),
	"LocationsLiveItem":        mJSON(engine.LocationsLiveItem),
	"TransfersList":            mNone(engine.TransfersList),
	"TransfersAnswer":          mJSON(engine.TransfersAnswer),
	"TransfersPause":           mStrings(1, engine.TransfersPause),
	"TransfersResume":          mStrings(1, engine.TransfersResume),
	"TransfersRetry":           mStrings(1, engine.TransfersRetry),
	"TransfersCancel":          mStrings(1, engine.TransfersCancel),
	"TransfersPauseAll":        mNone(engine.TransfersPauseAll),
	"TransfersResumeAll":       mNone(engine.TransfersResumeAll),
	"TransfersClearFinished":   mNone(engine.TransfersClearFinished),
	"AccountDeleteCheck":       mJSON(engine.AccountDeleteCheck),
	"AccountDelete":            mJSON(engine.AccountDelete),
	"AccountDeleteProgress":    mJSON(engine.AccountDeleteProgress),
}

// dispatchMethod validates params against the method's kind and calls the
// engine function. It never prints; the caller owns output.
func dispatchMethod(name, params string) (string, error) {
	m, ok := methods[name]
	if !ok {
		return "", fmt.Errorf("unknown method %q (see: syncter call --list)", name)
	}
	if m.secret {
		return "", fmt.Errorf("%s returns a one-time secret and cannot be called from syncter call", name)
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

// mergeRepoTarget fills remote/path/backupId into a JSON-object method's
// parameters when -r selected a repository. Keys the caller already set win.
// The backup ID names the access key; no password is sent.
func mergeRepoTarget(name, params string, s *repoSession) (string, error) {
	if s == nil {
		return params, nil
	}
	m, ok := methods[name]
	if !ok || m.kind != methodJSON || strings.HasPrefix(name, "Account") {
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
	for _, key := range []string{"remote", "path", "backupId"} {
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
