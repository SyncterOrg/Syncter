//go:build !js

package engine

import (
	"context"
)

// The forms below take a backup ID and the repository target that
// KeyStoreOpenBackup returns. They run on that repository, never on the current
// connection, and take the access key from the key store. The positional twins
// (RcloneListDirByBackup and the rest) run on the current connection and are not
// for another device's backup.
//
// Every form takes "backupId", "remote" and "path" (from KeyStoreOpenBackup)
// plus its own fields.

// namedRepo returns the repository context for a request that names a backup.
// The path is required: without it the request would run on the current connection.
func namedRepo(t repoTarget, backupID string) (context.Context, string) {
	if backupID == "" {
		return nil, encodeResponse(false, nil, "backupId is required", "INVALID_INPUT")
	}
	if t.Path == "" {
		return nil, encodeResponse(false, nil, "path is required", "INVALID_INPUT")
	}
	return t.context(context.Background()), ""
}

// RcloneListDirAdvancedByBackup lists a folder of a snapshot in a named backup.
// Input: {"backupId", "remote", "path", "snapshot_id", "browse_dir"}. Output: the
// RcloneListDir envelope.
func RcloneListDirAdvancedByBackup(inputJSON string) string {
	var in struct {
		repoTarget
		BackupID   string `json:"backupId"`
		SnapshotID string `json:"snapshot_id"`
		BrowseDir  string `json:"browse_dir"`
	}
	if err := keyInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "invalid JSON", "INVALID_INPUT")
	}
	ctx, fail := namedRepo(in.repoTarget, in.BackupID)
	if fail != "" {
		return fail
	}
	pw, err := keyStore().Password(in.BackupID)
	if err != nil {
		return keyFail(err)
	}
	return rcloneListDir(ctx, in.SnapshotID, in.BrowseDir, pw)
}

// RcloneGetSnapshotAdvancedByBackup returns one snapshot's summary from a named backup.
// Input: {"backupId", "remote", "path", "snapshot_id"}. Output: the RcloneGetSnapshot envelope.
func RcloneGetSnapshotAdvancedByBackup(inputJSON string) string {
	var in struct {
		repoTarget
		BackupID   string `json:"backupId"`
		SnapshotID string `json:"snapshot_id"`
	}
	if err := keyInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "invalid JSON", "INVALID_INPUT")
	}
	ctx, fail := namedRepo(in.repoTarget, in.BackupID)
	if fail != "" {
		return fail
	}
	pw, err := keyStore().Password(in.BackupID)
	if err != nil {
		return keyFail(err)
	}
	return rcloneGetSnapshot(ctx, in.SnapshotID, pw)
}

// RclonePrepareRepositoryAdvancedByBackup opens a named backup's repository, as
// the browser does before it lists. Input: {"backupId", "remote", "path"}. Output:
// the RclonePrepareRepository envelope.
func RclonePrepareRepositoryAdvancedByBackup(inputJSON string) string {
	var in struct {
		repoTarget
		BackupID string `json:"backupId"`
	}
	if err := keyInput(inputJSON, &in); err != nil {
		return encodeResponse(false, nil, "invalid JSON", "INVALID_INPUT")
	}
	ctx, fail := namedRepo(in.repoTarget, in.BackupID)
	if fail != "" {
		return fail
	}
	pw, err := keyStore().Password(in.BackupID)
	if err != nil {
		return keyFail(err)
	}
	return rclonePrepareRepository(ctx, pw)
}
