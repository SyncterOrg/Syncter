package resticops

import (
	"encoding/json"
	"testing"

	"github.com/restic/restic/pkg/client_adapter"
)

func TestSnapshotSummaryDataIncludesVersionTotals(t *testing.T) {
	var withSummary client_adapter.Snapshot
	if err := json.Unmarshal([]byte(`{
		"time": "2026-12-14T09:41:00Z",
		"paths": ["/Users/maa/Documents"],
		"hostname": "MacBook Pro",
		"excludes": ["never:pattern:*.tmp", "ignore:/Users/me/Documents/.syncterignore"],
		"summary": {
			"total_files_processed": 2870,
			"total_bytes_processed": 4402341478
		}
	}`), &withSummary); err != nil {
		t.Fatalf("unmarshal snapshot: %v", err)
	}

	data := SnapshotSummary("snap-1", &withSummary)
	if data["files"] != uint(2870) {
		t.Fatalf("files = %v, want 2870", data["files"])
	}
	if data["size"] != uint64(4402341478) {
		t.Fatalf("size = %v, want 4402341478", data["size"])
	}
	excludes, ok := data["excludes"].([]string)
	if !ok || len(excludes) != 2 || excludes[0] != "never:pattern:*.tmp" {
		t.Fatalf("excludes = %v, want snapshot descriptors", data["excludes"])
	}

	var withoutSummary client_adapter.Snapshot
	if err := json.Unmarshal([]byte(`{"time": "2026-12-14T09:41:00Z", "paths": ["/x"]}`), &withoutSummary); err != nil {
		t.Fatalf("unmarshal snapshot: %v", err)
	}
	bare := SnapshotSummary("snap-2", &withoutSummary)
	if _, ok := bare["files"]; ok {
		t.Fatalf("a snapshot without a summary should omit files, got %v", bare["files"])
	}
	if _, ok := bare["size"]; ok {
		t.Fatalf("a snapshot without a summary should omit size, got %v", bare["size"])
	}
	if got, ok := bare["excludes"].([]string); !ok || len(got) != 0 {
		t.Fatalf("excludes = %v, want empty list", bare["excludes"])
	}
}
