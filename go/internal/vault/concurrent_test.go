package vault

import (
	"bytes"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"regexp"
	"sync"
	"testing"
	"time"
)

var (
	testKey      = bytes.Repeat([]byte{1}, 32)
	testRecovery = bytes.Repeat([]byte{2}, 32)
)

func newTestVault(t *testing.T) (*Vault, string) {
	t.Helper()
	path := filepath.Join(t.TempDir(), "vault.json")
	v, err := CreateWithKey(path, testKey, testRecovery, nil)
	if err != nil {
		t.Fatal(err)
	}
	return v, path
}

func reopen(t *testing.T, path string) *Vault {
	t.Helper()
	v, err := UnlockWithKey(path, testKey)
	if err != nil {
		t.Fatalf("the vault does not open: %v", err)
	}
	return v
}

// Calls from the app reach the vault on many threads, and the engine and the
// scheduler each hold their own handle on it. Every write that reports success is
// on disk afterwards, and the file stays readable.
func TestConcurrentWritesAllLand(t *testing.T) {
	for _, handles := range []int{1, 2} {
		t.Run(fmt.Sprintf("%d handles", handles), func(t *testing.T) {
			v, path := newTestVault(t)
			open := []*Vault{v}
			for len(open) < handles {
				open = append(open, reopen(t, path))
			}
			const n = 40
			var wg sync.WaitGroup
			errs := make([]error, n)
			for i := range n {
				wg.Add(1)
				go func() {
					defer wg.Done()
					h := open[i%handles]
					errs[i] = h.SetBackupKey(fmt.Sprintf("backup-%d", i), "pw")
					_ = h.BackupKeys()
					_, _ = h.Setting("state")
				}()
			}
			wg.Wait()
			after := reopen(t, path)
			for i := range n {
				if errs[i] != nil {
					t.Errorf("write %d: %v", i, errs[i])
				}
				if _, ok := after.BackupKey(fmt.Sprintf("backup-%d", i)); !ok {
					t.Errorf("key %d is not on disk", i)
				}
			}
		})
	}
}

// A new backup key is saved while something else, such as a status, is saved.
func TestKeySavedWhileStateIsSaved(t *testing.T) {
	v, path := newTestVault(t)
	for i := range 100 {
		id := fmt.Sprintf("backup-%d", i)
		var wg sync.WaitGroup
		var keyErr error
		wg.Add(2)
		go func() { defer wg.Done(); keyErr = v.SetBackupKey(id, "pw") }()
		go func() { defer wg.Done(); _ = v.SetSetting("state", i) }()
		wg.Wait()
		if keyErr != nil {
			t.Fatalf("round %d: %v", i, keyErr)
		}
		if _, ok := reopen(t, path).BackupKey(id); !ok {
			t.Fatalf("round %d: the key was reported saved and is not on disk", i)
		}
	}
}

// Changes made from the stored value at the same time all count.
func TestEditDataSeesEveryEarlierChange(t *testing.T) {
	v, path := newTestVault(t)
	w := reopen(t, path)
	const n = 30
	var wg sync.WaitGroup
	for i := range n {
		wg.Add(1)
		go func() {
			defer wg.Done()
			h := []*Vault{v, w}[i%2]
			if err := h.EditData(func(d *Data) error {
				count, _ := d.Settings["count"].(float64)
				d.Settings["count"] = count + 1
				return nil
			}); err != nil {
				t.Error(err)
			}
		}()
	}
	wg.Wait()
	if got, _ := reopen(t, path).Setting("count"); got != float64(n) {
		t.Fatalf("count = %v, want %d", got, n)
	}
}

func TestEditDataWithNothingToChangeWritesNothing(t *testing.T) {
	v, path := newTestVault(t)
	before, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if err := v.EditData(func(d *Data) error {
		d.BackupKeys["backup"] = "pw"
		return ErrNoChange
	}); err != nil {
		t.Fatal(err)
	}
	after, err := os.ReadFile(path)
	if err != nil {
		t.Fatal(err)
	}
	if string(before) != string(after) {
		t.Fatal("the vault file changed")
	}
	if _, ok := v.BackupKey("backup"); ok {
		t.Fatal("a refused change is visible in memory")
	}
}

// A damaged vault file never becomes the backup copy, which is then the only
// readable one.
func TestSaveKeepsLastGoodBackupCopy(t *testing.T) {
	v, path := newTestVault(t)
	if err := v.SetBackupKey("backup", "pw"); err != nil {
		t.Fatal(err)
	}
	if err := v.SetSetting("state", 1); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("{damaged"), 0600); err != nil {
		t.Fatal(err)
	}
	rec, err := Load(path)
	if err != nil {
		t.Fatalf("the backup copy does not answer for a damaged vault: %v", err)
	}
	if err := Save(path, rec); err != nil {
		t.Fatal(err)
	}
	copied, err := os.ReadFile(path + ".bak")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := DecodeRecord(copied); err != nil {
		t.Fatalf("the damaged file replaced the backup copy: %v", err)
	}
	if _, ok := reopen(t, path).BackupKey("backup"); !ok {
		t.Fatal("the key is gone")
	}
}

// A vault file that is there but cannot be read for a moment is no missing vault:
// a write must not go on from the backup copy, which lacks the last change.
func TestWriteNeverGoesOnFromTheBackupCopy(t *testing.T) {
	writer, path := newTestVault(t)
	other := reopen(t, path)
	if err := writer.SetBackupKey("first", "pw"); err != nil {
		t.Fatal(err)
	}
	if err := writer.SetBackupKey("last", "pw"); err != nil {
		t.Fatal(err)
	}

	// A folder at the path stands for a file that another program holds.
	held := path + ".held"
	if err := os.Rename(path, held); err != nil {
		t.Fatal(err)
	}
	if err := os.Mkdir(path, 0700); err != nil {
		t.Fatal(err)
	}
	if err := other.SetSetting("state", 1); err == nil {
		t.Fatal("a write went on without reading the vault")
	}
	if err := writer.Refresh(); err == nil {
		t.Fatal("a refresh answered from the backup copy")
	}
	if err := errors.Join(os.Remove(path), os.Rename(held, path)); err != nil {
		t.Fatal(err)
	}
	if err := other.SetSetting("state", 1); err != nil {
		t.Fatal(err)
	}
	if _, ok := reopen(t, path).BackupKey("last"); !ok {
		t.Fatal("the last key is gone")
	}
}

// When the vault file is damaged, a process that holds the newest data keeps it
// and does not go back to the backup copy.
func TestDamagedVaultFileKeepsNewerMemory(t *testing.T) {
	v, path := newTestVault(t)
	if err := v.SetBackupKey("first", "pw"); err != nil {
		t.Fatal(err)
	}
	if err := v.SetBackupKey("last", "pw"); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(path, []byte("{damaged"), 0600); err != nil {
		t.Fatal(err)
	}
	if err := v.SetSetting("state", 1); err != nil {
		t.Fatal(err)
	}
	if _, ok := reopen(t, path).BackupKey("last"); !ok {
		t.Fatal("the last key is gone")
	}
}

// Setting a vault aside keeps both files under a new name and makes room for a
// new vault.
func TestSetAsideKeepsBothFiles(t *testing.T) {
	v, path := newTestVault(t)
	if err := v.SetBackupKey("backup", "pw"); err != nil {
		t.Fatal(err)
	}
	if err := SetAside(path); err != nil {
		t.Fatal(err)
	}
	if _, err := Load(path); err == nil {
		t.Fatal("a vault is still found at the path")
	}
	entries, err := os.ReadDir(filepath.Dir(path))
	if err != nil {
		t.Fatal(err)
	}
	name := regexp.MustCompile(`^vault\.json(\.bak)?\.\d{8}-\d{6}\.old$`)
	kept := 0
	for _, e := range entries {
		if name.MatchString(e.Name()) {
			kept++
			if e.Name()[len("vault.json")] == '.' && len(e.Name()) == len("vault.json.20060102-150405.old") {
				old := reopen(t, filepath.Join(filepath.Dir(path), e.Name()))
				if _, ok := old.BackupKey("backup"); !ok {
					t.Error("the kept vault lost its key")
				}
			}
		}
	}
	if kept != 2 {
		t.Fatalf("%d files kept, want the vault and its backup copy: %v", kept, entries)
	}
	if _, err := CreateWithKey(path, testKey, testRecovery, nil); err != nil {
		t.Fatalf("a new vault after setting the old one aside: %v", err)
	}
}

// Whoever holds a lock beside the vault keeps others out, and a holder that hangs
// keeps them out only for their waiting time.
func TestLockBesideIsHeldByOneAtATime(t *testing.T) {
	path := filepath.Join(t.TempDir(), "vault.json")
	unlock := LockBeside(path, "session", time.Second)
	start := time.Now()
	LockBeside(path, "session", 200*time.Millisecond)()
	if waited := time.Since(start); waited < 200*time.Millisecond {
		t.Fatalf("a second holder got in after %s", waited)
	}
	unlock()
	start = time.Now()
	LockBeside(path, "session", 10*time.Second)()
	if waited := time.Since(start); waited > 5*time.Second {
		t.Fatalf("the released lock was still held for %s", waited)
	}
}
