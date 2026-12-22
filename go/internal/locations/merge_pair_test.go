package locations

import "testing"

// TestMergePairErrorStatus: a file the storage refused shows status error with
// its error class, and a file that copied again shows its normal status.
func TestMergePairErrorStatus(t *testing.T) {
	a := []Item{{Name: "big.raw", Path: "big.raw", Size: 10}, {Name: "ok.txt", Path: "ok.txt", Size: 1}}
	b := []Item{{Name: "ok.txt", Path: "ok.txt", Size: 1}}
	refused := map[string]string{"big.raw": "quota_exceeded"}

	got := MergePair(a, b, nil, refused, false)
	if len(got) != 2 {
		t.Fatalf("len = %d, want 2", len(got))
	}
	if got[0].Name != "big.raw" || got[0].Status != string(StatusError) || got[0].Error != "quota_exceeded" {
		t.Fatalf("big.raw = %+v, want status error with error quota_exceeded", got[0])
	}
	if got[1].Status != string(StatusSynced) || got[1].Error != "" {
		t.Fatalf("ok.txt = %+v, want synced with no error", got[1])
	}
}

// TestMergePairConflictBeatsError: an open conflict shows as conflict even when
// the storage also refused the file.
func TestMergePairConflictBeatsError(t *testing.T) {
	a := []Item{{Name: "x", Path: "x"}}
	got := MergePair(a, nil, map[string]bool{"x": true}, map[string]string{"x": "permission"}, true)
	if got[0].Status != string(StatusConflict) {
		t.Fatalf("status = %q, want conflict", got[0].Status)
	}
}
