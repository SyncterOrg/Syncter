//go:build !js

package engine

import (
	"context"
	"encoding/json"
	"errors"

	"github.com/SyncterOrg/Syncter/go/internal/keystore"
)

// withBackupSecret returns inputJSON with secretField set to the key the
// store holds under the ID in idField. Every other field passes through, so
// the twin answers exactly as the password export does.
func withBackupSecret(inputJSON, idField, secretField string) (string, error) {
	return withBackupSecretFrom(inputJSON, idField, secretField, false)
}

// withBackupSecretFrom is withBackupSecret. With fresh the key is read from the
// account server, not from a copy kept on this device.
func withBackupSecretFrom(inputJSON, idField, secretField string, fresh bool) (string, error) {
	var fields map[string]json.RawMessage
	if err := json.Unmarshal([]byte(inputJSON), &fields); err != nil {
		return "", errKeyRequest
	}
	var id string
	if err := json.Unmarshal(fields[idField], &id); err != nil || id == "" {
		return "", errKeyRequest
	}
	pw, err := passwordOf(id, fresh)
	if err != nil {
		return "", err
	}
	delete(fields, idField)
	fields[secretField], _ = json.Marshal(pw)
	out, err := json.Marshal(fields)
	if err != nil {
		return "", errKeyRequest
	}
	return string(out), nil
}

var errKeyRequest = errors.New("backupId is required")

// keyedJSON runs a JSON export with its password taken from the key store.
func keyedJSON(inputJSON, idField, secretField string, run func(string) string) string {
	req, err := withBackupSecret(inputJSON, idField, secretField)
	if err != nil {
		if err == errKeyRequest {
			return encodeResponse(false, nil, err.Error(), "INVALID_INPUT")
		}
		return keyFail(err)
	}
	out := run(req)
	if !wrongPasswordEnvelope(out) {
		return out
	}
	fresh, err := withBackupSecretFrom(inputJSON, idField, secretField, true)
	if err != nil || fresh == req {
		return out
	}
	return run(fresh)
}

// keyed runs a positional export with the password the store holds for backupID.
func keyed(backupID string, run func(password string) string) string {
	pw, err := keyStore().Password(backupID)
	if err != nil {
		return keyFail(err)
	}
	out := run(pw)
	if !wrongPasswordEnvelope(out) {
		return out
	}
	fresh, err := passwordOf(backupID, true)
	if err != nil || fresh == pw {
		return out
	}
	return run(fresh)
}

// passwordOf returns backupID's key from the key store, read from the server
// when fresh is set.
func passwordOf(backupID string, fresh bool) (string, error) {
	if fresh {
		return keyStore().PasswordFresh(backupID)
	}
	return keyStore().Password(backupID)
}

// wrongPasswordEnvelope reports whether an export failed because the key did not
// open the repository. A run that started with a key another device has since
// replaced asks the account for the current key and runs once more.
func wrongPasswordEnvelope(out string) bool {
	var env struct {
		Success bool   `json:"success"`
		Code    string `json:"code"`
	}
	return json.Unmarshal([]byte(out), &env) == nil && !env.Success && env.Code == "WRONG_PASSWORD"
}

// ID-based twins of the password exports. The app passes the backup ID in
// place of the restic password. Each twin's result matches its password export.

func ResticCheckByBackup(backupID string) string {
	return keyed(backupID, ResticCheck)
}

func ResticCheckAdvancedByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", ResticCheckAdvanced)
}

func RcloneListDirByBackup(snapshotID, browseDir, backupID string) string {
	return keyed(backupID, func(pw string) string { return RcloneListDir(snapshotID, browseDir, pw) })
}

func RcloneExtractFileByBackup(snapshotID, filePath, backupID string) string {
	return keyed(backupID, func(pw string) string { return RcloneExtractFile(snapshotID, filePath, pw) })
}

func RcloneExtractFileWithProgressByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneExtractFileWithProgress)
}

func RcloneExtractSelectionByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneExtractSelection)
}

func RcloneRestoreByBackup(snapshotID, destPath, backupID string) string {
	return keyed(backupID, func(pw string) string { return RcloneRestore(snapshotID, destPath, pw) })
}

func RcloneRestoreAdvancedByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneRestoreAdvanced)
}

func RcloneBackupByBackup(sourcePath, backupID string) string {
	resp := keyed(backupID, func(pw string) string { return RcloneBackup(sourcePath, pw) })
	RecordBackupRunStatus(backupID, resp)
	return resp
}

func RcloneBackupAdvancedByBackup(inputJSON string) string {
	return RcloneBackupAdvancedByBackupContext(context.Background(), inputJSON)
}

// RcloneBackupAdvancedByBackupContext is RcloneBackupAdvancedByBackup for Go
// callers that cancel with ctx (the CLI's Ctrl-C).
func RcloneBackupAdvancedByBackupContext(ctx context.Context, inputJSON string) string {
	resp := keyedJSON(inputJSON, "backupId", "password", func(req string) string {
		return RcloneBackupAdvancedContext(ctx, req)
	})
	var in struct {
		BackupID string `json:"backupId"`
	}
	_ = json.Unmarshal([]byte(inputJSON), &in)
	RecordBackupRunStatus(in.BackupID, resp)
	return resp
}

// RcloneInitForBackup makes a new repository with an access key the engine
// creates. An existing key for backupID is never replaced.
func RcloneInitForBackup(remoteName, path, backupID string) string {
	s := keyStore()
	if s.Has(backupID) {
		return keyFail(keystore.ErrKeyExists)
	}
	if err := s.CreatePassword(backupID); err != nil {
		return keyFail(err)
	}
	return keyed(backupID, func(pw string) string {
		resp := RcloneInit(remoteName, path, pw)
		if !envelopeOK(resp) {
			_ = s.Remove(backupID)
			return resp
		}
		if err := addRecoverySlot(backupID, remoteName, path); err != nil {
			return encodeResponse(false, nil, "The backup was created, but the recovery key could not be added.", "RECOVERY_SLOT_FAILED")
		}
		return resp
	})
}

func RclonePrepareRepositoryByBackup(backupID string) string {
	return keyed(backupID, RclonePrepareRepository)
}

func RcloneGetSnapshotByBackup(snapshotID, backupID string) string {
	return keyed(backupID, func(pw string) string { return RcloneGetSnapshot(snapshotID, pw) })
}

func RcloneGetSnapshotSummariesBatchByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneGetSnapshotSummariesBatch)
}

func RcloneGetRepoStatsByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneGetRepoStats)
}

func RcloneDiffSnapshotsByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneDiffSnapshots)
}

func RcloneRewriteSnapshotByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneRewriteSnapshot)
}

func RcloneForgetSnapshotsByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneForgetSnapshots)
}

func RcloneForgetByPolicyByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneForgetByPolicy)
}

func RcloneExportSnapshotArchiveByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", RcloneExportSnapshotArchive)
}

func ResticPruneByBackup(backupID, unusedPercent string) string {
	return keyed(backupID, func(pw string) string { return ResticPrune(pw, unusedPercent) })
}

func ResticPruneAdvancedByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", ResticPruneAdvanced)
}

func ResticListKeysByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", ResticListKeys)
}

func ResticRemoveKeyByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", ResticRemoveKey)
}

func ResticUnlockByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", ResticUnlock)
}

func ResticRepairIndexByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", ResticRepairIndex)
}

func ResticRepairSnapshotsByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", ResticRepairSnapshots)
}

func ResticUpgradeRepositoryLayoutByBackup(inputJSON string) string {
	return keyedJSON(inputJSON, "backupId", "password", ResticUpgradeRepositoryLayout)
}

// ResticCopyByBackups copies between two backups. Each side names its backup
// ID: sourceBackupId and destinationBackupId.
func ResticCopyByBackups(inputJSON string) string {
	req, err := withBackupSecret(inputJSON, "sourceBackupId", "source_password")
	if err != nil {
		if err == errKeyRequest {
			return encodeResponse(false, nil, err.Error(), "INVALID_INPUT")
		}
		return keyFail(err)
	}
	return keyedJSON(req, "destinationBackupId", "destination_password", ResticCopy)
}

// ResticAddKeyByBackup adds a password the person typed to a backup, for use
// outside Syncter. The backup is named by ID. When signed in, the export is
// reported as a backup key export.
// Input: {"backupId", "new_password", "remote", "path", "username"?, "hostname"?}.
// Output: {"id"}.
func ResticAddKeyByBackup(inputJSON string) string {
	resp := keyedJSON(inputJSON, "backupId", "password", ResticAddKey)
	if envelopeOK(resp) {
		// Signed out or offline: the report is dropped, not queued.
		_ = reportKeyExport()
	}
	return resp
}

// reportKeyExport sends the backup-key-export alert. Tests replace it.
var reportKeyExport = func() error { return accountService().ReportBackupKeyExport() }
