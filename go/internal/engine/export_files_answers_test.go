//go:build !js

package engine

import (
	"bytes"
	"encoding/json"
	"fmt"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"testing"

	"github.com/SyncterOrg/Syncter/go/internal/store"
)

// answersDir holds one real answer of each Files call. The app's test
// test/features/files/engine_answers_test.dart reads them with the app's models.
const answersDir = "testdata/files_answers"

// The app and the engine must agree on the shape of every Files answer. When a
// shape changes, this test writes the new answer and fails once: run the app's
// test with it, and commit both.
func TestFilesAnswersKeepTheirShape(t *testing.T) {
	home, _ := filesEnv(t)
	b7FakeSyncRunner(t)
	withRecordedTrash(t)
	oldClosed := folderClosed
	folderClosed = func(dir string) bool { return filepath.Base(dir) == "Downloads" }
	t.Cleanup(func() { folderClosed = oldClosed })
	docs := filepath.Join(home, "Documents")
	writeLocal(t, filepath.Join(docs, "report.txt"), "one")
	writeLocal(t, filepath.Join(home, "Downloads", "x.txt"), "x")
	if err := os.MkdirAll(filepath.Join(home, "Picked"), 0o755); err != nil {
		t.Fatal(err)
	}

	const remote = "syncter-answers"
	conn, storage, _ := webdavConnection(t, remote)
	writeLocal(t, filepath.Join(storage, "report.txt"), "another one")
	writeLocal(t, filepath.Join(storage, "trip", "a.jpg"), "a")

	repo := b7Repo(t)
	b7Backup(t, docs)
	snapshot := b7Snapshots(t, repo)[0].id.String()
	item := b7SnapLocation(repo, snapshot, b7SnapPath(docs, "report.txt"))
	saveLocalPair(t, "pair-answers", docs, t.TempDir())
	st, err := openDriveStore()
	if err != nil {
		t.Fatal(err)
	}
	if err := st.UpsertRepository(store.Repository{ID: "backup-answers", Name: "b", Path: repo, Type: "local"}); err != nil {
		t.Fatal(err)
	}
	st.Close()

	answer := func(call, raw string) map[string]any {
		t.Helper()
		return keepAnswer(t, home, call, raw)
	}
	with := func(v map[string]any) string { return filesJSON(t, v) }

	answer("LocationsList", LocationsList())
	answer("LocationsConnectionID", LocationsConnectionID(with(map[string]any{"remoteName": remote})))
	answer("LocationsResolve", LocationsResolve(with(map[string]any{"id": conn})))
	answer("LocationsAddLocal", LocationsAddLocal(with(map[string]any{"path": filepath.Join(home, "Picked")})))
	answer("LocationsLocalCopy", LocationsLocalCopy(with(map[string]any{"id": conn + "/report.txt", "request_id": "r1"})))
	answer("LocationsBackupToken", LocationsBackupToken(with(map[string]any{"backup": "backup-answers"})))
	answer("LocationsLiveItem", LocationsLiveItem(with(map[string]any{"id": item})))

	answer("FilesNewFolder", FilesNewFolder(with(map[string]any{"parent": "local:documents", "name": "new"})))
	answer("FilesRename", FilesRename(with(map[string]any{"id": "local:documents/new", "name": "old"})))
	answer("FilesDelete", FilesDelete(with(map[string]any{"id": "local:documents/old"})))
	answer("FilesVersions", FilesVersions(with(map[string]any{"id": item, "request_id": "v1"})))
	answer("FilesVersionsProgress", FilesVersionsProgress())

	answer("FilesIndexOn", FilesIndexOn(with(map[string]any{"id": conn, "request_id": "i1"})))
	answer("FilesIndexRebuild", FilesIndexRebuild(with(map[string]any{"id": conn, "request_id": "i2"})))
	answer("FilesIndexPlaces", FilesIndexPlaces())
	answer("FilesSearch", FilesSearch(with(map[string]any{"query": "report"})))
	answer("FilesIndexOff", FilesIndexOff(with(map[string]any{"id": conn})))

	answer("FilesSetPinLimit", FilesSetPinLimit(with(map[string]any{"limit_bytes": 5 << 30})))
	answer("FilesPin", FilesPin(with(map[string]any{"id": conn + "/trip/a.jpg"})))
	answer("TransfersAdd", TransfersAdd(with(map[string]any{"kind": "copy", "source": conn + "/report.txt", "dest": "local:documents"})))
	answer("TransfersAddUpload", TransfersAddUpload(with(map[string]any{"paths": []string{filepath.Join(home, "Downloads", "x.txt")}, "dest": conn})))
	answer("TransfersAddDownload", TransfersAddDownload(with(map[string]any{"sources": []string{conn + "/trip/a.jpg"}, "folder": filepath.Join(home, "Picked")})))
	answer("TransfersAddRestore", TransfersAddRestore(with(map[string]any{"id": item, "dest": "local:documents", "choice": "next"})))
	answer("TransfersAddSync", TransfersAddSync(with(map[string]any{"pair": "pair-answers", "dry_run": true})))

	startQueue(t)
	t.Cleanup(func() {
		if t.Failed() {
			t.Log("the jobs:", TransfersList())
		}
	})
	waitFor(t, "one clash and every other job done", func() bool {
		var out struct{ Jobs []struct{ State string } }
		if err := json.Unmarshal(decodeLocations(t, TransfersList()).Data, &out); err != nil {
			t.Fatal(err)
		}
		states := map[string]int{}
		for _, j := range out.Jobs {
			states[j.State]++
		}
		return states["needs_answer"] == 1 && states["done"] == len(out.Jobs)-1
	})
	// The job with the clash comes first in the file: the shape has it only there.
	raw := TransfersList()
	jobs := decodeLocations(t, raw)
	var list struct {
		Jobs []map[string]any `json:"jobs"`
	}
	if err := json.Unmarshal(jobs.Data, &list); err != nil {
		t.Fatal(err)
	}
	slices.SortStableFunc(list.Jobs, func(a, b map[string]any) int {
		_, clashA := a["clash"]
		_, clashB := b["clash"]
		return strings.Compare(fmt.Sprint(clashB), fmt.Sprint(clashA))
	})
	answer("TransfersList", encodeResponse(true, map[string]any{"jobs": list.Jobs}, "", ""))
	answer("TransfersClearFinished", TransfersClearFinished())

	pins := answer("FilesPins", FilesPins())
	started := answer("LocationsListStart", LocationsListStart(with(map[string]any{"id": conn + "/trip", "refresh": true})))
	listing := started["listing_id"].(string)
	waitFor(t, "a listing batch with the item", func() bool {
		raw := LocationsListNext(listing)
		if strings.Contains(raw, "a.jpg") {
			answer("LocationsListNext", raw)
			return true
		}
		return false
	})
	pin := pins["pins"].([]any)[0].(map[string]any)["id"]
	answer("FilesUnpin", FilesUnpin(with(map[string]any{"id": pin})))
	answer("FilesForget", FilesForget(with(map[string]any{"place": conn})))
}

// keepAnswer compares the shape of an answer with the stored one and returns its data.
func keepAnswer(t *testing.T, home, call, raw string) map[string]any {
	t.Helper()
	env := decodeLocations(t, raw)
	if !env.Success {
		t.Fatalf("%s: %s (%s)", call, env.Error, env.Code)
	}
	// The stored answers name no folder of this machine.
	stored := raw
	for _, h := range []string{"/private" + home, home, strings.TrimPrefix(home, "/")} {
		to := "/home/ada"
		if !strings.HasPrefix(h, "/") {
			to = "home/ada"
		}
		stored = strings.ReplaceAll(stored, h, to)
	}
	if strings.Contains(stored, strings.Trim(os.TempDir(), "/")) {
		t.Errorf("%s names a folder of this machine: %s", call, stored)
	}
	var now, before any
	if err := json.Unmarshal([]byte(stored), &now); err != nil {
		t.Fatal(err)
	}
	file := filepath.Join(answersDir, call+".json")
	if old, err := os.ReadFile(file); err == nil {
		if err := json.Unmarshal(old, &before); err != nil {
			t.Fatalf("%s: %v", file, err)
		}
	}
	if was, is := answerShape(before), answerShape(now); was != is {
		var pretty bytes.Buffer
		if err := json.Indent(&pretty, []byte(stored), "", "  "); err != nil {
			t.Fatal(err)
		}
		pretty.WriteByte('\n')
		if err := os.MkdirAll(answersDir, 0o755); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(file, pretty.Bytes(), 0o644); err != nil {
			t.Fatal(err)
		}
		t.Errorf("the answer of %s has a new shape, now stored in %s\nwas %s\nis  %s", call, file, was, is)
	}
	data, _ := now.(map[string]any)["data"].(map[string]any)
	return data
}

// answerShape writes the names and types of a JSON value. A list has the shape of its first item.
func answerShape(v any) string {
	switch v := v.(type) {
	case map[string]any:
		var fields []string
		for name, value := range v {
			fields = append(fields, name+":"+answerShape(value))
		}
		slices.Sort(fields)
		return "{" + strings.Join(fields, " ") + "}"
	case []any:
		if len(v) == 0 {
			return "[]"
		}
		return "[" + answerShape(v[0]) + "]"
	default:
		return fmt.Sprintf("%T", v)
	}
}
