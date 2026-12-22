package foldersync

import (
	"context"
	"encoding/json"
	"strings"
	"testing"
)

// TestRunStoresRefusedFiles: a storage that refuses one file. The run stores the
// file's path, side and error class with an exact count, and keeps the storage
// address the engine sent out of the stats.
func TestRunStoresRefusedFiles(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	insertPair(t, raw, "pair-refused", map[string]any{
		"sources_json":      `[{"kind":"local","localPath":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","remoteName":"conn-1","path":"backups"}]`,
	})
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{
			"status": "success",
			"refused": []map[string]any{
				{
					"path":    "photos/big.raw",
					"side":    "path2",
					"reason":  "quota_exceeded",
					"address": "https://storage.example.invalid/bucket",
					"message": "token abc123 was refused",
				},
			},
		}, nil
	}}
	r := newRunner(t, st, eng, &remoteRecorder{})

	run, err := r.Run(context.Background(), "pair-refused", Options{})
	if err != nil {
		t.Fatalf("Run: %v", err)
	}
	if run.Status != "success" {
		t.Fatalf("run status = %q, want success (a refused file does not fail the run)", run.Status)
	}
	stored, ok, err := st.LatestSyncRun("pair-refused")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun: %v ok=%v", err, ok)
	}
	var report struct {
		Refused      []RefusedFile `json:"refused"`
		RefusedCount int           `json:"refused_count"`
	}
	if err := json.Unmarshal(stored.Stats, &report); err != nil {
		t.Fatalf("stats %s: %v", stored.Stats, err)
	}
	if report.RefusedCount != 1 || len(report.Refused) != 1 {
		t.Fatalf("stored refused = %+v (count %d), want one", report.Refused, report.RefusedCount)
	}
	want := RefusedFile{Path: "photos/big.raw", Side: "path2", Reason: "quota_exceeded"}
	if report.Refused[0] != want {
		t.Fatalf("stored refused entry = %+v, want %+v", report.Refused[0], want)
	}
	for _, secret := range []string{"storage.example.invalid", "abc123", "was refused"} {
		if strings.Contains(string(stored.Stats), secret) {
			t.Fatalf("stats keep %q: %s", secret, stored.Stats)
		}
	}
}

func TestErrorClassKeepsOnlyClassWords(t *testing.T) {
	cases := map[string]string{
		"permission":            "permission",
		"quota_exceeded":        "quota_exceeded",
		"":                      "unknown",
		"Access Denied":         "unknown",
		"s3://bucket/key":       "unknown",
		strings.Repeat("a", 33): "unknown",
	}
	for in, want := range cases {
		if got := errorClass(in); got != want {
			t.Errorf("errorClass(%q) = %q, want %q", in, got, want)
		}
	}
}

// TestRunKeepsExactRefusedCountPastCap: the engine caps its refused list and
// sends the exact count beside it; the stored count stays exact.
func TestRunKeepsExactRefusedCountPastCap(t *testing.T) {
	st, raw := newTestStore(t)
	insertConnection(t, raw, "conn-1", `{"type":"s3"}`)
	insertPair(t, raw, "pair-cap", map[string]any{
		"sources_json":      `[{"kind":"local","localPath":"/data/src"}]`,
		"destinations_json": `[{"kind":"remote","remoteName":"conn-1","path":"backups"}]`,
	})
	refused := make([]map[string]any, 0, 200)
	for i := 0; i < 200; i++ {
		refused = append(refused, map[string]any{"path": "f/" + strings.Repeat("x", i%5) + string(rune('a'+i%26)) + ".bin", "side": "destination", "reason": "too_large"})
	}
	eng := &fakeEngine{pollFn: func(string) (map[string]any, error) {
		return map[string]any{"status": "success", "refused": refused, "refused_count": 250}, nil
	}}
	r := newRunner(t, st, eng, &remoteRecorder{})

	if _, err := r.Run(context.Background(), "pair-cap", Options{}); err != nil {
		t.Fatalf("Run: %v", err)
	}
	stored, ok, err := st.LatestSyncRun("pair-cap")
	if err != nil || !ok {
		t.Fatalf("LatestSyncRun: %v ok=%v", err, ok)
	}
	var report struct {
		Refused      []RefusedFile `json:"refused"`
		RefusedCount int           `json:"refused_count"`
	}
	if err := json.Unmarshal(stored.Stats, &report); err != nil {
		t.Fatalf("stats %s: %v", stored.Stats, err)
	}
	if report.RefusedCount != 250 || len(report.Refused) != 200 {
		t.Fatalf("stored count %d, list %d; want 250 and 200", report.RefusedCount, len(report.Refused))
	}
}
