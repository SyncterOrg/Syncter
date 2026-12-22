//go:build !js

package engine

import (
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"reflect"
	"strings"
	"testing"
)

// parityFixture is a local restic repository with one snapshot. The engine
// connects to the repository of the fixture made last, so each run builds its
// own fixture before it calls an export.
type parityFixture struct {
	t            *testing.T
	dir          string
	repo         string
	src          string
	password     string
	backupID     string
	snapshot     string
	destRepo     string
	destPassword string
	destBackupID string
	name         string
	counter      int
}

func newParityFixture(t *testing.T, name string) *parityFixture {
	t.Helper()
	dir := t.TempDir()
	f := &parityFixture{
		t:            t,
		dir:          dir,
		repo:         filepath.Join(dir, "repo"),
		src:          filepath.Join(dir, "src"),
		password:     "parity-password-" + name,
		backupID:     "parity-backup-" + name,
		destRepo:     filepath.Join(dir, "dest"),
		destPassword: "parity-dest-password-" + name,
		destBackupID: "parity-dest-" + name,
		name:         name,
	}
	mustEnvelope(t, RcloneInit("", f.repo, f.password))
	if err := os.MkdirAll(filepath.Join(f.src, "b"), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.src, "a.txt"), []byte("parity file a\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(filepath.Join(f.src, "b", "c.txt"), []byte("parity file c\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	mustEnvelope(t, RcloneBackup(f.src, f.password))
	env := keyTestEnvelope(t, RcloneListSnapshots())
	ids, _ := env["data"].([]any)
	if len(ids) == 0 {
		t.Fatal("fixture has no snapshot")
	}
	f.snapshot, _ = ids[0].(string)
	if err := keyStore().PutPassword(f.backupID, f.password); err != nil {
		t.Fatal(err)
	}
	return f
}

// ensureDest makes the destination repository of the copy cases. It connects the
// engine to that repository, which the copy does not depend on.
func (f *parityFixture) ensureDest() {
	if envelopeOK(RcloneInit("", f.destRepo, f.destPassword)) {
		if err := keyStore().PutPassword(f.destBackupID, f.destPassword); err != nil {
			f.t.Fatal(err)
		}
		return
	}
	f.t.Fatal("destination repository could not be made")
}

// mustEnvelope fails the test unless out is a success envelope. The envelope
// never carries a key, so it is safe to show.
func mustEnvelope(t *testing.T, out string) {
	t.Helper()
	if !envelopeOK(out) {
		t.Fatalf("export failed: %s", out)
	}
}

// tmp returns a path that does not exist yet, under the fixture folder.
func (f *parityFixture) tmp(label string) string {
	f.counter++
	return filepath.Join(f.dir, fmt.Sprintf("%s-%d", label, f.counter))
}

// pJSON is a request with the password, as the password export takes it.
func (f *parityFixture) pJSON(extra map[string]any) string {
	return f.body(map[string]any{"password": f.password}, extra)
}

// tJSON is the same request with the backup ID, as the twin takes it.
func (f *parityFixture) tJSON(extra map[string]any) string {
	return f.body(map[string]any{"backupId": f.backupID}, extra)
}

func (f *parityFixture) body(secret, extra map[string]any) string {
	m := map[string]any{"remote": "", "path": f.repo}
	for k, v := range secret {
		m[k] = v
	}
	for k, v := range extra {
		m[k] = v
	}
	raw, err := json.Marshal(m)
	if err != nil {
		f.t.Fatal(err)
	}
	return string(raw)
}

// parityCase runs one password export and its twin, each on its own fixture.
type parityCase struct {
	name     string
	password func(f *parityFixture) string
	twin     func(f *parityFixture) string
}

// extraKey adds a second restic key to the fixture repository with the
// password export, so the removal cases have a key that is not in use.
func extraKey(f *parityFixture) string {
	out := ResticAddKey(f.pJSON(map[string]any{"new_password": "parity-extra-" + f.name}))
	mustEnvelope(f.t, out)
	return keyTestEnvelope(f.t, out)["data"].(map[string]any)["id"].(string)
}

func parityCases() []parityCase {
	return []parityCase{
		{"ResticCheck",
			func(f *parityFixture) string { return ResticCheck(f.password) },
			func(f *parityFixture) string { return ResticCheckByBackup(f.backupID) }},
		{"ResticCheckAdvanced",
			func(f *parityFixture) string { return ResticCheckAdvanced(f.pJSON(nil)) },
			func(f *parityFixture) string { return ResticCheckAdvancedByBackup(f.tJSON(nil)) }},
		{"RcloneListDir",
			func(f *parityFixture) string { return RcloneListDir(f.snapshot, f.src, f.password) },
			func(f *parityFixture) string { return RcloneListDirByBackup(f.snapshot, f.src, f.backupID) }},
		{"RcloneExtractFile",
			func(f *parityFixture) string {
				return RcloneExtractFile(f.snapshot, filepath.Join(f.src, "a.txt"), f.password)
			},
			func(f *parityFixture) string {
				return RcloneExtractFileByBackup(f.snapshot, filepath.Join(f.src, "a.txt"), f.backupID)
			}},
		{"RcloneExtractFileWithProgress",
			func(f *parityFixture) string {
				return RcloneExtractFileWithProgress(f.pJSON(map[string]any{"snapshot_id": f.snapshot, "file_path": filepath.Join(f.src, "a.txt")}))
			},
			func(f *parityFixture) string {
				return RcloneExtractFileWithProgressByBackup(f.tJSON(map[string]any{"snapshot_id": f.snapshot, "file_path": filepath.Join(f.src, "a.txt")}))
			}},
		{"RcloneExtractSelection",
			func(f *parityFixture) string {
				return RcloneExtractSelection(f.pJSON(map[string]any{"snapshot_id": f.snapshot, "paths": []string{filepath.Join(f.src, "a.txt")}, "dest_path": f.tmp("extract")}))
			},
			func(f *parityFixture) string {
				return RcloneExtractSelectionByBackup(f.tJSON(map[string]any{"snapshot_id": f.snapshot, "paths": []string{filepath.Join(f.src, "a.txt")}, "dest_path": f.tmp("extract")}))
			}},
		{"RcloneRestore",
			func(f *parityFixture) string { return RcloneRestore(f.snapshot, f.tmp("restore"), f.password) },
			func(f *parityFixture) string { return RcloneRestoreByBackup(f.snapshot, f.tmp("restore"), f.backupID) }},
		{"RcloneRestoreAdvanced",
			func(f *parityFixture) string {
				return RcloneRestoreAdvanced(f.pJSON(map[string]any{"snapshot_id": f.snapshot, "destination": f.tmp("restore"), "overwrite": "always"}))
			},
			func(f *parityFixture) string {
				return RcloneRestoreAdvancedByBackup(f.tJSON(map[string]any{"snapshot_id": f.snapshot, "destination": f.tmp("restore"), "overwrite": "always"}))
			}},
		{"RcloneBackup",
			func(f *parityFixture) string { return RcloneBackup(f.src, f.password) },
			func(f *parityFixture) string { return RcloneBackupByBackup(f.src, f.backupID) }},
		{"RcloneBackupAdvanced",
			func(f *parityFixture) string {
				return RcloneBackupAdvanced(f.pJSON(map[string]any{"sources": []string{f.src}, "tags": []string{"parity"}}))
			},
			func(f *parityFixture) string {
				return RcloneBackupAdvancedByBackup(f.tJSON(map[string]any{"sources": []string{f.src}, "tags": []string{"parity"}}))
			}},
		{"RcloneInit",
			func(f *parityFixture) string { return RcloneInit("", f.tmp("init"), f.password) },
			func(f *parityFixture) string { return RcloneInitForBackup("", f.tmp("init"), "new-"+f.name) }},
		{"RclonePrepareRepository",
			func(f *parityFixture) string { return RclonePrepareRepository(f.password) },
			func(f *parityFixture) string { return RclonePrepareRepositoryByBackup(f.backupID) }},
		{"RcloneGetSnapshot",
			func(f *parityFixture) string { return RcloneGetSnapshot(f.snapshot, f.password) },
			func(f *parityFixture) string { return RcloneGetSnapshotByBackup(f.snapshot, f.backupID) }},
		{"RcloneGetSnapshotSummariesBatch",
			func(f *parityFixture) string {
				return RcloneGetSnapshotSummariesBatch(f.pJSON(map[string]any{"snapshotIDs": []string{f.snapshot}}))
			},
			func(f *parityFixture) string {
				return RcloneGetSnapshotSummariesBatchByBackup(f.tJSON(map[string]any{"snapshotIDs": []string{f.snapshot}}))
			}},
		{"RcloneGetRepoStats",
			func(f *parityFixture) string { return RcloneGetRepoStats(f.pJSON(nil)) },
			func(f *parityFixture) string { return RcloneGetRepoStatsByBackup(f.tJSON(nil)) }},
		{"RcloneDiffSnapshots",
			func(f *parityFixture) string {
				return RcloneDiffSnapshots(f.pJSON(map[string]any{"snapshot_id_1": f.snapshot, "snapshot_id_2": f.snapshot}))
			},
			func(f *parityFixture) string {
				return RcloneDiffSnapshotsByBackup(f.tJSON(map[string]any{"snapshot_id_1": f.snapshot, "snapshot_id_2": f.snapshot}))
			}},
		{"RcloneRewriteSnapshot",
			func(f *parityFixture) string {
				return RcloneRewriteSnapshot(f.pJSON(map[string]any{"snapshot_id": f.snapshot, "exclude_paths": []string{"*.tmp"}}))
			},
			func(f *parityFixture) string {
				return RcloneRewriteSnapshotByBackup(f.tJSON(map[string]any{"snapshot_id": f.snapshot, "exclude_paths": []string{"*.tmp"}}))
			}},
		{"RcloneForgetSnapshots",
			func(f *parityFixture) string {
				return RcloneForgetSnapshots(f.pJSON(map[string]any{"snapshot_ids": []string{f.snapshot}}))
			},
			func(f *parityFixture) string {
				return RcloneForgetSnapshotsByBackup(f.tJSON(map[string]any{"snapshot_ids": []string{f.snapshot}}))
			}},
		{"RcloneForgetByPolicy",
			func(f *parityFixture) string {
				return RcloneForgetByPolicy(f.pJSON(map[string]any{"policy": map[string]any{"last": 1}, "dry_run": true}))
			},
			func(f *parityFixture) string {
				return RcloneForgetByPolicyByBackup(f.tJSON(map[string]any{"policy": map[string]any{"last": 1}, "dry_run": true}))
			}},
		{"RcloneExportSnapshotArchive",
			func(f *parityFixture) string {
				return RcloneExportSnapshotArchive(f.pJSON(map[string]any{"snapshot_id": f.snapshot, "output_path": f.tmp("archive") + ".tar"}))
			},
			func(f *parityFixture) string {
				return RcloneExportSnapshotArchiveByBackup(f.tJSON(map[string]any{"snapshot_id": f.snapshot, "output_path": f.tmp("archive") + ".tar"}))
			}},
		{"ResticPrune",
			func(f *parityFixture) string { return ResticPrune(f.password, "5") },
			func(f *parityFixture) string { return ResticPruneByBackup(f.backupID, "5") }},
		{"ResticPruneAdvanced",
			func(f *parityFixture) string {
				return ResticPruneAdvanced(f.pJSON(map[string]any{"unused_percent": "5", "dry_run": true}))
			},
			func(f *parityFixture) string {
				return ResticPruneAdvancedByBackup(f.tJSON(map[string]any{"unused_percent": "5", "dry_run": true}))
			}},
		{"ResticListKeys",
			func(f *parityFixture) string { return ResticListKeys(f.pJSON(nil)) },
			func(f *parityFixture) string { return ResticListKeysByBackup(f.tJSON(nil)) }},
		{"ResticRemoveKey",
			func(f *parityFixture) string {
				id := extraKey(f)
				return ResticRemoveKey(f.pJSON(map[string]any{"id": id}))
			},
			func(f *parityFixture) string {
				id := extraKey(f)
				return ResticRemoveKeyByBackup(f.tJSON(map[string]any{"id": id}))
			}},
		{"ResticUnlock",
			func(f *parityFixture) string { return ResticUnlock(f.pJSON(nil)) },
			func(f *parityFixture) string { return ResticUnlockByBackup(f.tJSON(nil)) }},
		{"ResticRepairIndex",
			func(f *parityFixture) string { return ResticRepairIndex(f.pJSON(map[string]any{"confirm": false})) },
			func(f *parityFixture) string {
				return ResticRepairIndexByBackup(f.tJSON(map[string]any{"confirm": false}))
			}},
		{"ResticRepairSnapshots",
			func(f *parityFixture) string {
				return ResticRepairSnapshots(f.pJSON(map[string]any{"snapshot_ids": []string{f.snapshot}, "dry_run": true}))
			},
			func(f *parityFixture) string {
				return ResticRepairSnapshotsByBackup(f.tJSON(map[string]any{"snapshot_ids": []string{f.snapshot}, "dry_run": true}))
			}},
		{"ResticUpgradeRepositoryLayout",
			func(f *parityFixture) string {
				return ResticUpgradeRepositoryLayout(f.pJSON(map[string]any{"confirm": false}))
			},
			func(f *parityFixture) string {
				return ResticUpgradeRepositoryLayoutByBackup(f.tJSON(map[string]any{"confirm": false}))
			}},
		{"ResticCopy",
			func(f *parityFixture) string {
				f.ensureDest()
				return ResticCopy(parityJSON(f.t, map[string]any{
					"source_path": f.repo, "source_password": f.password,
					"destination_path": f.destRepo, "destination_password": f.destPassword,
					"snapshot_ids": []string{f.snapshot},
				}))
			},
			func(f *parityFixture) string {
				f.ensureDest()
				return ResticCopyByBackups(parityJSON(f.t, map[string]any{
					"source_path": f.repo, "sourceBackupId": f.backupID,
					"destination_path": f.destRepo, "destinationBackupId": f.destBackupID,
					"snapshot_ids": []string{f.snapshot},
				}))
			}},
	}
}

func parityJSON(t *testing.T, v any) string {
	t.Helper()
	raw, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return string(raw)
}

// shapeOf keeps the JSON structure of a value and drops its values: the same
// export on two repositories gives different IDs and times, but the same shape.
func shapeOf(v any) any {
	switch x := v.(type) {
	case map[string]any:
		out := map[string]any{}
		var common any
		seen := false
		uniform := true
		for _, val := range x {
			sh := shapeOf(val)
			if !seen {
				common, seen = sh, true
			} else if !reflect.DeepEqual(common, sh) {
				uniform = false
			}
		}
		if uniform && seen && common != nil {
			// Keys such as fixture paths differ between the two repositories.
			return map[string]any{"*": common}
		}
		for k, val := range x {
			out[k] = shapeOf(val)
		}
		return out
	case []any:
		if len(x) == 0 {
			return []any{}
		}
		return []any{shapeOf(x[0])}
	case string:
		return "string"
	case float64:
		return "number"
	case bool:
		return "bool"
	case nil:
		return nil
	}
	return "other"
}

// withoutPaths drops the fields that hold the fixture's own paths. Their keys
// and nesting follow the temp directory, which differs between the two runs.
func withoutPaths(v any) any {
	m, ok := v.(map[string]any)
	if !ok {
		return v
	}
	out := map[string]any{}
	for k, val := range m {
		if k == "sources" || k == "tree_by_path" {
			continue
		}
		out[k] = val
	}
	return out
}

// TestEveryTwinMatchesItsPasswordExport runs each of the 29 password exports
// and its ID-based twin on a local restic repository. Both must give the same
// success, the same error code and the same data shape. No output may carry
// the access key.
func TestEveryTwinMatchesItsPasswordExport(t *testing.T) {
	vaultPath := filepath.Join(t.TempDir(), "vault.json")
	mustEnvelope(t, VaultCreateLocal(`{"vaultPath":"`+vaultPath+`","vaultKeyB64":"`+keyTestKey()+`"}`))

	cases := parityCases()
	if len(cases) != 29 {
		t.Fatalf("parity table has %d cases, want 29", len(cases))
	}
	for _, c := range cases {
		c := c
		t.Run(c.name, func(t *testing.T) {
			fa := newParityFixture(t, c.name+"-password")
			outA := c.password(fa)
			fb := newParityFixture(t, c.name+"-twin")
			outB := c.twin(fb)

			envA := keyTestEnvelope(t, outA)
			envB := keyTestEnvelope(t, outB)
			if envA["success"] != envB["success"] {
				t.Fatalf("success differs: password %v, twin %v\npassword: %s\ntwin: %s", envA["success"], envB["success"], outA, outB)
			}
			if envA["success"] != true {
				if envA["code"] != envB["code"] {
					t.Fatalf("error code differs: password %v, twin %v", envA["code"], envB["code"])
				}
			} else if !reflect.DeepEqual(shapeOf(withoutPaths(envA["data"])), shapeOf(withoutPaths(envB["data"]))) {
				t.Fatalf("data shape differs\npassword: %s\ntwin: %s", outA, outB)
			}
			if strings.Contains(outA, fa.password) || strings.Contains(outB, fb.password) {
				t.Fatal("an export output carries the access key")
			}
		})
	}
}
