package transfers

import (
	"database/sql"
	"os"
	"path/filepath"
	"testing"
	"time"
)

// refuseState makes the database refuse every write that sets a job to state,
// as a disk error or a long lock does, until the returned func is called.
func (f *fixture) refuseState(state string) (allow func()) {
	f.t.Helper()
	db, err := sql.Open("sqlite3", "file:"+filepath.ToSlash(f.dbPath)+"?_busy_timeout=5000")
	if err != nil {
		f.t.Fatal(err)
	}
	f.t.Cleanup(func() { db.Close() })
	exec := func(query string) {
		f.t.Helper()
		if _, err := db.Exec(query); err != nil {
			f.t.Fatal(err)
		}
	}
	exec(`CREATE TRIGGER refuse BEFORE UPDATE ON files_transfer_jobs WHEN NEW.state = '` + state + `'
		BEGIN SELECT RAISE(ABORT, 'no write now'); END`)
	return func() { exec(`DROP TRIGGER refuse`) }
}

// A job that ended while the database could not be written must not stay
// "running" for good.
func TestAJobEndsOnceTheDatabaseTakesWritesAgain(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "one.txt"), "one")
	allow := f.refuseState(StateDone)
	id := f.add("copy", "local:a/one.txt", "local:b")
	for copied := filepath.Join(f.b, "one.txt"); ; time.Sleep(5 * time.Millisecond) {
		if _, err := os.Stat(copied); err == nil {
			break
		}
		if t.Context().Err() != nil {
			t.Fatal("not copied")
		}
	}
	time.Sleep(200 * time.Millisecond) // the refused write comes right after the copy
	allow()
	f.waitState(id, StateDone)
}

// A job that could not start for the same reason is tried again.
func TestAJobThatCouldNotStartIsTriedAgain(t *testing.T) {
	f := newFixture(t)
	writeFile(t, filepath.Join(f.a, "one.txt"), "one")
	allow := f.refuseState(StateRunning)
	id := f.add("copy", "local:a/one.txt", "local:b")
	f.m.mu.Lock()
	planned := f.m.wake != nil
	f.m.mu.Unlock()
	if !planned {
		t.Fatal("nothing starts the job later")
	}
	allow()
	f.m.Kick() // what the timer calls
	f.waitState(id, StateDone)
}
